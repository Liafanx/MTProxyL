#!/bin/bash
# MTProxyL — цель Reanimator «mtdd» (https://github.com/ugDeDe/mtdd).
#
# mtdd — отдельный MTProto-прокси: конфиг в JSON, пользователи живут в его
# собственном хранилище и меняются только через HTTP API с Bearer-токеном.
# Поэтому здесь всё своё: обнаружение, работа с API, правка JSON-конфига.
# Конфиг TOML telemt к mtdd не относится — писатели TOML для такой цели
# отказывают (_target_toml_guard), иначе mtdd не стартует: неизвестный ключ
# для него ошибка.
#
# Ответы CLI (secret list --json, traffic, dc status) остаются в той же
# форме, что и для telemt: панель и бот читают их одинаково.

MTDD_UNIT="mtdd.service"
MTDD_BIN_DEFAULT="/usr/local/bin/mtdd"
MTDD_CONFIG_DEFAULT="/etc/mtdd/config.json"
MTDD_ENV_DEFAULT="/etc/mtdd/credentials.env"
MTDD_REPO="${MTDD_REPO:-ugDeDe/mtdd}"
MTDD_ENGINE_DIR="${INSTALL_DIR}/target-engine/mtdd"
MTDD_CHANNEL_FILE="${INSTALL_DIR}/mtdd.channel"

# Пункт telemt, которого у mtdd нет. Печатает причину и возвращает 1.
mtdd_unsupported() {
    log_error "У mtdd этого нет: ${1:-функция доступна только для telemt}"
    return 1
}

# ── Python-помощник: API и JSON-конфиг ─────────────────────────
# Токен читается из EnvironmentFile службы и в аргументы процессов не попадает
# (curl -H был бы виден в ps). Коды возврата:
#   0 — успех, 2 — нет конфига, 3 — API не отвечает, 4 — токен отклонён,
#   5 — маршрута нет в этой сборке mtdd, 6 — ошибка запроса (тип и текст в stderr),
#   7 — проверка конфига не прошла.
_mtdd_py_src() {
    cat <<'PY'
import base64, json, os, sys, time, shutil, subprocess, tempfile, urllib.request, urllib.error, urllib.parse

CFG = os.environ.get("MTDD_CONFIG") or "/etc/mtdd/config.json"
ENVF = os.environ.get("MTDD_ENV_FILE") or "/etc/mtdd/credentials.env"
BIN = os.environ.get("MTDD_BIN") or "/usr/local/bin/mtdd"

def die(rc, msg=""):
    if msg:
        sys.stderr.write(msg + "\n")
    sys.exit(rc)

def cfg_hash():
    # sha256 конфига, как config_hash у telemt; файл недоступен — пусто.
    import hashlib
    try:
        with open(CFG, "rb") as fh:
            return hashlib.sha256(fh.read()).hexdigest()
    except OSError:
        return ""


def load_cfg():
    try:
        with open(CFG, encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        die(2, "config not found: " + CFG)
    except (OSError, ValueError) as e:
        die(2, "config unreadable: %s" % e)

def env_value(name):
    try:
        with open(ENVF, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                k, v = line.split("=", 1)
                if k.strip() == name:
                    v = v.strip()
                    if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
                        v = v[1:-1]
                    return v
    except OSError:
        pass
    return ""

def base_url(cfg):
    host = cfg.get("control_host") or "127.0.0.1"
    if host in ("0.0.0.0", ""):
        host = "127.0.0.1"
    elif host == "::":
        host = "::1"
    if ":" in host:
        host = "[" + host + "]"
    return "http://%s:%s" % (host, cfg.get("control_port") or 9090)

def token(cfg):
    return env_value(cfg.get("api_token_env") or "MTDD_API_TOKEN")

class ApiError(Exception):
    def __init__(self, rc, status, etype, msg):
        Exception.__init__(self, msg)
        self.rc, self.status, self.etype, self.msg = rc, status, etype, msg

def call(cfg, method, path, body=None, tok=None):
    url = base_url(cfg) + path
    data = None
    headers = {"Authorization": "Bearer " + (tok if tok is not None else token(cfg))}
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    for attempt in range(4):
        req = urllib.request.Request(url, data=data, method=method, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=5) as r:
                raw = r.read()
                status = r.status
        except urllib.error.HTTPError as e:
            raw = e.read()
            status = e.code
        except (urllib.error.URLError, OSError) as e:
            # Чтение повторяем один раз: сеть моргнула или mtdd перезапускается.
            # Запись — нет: повторный POST создал бы дубль либо вернул ложный отказ.
            if method == "GET" and attempt == 0:
                time.sleep(0.5)
                continue
            raise ApiError(3, 0, "unreachable", "API mtdd не отвечает (%s): %s" % (base_url(cfg), e))
        if status == 429 and attempt < 3:
            time.sleep(1)
            continue
        break
    try:
        doc = json.loads(raw.decode() or "{}")
    except ValueError:
        doc = {}
    if 200 <= status < 300:
        return doc.get("data", {})
    err = doc.get("error") or {}
    etype = err.get("type") or str(status)
    msg = err.get("message") or ("HTTP %d" % status)
    if status in (401, 403):
        raise ApiError(4, status, etype, "API mtdd отклонил токен (%d): %s" % (status, msg))
    if status == 404 and etype == "not_found" and msg == "route not found":
        raise ApiError(5, status, etype, "эта сборка mtdd не знает маршрут %s" % path)
    raise ApiError(6, status, etype, msg)

def raw_get(url, tok=""):
    headers = {"Authorization": "Bearer " + tok} if tok else {}
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=5) as r:
        return r.read().decode("utf-8", "replace")

def prom_text(cfg):
    # Как у лаунчера mtdd: сначала свой listener метрик, потом устаревший
    # GET /metrics на порту API с админским токеном.
    port = cfg.get("metrics_port", 9091)
    if isinstance(port, int) and port > 0:
        host = cfg.get("metrics_host") or "127.0.0.1"
        if host in ("0.0.0.0", ""):
            host = "127.0.0.1"
        elif host == "::":
            host = "::1"
        if ":" in host:
            host = "[" + host + "]"
        tok = env_value(cfg["metrics_token_env"]) if cfg.get("metrics_token_env") else ""
        try:
            return raw_get("http://%s:%d/metrics" % (host, port), tok)
        except (urllib.error.URLError, OSError):
            pass
    try:
        return raw_get(base_url(cfg) + "/metrics", token(cfg))
    except (urllib.error.URLError, OSError):
        return ""

def cmd_dash_input(cfg, out_dir):
    # Вход дашборда метрик (lib/mtdd_dash.sh): ответ /v1/status в конверте
    # {"data": ...}, как его отдаёт API, и текст Prometheus.
    st = call(cfg, "GET", "/v1/status")
    with open(os.path.join(out_dir, "status.json"), "w", encoding="utf-8") as f:
        json.dump({"ok": True, "data": st}, f, ensure_ascii=False)
    with open(os.path.join(out_dir, "metrics.txt"), "w", encoding="utf-8") as f:
        f.write(prom_text(cfg))

def full_api(cfg):
    try:
        call(cfg, "GET", "/v1/system/info")
        return True
    except ApiError as e:
        if e.rc == 5:
            return False
        raise

def users_doc(cfg):
    # Список и ревизия хранилища (по ней сверяется users.json, см. local_links).
    out, offset, rev = [], 0, None
    while True:
        d = call(cfg, "GET", "/v1/users?limit=1000&offset=%d" % offset) if offset else call(cfg, "GET", "/v1/users")
        if rev is None:
            rev = d.get("revision")
        page = d.get("users") or []
        out.extend(page)
        total = d.get("total")
        if not page or total is None or len(out) >= total or d.get("limit") is None:
            return out, rev
        offset = len(out)

def users(cfg):
    return users_doc(cfg)[0]

def local_links(cfg, rows, revision):
    if cfg.get("web", {}).get("enabled") or "modes" in cfg or any(u.get("modes") for u in rows):
        return {}
    # Секрет есть в API только в ссылке — по запросу на пользователя. Под
    # root его можно взять из users.json, если ревизия файла та же, что у API,
    # и ссылка, собранная по нему, совпала с настоящей у первого пользователя.
    # Любое расхождение — пусто, и вызывающий идёт за ссылками в API.
    host = cfg.get("public_host") or ""
    port = cfg.get("public_port") or cfg.get("proxy_port")
    path = cfg.get("users_path") or ""
    if not host or ":" in host or not port or not path or revision is None or not rows:
        return {}
    if not os.path.isabs(path):
        path = os.path.join(os.path.dirname(os.path.abspath(CFG)), path)
    try:
        with open(path, encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError):
        return {}
    if not isinstance(doc, dict) or doc.get("revision") != revision:
        return {}
    secrets = {}
    for u in doc.get("users") or []:
        if not isinstance(u, dict):
            continue
        s = str(u.get("secret") or "").lower()
        if isinstance(u.get("name"), str) and len(s) == 32 and all(c in "0123456789abcdef" for c in s):
            secrets[u["name"]] = s
    out = {}
    for u in rows:
        name = u.get("name") or ""
        if name not in secrets:
            return {}
        dom = (u.get("tls_domain") or cfg.get("tls_domain") or "").encode().hex()
        out[name] = "tg://proxy?server=%s&port=%s&secret=ee%s%s" % (host, port, secrets[name], dom)
    first = rows[0].get("name") or ""
    if (links(cfg, first).get("native") or "") != out.get(first):
        return {}
    return out

def links(cfg, name):
    # Пусто — только если пользователя уже нет (удалили между запросами).
    # Остальное, включая 429 после повторов, — ошибка: пустой секрет в
    # экспорте или переносе молча потерял бы пользователя.
    try:
        result = call(cfg, "GET", "/v1/users/%s/links" % name).get("links") or {}
        if not result.get("native"):
            first = result.get("ee") or result.get("dd") or next(iter(result.get("web") or []), {})
            result = dict(result, native=first.get("native", ""))
        return result
    except ApiError as e:
        if e.status == 404 and e.rc == 6:
            return {}
        raise

def secret_of(link):
    # ee<32 hex секрет><hex домена> или dd<32 hex> — секрет в ссылке.
    q = urllib.parse.parse_qs(urllib.parse.urlsplit(link).query).get("secret", [""])[0]
    if q[:2].lower() in ("ee", "dd") and len(q) >= 34:
        return q[2:34].lower()
    if len(q) == 32 and all(c in "0123456789abcdefABCDEF" for c in q):
        return q.lower()
    try:
        raw = base64.urlsafe_b64decode(q + "=" * (-len(q) % 4))
        if raw[:2] == b"\x70\xdd" and len(raw) == 18:
            return raw[2:].hex()
        if raw[:1] == b"\x70" and len(raw) == 17:
            return raw[1:].hex()
    except (ValueError, TypeError):
        pass
    return ""


def devices_ips(cfg, name):
    try:
        keys = call(cfg, "GET", "/v1/users/%s/devices" % name).get("keys") or []
    except ApiError as e:
        if e.rc in (3, 4):
            raise
        return []
    ips = []
    for k in keys:
        ip = k.get("ip")
        if k.get("connected") and isinstance(ip, str) and ip and ip not in ips:
            ips.append(ip)
    return ips

def num(v):
    return v if isinstance(v, int) and not isinstance(v, bool) else None


def seen_ips(stats):
    # Онлайн-IP: unique_ips_seen (1.0.0+); сборка без него — unique_ips_active.
    stats = stats or {}
    v = num(stats.get("unique_ips_seen"))
    return v if v is not None else (num(stats.get("unique_ips_active")) or 0)

def store_secrets(cfg, revision):
    # Секреты прямо из users.json (под root), если ревизия та же, что у API.
    path = cfg.get("users_path") or ""
    if not path or revision is None:
        return None
    if not os.path.isabs(path):
        path = os.path.join(os.path.dirname(os.path.abspath(CFG)), path)
    try:
        with open(path, encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError):
        return None
    if not isinstance(doc, dict) or doc.get("revision") != revision:
        return None
    return {u["name"]: str(u.get("secret") or "").lower()
            for u in doc.get("users") or [] if isinstance(u, dict) and isinstance(u.get("name"), str)}

def utf8_cut(s, n):
    b = s.encode("utf-8")[:n]
    return b.decode("utf-8", "ignore")

def utc_rfc3339(v):
    # Срок из secrets.conf (RFC3339 с любым смещением или 0) → «…Z» для mtdd.
    if not v or v == "0":
        return None
    import datetime
    t = v.replace("Z", "+00:00")
    if "." in t:
        head, tail = t.split(".", 1)
        tz = tail[next((i for i, ch in enumerate(tail) if ch in "+-"), len(tail)):]
        t = head + tz
    import re
    t = re.sub(r"([+-]\d{2})(\d{2})$", r"\1:\2", t)   # +0300 → +03:00 (Python < 3.11)
    try:
        d = datetime.datetime.fromisoformat(t)
    except ValueError:
        sys.stderr.write("срок %r не разобран — пользователь без срока\n" % v)
        return None
    if d.tzinfo is None:
        d = d.replace(tzinfo=datetime.timezone.utc)
    return d.astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

def user_extras():
    # devices.conf рядом с secrets.conf: «метка|устройства|домен FakeTLS|ловушка».
    # Отдельный файл: у telemt этих полей нет, формат secrets.conf общий.
    path = os.environ.get("MTDD_DEVICES_FILE") or ""
    out = {}
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                line = line.rstrip("\n")
                if not line or line.startswith("#"):
                    continue
                f2 = (line.split("|") + ["", "", ""])[:4]
                name, dev, dom, can = f2[0], f2[1], f2[2].strip().lower(), f2[3]
                if not name:
                    continue
                e = {}
                if dev.isdigit() and 0 < int(dev) <= 1000000:
                    e["max_devices"] = int(dev)
                if dom:
                    e["tls_domain"] = dom
                if can not in ("", "0", "false"):
                    e["canary"] = True
                out[name] = e
    except OSError:
        pass
    return out

def desired_users(text):
    # Строки secrets.conf: LABEL|SECRET|CREATED|ENABLED|MAX_CONNS|MAX_IPS|QUOTA|EXPIRES|NOTES|AD_TAG|RATE
    out = []
    extras = user_extras()
    for line in text.splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        f = (line.split("|") + [""] * 11)[:11]
        name, secret = f[0], f[1].lower()
        if not name or len(secret) != 32:
            continue
        def pos(x):
            try:
                x = int(x)
                return x if x > 0 else None
            except ValueError:
                return None
        up = down = None
        if ":" in f[10]:
            a, b = f[10].split(":", 1)
            up = pos(a) // 8 if pos(a) else None
            down = pos(b) // 8 if pos(b) else None
        e = extras.get(name) or {}
        out.append({"name": name, "secret": secret, "enabled": f[3] != "false",
                    "max_connections": pos(f[4]), "max_unique_ips": pos(f[5]),
                    "data_quota_bytes": pos(f[6]), "expires_at": utc_rfc3339(f[7]),
                    "note": utf8_cut(f[8], 256),   # mtdd: строка до 256 байт, null не принимает
                    "rate_limit_up_bytes_per_sec": up, "rate_limit_down_bytes_per_sec": down,
                    "max_devices": e.get("max_devices"),
                    "tls_domain": e.get("tls_domain"),
                    "canary": bool(e.get("canary")),
                    "ad_tag": f[9].lower() if len(f[9]) == 32 else None})
    return out

POLICY = ("max_connections", "max_unique_ips", "data_quota_bytes", "expires_at", "note",
          "rate_limit_up_bytes_per_sec", "rate_limit_down_bytes_per_sec")
# Поля mtdd 1.0.0+: отправляем, только когда заданы или уже есть у пользователя,
# чтобы сборка постарше не получала незнакомых ключей.
POLICY_NEW = ("max_devices", "tls_domain", "canary", "ad_tag")

def cmd_sync(cfg, text):
    # secrets.conf → mtdd: завести недостающих с их ключами, убрать лишних,
    # поправить ключ, политики и включённость. Без полного API (бинарник main
    # до пересборки) mtdd хранит только имя, ключ и лимит соединений: выключенный
    # не заводится вовсе — иначе он получил бы доступ.
    want = desired_users(text)
    full = full_api(cfg)
    cur, rev = users_doc(cfg)
    if not want and cur:
        die(6, "в secrets.conf нет пользователей — убирать всех из mtdd не будем")
    have = {u.get("name"): u for u in cur}
    sec = store_secrets(cfg, rev)
    def secret_now(name):
        if sec is not None and name in sec:
            return sec[name]
        return secret_of(links(cfg, name).get("native") or "")
    norm = lambda v: None if v in (None, "", 0) else v
    st = {"created": 0, "updated": 0, "deleted": 0, "skipped": [], "errors": []}
    def body_of(w):
        b = {"name": w["name"], "secret": w["secret"]}
        if full:
            b["enabled"] = w["enabled"]
            for k in POLICY + POLICY_NEW:
                if w[k] not in (None, ""):
                    b[k] = w[k]
        elif w["max_connections"]:
            b["max_connections"] = w["max_connections"]
        return b
    def attempt(name, fn):
        try:
            fn()
            return True
        except ApiError as e:
            st["errors"].append("%s: %s" % (name, e))
            return False
    names = {w["name"] for w in want}
    for name in [n for n in have if n not in names]:
        if attempt(name, lambda n=name: call(cfg, "DELETE", "/v1/users/%s" % n)):
            st["deleted"] += 1
    for w in want:
        n = w["name"]
        if not full and not w["enabled"]:
            st["skipped"].append(n)
            if n in have and attempt(n, lambda: call(cfg, "DELETE", "/v1/users/%s" % n)):
                st["deleted"] += 1
            continue
        u = have.get(n)
        if u is None:
            if attempt(n, lambda: call(cfg, "POST", "/v1/users", body_of(w))):
                st["created"] += 1
            continue
        changed = False
        if full:
            if secret_now(n) != w["secret"]:
                if not attempt(n, lambda: call(cfg, "POST", "/v1/users/%s/rotate-secret" % n, {"secret": w["secret"]})):
                    continue
                changed = True
            patch = {k: w[k] for k in POLICY if norm(u.get(k)) != norm(w[k])}
            # canary — булево: false у движка и отсутствие поля означают одно.
            for k in POLICY_NEW:
                if norm(u.get(k)) == norm(w[k]):
                    continue
                if k == "canary":
                    if w[k] or u.get(k):
                        patch[k] = w[k]
                elif k in u or w[k] is not None:
                    patch[k] = w[k]
            if patch:
                if not attempt(n, lambda: call(cfg, "PATCH", "/v1/users/%s" % n, patch)):
                    continue
                changed = True
            if bool(u.get("enabled", True)) != w["enabled"]:
                act = "enable" if w["enabled"] else "disable"
                if not attempt(n, lambda: call(cfg, "POST", "/v1/users/%s/%s" % (n, act), {})):
                    continue
                changed = True
        elif secret_now(n) != w["secret"] or norm(u.get("max_connections")) != norm(w["max_connections"]):
            # Без PATCH и rotate — пересоздать: такая сборка всё равно хранит только это.
            if attempt(n, lambda: call(cfg, "DELETE", "/v1/users/%s" % n)) \
                    and attempt(n, lambda: call(cfg, "POST", "/v1/users", body_of(w))):
                changed = True
        if changed:
            st["updated"] += 1
    st["full_api"] = full
    print(json.dumps(st, ensure_ascii=False))
    if st["errors"]:
        sys.exit(6)

def cmd_patch_noop(cfg, name, body):
    # Сборка без PATCH: правка, совпадающая с тем, что уже стоит, — не ошибка.
    # Панель после создания пользователя шлёт нулевые лимиты и пустую заметку.
    # null, 0 и "" — одно и то же «не задано».
    want = json.loads(body)
    lst, _ = users_doc(cfg)
    u = next((x for x in lst if x.get("name") == name), None)
    if u is None or not isinstance(want, dict):
        die(1)
    norm = lambda v: None if v in (None, "", 0) else v
    for k, v in want.items():
        if norm(u.get(k)) != norm(v):
            die(1)

def cmd_probe(cfg):
    st = {"api": "ok", "full": 0, "version": "", "ready": 0}
    try:
        h = call(cfg, "GET", "/v1/health")
        try:
            info = call(cfg, "GET", "/v1/system/info")
            st["full"] = 1
            st["version"] = info.get("version") or ""
            st["ready"] = 1 if info.get("ready") else 0
            # Точнее: готовность = включённый пользователь и живой ME.
            try:
                r = call(cfg, "GET", "/v1/ready")
                st["ready"] = 1 if r.get("ready") else 0
            except ApiError:
                pass
            st["uptime"] = info.get("uptime_seconds") or 0
        except ApiError as e:
            if e.rc != 5:
                raise
            s = call(cfg, "GET", "/v1/status")
            st["version"] = ((s.get("build") or {}).get("version")) or ""
            st["ready"] = 1 if s.get("ready") else 0
            st["uptime"] = s.get("uptime_seconds") or 0
    except ApiError as e:
        st["api"] = {3: "down", 4: "auth"}.get(e.rc, "error")
    for k in ("api", "full", "version", "ready", "uptime"):
        print("%s=%s" % (k, st.get(k, "")))

def users_telemt_rows(cfg, want_links=True, want_ips=True, full=None, traffic=False):
    # Пользователи в форме /v1/users telemt: их разбирают _target_user_stats,
    # _target_links_ipv4, _target_user_ip_lists и панель.
    if want_ips and full is None:
        full = full_api(cfg)
    lst, rev = users_doc(cfg)
    fast = local_links(cfg, lst, rev) if want_links else {}
    rows = []
    for u in lst:
        name = u.get("name") or ""
        s = u.get("stats") or {}
        c2s = num(s.get("payload_bytes_c2s")) or 0
        s2c = num(s.get("payload_bytes_s2c")) or 0
        row = {
            "username": name,
            "enabled": bool(u.get("enabled", True)),
            "current_connections": num(s.get("active_connections")) or 0,
            # telemt active_unique_ips — IP с открытыми соединениями. У mtdd это
            # unique_ips_seen; его unique_ips_active строже (IP, передавшие
            # ≥ unique_ip_min_bytes, по умолчанию 1 MiB) и кратно меньше.
            "active_unique_ips": seen_ips(s),
            "recent_unique_ips": seen_ips(s),
            "qualified_unique_ips": num(s.get("unique_ips_active")) or 0,
            "total_octets": c2s + s2c,
            # Для накопительного учёта пропуск отличается от сброса в ноль.
            "octets_from_client": num(s.get("payload_bytes_c2s")) if traffic else c2s,
            "octets_to_client": num(s.get("payload_bytes_s2c")) if traffic else s2c,
            "max_tcp_conns": num(u.get("max_connections")),
            "max_unique_ips": num(u.get("max_unique_ips")),
            "data_quota_bytes": num(u.get("data_quota_bytes")),
            "expiration_rfc3339": u.get("expires_at"),
            "quota_used_bytes": num(s.get("quota_used_bytes")) or 0,
        }
        up = num(u.get("rate_limit_up_bytes_per_sec"))
        down = num(u.get("rate_limit_down_bytes_per_sec"))
        row["rate_limit_up_bps"] = up * 8 if up else None
        row["rate_limit_down_bps"] = down * 8 if down else None
        # Свой рекламный тег пользователя (mtdd 1.0.0+), как user_ad_tag у telemt.
        if u.get("ad_tag"):
            row["user_ad_tag"] = u["ad_tag"]
        if want_links:
            native = fast.get(name)
            all_links = {} if native else links(cfg, name)
            ee = (all_links.get("ee") or {}).get("native")
            dd = (all_links.get("dd") or {}).get("native")
            legacy = all_links.get("native") or ""
            if not ee and legacy.startswith("tg://proxy?") and "secret=ee" in legacy:
                ee = legacy
            row["links"] = {"tls": [ee or native] if ee or native else [], "classic": [],
                            "secure": [dd] if dd else [],
                            "web": [v["native"] for v in all_links.get("web", []) if v.get("native")]}
        if want_ips and full:
            # Устройства — запрос на пользователя; у кого нет активных IP, их
            # и спрашивать незачем.
            row["active_unique_ips_list"] = devices_ips(cfg, name) if row["active_unique_ips"] else []
            row["recent_unique_ips_list"] = []
        rows.append(row)
    return rows

def cmd_users_telemt(cfg, want_links=True, want_ips=True, traffic=False):
    print(json.dumps({"ok": True, "data": users_telemt_rows(cfg, want_links, want_ips, traffic=traffic)}, ensure_ascii=False))

def cmd_users_tsv(cfg, with_links=True):
    # Строка на пользователя для bash:
    # name|enabled|secret|max_conns|max_ips|quota|expires|note|rate_up_bps|rate_down_bps|conns|ips|c2s|s2c|quota_used|tls_domain|max_devices|devices|ad_tag|canary
    # Секрет есть только в ссылке, это запрос на пользователя; --no-links
    # оставляет поле пустым и обходится одним запросом списка.
    lst, rev = users_doc(cfg)
    fast = local_links(cfg, lst, rev) if with_links else {}
    for u in lst:
        name = u.get("name") or ""
        s = u.get("stats") or {}
        sec = ""
        if with_links:
            l = {"native": fast[name]} if name in fast else links(cfg, name)
            if not l:
                continue  # удалён, пока читали список
            sec = secret_of(l.get("native") or "")
            if not sec:
                die(6, "не удалось прочитать секрет пользователя " + name)
        up = num(u.get("rate_limit_up_bytes_per_sec")) or 0
        down = num(u.get("rate_limit_down_bytes_per_sec")) or 0
        note = (u.get("note") or "").replace("|", "/").replace("\n", " ")
        f = [name, "true" if u.get("enabled", True) else "false", sec,
             num(u.get("max_connections")) or 0, num(u.get("max_unique_ips")) or 0,
             num(u.get("data_quota_bytes")) or 0, u.get("expires_at") or "", note,
             up * 8, down * 8,
             num(s.get("active_connections")) or 0, seen_ips(s),
             num(s.get("payload_bytes_c2s")) or 0, num(s.get("payload_bytes_s2c")) or 0,
             num(s.get("quota_used_bytes")) or 0, u.get("tls_domain") or "",
             num(u.get("max_devices")) or 0, num(s.get("devices_connected")) or 0,
             u.get("ad_tag") or "", "true" if u.get("canary") else ""]
        print("|".join(str(x) for x in f))

def cmd_active_ips(cfg):
    # Форма /v1/stats/users/active-ips telemt — её ждёт шейпинг.
    if not full_api(cfg):
        die(5, "эта сборка mtdd не отдаёт устройства (/devices)")
    data = []
    for u in users(cfg):
        # seen, а не active: шейпингу нужен каждый подключённый IP, а не только
        # прокачавший 1 MiB.
        if not u.get("enabled", True) or not seen_ips(u.get("stats")):
            continue
        ips = devices_ips(cfg, u.get("name") or "")
        if ips:
            data.append({"username": u.get("name"), "active_ips": ips})
    print(json.dumps({"ok": True, "data": data}))

def dcs_telemt(me, cfg):
    # Форма /v1/stats/dcs telemt. У mtdd пул ME растёт от одного writer по
    # нагрузке: «нужно» — его текущая цель (pool_target), «живо» — готовые.
    # Основные DC 1–5 и медиа −1…−5 mtdd прогревает сам — они в покрытии.
    # CDN 203 (и −203) он поднимает только под клиента: без пула это не сбой,
    # а «по требованию» — такой DC в покрытие не идёт (required_writers 0).
    d = me or {}
    direct = set(cfg.get("direct_fallback_dcs") or []) if cfg.get("direct_fallback_enabled") else set()
    middle_proxy_enabled = not set(range(1, 6)).union(range(-5, 0)).issubset(direct)
    out = []
    for dc in d.get("dcs") or []:
        try:
            n = int(str(dc.get("dc")))
        except ValueError:
            continue  # "other" — сводка прочих id
        if n == 0 or n in direct:
            continue
        ready = num(dc.get("ready_connections"))
        if ready is None:
            ready = 1 if dc.get("connected") else 0
        target = num(dc.get("pool_target")) or 0
        lazy = abs(n) not in (1, 2, 3, 4, 5)
        on_demand = lazy and ready == 0
        rtt = (num(dc.get("ping_rtt_us")) or 0) / 1000.0
        pct = 100.0 if ready > 0 else 0.0
        row = {"dc": n, "rtt_ms": round(rtt, 3), "alive_writers": ready,
               "required_writers": 0 if on_demand else max(target, 1),
               "available_pct": pct, "coverage_pct": pct}
        if on_demand:
            row["on_demand"] = True
        out.append(row)
    # 1…5, затем медиа −1…−5, затем прочие (203).
    out.sort(key=lambda x: (0 if 1 <= x["dc"] <= 5 else 1 if -5 <= x["dc"] <= -1 else 2, abs(x["dc"]), x["dc"] < 0))
    return {"middle_proxy_enabled": middle_proxy_enabled, "dcs": out}

def cmd_dcs_telemt(cfg):
    me = call(cfg, "GET", "/v1/stats/me") if full_api(cfg) else call(cfg, "GET", "/v1/status").get("me") or {}
    print(json.dumps({"ok": True, "data": dcs_telemt(me, cfg)}))

def cmd_snapshot(cfg):
    # Всё, что панель спрашивает у telemt, одним снимком в форме telemt:
    # один вызов CLI на все вкладки и recorder истории вместо запроса на каждую.
    full = full_api(cfg)
    st = call(cfg, "GET", "/v1/status")
    rows = users_telemt_rows(cfg, True, True, full)
    rej = st.get("connections_rejected_by_reason") or {}
    hs = st.get("handshakes_by_result") or {}
    version = ((st.get("build") or {}).get("version")) or ""
    summary = {
        "uptime_seconds": num(st.get("uptime_seconds")) or 0,
        "connections_total": num(st.get("connections_accepted_total")) or 0,
        "connections_bad_total": num(st.get("connections_rejected_total")) or 0,
        "connections_bad_by_class": [{"class": k, "total": v} for k, v in sorted(rej.items())],
        "handshake_timeouts_total": num(hs.get("timeout")) or 0,
        "handshake_failures_by_class": [{"class": k, "total": v} for k, v in sorted(hs.items())
                                        if k in ("failure", "replay")],
        "configured_users": num(st.get("users_total")) or len(rows),
    }
    quota = [{"username": r["username"], "data_quota_bytes": r["data_quota_bytes"],
              "used_bytes": r["quota_used_bytes"], "last_reset_epoch_secs": None}
             for r in rows if r.get("data_quota_bytes")]
    active = [{"username": r["username"], "active_ips": r.get("active_unique_ips_list") or []}
              for r in rows if r.get("active_unique_ips_list")]
    snap = {
        "engine": "mtdd", "version": version, "full_api": full, "taken_at": int(time.time()),
        "users": rows,
        "summary": summary,
        # config_path панель трогает и правит как конфиг telemt (touch для
        # hot-reload, редактор) — у mtdd он пуст; путь для показа — config_file.
        "system_info": {"version": version, "config_path": "", "config_file": CFG,
                        "config_hash": cfg_hash()},
        "health": {"status": "ok", "read_only": False},
        "dcs": dcs_telemt(st.get("me") or {}, cfg),
        "active_ips": active,
        "quota": {"users": quota},
        "connections": {"current_connections": num(st.get("connections_active")) or 0,
                        "active_users": sum(1 for r in rows if r["current_connections"])},
    }
    print(json.dumps(snap, ensure_ascii=False))

def cmd_cfg_get(cfg, key):
    cur = cfg
    for part in key.split("."):
        if not isinstance(cur, dict) or part not in cur:
            die(1)
        cur = cur[part]
    print(cur if isinstance(cur, str) else json.dumps(cur))

def _norm_media_dir(obj, fb_user=0, fb_total=0):
    d = obj if isinstance(obj, dict) else {}
    def _int(val, default=0):
        return val if isinstance(val, int) and not isinstance(val, bool) and val >= 0 else default
    u = _int(d.get("user_kbps"), _int(fb_user, 0))
    t = _int(d.get("total_kbps"), _int(fb_total, 0))
    b = _int(d.get("burst_kib"), 0)
    raw_dcs = d.get("dcs")
    dcs = [x for x in raw_dcs if isinstance(x, int) and not isinstance(x, bool) and -5 <= x <= -1] if isinstance(raw_dcs, list) else []
    return {"user_kbps": u, "total_kbps": t, "burst_kib": b, "dcs": dcs}

def cmd_media_status(cfg):
    sh = cfg.get("shaping") if isinstance(cfg.get("shaping"), dict) else {}
    has_dl = isinstance(sh.get("media_download"), dict)
    dl = _norm_media_dir(
        sh.get("media_download") if has_dl else {},
        0 if has_dl else cfg.get("media_user_rate_kbps", 0),
        0 if has_dl else cfg.get("media_total_rate_kbps", 0),
    )
    ul = _norm_media_dir(sh.get("media_upload"))
    print(json.dumps({
        "available": True,
        "user_kbps": dl["user_kbps"],
        "total_kbps": dl["total_kbps"],
        "download": dl,
        "upload": ul,
    }, separators=(",", ":")))

def check_config(path):
    try:
        p = subprocess.run([BIN, "--config", path, "--check-config"], capture_output=True, text=True, timeout=20)
    except (OSError, subprocess.SubprocessError) as e:
        return False, "не удалось запустить %s: %s" % (BIN, e)
    if p.returncode != 0:
        return False, (p.stderr or p.stdout).strip() or "--check-config: код %d" % p.returncode
    return True, ""

def replace_config(new_text, backup_dir):
    # Кандидат лежит рядом с конфигом: относительные пути (users_path)
    # считаются от каталога конфига, проверка должна видеть то же самое.
    d = os.path.dirname(os.path.abspath(CFG))
    st = os.stat(CFG)
    fd, tmp = tempfile.mkstemp(prefix=".config.mtproxyl-", suffix=".json", dir=d)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(new_text)
        ok, why = check_config(tmp)
        if not ok:
            die(7, why)
        bak = ""
        if backup_dir:
            os.makedirs(backup_dir, mode=0o700, exist_ok=True)
            bak = os.path.join(backup_dir, "mtdd-config.%s.json" % time.strftime("%Y%m%d-%H%M%S"))
            shutil.copy2(CFG, bak)
            os.chmod(bak, 0o600)
        os.chown(tmp, st.st_uid, st.st_gid)
        os.chmod(tmp, st.st_mode & 0o7777)
        os.replace(tmp, CFG)
        tmp = ""
        print(bak)
    finally:
        if tmp and os.path.exists(tmp):
            os.unlink(tmp)

def _cleanup_empty_parents(obj, parts):
    stack = []
    cur = obj
    for part in parts[:-1]:
        nxt = cur.get(part)
        if not isinstance(nxt, dict):
            return
        stack.append((cur, part, nxt))
        cur = nxt
    for parent, part, child in reversed(stack):
        if child == {}:
            parent.pop(part, None)

def cmd_cfg_set(cfg, backup_dir, pairs):
    for p in pairs:
        if "=" not in p:
            die(6, "ожидалось ключ=значение: " + p)
        k, v = p.split("=", 1)
        parts = k.split(".")
        if v == "@unset":
            target = cfg
            ok = True
            for part in parts[:-1]:
                target = target.get(part)
                if not isinstance(target, dict):
                    ok = False
                    break
            if ok:
                target.pop(parts[-1], None)
                _cleanup_empty_parents(cfg, parts)
            continue
        try:
            val = json.loads(v)
        except ValueError:
            val = v
        # mtdd запрещает media_*_rate_kbps одновременно с shaping.media_download.
        if k.startswith("shaping.media_download.") or (k == "shaping" and isinstance(val, dict) and "media_download" in val):
            cfg.pop("media_user_rate_kbps", None)
            cfg.pop("media_total_rate_kbps", None)
        elif k in ("media_user_rate_kbps", "media_total_rate_kbps"):
            sh = cfg.get("shaping")
            if isinstance(sh, dict):
                sh.pop("media_download", None)
                if not sh:
                    cfg.pop("shaping", None)
        target = cfg
        for part in parts[:-1]:
            target = target.setdefault(part, {})
            if not isinstance(target, dict):
                die(6, "Объект ожидается в " + k)
        target[parts[-1]] = val
    replace_config(json.dumps(cfg, indent=2, ensure_ascii=False) + "\n", backup_dir)

def cmd_cfg_write(src, backup_dir):
    try:
        with open(src, encoding="utf-8") as f:
            text = f.read()
        json.loads(text)
    except (OSError, ValueError) as e:
        die(7, "не JSON: %s" % e)
    replace_config(text if text.endswith("\n") else text + "\n", backup_dir)

def main():
    a = sys.argv[1:]
    if not a:
        die(6, "нет команды")
    c = a[0]
    if c == "cfg-check":
        ok, why = check_config(a[1] if len(a) > 1 else CFG)
        die(0 if ok else 7, why)
    cfg = load_cfg()
    try:
        if c == "probe":
            cmd_probe(cfg)
        elif c == "get":
            print(json.dumps(call(cfg, "GET", a[1]), ensure_ascii=False))
        elif c == "call":
            # Тело — из окружения, а не из аргументов: в нём бывают секреты
            # пользователей, а /proc/<pid>/cmdline виден всем на сервере.
            raw = a[3] if len(a) > 3 else os.environ.get("MTDD_BODY", "")
            body = json.loads(raw) if raw != "" else None
            print(json.dumps(call(cfg, a[1], a[2], body), ensure_ascii=False))
        elif c == "full":
            die(0 if full_api(cfg) else 5)
        elif c == "sync":
            cmd_sync(cfg, sys.stdin.read())
        elif c == "patch-noop":
            cmd_patch_noop(cfg, a[1], a[2])
        elif c == "users-telemt":
            cmd_users_telemt(cfg, "--no-links" not in a, "--no-ips" not in a, "--traffic" in a)
        elif c == "users-tsv":
            cmd_users_tsv(cfg, "--no-links" not in a)
        elif c == "active-ips":
            cmd_active_ips(cfg)
        elif c == "dcs-telemt":
            cmd_dcs_telemt(cfg)
        elif c == "snapshot":
            cmd_snapshot(cfg)
        elif c == "dash-input":
            cmd_dash_input(cfg, a[1])
        elif c == "suspects-ips":
            # format=ips — текст, адрес на строку (не JSON-конверт).
            try:
                text = raw_get(base_url(cfg) + "/v1/suspects?format=ips&limit=100000&min_score=%d"
                               % int(a[1]), token(cfg))
            except urllib.error.HTTPError as e:
                if e.code in (401, 403):
                    die(4, "API mtdd отклонил токен (%d)" % e.code)
                die(5, "эта сборка mtdd не отдаёт /v1/suspects (обновите: mtproxyl engine update main)"
                    if e.code == 404 else "HTTP %d от /v1/suspects" % e.code)
            except (urllib.error.URLError, OSError) as e:
                die(3, "API mtdd не отвечает: %s" % getattr(e, "reason", e))
            # Для nftables: только корректные адреса и подсети, IPv4 в виде
            # v4-mapped — как IPv4, без повторов (по ним и считается итог).
            import ipaddress
            seen = []
            for line in text.splitlines():
                try:
                    net = ipaddress.ip_network(line.strip(), strict=False)
                except ValueError:
                    continue
                if net.version == 6 and net.network_address.ipv4_mapped and net.prefixlen >= 96:
                    net = ipaddress.ip_network("%s/%d" % (net.network_address.ipv4_mapped, net.prefixlen - 96), strict=False)
                txt = str(net.network_address) if net.num_addresses == 1 else str(net)
                if txt not in seen:
                    seen.append(txt)
            sys.stdout.write("".join(x + "\n" for x in seen))
        elif c == "cfg-get":
            cmd_cfg_get(cfg, a[1])
        elif c == "media-status":
            cmd_media_status(cfg)
        elif c == "cfg-set":
            cmd_cfg_set(cfg, a[1], a[2:])
        elif c == "cfg-write":
            cmd_cfg_write(a[1], a[2] if len(a) > 2 else "")
        elif c == "secret-of":
            print(secret_of(a[1] if len(a) > 1 else sys.stdin.read().strip()))
        else:
            die(6, "неизвестная команда: " + c)
    except ApiError as e:
        die(e.rc, e.msg if e.rc != 6 else "%s: %s" % (e.etype, e.msg))

main()
PY
}

_mtdd_py() {
    MTDD_CONFIG="${DETECTED_CONFIG_PATH:-$MTDD_CONFIG_DEFAULT}" \
    MTDD_ENV_FILE="$(mtdd_env_file)" MTDD_BIN="$(mtdd_bin)" \
        python3 -I -c "$(_mtdd_py_src)" "$@"
}

# ── Служба, бинарник, файлы ────────────────────────────────────
mtdd_unit_exists() {
    [ "$(systemctl show "$MTDD_UNIT" -p LoadState --value 2>/dev/null)" = "loaded" ] && return 0
    local _u
    for _u in /etc/systemd/system/$MTDD_UNIT /lib/systemd/system/$MTDD_UNIT /usr/lib/systemd/system/$MTDD_UNIT; do
        [ -f "$_u" ] && return 0
    done
    return 1
}

# ExecStart службы: «{ path=/usr/local/bin/mtdd ; argv[]=/usr/local/bin/mtdd --config … ; … }».
_mtdd_execstart_argv() {
    systemctl show "$MTDD_UNIT" -p ExecStart --value 2>/dev/null \
        | sed -nE 's/.*argv\[\]=([^;]*).*/\1/p' | head -1
}

mtdd_bin() {
    if [ "$MTDD_UNIT" = "${MTDD_MGR_SERVICE:-}.service" ] && [ -x "${MTDD_MGR_BIN:-}" ]; then
        echo "$MTDD_MGR_BIN"; return
    fi
    local _b; _b=$(_mtdd_execstart_argv | awk '{print $1}')
    [ -n "$_b" ] && [ -x "$_b" ] && { echo "$_b"; return; }
    echo "$MTDD_BIN_DEFAULT"
}

_mtdd_config_from_unit() {
    _mtdd_execstart_argv | awk '{ for (i = 1; i < NF; i++) if ($i == "--config") { print $(i + 1); exit } }'
}

mtdd_env_file() {
    if [ "$MTDD_UNIT" = "${MTDD_MGR_SERVICE:-}.service" ] && [ -f "${MTDD_MGR_ENV:-}" ]; then
        echo "$MTDD_MGR_ENV"; return
    fi
    local _f
    _f=$(systemctl show "$MTDD_UNIT" -p EnvironmentFiles --value 2>/dev/null | awk '{print $1}' | head -1)
    _f="${_f#-}"
    [ -n "$_f" ] && [ -f "$_f" ] && { echo "$_f"; return; }
    echo "$MTDD_ENV_DEFAULT"
}

mtdd_cfg_get() {
    _mtdd_py cfg-get "$1" 2>/dev/null
}

mtdd_running() {
    systemctl is-active --quiet "$MTDD_UNIT" 2>/dev/null
}

mtdd_uptime_seconds() {
    local _ts; _ts=$(systemctl show "$MTDD_UNIT" -p ActiveEnterTimestamp --value 2>/dev/null)
    [ -n "$_ts" ] || { echo 0; return; }
    local _start; _start=$(date -d "$_ts" +%s 2>/dev/null) || { echo 0; return; }
    echo $(( $(date +%s) - _start ))
}

# ── Обнаружение ────────────────────────────────────────────────
# Цель mtdd — служба mtdd.service либо бинарник с конфигом на штатном месте.
detect_mtdd() {
    local _cfg=""
    if mtdd_unit_exists; then
        _cfg=$(_mtdd_config_from_unit)
    elif [ -x "$MTDD_BIN_DEFAULT" ] && [ -f "$MTDD_CONFIG_DEFAULT" ]; then
        _cfg="$MTDD_CONFIG_DEFAULT"
    else
        return 1
    fi
    [ -n "$_cfg" ] || _cfg="$MTDD_CONFIG_DEFAULT"
    DETECTED_MODE="mtdd"
    DETECTED_CONTAINER=""
    DETECTED_NETWORK_MODE="host"
    DETECTED_CONFIG_PATH=""
    DETECTED_PORT=""
    DETECTED_IP=""
    [ -f "$_cfg" ] || return 0
    DETECTED_CONFIG_PATH="$_cfg"
    local _p _h
    _p=$(mtdd_cfg_get proxy_port); [[ "$_p" =~ ^[0-9]+$ ]] || _p=14443
    DETECTED_PORT="$_p"
    _h=$(mtdd_cfg_get public_host)
    [[ "$_h" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] && DETECTED_IP="$_h"
    return 0
}

# Порт, который видят клиенты: public_port, иначе proxy_port.
# Порт в ссылках: public_port (за NAT), иначе тот, что слушает прокси.
mtdd_public_port() {
    local _p; _p=$(mtdd_cfg_get public_port)
    [[ "$_p" =~ ^[0-9]+$ ]] || _p=$(mtdd_cfg_get proxy_port)
    [[ "$_p" =~ ^[0-9]+$ ]] || _p="${DETECTED_PORT:-}"
    echo "$_p"
}

mtdd_api_port() {
    local _p; _p=$(mtdd_cfg_get control_port)
    [[ "$_p" =~ ^[0-9]+$ ]] || _p=9090
    echo "$_p"
}

mtdd_metrics_port() {
    local _p; _p=$(mtdd_cfg_get metrics_port)
    [[ "$_p" =~ ^[0-9]+$ ]] || _p=9091
    echo "$_p"
}

# Пользовательские функции API доступны только в сборках с полным API.
mtdd_require_full_api() {
    _mtdd_py full 2>/dev/null && return 0
    local _rc=$?
    case "$_rc" in
        5) log_error "Эта сборка mtdd не умеет ${1:-менять пользователей} через API"
           log_info "Обновите mtdd: mtproxyl engine update (свежий бинарник канала)" ;;
        *) log_error "$(mtdd_api_unavailable_reason)" ;;
    esac
    return 1
}

mtdd_api_unavailable_reason() {
    [ -n "${DETECTED_CONFIG_PATH:-}" ] && [ -f "${DETECTED_CONFIG_PATH}" ] || { echo "конфиг mtdd не найден"; return; }
    local _st; _st=$(_mtdd_py probe 2>/dev/null)
    case "$(sed -n 's/^api=//p' <<< "$_st")" in
        ok)   echo "API mtdd отвечает" ;;
        auth) echo "API mtdd отклонил токен — сверьте $(mtdd_env_file) с api_token_env в конфиге" ;;
        *)    mtdd_running || { echo "служба ${MTDD_UNIT} не запущена"; return; }
              echo "API mtdd не отвечает на 127.0.0.1:$(mtdd_api_port)" ;;
    esac
}

# ── Жизненный цикл ─────────────────────────────────────────────
mtdd_start() {
    mtdd_unit_exists || { log_warn "Служба ${MTDD_UNIT} не найдена — запустите mtdd вручную"; return 1; }
    log_info "Запуск ${MTDD_UNIT}..."
    if systemctl start "$MTDD_UNIT" &>/dev/null; then
        log_success "${MTDD_UNIT} запущен"
    else
        log_warn "Не удалось запустить ${MTDD_UNIT}"
        journalctl -u "$MTDD_UNIT" -n 10 --no-pager 2>/dev/null | sed 's/^/    /'
        return 1
    fi
}

mtdd_stop() {
    mtdd_unit_exists || { log_warn "Служба ${MTDD_UNIT} не найдена"; return 1; }
    systemctl stop "$MTDD_UNIT" &>/dev/null && log_success "${MTDD_UNIT} остановлен" \
        || { log_warn "Не удалось остановить ${MTDD_UNIT}"; return 1; }
}

mtdd_restart() {
    mtdd_unit_exists || { log_warn "Служба ${MTDD_UNIT} не найдена — перезапустите mtdd вручную"; return 1; }
    log_info "Перезапуск ${MTDD_UNIT}..."
    if systemctl restart "$MTDD_UNIT" &>/dev/null; then
        log_success "${MTDD_UNIT} перезапущен"
    else
        log_warn "Не удалось перезапустить ${MTDD_UNIT}"
        journalctl -u "$MTDD_UNIT" -n 10 --no-pager 2>/dev/null | sed 's/^/    /'
        return 1
    fi
}

# SIGHUP перечитывает только me_* и media_*; остальное требует рестарта.
# Движок Manager остановлен владельцем — правка ждёт запуска, а не будит его.
_mtdd_mgr_stopped() {
    mtdd_mgr_active && ! mtdd_running || return 1
    log_info "mtdd не запущен — изменения применятся при запуске"
}

mtdd_reload() {
    MTDD_RELOAD_HOT=false
    _mtdd_mgr_stopped && return 0
    mtdd_running || { mtdd_restart; return; }
    # SIGHUP ловит только сборка с полным API; старый main от него падает.
    _mtdd_py full 2>/dev/null || { mtdd_restart; return; }
    MTDD_RELOAD_HOT=true
    systemctl reload "$MTDD_UNIT" &>/dev/null || mtdd_restart
}

mtdd_logs() {
    mtdd_unit_exists || { log_warn "Логи недоступны: служба ${MTDD_UNIT} не найдена"; return 1; }
    journalctl -u "$MTDD_UNIT" -f -n "${1:-30}"
}

# Ждём, пока поднявшийся mtdd ответит на /v1/health.
mtdd_wait_api() {
    local _i
    for _i in $(seq 1 "${1:-20}"); do
        [ "$(_mtdd_py probe 2>/dev/null | sed -n 's/^api=//p')" = "ok" ] && return 0
        sleep 1
    done
    return 1
}

# ── JSON-конфиг ────────────────────────────────────────────────
# mtdd_config_set ключ=значение… — значение JSON (число, true, "строка") или
# @unset. Кандидат проверяется бинарником (--check-config), затем бэкап и
# замена с прежними правами. Перезапуск — забота вызывающего.
mtdd_config_set() {
    # Manager: конфиг собирает MTProxyL, свои ключи живут в tune.json.
    if declare -F mtdd_mgr_active >/dev/null && mtdd_mgr_active; then
        mtdd_mgr_tune_pairs "$@"; return
    fi
    [ -n "${DETECTED_CONFIG_PATH:-}" ] && [ -f "$DETECTED_CONFIG_PATH" ] || { log_error "Конфиг mtdd не найден"; return 1; }
    local _out _rc
    _out=$(_mtdd_py cfg-set "$BACKUP_DIR" "$@" 2>&1); _rc=$?
    if [ $_rc -ne 0 ]; then
        log_error "mtdd не принял конфиг: ${_out}"
        return 1
    fi
    [ -n "$_out" ] && TARGET_CONFIG_BACKUP="$_out" && log_info "Резервная копия: ${_out}"
    return 0
}

# Записать конфиг целиком (edit-config, панель). Проверка та же.
mtdd_config_write_file() {
    local _src="$1" _out _rc
    _out=$(_mtdd_py cfg-write "$_src" "$BACKUP_DIR" 2>&1); _rc=$?
    if [ $_rc -ne 0 ]; then
        log_error "mtdd не принял конфиг: ${_out}"
        return 1
    fi
    [ -n "$_out" ] && TARGET_CONFIG_BACKUP="$_out" && log_info "Резервная копия: ${_out}"
    return 0
}

# Ключи, которые применяются без рестарта (SIGHUP, main.cpp).
_mtdd_hot_key() {
    case "$1" in
        me_clients_per_writer|me_connections_per_dc|me_connections_per_dc_total|shaping|shaping.*|media_user_rate_kbps|media_total_rate_kbps) return 0 ;;
    esac
    return 1
}

# tune set для mtdd: один ключ верхнего уровня конфига JSON.
mtdd_tune_set() {
    local _key="$1" _value="$2"
    [[ "$_key" =~ ^[a-z_]+$ ]] || { log_error "Ключ mtdd: латиница в нижнем регистре и _"; return 1; }
    case "$_key" in
        api_token_env|api_read_token_env|metrics_token_env|users_path|usage_state_path|unique_ip_stats_path|me_config_path|me_secret_path)
            log_error "Ключ ${_key} меняет доступ или хранилище mtdd — правьте конфиг вручную (edit-config)"
            return 1 ;;
    esac
    local _json
    if [[ "$_value" =~ ^-?[0-9]+$ ]] || [ "$_value" = "true" ] || [ "$_value" = "false" ] || [ "$_value" = "null" ] \
       || [[ "$_value" =~ ^[\[\{\"] ]]; then
        _json="$_value"
    else
        _json=$(python3 -I -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$_value")
    fi
    mtdd_config_set "${_key}=${_json}" || return 1
    log_success "${_key} = ${_value}"
    if _mtdd_hot_key "$_key"; then
        mtdd_reload || return 1
        [ "${MTDD_RELOAD_HOT:-false}" = true ] && log_info "Применено без обрыва клиентов (reload)"
        return 0
    else
        _mtdd_mgr_stopped || mtdd_restart
    fi
}

mtdd_tune_clear() {
    local _key="$1"
    mtdd_config_set "${_key}=@unset" || return 1
    log_success "${_key} снят (значение mtdd по умолчанию)"
    if _mtdd_hot_key "$_key"; then mtdd_reload; else _mtdd_mgr_stopped || mtdd_restart; fi
}

# ── Медиа-лимиты (shaping.media_download / shaping.media_upload) ─
# Мбит/с на входе, кбит/с в конфиге. 0 — без лимита.
_mtdd_mbit_to_kbps() {
    local _v="${1:-0}"
    [[ "$_v" =~ ^[0-9]+([.,][0-9]{1,3})?$ ]] || return 1
    _v="${_v/,/.}"
    awk -v v="$_v" 'BEGIN { printf "%d\n", v * 1000 + 0.5 }'
}

_mtdd_kbps_human() {
    local _k="${1:-0}"
    [[ "$_k" =~ ^[0-9]+$ ]] || _k=0
    [ "$_k" -eq 0 ] && { echo "без лимита"; return; }
    awk -v k="$_k" 'BEGIN { m = k / 1000; if (m == int(m)) printf "%d Мбит/с\n", m; else printf "%.3g Мбит/с\n", m }'
}

_mtdd_kbps_to_mbps_input() {
    local _k="${1:-0}"
    [[ "$_k" =~ ^[0-9]+$ ]] || _k=0
    awk -v k="$_k" 'BEGIN { m = k / 1000; if (m == int(m)) printf "%d\n", m; else printf "%.3g\n", m }'
}

_mtdd_burst_human() {
    local _b="${1:-0}"
    [[ "$_b" =~ ^[0-9]+$ ]] || _b=0
    [ "$_b" -eq 0 ] && { echo "авто (0)"; return; }
    echo "${_b} КиБ"
}

_mtdd_media_dcs_human() {
    local _d="${1:-}"
    [ -n "$_d" ] && [ "$_d" != "[]" ] && echo "$_d" || echo "все (−1..−5)"
}

_mtdd_media_parse_dcs() {
    local _raw="${1// /}" _d _seen="," _out=""
    case "${_raw,,}" in
        ""|all|clear|-|"[]"|все|нет) printf '[]'; return 0 ;;
    esac
    _raw="${_raw#[}"; _raw="${_raw%]}"
    [ -n "$_raw" ] || { printf '[]'; return 0; }
    local -a _arr=()
    IFS=',' read -ra _arr <<< "$_raw"
    for _d in "${_arr[@]}"; do
        [[ "$_d" =~ ^-[1-5]$ ]] || { log_error "Медиа-DC: только -1..-5 через запятую (получили '${_d}')"; return 1; }
        [[ "$_seen" == *",${_d},"* ]] && { log_error "Медиа-DC повторяется: ${_d}"; return 1; }
        _seen+="${_d},"
        _out+="${_out:+,}${_d}"
    done
    printf '[%s]' "$_out"
}

_mtdd_media_parse_burst() {
    local _b="${1:-}"
    if [[ "$_b" =~ ^[0-9]+$ ]] && { [ "$_b" -eq 0 ] || { [ "$_b" -ge 16 ] && [ "$_b" -le 1048576 ]; }; }; then
        printf '%s' "$_b"
        return 0
    fi
    log_error "Объём всплеска (burst): 0 (авто) или 16..1048576 КиБ"
    return 1
}

mtdd_media_status_json() {
    local _cfg="${DETECTED_CONFIG_PATH:-$MTDD_CONFIG_DEFAULT}" _out
    # Быстрый разбор через jq без запуска python3 и systemctl show (~5 мс вместо ~300 мс).
    if [ -r "$_cfg" ] && command -v jq >/dev/null 2>&1; then
        _out=$(jq -c '
            def posint($v; $d): if ($v | type) == "number" and ($v | floor) == $v and $v >= 0 then $v else $d end;
            def norm_dir($obj; $fbu; $fbt):
                (if ($obj | type) == "object" then $obj else {} end) as $d |
                {
                    user_kbps: posint($d.user_kbps; posint($fbu; 0)),
                    total_kbps: posint($d.total_kbps; posint($fbt; 0)),
                    burst_kib: posint($d.burst_kib; 0),
                    dcs: (if ($d.dcs | type) == "array" then [$d.dcs[] | select(type == "number" and floor == . and . >= -5 and . <= -1)] else [] end)
                };
            (if (.shaping | type) == "object" then .shaping else {} end) as $sh |
            (($sh.media_download | type) == "object") as $has_dl |
            norm_dir(if $has_dl then $sh.media_download else {} end; if $has_dl then 0 else .media_user_rate_kbps end; if $has_dl then 0 else .media_total_rate_kbps end) as $dl |
            norm_dir($sh.media_upload; 0; 0) as $ul |
            {available: true, user_kbps: $dl.user_kbps, total_kbps: $dl.total_kbps, download: $dl, upload: $ul}
        ' "$_cfg" 2>/dev/null) && [ -n "$_out" ] && { printf '%s\n' "$_out"; return 0; }
    fi
    if _out=$(_mtdd_py media-status 2>/dev/null) && [ -n "$_out" ]; then
        printf '%s\n' "$_out"
        return 0
    fi
    printf '{"available":true,"user_kbps":0,"total_kbps":0,"download":{"user_kbps":0,"total_kbps":0,"burst_kib":0,"dcs":[]},"upload":{"user_kbps":0,"total_kbps":0,"burst_kib":0,"dcs":[]}}\n'
}

mtdd_media_summary() {
    local _j _du _dt _uu _ut _s
    _j=$(mtdd_media_status_json 2>/dev/null) || return 1
    read -r _du _dt _uu _ut < <(jq -r '[.download.user_kbps, .download.total_kbps, .upload.user_kbps, .upload.total_kbps] | @tsv' <<< "$_j" 2>/dev/null || echo "0 0 0 0")
    _s="↓ польз. $(_mtdd_kbps_human "$_du"), сервер $(_mtdd_kbps_human "$_dt")"
    if [ "${_uu:-0}" -gt 0 ] || [ "${_ut:-0}" -gt 0 ]; then
        _s+=" · ↑ польз. $(_mtdd_kbps_human "$_uu"), сервер $(_mtdd_kbps_human "$_ut")"
    fi
    printf '%s\n' "$_s"
}

mtdd_media_status() {
    local _j _du _dt _db _dd _uu _ut _ub _ud
    _j=$(mtdd_media_status_json)
    _du=$(jq -r '.download.user_kbps // 0' <<< "$_j")
    _dt=$(jq -r '.download.total_kbps // 0' <<< "$_j")
    _db=$(jq -r '.download.burst_kib // 0' <<< "$_j")
    _dd=$(jq -r '(.download.dcs // []) | map(tostring) | join(",")' <<< "$_j")
    _uu=$(jq -r '.upload.user_kbps // 0' <<< "$_j")
    _ut=$(jq -r '.upload.total_kbps // 0' <<< "$_j")
    _ub=$(jq -r '.upload.burst_kib // 0' <<< "$_j")
    _ud=$(jq -r '(.upload.dcs // []) | map(tostring) | join(",")' <<< "$_j")
    echo ""
    echo -e "  ${BOLD}Медиа-лимиты mtdd${NC} ${DIM}(встроенный шейпинг mtdd, применяется горячо без обрыва клиентов)${NC}"
    echo -e "  ${BOLD}Скачивание (download):${NC}"
    echo -e "    На пользователя: $(_mtdd_kbps_human "$_du") ${DIM}— все IP и устройства секрета вместе${NC}"
    echo -e "    На весь сервер:  $(_mtdd_kbps_human "$_dt")"
    echo -e "    Всплеск (burst): $(_mtdd_burst_human "$_db") · Медиа-DC: $(_mtdd_media_dcs_human "$_dd")"
    echo -e "  ${BOLD}Отправка (upload):${NC}"
    echo -e "    На пользователя: $(_mtdd_kbps_human "$_uu") ${DIM}— все IP и устройства секрета вместе${NC}"
    echo -e "    На весь сервер:  $(_mtdd_kbps_human "$_ut")"
    echo -e "    Всплеск (burst): $(_mtdd_burst_human "$_ub") · Медиа-DC: $(_mtdd_media_dcs_human "$_ud")"
    echo ""
}

mtdd_media_off() {
    mtdd_config_set "shaping=@unset" "media_user_rate_kbps=@unset" "media_total_rate_kbps=@unset" || return 1
    mtdd_reload
    log_success "Все медиа-лимиты mtdd сняты"
}

mtdd_media_set() {
    local -a _pairs=()
    local _legacy_u="" _legacy_t="" _positional=false _has_ext=false
    if [ "$#" -gt 0 ] && [[ "$1" != --* ]]; then
        _positional=true
        local _u _t
        _u=$(_mtdd_mbit_to_kbps "${1:-}") || { log_error "На пользователя: Мбит/с, например 20 или 2.5; 0 — без лимита"; return 1; }
        _t=$(_mtdd_mbit_to_kbps "${2:-}") || { log_error "На сервер: Мбит/с, например 500; 0 — без лимита"; return 1; }
        [ "$_u" -le 100000000 ] && [ "$_t" -le 100000000 ] || { log_error "Не больше 100000 Мбит/с"; return 1; }
        _legacy_u="$_u"; _legacy_t="$_t"
        _pairs=("shaping.media_download.user_kbps=${_u}" "shaping.media_download.total_kbps=${_t}")
    else
        [ "$#" -gt 0 ] || { log_error "Укажите параметры: media set <польз.> <сервер> или флаги --user/--total/--burst/--dcs/--upload-*"; return 1; }
        local _flag _val _k
        while [ "$#" -gt 0 ]; do
            _flag="$1"; shift
            [ "$#" -gt 0 ] || { log_error "${_flag}: укажите значение"; return 1; }
            _val="$1"; shift
            case "$_flag" in
                --user|--download-user)
                    _k=$(_mtdd_mbit_to_kbps "$_val") || { log_error "${_flag}: Мбит/с (0–100000)"; return 1; }
                    [ "$_k" -le 100000000 ] || { log_error "${_flag}: не больше 100000 Мбит/с"; return 1; }
                    _pairs+=("shaping.media_download.user_kbps=${_k}") ;;
                --total|--download-total)
                    _k=$(_mtdd_mbit_to_kbps "$_val") || { log_error "${_flag}: Мбит/с (0–100000)"; return 1; }
                    [ "$_k" -le 100000000 ] || { log_error "${_flag}: не больше 100000 Мбит/с"; return 1; }
                    _pairs+=("shaping.media_download.total_kbps=${_k}") ;;
                --burst|--download-burst)
                    _k=$(_mtdd_media_parse_burst "$_val") || return 1
                    _has_ext=true
                    _pairs+=("shaping.media_download.burst_kib=${_k}") ;;
                --dcs|--download-dcs)
                    _k=$(_mtdd_media_parse_dcs "$_val") || return 1
                    _has_ext=true
                    _pairs+=("shaping.media_download.dcs=${_k}") ;;
                --upload-user)
                    _k=$(_mtdd_mbit_to_kbps "$_val") || { log_error "${_flag}: Мбит/с (0–100000)"; return 1; }
                    [ "$_k" -le 100000000 ] || { log_error "${_flag}: не больше 100000 Мбит/с"; return 1; }
                    _has_ext=true
                    _pairs+=("shaping.media_upload.user_kbps=${_k}") ;;
                --upload-total)
                    _k=$(_mtdd_mbit_to_kbps "$_val") || { log_error "${_flag}: Мбит/с (0–100000)"; return 1; }
                    [ "$_k" -le 100000000 ] || { log_error "${_flag}: не больше 100000 Мбит/с"; return 1; }
                    _has_ext=true
                    _pairs+=("shaping.media_upload.total_kbps=${_k}") ;;
                --upload-burst)
                    _k=$(_mtdd_media_parse_burst "$_val") || return 1
                    _has_ext=true
                    _pairs+=("shaping.media_upload.burst_kib=${_k}") ;;
                --upload-dcs)
                    _k=$(_mtdd_media_parse_dcs "$_val") || return 1
                    _has_ext=true
                    _pairs+=("shaping.media_upload.dcs=${_k}") ;;
                *)
                    log_error "Неизвестный параметр media set: ${_flag}"
                    return 1 ;;
            esac
        done
    fi
    if ! mtdd_config_set "${_pairs[@]}"; then
        # Старые сборки mtdd без shaping: откат на media_*_rate_kbps только для простого download.
        if [ "$_positional" = true ] && [ "$_has_ext" = false ]; then
            mtdd_config_set "media_user_rate_kbps=${_legacy_u}" "media_total_rate_kbps=${_legacy_t}" || return 1
        else
            return 1
        fi
    fi
    mtdd_reload
    log_success "Медиа-лимиты mtdd: $(mtdd_media_summary)"
}

# ── Подозрительные адреса (mtdd 1.0.0+) ────────────────────────
# Детектор mtdd копит адреса с признаками сканера/зонда (/v1/suspects).
# Таблица — как у `mtdd-ctl suspects`; жёсткая блокировка — записи в общей
# «Блокировке IP» MTProxyL, мягкая — теневой бан самого mtdd (suspect_ban_score).

mtdd_suspects_list() {
    local _min="${1:-0}" _json
    [[ "$_min" =~ ^[0-9]$ ]] || { log_error "Мин. совпадений: 0–9"; return 1; }
    _json=$(_mtdd_call GET "/v1/suspects?limit=200&min_matches=${_min}") || {
        case "$MTDD_LAST_ERROR" in *"не знает маршрут"*) mtdd_require_full_api "показывать подозрительные адреса" ;;
            *) _mtdd_fail "Список не получен" ;; esac
        return 1; }
    echo ""
    draw_header "ПОДОЗРИТЕЛЬНЫЕ АДРЕСА"
    MTDD_SUSP_JSON="$_json" MTDD_SUSP_ON="$(mtdd_cfg_get suspects 2>/dev/null)" python3 -I - <<'PY'
import datetime, json, os, sys
data = json.loads(os.environ.get("MTDD_SUSP_JSON") or "{}")
rows = data.get("suspects") or []
codes = {"probe_session": "A", "secret_text": "B", "raw_obfuscated2": "C", "multi_mode": "D",
         "wrong_secret": "E", "port_check": "F", "repeat_visits": "G", "junk": "H", "canary": "K"}
by = data.get("by_matches") or {}
print()
print("  Всего: {} · по числу совпадений: {} · под наблюдением: {} · теневой бан: {}".format(
    data.get("total", 0),
    ", ".join("{}×{}".format(k, by[k]) for k in sorted(by, key=int, reverse=True)) or "—",
    data.get("watched", 0), data.get("shadow_banned", 0)))
if not rows:
    if os.environ.get("MTDD_SUSP_ON") != "true":
        print("  Учёт выключен: mtproxyl suspects on (отпечаток SYN/TLS — mtproxyl tune set fingerprint true)")
    else:
        print("  Подозрительных адресов нет")
    sys.exit(0)

def ago(text):
    try:
        then = datetime.datetime.fromisoformat(text.replace("Z", "+00:00"))
    except Exception:
        return text
    sec = int((datetime.datetime.now(datetime.timezone.utc) - then).total_seconds())
    for div, unit in ((86400, "д"), (3600, "ч"), (60, "мин")):
        if sec >= div:
            return "{} {}".format(sec // div, unit)
    return "{} с".format(sec)

syn_os = {"linux": "Linux", "windows": "Windows", "apple": "Apple"}
print()
print("  {:>3} {:>5}  {:<39} {:<16} {:>5} {:>7}  {:<9} {:<8} {}".format(
    "Сов", "Score", "IP", "Признаки", "Хиты", "Был", "Платф.", "ОС(SYN)", "Пользователь"))
for row in rows:
    sig = row.get("signals") or {}
    marks = "".join(codes.get(n, "?") + ("" if c == 1 else str(min(c, 99)))
                    for n, c in sorted(sig.items(), key=lambda kv: codes.get(kv[0], "Z")))
    flags = ((" !бан" if row.get("shadow_banned") else "") + (" ·лог" if row.get("watched") else "")
             + (" ·клиент" if row.get("real_client") else ""))
    syn = row.get("syn") or {}
    print("  {:>3} {:>5}  {:<39} {:<16} {:>5} {:>7}  {:<9} {:<8} {}{}".format(
        row.get("matches", 0), round(row.get("score", 0)), str(row.get("ip", "?"))[:39], marks[:16],
        row.get("hits", 0), ago(row.get("last_seen", "")), row.get("platform", ""),
        syn_os.get(syn.get("layout", ""), "—"), row.get("user") or "—", flags))
print()
print("  A сессия-зонд · B секрет текстом · C obfuscated2 без FakeTLS · D FakeTLS+obfuscated2")
print("  E наш домен, неверный секрет · F connect без данных · G повторные короткие визиты")
print("  H мусор/чужой SNI/replay · K ловушка (canary) · цифра — число повторов")
print("  ·клиент — с адреса были и настоящие сессии · !бан — теневой бан mtdd")
PY
    echo ""
}

# Блок подозрительных адресов — записи в общей «Блокировке IP» (ipblock.list)
# с пометкой. Один список блокировок, переживает перезагрузку (служба
# mtproxyl-block), снимается здесь же — только помеченные записи.
MTDD_SUSPECTS_TAG="mtdd suspects"

# Адреса и подсети, которые suspects block уже положил в ipblock.list.
mtdd_suspects_blocked() {
    declare -F ipblock_ensure_file >/dev/null || return 0
    ipblock_ensure_file
    awk -v t="# ${MTDD_SUSPECTS_TAG}" 'index($0, t) { l=$0; sub(/#.*/,"",l); gsub(/[[:space:]]/,"",l); if (l != "") print l }' \
        "$IPBLOCK_FILE" 2>/dev/null
}

# Свои адреса: сам администратор легко набирает признаки, проверяя прокси, а
# блок режет все порты. Не блокируем адрес SSH-сессии: остальные соединения
# (панель, фронт) к этому серверу чужие и защищать их не нужно.
_mtdd_suspects_own_ips() {
    local _c="${SSH_CONNECTION:-${SSH_CLIENT:-}}" _ports
    [ -n "$_c" ] && echo "${_c%% *}"
    command -v ss >/dev/null 2>&1 || return 0
    _ports=$(ss -Hltnp 2>/dev/null | awk '/sshd/ { l = $4; sub(/.*:/, "", l); if (l ~ /^[0-9]+$/) print l }' | sort -u)
    [ -n "$_ports" ] || return 0
    ss -Htn state established 2>/dev/null | awk -v ports="$_ports" '
        BEGIN { n = split(ports, a, "\n"); for (i = 1; i <= n; i++) ssh[a[i]] = 1 }
        { l = $(NF-1); lp = l; sub(/.*:/, "", lp)
          if (!(lp in ssh)) next
          r = $NF; sub(/:[0-9]+$/, "", r); gsub(/[][]/, "", r); sub(/^::ffff:/, "", r); print r }'
}

# Отбор новых записей: адрес/подсеть mtdd, пересекающиеся с тем, что уже в
# списке, пропускаем (nft с flags interval отвергает пересечения, и весь список
# не применился бы); из пересекающихся между собой остаётся более широкая;
# запись, накрывающая свой адрес, не блокируется.
# Строки: "add X", "have X", "own X Y" (Y — свой адрес внутри X).
_mtdd_suspects_pick() {
    MTDD_PICK_NEW="$1" MTDD_PICK_HAVE="$2" MTDD_PICK_OWN="$3" python3 -I - <<'PY'
import ipaddress, os
def nets(text):
    out = []
    for line in (text or "").splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            out.append((line, ipaddress.ip_network(line, strict=False)))
        except ValueError:
            pass
    return out
have = [n for _, n in nets(os.environ["MTDD_PICK_HAVE"])]
own = []
for line in os.environ["MTDD_PICK_OWN"].splitlines():
    try:
        own.append(ipaddress.ip_address(line.strip()))
    except ValueError:
        pass
cand = nets(os.environ["MTDD_PICK_NEW"])
cand.sort(key=lambda x: x[1].prefixlen)
taken, seen = [], set()
for text, n in cand:
    if text in seen:
        continue
    seen.add(text)
    if any(n.version == h.version and n.overlaps(h) for h in have + taken):
        print("have", text)
        continue
    mine = [a for a in own if a.version == n.version and a in n]
    if mine:
        print("own", text, mine[0])
        continue
    taken.append(n)
    print("add", text)
PY
}

mtdd_suspects_block() {
    local _score="${1:-60}" _ips _new=() _skip=0 _kind _x _y
    [[ "$_score" =~ ^[0-9]+$ ]] && [ "$((10#$_score))" -ge 1 ] && [ "$((10#$_score))" -le 100 ] \
        || { log_error "Мин. score: 1–100"; return 1; }
    _score=$((10#$_score))
    declare -F ipblock_add >/dev/null || { log_error "Нет модуля «Блокировка IP»"; return 1; }
    _ips=$(_mtdd_py suspects-ips "$_score" 2>&1) || { log_error "Адреса не получены: ${_ips}"; return 1; }
    _mtdd_suspects_drop_legacy
    ipblock_ensure_file
    local _picked
    _picked=$(_mtdd_suspects_pick "$_ips" "$(ipblock_entries)" "$(_mtdd_suspects_own_ips)") \
        || { log_error "Не удалось разобрать адреса"; return 1; }
    while read -r _kind _x _y; do
        case "$_kind" in
            add)  ipblock_family "$_x" >/dev/null && _new+=("$_x") ;;
            have) _skip=$((_skip + 1)) ;;
            own)  log_warn "${_x} не блокируем: внутри ваш адрес ${_y} (SSH или панель)" ;;
        esac
    done <<< "$_picked"
    if [ "${#_new[@]}" -gt 0 ]; then
        local _d; _d=$(date +%Y-%m-%d)
        for _ip in "${_new[@]}"; do
            printf '%-18s # %s score>=%d %s\n' "$_ip" "$MTDD_SUSPECTS_TAG" "$_score" "$_d"
        done >> "$IPBLOCK_FILE"
        chmod 600 "$IPBLOCK_FILE"
        ipblock_apply || return 1
    fi
    log_success "В «Блокировку IP» добавлено: ${#_new[@]} (score ≥ ${_score})$([ "$_skip" -gt 0 ] && echo ", уже в списке или пересекаются с ним: ${_skip}")"
    log_info "Всего от suspects: $(mtdd_suspects_blocked | wc -l | tr -d ' '). Снять только их: mtproxyl suspects unblock"
    if [ "${IPBLOCK_ENABLED:-false}" != true ]; then
        log_warn "«Блокировка IP» выключена — адреса в списке, но не блокируются. Включить: mtproxyl block on"
    else
        log_info "Блок на все порты и переживает перезагрузку, как вся «Блокировка IP». Мягче — теневой бан mtdd: mtproxyl suspects ban <score>"
    fi
    # За фронтом с PROXY protocol адрес клиента приходит в заголовке, а TCP —
    # от фронта: блок по адресу источника таких клиентов не остановит.
    [ "$(mtdd_cfg_get proxy_protocol)" = true ] \
        && log_warn "Включён PROXY protocol: клиенты приходят через фронт, этот блок их не остановит — блокируйте адреса на фронте"
    return 0
}

mtdd_suspects_unblock() {
    declare -F ipblock_apply >/dev/null || { log_error "Нет модуля «Блокировка IP»"; return 1; }
    _mtdd_suspects_drop_legacy
    ipblock_ensure_file
    local _n; _n=$(mtdd_suspects_blocked | wc -l | tr -d ' ')
    [ "$_n" -gt 0 ] || { log_info "Записей от suspects в «Блокировке IP» нет"; return 0; }
    local _tmp; _tmp=$(mktemp "${INSTALL_DIR}/.ipblock.XXXXXX") || return 1
    awk -v t="# ${MTDD_SUSPECTS_TAG}" '!index($0, t)' "$IPBLOCK_FILE" > "$_tmp" \
        && chmod 600 "$_tmp" && mv -f "$_tmp" "$IPBLOCK_FILE" \
        || { rm -f "$_tmp"; log_error "Не удалось изменить список блокировки"; return 1; }
    ipblock_apply || return 1
    log_success "Снято записей от suspects: ${_n}"
}

# Для панели: учёт, пороги, сколько уже в «Блокировке IP» и сама таблица.
# Ключи — одним чтением конфига, а не помощником на каждый.
mtdd_suspects_status_json() {
    local _list _ok=true _cfg="${DETECTED_CONFIG_PATH:-$MTDD_CONFIG_DEFAULT}" _err="" _tmp
    # Без $(…): причину отказа _mtdd_call оставляет в MTDD_LAST_ERROR, а из
    # подоболочки она бы не вернулась.
    _tmp=$(mktemp "${TMPDIR:-/tmp}/mtproxyl-susp.XXXXXX") || return 1
    # Таблица — через файл, а не аргументом: 500 строк больше предела длины
    # одного аргумента (~128 КиБ).
    if ! _mtdd_call GET "/v1/suspects?limit=500" > "$_tmp" 2>/dev/null; then
        _ok=false; _err="${MTDD_LAST_ERROR:-}"
    fi
    jq -e 'type == "object"' "$_tmp" >/dev/null 2>&1 || { _ok=false; echo '{}' > "$_tmp"; }
    local _conf; _conf=$(jq -c '{suspects, fingerprint, suspect_ban_score, suspect_watch_score, proxy_protocol}' "$_cfg" 2>/dev/null) || _conf='{}'
    local _blocked; _blocked=$(mtdd_suspects_blocked | wc -l | tr -d ' ')
    local _rtmp _rok=false
    _rtmp=$(mktemp "${TMPDIR:-/tmp}/mtproxyl-rev.XXXXXX") || { rm -f "$_tmp"; return 1; }
    if _mtdd_call GET "/v1/stats/revoked?limit=200" > "$_rtmp" 2>/dev/null && jq -e 'type == "object" and has("secrets")' "$_rtmp" >/dev/null 2>&1; then
        _rok=true
    else
        echo '{}' > "$_rtmp"
    fi
    jq -nc --slurpfile ls "$_tmp" --slurpfile rv "$_rtmp" --argjson c "$_conf" --argjson ok "$_ok" --argjson rok "$_rok" --arg err "$_err" \
        --argjson blocked "${_blocked:-0}" --arg ipb "${IPBLOCK_ENABLED:-false}" '
        $ls[0] as $l | $rv[0] as $r |
        {available: $ok, error: (if $ok then "" else $err end),
         enabled: ($c.suspects == true), fingerprint: ($c.fingerprint == true),
         ban_score: ($c.suspect_ban_score // 0), watch_score: ($c.suspect_watch_score // 60),
         proxy_protocol: ($c.proxy_protocol == true),
         blocked: $blocked, ipblock_enabled: ($ipb == "true"),
         total: ($l.total // 0), watched: ($l.watched // 0), shadow_banned: ($l.shadow_banned // 0),
         by_matches: ($l.by_matches // {}), suspects: ($l.suspects // []),
         revoked: {available: $rok, attempts_total: ($r.attempts_total // {}), total: ($r.total // 0), secrets: ($r.secrets // [])}}'
    local _rc=$?
    rm -f "$_tmp" "$_rtmp"
    return $_rc
}

mtdd_revoked_list() {
    local _json
    _json=$(_mtdd_call GET "/v1/stats/revoked?limit=200") || {
        case "$MTDD_LAST_ERROR" in
            *"не знает маршрут"*) log_warn "Эта сборка mtdd не поддерживает /v1/stats/revoked (обновите mtdd)" ;;
            *) _mtdd_fail "Статистика отозванных секретов не получена" ;;
        esac
        return 1
    }
    echo ""
    draw_header "ОТОЗВАННЫЕ СЕКРЕТЫ (MTDD)"
    MTDD_REV_JSON="$_json" python3 -I - <<'PYEOF'
import datetime, json, os
data = json.loads(os.environ.get("MTDD_REV_JSON") or "{}")
totals = data.get("attempts_total") or {}
rows = data.get("secrets") or []
print()
print("  Попыток с запуска: удалённые={} · сменённые={} · выключенные={} · всего записей: {}".format(
    totals.get("deleted", 0), totals.get("rotated", 0), totals.get("disabled", 0), data.get("total", 0)))
if not rows:
    print("  Попыток входа со старыми или удалёнными секретами нет")
    raise SystemExit(0)
reasons = {"deleted": "удалён", "rotated": "сменён ключ", "disabled": "выключен"}
def ago(text):
    if not text: return "—"
    try: then = datetime.datetime.fromisoformat(text.replace("Z", "+00:00"))
    except Exception: return text
    sec = max(0, int((datetime.datetime.now(datetime.timezone.utc) - then).total_seconds()))
    for div, unit in ((86400, "д"), (3600, "ч"), (60, "мин")):
        if sec >= div: return f"{sec // div} {unit}"
    return f"{sec} с"
print()
print("  {:<22} {:<13} {:>8} {:>9}  {}".format("Пользователь", "Причина", "Попытки", "Был", "Отозван"))
for r in rows:
    rev = (r.get("revoked_at") or "")[:10] or "—"
    print("  {:<22} {:<13} {:>8} {:>9}  {}".format(
        str(r.get("name") or "?")[:22], reasons.get(r.get("reason", ""), r.get("reason", "")),
        r.get("attempts", 0), ago(r.get("last_attempt_at", "")), rev))
PYEOF
    echo ""
}

# Прежняя версия держала отдельную таблицу inet mtproxyl_suspects — убираем.
_mtdd_suspects_drop_legacy() {
    command -v nft >/dev/null 2>&1 && nft delete table inet mtproxyl_suspects 2>/dev/null
    return 0
}

handle_suspects_command() {
    engine_is_mtdd || { log_error "Подозрительные адреса считает только движок mtdd"; return 1; }
    local _sub="${1:-list}"
    case "$_sub" in
        ''|list|[0-9]) [[ "$_sub" =~ ^[0-9]$ ]] && set -- list "$_sub"
                  mtdd_suspects_list "${2:-0}" ;;
        json)     _mtdd_call GET "/v1/suspects?limit=100000" || _mtdd_fail "Список не получен" ;;
        revoked)  if [ "${2:-}" = --json ]; then _mtdd_call GET "/v1/stats/revoked?limit=200" || _mtdd_fail "Статистика отозванных секретов не получена"; else mtdd_revoked_list; fi ;;
        status)   [ "${2:-}" = --json ] || { log_error "Использование: suspects status --json"; return 1; }
                  mtdd_suspects_status_json ;;
        block)    check_root; mtdd_suspects_block "${2:-60}" ;;
        unblock)  check_root; mtdd_suspects_unblock ;;
        on)       check_root; mtdd_tune_set suspects true ;;
        off)      check_root; mtdd_tune_set suspects false ;;
        ban)      check_root
                  [[ "${2:-}" =~ ^[0-9]+$ ]] && [ "$((10#$2))" -le 100 ] \
                      || { log_error "Использование: suspects ban <score 1–100 | 0 — выкл>"; return 1; }
                  mtdd_tune_set suspect_ban_score "$((10#$2))" ;;
        *)
            echo -e "  ${BOLD}Подозрительные адреса (mtdd):${NC}"
            echo -e "    ${GREEN}suspects${NC} [мин. совпадений 0–9]  Таблица"
            echo -e "    ${GREEN}suspects json${NC}                 Как есть, JSON"
            echo -e "    ${GREEN}suspects status --json${NC}        Сводка и таблица для панели"
            echo -e "    ${GREEN}suspects on|off${NC}               Учёт (ключ suspects)"
            echo -e "    ${GREEN}suspects ban${NC} <score|0>         Теневой бан mtdd: такие уходят на маскировку"
            echo -e "    ${GREEN}suspects block${NC} [score]         В «Блокировку IP» адреса со score ≥ (по умолч. 60)"
            echo -e "    ${GREEN}suspects unblock${NC}              Убрать из «Блокировки IP» только эти записи"
            echo -e "    ${GREEN}suspects revoked${NC} [--json]     Попытки входа с удалёнными/сменёнными секретами" ;;
    esac
}

handle_media_command() {
    engine_is_mtdd || { log_error "Медиа-лимиты есть только у движка mtdd"; return 1; }
    case "${1:-status}" in
        status) if [ "${2:-}" = "--json" ]; then mtdd_media_status_json; else mtdd_media_status; fi ;;
        set)    check_root; shift; mtdd_media_set "$@" ;;
        off)    check_root; mtdd_media_off ;;
        *)
            echo -e "  ${BOLD}Медиа-лимиты mtdd (shaping):${NC}"
            echo -e "    ${GREEN}media status${NC} [--json]                       Текущие значения (download и upload)"
            echo -e "    ${GREEN}media set${NC} <польз.> <сервер>                 Скачивание в Мбит/с (0 — без лимита)"
            echo -e "    ${GREEN}media set${NC} [--user N] [--total N] [--burst КиБ] [--dcs -2,-4|all]"
            echo -e "              [--upload-user N] [--upload-total N] [--upload-burst КиБ] [--upload-dcs -2,-4|all]"
            echo -e "    ${GREEN}media off${NC}                                   Снять все медиа-лимиты" ;;
    esac
}

_tui_mtdd_media_mark() {
    [ "$1" != "$2" ] && printf ' %b• изменено%b' "$YELLOW" "$NC"
}

_tui_mtdd_media_read_mbps() {
    local _var="$1" _prompt="$2"
    local _cur_kbps="${!_var}" _cur_m _val="" _kbps
    _cur_m=$(_mtdd_kbps_to_mbps_input "$_cur_kbps")
    echo ""
    read_line _val "  ${_prompt} [${_cur_m}]: "
    [ -n "$_val" ] || return 0
    _kbps=$(_mtdd_mbit_to_kbps "$_val") || { log_error "Укажите число от 0 до 100000 Мбит/с (до 3 знаков после точки)"; return 1; }
    [ "$_kbps" -le 100000000 ] || { log_error "Не больше 100000 Мбит/с"; return 1; }
    printf -v "$_var" '%s' "$_kbps"
}

_tui_mtdd_media_read_burst() {
    local _var="$1" _prompt="$2"
    local _cur="${!_var}" _val="" _parsed
    echo ""
    read_line _val "  ${_prompt} (0 — авто, или 16..1048576 КиБ) [${_cur}]: "
    [ -n "$_val" ] || return 0
    _parsed=$(_mtdd_media_parse_burst "$_val") || return 1
    printf -v "$_var" '%s' "$_parsed"
}

_tui_mtdd_media_read_dcs() {
    local _var="$1" _prompt="$2"
    local _cur="${!_var}" _val="" _json _csv
    echo ""
    echo -e "  ${DIM}Медиа-DC через запятую из -1..-5 (например -2,-4). «all» или «-» — все медиа-DC.${NC}"
    read_line _val "  ${_prompt} [${_cur:-все}]: "
    [ -n "$_val" ] || return 0
    _json=$(_mtdd_media_parse_dcs "$_val") || return 1
    _csv=$(jq -r 'map(tostring) | join(",")' <<< "$_json" 2>/dev/null || true)
    printf -v "$_var" '%s' "$_csv"
}

tui_mtdd_media_menu() {
    local _j _o_du _o_dt _o_db _o_dd _o_uu _o_ut _o_ub _o_ud
    local _du _dt _db _dd _uu _ut _ub _ud _dirty _c _yn _apply_now
    _j=$(mtdd_media_status_json)
    _o_du=$(jq -r '.download.user_kbps // 0' <<< "$_j")
    _o_dt=$(jq -r '.download.total_kbps // 0' <<< "$_j")
    _o_db=$(jq -r '.download.burst_kib // 0' <<< "$_j")
    _o_dd=$(jq -r '(.download.dcs // []) | map(tostring) | join(",")' <<< "$_j")
    _o_uu=$(jq -r '.upload.user_kbps // 0' <<< "$_j")
    _o_ut=$(jq -r '.upload.total_kbps // 0' <<< "$_j")
    _o_ub=$(jq -r '.upload.burst_kib // 0' <<< "$_j")
    _o_ud=$(jq -r '(.upload.dcs // []) | map(tostring) | join(",")' <<< "$_j")
    _du="$_o_du" _dt="$_o_dt" _db="$_o_db" _dd="$_o_dd"
    _uu="$_o_uu" _ut="$_o_ut" _ub="$_o_ub" _ud="$_o_ud"

    while true; do
        _dirty=false
        if [ "$_du" != "$_o_du" ] || [ "$_dt" != "$_o_dt" ] || [ "$_db" != "$_o_db" ] || [ "$_dd" != "$_o_dd" ] ||
           [ "$_uu" != "$_o_uu" ] || [ "$_ut" != "$_o_ut" ] || [ "$_ub" != "$_o_ub" ] || [ "$_ud" != "$_o_ud" ]; then
            _dirty=true
        fi

        clear_screen
        draw_header "МЕДИА-ЛИМИТЫ MTDD (SHAPING)"
        echo ""
        echo -e "  ${DIM}Встроенный шейпинг mtdd по секрету (все IP/устройства вместе) и на весь сервер.${NC}"
        echo -e "  ${DIM}Применяется горячо (SIGHUP) без обрыва клиентов; отдельно от tc и secret setrate.${NC}"
        if [ "$_dirty" = true ]; then
            echo -e "  ${YELLOW}● Есть неприменённые изменения — выберите [9] чтобы применить.${NC}"
        fi
        echo ""
        echo -e "  ${DIM}── Скачивание медиа (download) ──────────────────${NC}"
        echo -e "  ${CYAN}[1]${NC}  На пользователя          [$(_mtdd_kbps_human "$_du")]$(_tui_mtdd_media_mark "$_du" "$_o_du")"
        echo -e "  ${CYAN}[2]${NC}  На весь сервер           [$(_mtdd_kbps_human "$_dt")]$(_tui_mtdd_media_mark "$_dt" "$_o_dt")"
        echo -e "  ${CYAN}[3]${NC}  Объём всплеска (burst)   [$(_mtdd_burst_human "$_db")]$(_tui_mtdd_media_mark "$_db" "$_o_db")"
        echo -e "  ${CYAN}[4]${NC}  Медиа-DC (dcs)           [$(_mtdd_media_dcs_human "$_dd")]$(_tui_mtdd_media_mark "$_dd" "$_o_dd")"
        echo ""
        echo -e "  ${DIM}── Отправка медиа (upload) ──────────────────────${NC}"
        echo -e "  ${CYAN}[5]${NC}  На пользователя          [$(_mtdd_kbps_human "$_uu")]$(_tui_mtdd_media_mark "$_uu" "$_o_uu")"
        echo -e "  ${CYAN}[6]${NC}  На весь сервер           [$(_mtdd_kbps_human "$_ut")]$(_tui_mtdd_media_mark "$_ut" "$_o_ut")"
        echo -e "  ${CYAN}[7]${NC}  Объём всплеска (burst)   [$(_mtdd_burst_human "$_ub")]$(_tui_mtdd_media_mark "$_ub" "$_o_ub")"
        echo -e "  ${CYAN}[8]${NC}  Медиа-DC (dcs)           [$(_mtdd_media_dcs_human "$_ud")]$(_tui_mtdd_media_mark "$_ud" "$_o_ud")"
        echo ""
        echo -e "  ${DIM}── Действия ─────────────────────────────────────${NC}"
        if [ "$_dirty" = true ]; then
            echo -e "  ${GREEN}[9]${NC}  ${BOLD}Применить изменения${NC}      ${DIM}(горячее применение, без обрыва)${NC}"
        else
            echo -e "  ${DIM}[9]  Применить изменения      (нет изменений)${NC}"
        fi
        echo -e "  ${YELLOW}[10]${NC} Снять все медиа-лимиты"
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""

        _c=$(read_choice "выбор" "0")
        _apply_now=false
        case "$_c" in
            1) _tui_mtdd_media_read_mbps _du "Скачивание на пользователя, Мбит/с (0 — без лимита)" || press_any_key ;;
            2) _tui_mtdd_media_read_mbps _dt "Скачивание на весь сервер, Мбит/с (0 — без лимита)" || press_any_key ;;
            3) _tui_mtdd_media_read_burst _db "Объём всплеска трафика (burst) при скачивании" || press_any_key ;;
            4) _tui_mtdd_media_read_dcs _dd "Медиа-DC скачивания" || press_any_key ;;
            5) _tui_mtdd_media_read_mbps _uu "Отправка на пользователя, Мбит/с (0 — без лимита)" || press_any_key ;;
            6) _tui_mtdd_media_read_mbps _ut "Отправка на весь сервер, Мбит/с (0 — без лимита)" || press_any_key ;;
            7) _tui_mtdd_media_read_burst _ub "Объём всплеска трафика (burst) при отправке" || press_any_key ;;
            8) _tui_mtdd_media_read_dcs _ud "Медиа-DC отправки" || press_any_key ;;
            9|a|A)
                if [ "$_dirty" != true ]; then
                    log_info "Изменений нет"
                    press_any_key
                    continue
                fi
                _apply_now=true ;;
            10)
                if handle_media_command off; then
                    _o_du=0 _o_dt=0 _o_db=0 _o_dd="" _o_uu=0 _o_ut=0 _o_ub=0 _o_ud=""
                    _du=0 _dt=0 _db=0 _dd="" _uu=0 _ut=0 _ub=0 _ud=""
                fi
                press_any_key ;;
            0|"")
                if [ "$_dirty" != true ]; then return 0; fi
                read_line _yn "  ${BOLD}Есть неприменённые изменения. Применить перед выходом? [y/N]:${NC} "
                if [[ "$_yn" =~ ^[yY] ]]; then _apply_now=true; else return 0; fi ;;
            *) continue ;;
        esac

        if [ "$_apply_now" = true ]; then
            if handle_media_command set \
                --user "$(_mtdd_kbps_to_mbps_input "$_du")" \
                --total "$(_mtdd_kbps_to_mbps_input "$_dt")" \
                --burst "$_db" \
                --dcs "${_dd:-all}" \
                --upload-user "$(_mtdd_kbps_to_mbps_input "$_uu")" \
                --upload-total "$(_mtdd_kbps_to_mbps_input "$_ut")" \
                --upload-burst "$_ub" \
                --upload-dcs "${_ud:-all}"; then
                _o_du="$_du" _o_dt="$_dt" _o_db="$_db" _o_dd="$_dd"
                _o_uu="$_uu" _o_ut="$_ut" _o_ub="$_ub" _o_ud="$_ud"
                press_any_key
                { [ "$_c" = "0" ] || [ -z "$_c" ]; } && return 0
            else
                press_any_key
            fi
        fi
    done
}

# ── Пользователи ───────────────────────────────────────────────
# Хранилище пользователей mtdd меняется только его API: users.json он держит
# в памяти и перезаписывает сам.

# JSON-строка (с кавычками) для тела запроса.
_mtdd_json_str() {
    python3 -I -c 'import json,sys; print(json.dumps(sys.argv[1], ensure_ascii=False))' "$1"
}

# Запрос к API. Тело ответа (data) — в stdout; причина отказа — в
# MTDD_LAST_ERROR (вызывающий решает, как её показать).
_mtdd_call() {
    local _method="$1" _path="$2" _body="${3:-}" _res _rc
    # При успехе помощник пишет только ответ в stdout, при ошибке — только
    # причину в stderr, поэтому их можно слить в одну переменную.
    _res=$(MTDD_BODY="$_body" _mtdd_py call "$_method" "$_path" 2>&1); _rc=$?
    if [ $_rc -ne 0 ]; then
        MTDD_LAST_ERROR="$_res"
        return $_rc
    fi
    MTDD_LAST_ERROR=""
    printf '%s' "$_res"
}

# Строка users-tsv одного пользователя, без секрета (поле 3 пустое): так
# хватает одного запроса списка, а не запроса ссылки на каждого.
_mtdd_user_row() {
    _mtdd_py users-tsv --no-links 2>/dev/null | awk -F'|' -v u="$1" '$1 == u { print; exit }'
}

_mtdd_user_exists() {
    [ -n "$(_mtdd_user_row "$1")" ]
}

# Правило имён mtdd (UserStore::is_valid_name): латиница, цифры, _ . -, до 64.
# «.» и «..» отдельно: метка попадает в путь /v1/users/<метка>.
_mtdd_label_ok() {
    [[ "${1:-}" =~ ^[A-Za-z0-9_.-]{1,64}$ ]] && [ "$1" != "." ] && [ "$1" != ".." ]
}

_mtdd_valid_label() {
    [ -n "$1" ] || { log_error "Требуется метка"; return 1; }
    _mtdd_label_ok "$1" || { log_error "Метка: латиница, цифры, _ . -, до 64 символов"; return 1; }
}

_mtdd_fail() {
    log_error "${1}: ${MTDD_LAST_ERROR:-$(mtdd_api_unavailable_reason)}"
    return 1
}

mtdd_user_link() {
    local _l
    _mtdd_label_ok "${1:-}" || return 1
    _l=$(_mtdd_call GET "/v1/users/${1}/links" | python3 -I -c 'import json,sys; d=json.load(sys.stdin); l=d.get("links") or {}; first=l.get("ee") or l.get("dd") or next(iter(l.get("web") or []), {}); print(l.get("native") or first.get("native") or "")' 2>/dev/null)
    [ -n "$_l" ] || return 1
    echo "$_l"
}

_mtdd_print_links() {
    local _link; _link=$(mtdd_user_link "$1") || return 0
    echo ""
    echo -e "  ${BOLD}Ссылки для Telegram:${NC}"
    _echo_links "$_link"
    _echo_links "https://t.me/proxy?${_link#tg://proxy?}"
    echo ""
}

mtdd_user_add() {
    local _label="$1" _key="${2:-}"
    _mtdd_valid_label "$_label" || return 1
    if [ -n "$_key" ]; then
        [[ "$_key" =~ ^[0-9a-fA-F]{32}$ ]] || { log_error "Секрет: ровно 32 hex-символа"; return 1; }
    fi
    _mtdd_user_exists "$_label" && { log_error "Пользователь '${_label}' уже есть у mtdd"; return 1; }
    local _body="{\"name\":\"${_label}\""
    [ -n "$_key" ] && _body+=",\"secret\":\"${_key,,}\""
    _body+="}"
    _mtdd_call POST /v1/users "$_body" >/dev/null || _mtdd_fail "Пользователь не создан" || return 1
    log_success "Пользователь '${_label}' добавлен в mtdd"
    _mtdd_print_links "$_label"
}

mtdd_user_remove() {
    local _label="$1"
    _mtdd_valid_label "$_label" || return 1
    _mtdd_call DELETE "/v1/users/${_label}" >/dev/null || _mtdd_fail "Не удалось удалить '${_label}'" || return 1
    log_success "Пользователь '${_label}' удалён, его сессии закрыты"
}

mtdd_user_rotate() {
    local _label="$1" _key="${2:-}" _body="{}"
    _mtdd_valid_label "$_label" || return 1
    mtdd_require_full_api "менять секрет" || return 1
    if [ -n "$_key" ]; then
        [[ "$_key" =~ ^[0-9a-fA-F]{32}$ ]] || { log_error "Секрет: ровно 32 hex-символа"; return 1; }
        _body="{\"secret\":\"${_key,,}\"}"
    fi
    _mtdd_call POST "/v1/users/${_label}/rotate-secret" "$_body" >/dev/null \
        || _mtdd_fail "Секрет '${_label}' не обновлён" || return 1
    log_success "Секрет '${_label}' обновлён, старая ссылка больше не работает"
    _mtdd_print_links "$_label"
}

mtdd_user_toggle() {
    local _label="$1" _action="$2"
    _mtdd_valid_label "$_label" || return 1
    mtdd_require_full_api "включать и выключать пользователей" || return 1
    _mtdd_call POST "/v1/users/${_label}/${_action}" "{}" >/dev/null \
        || _mtdd_fail "Не удалось изменить '${_label}'" || return 1
    if [ "$_action" = enable ]; then
        log_success "Пользователь '${_label}' включён"
    else
        log_success "Пользователь '${_label}' выключен, его сессии закрыты"
    fi
}

# Тело создания с политикой из строки users-tsv (для rename и отката).
_mtdd_body_from_row() {
    local _name="$1" _row="$2"
    # Строка с секретом — через окружение, не в аргументах процесса.
    MTDD_ROW="$_row" python3 -I - "$_name" <<'PY'
import json, os, sys
name, row = sys.argv[1], os.environ.get("MTDD_ROW", "").split("|")
def n(i):
    try:
        v = int(row[i])
        return v if v > 0 else None
    except (IndexError, ValueError):
        return None
b = {"name": name, "secret": row[2], "enabled": row[1] == "true"}
for k, i in (("max_connections", 3), ("max_unique_ips", 4), ("data_quota_bytes", 5)):
    if n(i): b[k] = n(i)
if len(row) > 6 and row[6]: b["expires_at"] = row[6]
if len(row) > 7 and row[7]: b["note"] = row[7]
for k, i in (("rate_limit_up_bytes_per_sec", 8), ("rate_limit_down_bytes_per_sec", 9)):
    if n(i): b[k] = n(i) // 8
if len(row) > 15 and row[15]: b["tls_domain"] = row[15]
if n(16): b["max_devices"] = n(16)
if len(row) > 18 and len(row[18]) == 32: b["ad_tag"] = row[18]
print(json.dumps(b, ensure_ascii=False))
PY
}

# В API переименования нет. Секрет уникален, поэтому порядок только такой:
# запомнить → удалить → создать под новым именем. Не вышло — вернуть прежнего.
mtdd_user_rename() {
    local _from="$1" _to="$2"
    [ -n "$_from" ] && [ -n "$_to" ] || { log_error "Использование: secret rename <старая> <новая>"; return 1; }
    _mtdd_valid_label "$_from" || return 1
    _mtdd_valid_label "$_to" || return 1
    mtdd_require_full_api "переименовывать пользователей" || return 1
    local _row _sec; _row=$(_mtdd_user_row "$_from")
    [ -n "$_row" ] || { log_error "Пользователь '${_from}' не найден у mtdd"; return 1; }
    _mtdd_user_exists "$_to" && { log_error "Пользователь '${_to}' уже есть у mtdd"; return 1; }
    _sec=$(mtdd_user_link "$_from" | _mtdd_py secret-of 2>/dev/null)
    [[ "$_sec" =~ ^[0-9a-f]{32}$ ]] || { log_error "Не удалось прочитать секрет '${_from}'"; return 1; }
    _row=$(awk -F'|' -v OFS='|' -v s="$_sec" '{ $3 = s; print }' <<< "$_row")
    local _new_body _old_body
    _new_body=$(_mtdd_body_from_row "$_to" "$_row") || return 1
    _old_body=$(_mtdd_body_from_row "$_from" "$_row") || return 1
    _mtdd_call DELETE "/v1/users/${_from}" >/dev/null || _mtdd_fail "Не удалось переименовать" || return 1
    if ! _mtdd_call POST /v1/users "$_new_body" >/dev/null; then
        local _why="$MTDD_LAST_ERROR"
        if _mtdd_call POST /v1/users "$_old_body" >/dev/null; then
            log_error "Не удалось создать '${_to}' (${_why}) — '${_from}' восстановлен"
        else
            log_error "Не удалось создать '${_to}' (${_why}) и вернуть '${_from}': ${MTDD_LAST_ERROR}"
            log_error "Данные пользователя: ${_old_body}"
        fi
        return 1
    fi
    _rename_user_stats_files "$_from" "$_to" \
        "${INSTALL_DIR}/relay_stats/target_traffic_db" \
        "${INSTALL_DIR}/relay_stats/target_user_ips_db" \
        "${INSTALL_DIR}/relay_stats/target_session_snapshot" \
        || log_warn "Имя изменено, но накопленную статистику перенести не удалось"
    log_success "Пользователь переименован: ${_from} → ${_to} (сессии переподключатся)"
}

# PATCH с проверкой полного API.
_mtdd_patch() {
    local _label="$1" _body="$2" _what="$3"
    _mtdd_valid_label "$_label" || return 1
    if ! _mtdd_py full 2>/dev/null; then
        # Без PATCH правка, которая ничего не меняет, проходит молча: иначе
        # создание пользователя в панели (следом идут нулевые лимиты) падало бы.
        _mtdd_py patch-noop "$_label" "$_body" 2>/dev/null && return 0
        mtdd_require_full_api "$_what"
        return 1
    fi
    _mtdd_call PATCH "/v1/users/${_label}" "$_body" >/dev/null \
        || _mtdd_fail "Не удалось изменить '${_label}'" || return 1
}

# Свой рекламный тег пользователя (mtdd 1.0.0+): идёт в его запросах к ME
# вместо общего; на маршруте Direct тега нет вовсе.
mtdd_user_adtag() {
    local _label="$1" _tag="${2:-}"
    _mtdd_valid_label "$_label" || return 1
    if [ -z "$_tag" ]; then
        local _at; _at=$(_mtdd_user_row "$_label" | cut -d'|' -f19)
        echo -e "  ${BOLD}${_label}:${NC} ${_at:-общий тег сервера}"
        return 0
    fi
    case "$_tag" in
        remove|none|-|0) _mtdd_patch "$_label" '{"ad_tag":null}' "менять тег пользователя" || return 1
                         log_success "Свой тег снят с '${_label}'"; return 0 ;;
    esac
    [[ "$_tag" =~ ^[0-9a-fA-F]{32}$ ]] && [ "$_tag" != "00000000000000000000000000000000" ] \
        || { log_error "Тег: 32 шестнадцатеричных символа, не из одних нулей"; return 1; }
    _mtdd_patch "$_label" "{\"ad_tag\":\"${_tag,,}\"}" "менять тег пользователя" || return 1
    log_success "Свой тег '${_label}': ${_tag,,}"
}

# Временная подмена общего рекламного тега (mtdd 1.0.0+): на лету, без
# перезапуска и без записи в конфигурацию; после перезапуска действует AD_TAG.
mtdd_adtag_show() {
    local _json _out _ov _tag
    _json=$(_mtdd_call GET "/v1/ad-tag") || { _mtdd_fail "Подмена тега не получена"; return 1; }
    _out=$(printf '%s' "$_json" | python3 -I -c '
import json, sys
d = json.load(sys.stdin)
print("%s|%s" % ("1" if d.get("override") else "", d.get("ad_tag") or ""))
' 2>/dev/null) || { log_error "Ответ /v1/ad-tag не разобран"; return 1; }
    _ov="${_out%%|*}"; _tag="${_out#*|}"
    if [ -n "$_ov" ] && [ -n "$_tag" ]; then
        echo -e "  ${BOLD}Подмена:${NC} ${_tag}"
        echo "  Действует до перезапуска движка, снять — mtproxyl adtag reset"
    else
        echo -e "  ${BOLD}Подмена:${NC} нет, действует тег из настроек"
    fi
}

mtdd_adtag_set() {
    local _tag="${1:-}"
    [[ "$_tag" =~ ^[0-9a-fA-F]{32}$ ]] && [ "${_tag,,}" != "00000000000000000000000000000000" ] \
        || { log_error "Тег: 32 шестнадцатеричных символа, не из одних нулей"; return 1; }
    _mtdd_call POST "/v1/ad-tag" "{\"ad_tag\":\"${_tag,,}\"}" >/dev/null \
        || { _mtdd_fail "Тег не подменён"; return 1; }
    log_success "Рекламный тег подменён: ${_tag,,} (до перезапуска движка)"
}

mtdd_adtag_reset() {
    _mtdd_call DELETE "/v1/ad-tag" >/dev/null || { _mtdd_fail "Подмена не снята"; return 1; }
    log_success "Подмена снята, действует тег из настроек"
}

handle_adtag_command() {
    engine_is_mtdd || { log_error "Подмена тега есть только у движка mtdd"; return 1; }
    case "${1:-show}" in
        show|status)
            if [ "${2:-}" = --json ]; then
                _mtdd_call GET "/v1/ad-tag" || { _mtdd_fail "Подмена тега не получена"; return 1; }
            else
                mtdd_adtag_show
            fi ;;
        set)         check_root; mtdd_adtag_set "${2:-}" ;;
        reset|off)   check_root; mtdd_adtag_reset ;;
        *) log_error "Использование: mtproxyl adtag [show|set <32hex>|reset]"; return 1 ;;
    esac
}

# Журнал изменений движка (кольцевой буфер в памяти, сбрасывается при перезапуске).
mtdd_events() {
    local _limit=20 _json=0
    while [ $# -gt 0 ]; do
        case "$1" in
            --json)  _json=1 ;;
            --limit) _limit="${2:-20}"; shift ;;
            [0-9]*)  _limit="$1" ;;
            *) log_error "Использование: mtproxyl events [--limit N] [--json]"; return 1 ;;
        esac
        shift
    done
    [[ "$_limit" =~ ^[0-9]+$ ]] && [ "$_limit" -ge 1 ] && [ "$_limit" -le 256 ] \
        || { log_error "limit: 1..256"; return 1; }
    local _doc; _doc=$(_mtdd_call GET "/v1/events?limit=${_limit}") \
        || { _mtdd_fail "Журнал не получен"; return 1; }
    if [ "$_json" = 1 ]; then printf '%s\n' "$_doc"; return 0; fi
    printf '%s' "$_doc" | python3 -I -c '
import json, sys
d = json.load(sys.stdin)
ev = d.get("events") or []
print()
if not ev:
    print("  Событий нет: журнал ведётся с запуска движка")
    sys.exit(0)
print("  %-19s %-16s %-14s %s" % ("Время (UTC)", "Действие", "Пользователь", "Поля"))
for e in ev:
    at = (e.get("at") or "").replace("T", " ").replace("Z", "")
    print("  %-19s %-16s %-14s %s" % (at[:19], e.get("action") or "", e.get("user") or "—",
                                       ", ".join(e.get("fields") or [])))
print()
print("  Всего: %d · дальше: after=%s" % (len(ev), d.get("next_after")))
' || { log_error "Ответ /v1/events не разобран"; return 1; }
}

handle_events_command() {
    engine_is_mtdd || { log_error "Журнал изменений есть только у движка mtdd"; return 1; }
    mtdd_events "$@"
}

# Персональный FakeTLS-домен (mtdd 1.0.0+).
mtdd_user_domain() {
    local _label="$1" _dom
    _mtdd_valid_label "$_label" || return 1
    if [ -z "${2:-}" ]; then
        local _cur; _cur=$(_mtdd_user_row "$_label" | cut -d'|' -f16)
        echo -e "  ${BOLD}${_label}:${NC} ${_cur:-общий домен сервера}"
        return 0
    fi
    _dom=$(_mtdd_domain_value "$2") || return 1
    if [ -n "$_dom" ]; then
        _mtdd_patch "$_label" "{\"tls_domain\":\"${_dom}\"}" "менять домен пользователя" || return 1
        log_success "Домен '${_label}': ${_dom}"
    else
        _mtdd_patch "$_label" '{"tls_domain":null}' "менять домен пользователя" || return 1
        log_success "Домен снят с '${_label}' — общий домен сервера"
    fi
}

# Пользователь-ловушка (mtdd 1.0.0+).
mtdd_user_canary() {
    local _label="$1" _v
    _mtdd_valid_label "$_label" || return 1
    if [ -z "${2:-}" ]; then
        local _cur; _cur=$(_mtdd_user_row "$_label" | cut -d'|' -f20)
        [ "$_cur" = "true" ] && echo "  ${_label}: ловушка включена" || echo "  ${_label}: ловушка выключена"
        return 0
    fi
    case "$2" in
        on|true|yes|1)  _v=true ;;
        off|false|no|0) _v=false ;;
        *) log_error "Ловушка: on или off"; return 1 ;;
    esac
    _mtdd_patch "$_label" "{\"canary\":${_v}}" "менять ловушку" || return 1
    [ "$_v" = true ] && log_success "Ловушка '${_label}': включена" || log_success "Ловушка '${_label}': выключена"
}

# Лимит устройств (mtdd 1.0.0+): устройство — ключ auth_key_id на DC.
# Новый ключ сверх лимита вытесняет самый давний простаивающий.
_mtdd_devices_value() {
    local _v="${1:-}"
    [[ "$_v" =~ ^[0-9]+$ ]] && [ "${#_v}" -le 7 ] && [ "$((10#$_v))" -le 1000000 ] \
        || { log_error "Устройств: целое 1..1000000, 0 — без лимита"; return 1; }
    echo "$((10#$_v))"
}

mtdd_user_setdevices() {
    local _label="$1" _n
    _n=$(_mtdd_devices_value "${2:-}") || return 1
    if [ "$_n" -eq 0 ]; then
        _mtdd_patch "$_label" '{"max_devices":null}' "менять лимит устройств" || return 1
        log_success "Лимит устройств снят с '${_label}'"
    else
        _mtdd_patch "$_label" "{\"max_devices\":${_n}}" "менять лимит устройств" || return 1
        log_success "Лимит устройств '${_label}': ${_n}"
    fi
}

# Устройства пользователя: ключи auth_key_id по DC, IP, платформа.
mtdd_user_devices() {
    local _label="$1" _json
    _mtdd_valid_label "$_label" || return 1
    _json=$(_mtdd_call GET "/v1/users/${_label}/devices") || {
        case "$MTDD_LAST_ERROR" in *"не знает маршрут"*) mtdd_require_full_api "показывать устройства" ;;
            *) _mtdd_fail "Устройства '${_label}' не получены" ;; esac
        return 1; }
    local _lim; _lim=$(_mtdd_user_row "$_label" | cut -d'|' -f17)
    echo ""
    draw_header "УСТРОЙСТВА: ${_label}"
    MTDD_DEV_JSON="$_json" python3 -I - "${_lim:-0}" <<'PY'
import json, os, sys
d = json.loads(os.environ.get("MTDD_DEV_JSON") or "{}")
lim = int(sys.argv[1] or 0)
print()
print("  Подключено сейчас: %s · за окно учёта: %s · лимит: %s" % (
    d.get("devices_connected", 0), d.get("devices", 0), lim if lim else "нет"))
keys = d.get("keys") or []
if not keys:
    print("  Устройств нет")
    sys.exit(0)
print()
print("  %-10s %4s %5s  %-9s %8s  %-39s %s" % ("Ключ", "DC", "Соед", "Статус", "Простой", "IP", "Платформа"))
for k in keys:
    idle = int(k.get("idle_seconds") or 0)
    idle_s = "—" if k.get("connected") else ("%d с" % idle if idle < 60 else "%d мин" % (idle // 60))
    print("  %-10s %4s %5s  %-9s %8s  %-39s %s" % (
        str(k.get("id", ""))[:10], k.get("dc", ""), k.get("connections", 0),
        "в сети" if k.get("connected") else "ушёл", idle_s, str(k.get("ip") or "—")[:39], k.get("platform") or "—"))
print()
print("  Устройство — ключ авторизации Telegram (auth_key_id) на DC. Сверх лимита новый")
print("  ключ вытесняет самый давний без соединений, иначе соединение закрывается.")
PY
    echo ""
}

# Числовой лимит: пусто — не трогать, 0 — снять, иначе значение.
_mtdd_limit_field() {
    local _k="$1" _v="$2"
    [ -n "$_v" ] || return 0
    [[ "$_v" =~ ^[0-9]+$ ]] || { log_error "${_k}: целое число"; return 1; }
    if [ "$_v" -eq 0 ]; then printf '"%s":null,' "$_k"; else printf '"%s":%s,' "$_k" "$_v"; fi
}

mtdd_user_setlimits() {
    local _label="$1" _conns="${2:-}" _ips="${3:-}" _quota="${4:-}" _expires="${5:-}" _b="" _f
    _f=$(_mtdd_limit_field max_connections "$_conns") || return 1; _b+="$_f"
    _f=$(_mtdd_limit_field max_unique_ips "$_ips") || return 1;    _b+="$_f"
    _f=$(_mtdd_limit_field data_quota_bytes "$_quota") || return 1; _b+="$_f"
    if [ -n "$_expires" ]; then
        local _ex; _ex=$(_normalize_expiry "$_expires") || return 1
        if [ "$_ex" = "0" ]; then _b+='"expires_at":null,'; else _b+="\"expires_at\":\"${_ex}\","; fi
    fi
    [ -n "$_b" ] || { log_error "Нечего менять"; return 1; }
    _mtdd_patch "$_label" "{${_b%,}}" "менять лимиты" || return 1
    log_success "Лимиты '${_label}' обновлены"
}

# Скорость в MTProxyL — бит/с, у mtdd — байт/с, не меньше 1024.
_mtdd_rate_bytes() {
    local _bits; _bits=$(_parse_rate_bps "${1:-0}") || { log_error "Скорость: число бит/с, можно 10M, 512k; не больше 100G"; return 1; }
    [ "$_bits" -eq 0 ] && { echo null; return 0; }
    local _bytes=$(( _bits / 8 ))
    [ "$_bytes" -ge 1024 ] || { log_error "mtdd принимает скорость от 8192 бит/с (1024 байт/с)"; return 1; }
    echo "$_bytes"
}

mtdd_user_setrate() {
    local _label="$1" _up _down
    _up=$(_mtdd_rate_bytes "${2:-0}") || return 1
    _down=$(_mtdd_rate_bytes "${3:-0}") || return 1
    _mtdd_patch "$_label" "{\"rate_limit_up_bytes_per_sec\":${_up},\"rate_limit_down_bytes_per_sec\":${_down}}" "ограничивать скорость" || return 1
    log_success "Скорость '${_label}' обновлена (действует сразу, на открытых сессиях тоже)"
}

mtdd_user_note() {
    local _label="$1"; shift 2>/dev/null || true
    local _text="$*"
    if [ -z "$_text" ]; then
        _mtdd_user_row "$_label" | cut -d'|' -f8
        return 0
    fi
    [ "$_text" = "-" ] && _text=""
    _text="${_text//[|[:cntrl:]]/ }"
    [ "${#_text}" -le 200 ] || { log_error "Заметка: не длиннее 200 символов"; return 1; }
    _mtdd_patch "$_label" "{\"note\":$(_mtdd_json_str "$_text")}" "хранить заметки" || return 1
    if [ -n "$_text" ]; then log_success "Заметка для '${_label}' сохранена"; else log_success "Заметка '${_label}' стёрта"; fi
}

mtdd_user_reset_quota() {
    local _label="$1"
    _mtdd_valid_label "$_label" || return 1
    mtdd_require_full_api "сбрасывать квоту" || return 1
    _mtdd_call POST "/v1/users/${_label}/reset-quota" "{}" >/dev/null \
        || _mtdd_fail "Квота '${_label}' не сброшена" || return 1
    log_success "Квота '${_label}' сброшена"
}

mtdd_users_list() {
    local _rows; _rows=$(_mtdd_py users-tsv --no-links 2>/dev/null) || { log_error "$(mtdd_api_unavailable_reason)"; return 1; }
    if [ -z "$_rows" ]; then
        log_info "У mtdd нет пользователей"
        echo -e "  ${DIM}Добавить: mtproxyl secret add <метка>${NC}"
        return 0
    fi
    echo ""
    draw_header "ПОЛЬЗОВАТЕЛИ MTDD"
    echo ""
    echo -e "  ${DIM}Источник: API mtdd (127.0.0.1:$(mtdd_api_port)/v1/users)${NC}"
    echo ""
    echo -e "  ${BOLD}$(_pad 'МЕТКА' 20) $(_pad 'СТАТУС' 10) $(_pad 'СОЕД.' 6) ЛИМИТЫ${NC}"
    echo -e "  ${DIM}$(_repeat '─' 66)${NC}"
    local _n _en _sec _mc _mi _q _ex _note _ru _rd _c _ips _c2s _s2c _qu _dom _md _dc _at _rest _lim
    while IFS='|' read -r _n _en _sec _mc _mi _q _ex _note _ru _rd _c _ips _c2s _s2c _qu _dom _md _dc _at _rest; do
        [ -n "$_n" ] || continue
        _lim=""
        [ "${_mc:-0}" != 0 ] && _lim="соед: ${_mc}"
        [ "${_mi:-0}" != 0 ] && _lim="${_lim}${_lim:+, }IP: ${_mi}"
        [ "${_md:-0}" != 0 ] && _lim="${_lim}${_lim:+, }устр.: ${_md}"
        [ "${_q:-0}" != 0 ] && _lim="${_lim}${_lim:+, }квота: $(format_bytes "$_q" 2>/dev/null || echo "$_q")"
        [ -n "$_ex" ] && _lim="${_lim}${_lim:+, }до ${_ex%%T*}"
        [ "${_ru:-0}" != 0 ] || [ "${_rd:-0}" != 0 ] && _lim="${_lim}${_lim:+, }↑$(_rate_human "$_ru") ↓$(_rate_human "$_rd")"
        [ -n "$_lim" ] || _lim="—"
        if [ "$_en" = "true" ]; then
            echo -e "  $(_pad "$_n" 20) ${GREEN}$(_pad 'активен' 10)${NC} $(_pad "${_c:-0}" 6) ${DIM}${_lim}${NC}"
        else
            echo -e "  $(_pad "$_n" 20) ${RED}$(_pad 'выключен' 10)${NC} $(_pad "${_c:-0}" 6) ${DIM}${_lim}${NC}"
        fi
    done <<< "$_rows"
    echo ""
}

# Тот же документ, что secret list --json для telemt-цели: его читают панель и бот.
mtdd_users_list_json() {
    local _rows; _rows=$(_mtdd_py users-tsv 2>/dev/null) || { printf '[]\n'; return 1; }
    local _json
    # Для истории IP ссылки не нужны — лишний запрос на каждого пользователя.
    if _json=$(_mtdd_py users-telemt --no-links 2>/dev/null); then
        _target_user_ip_lists "$_json" | _flush_user_ip_history "$_TARGET_USER_IPS_DB"
    fi
    flush_target_traffic_to_disk 2>/dev/null || true
    declare -A _TDB_IN=() _TDB_OUT=() _TDB_TOTAL=()
    local _TDB_SRC=""
    _load_target_db

    declare -A _IP_HIST=()
    if [ -f "$_TARGET_USER_IPS_DB" ]; then
        local _ht _hu _hip _hfs _hls _entry
        while IFS='|' read -r _ht _hu _hip _hfs _hls; do
            [ "$_ht" = "USER" ] || continue
            [ -n "$_hu" ] && [ -n "$_hip" ] || continue
            json_escape_fast "$_hip"
            _entry="{\"ip\":\"${_JSON_ESCAPE_OUT}\",\"first_seen\":${_hfs:-0},\"last_seen\":${_hls:-0}}"
            if [ -z "${_IP_HIST[$_hu]+x}" ]; then _IP_HIST["$_hu"]="$_entry"; else _IP_HIST["$_hu"]="${_IP_HIST[$_hu]},$_entry"; fi
        done < "$_TARGET_USER_IPS_DB"
    fi

    local _first=1 _n _en _sec _mc _mi _q _ex _note _ru _rd _c _ips _c2s _s2c _qu _dom _md _dc _at _can _rest _ln _sn _nn _xn
    printf '['
    while IFS='|' read -r _n _en _sec _mc _mi _q _ex _note _ru _rd _c _ips _c2s _s2c _qu _dom _md _dc _at _can _rest; do
        [ -n "$_n" ] || continue
        [ $_first -eq 1 ] || printf ','
        _first=0
        json_escape_fast "$_n";    _ln="$_JSON_ESCAPE_OUT"
        json_escape_fast "$_sec";  _sn="$_JSON_ESCAPE_OUT"
        json_escape_fast "$_note"; _nn="$_JSON_ESCAPE_OUT"
        json_escape_fast "$_ex";   _xn="$_JSON_ESCAPE_OUT"
        printf '{"label":"%s","secret":"%s","created":0,"enabled":%s,"max_conns":%s,"max_ips":%s,"quota_bytes":%s,"expires":"%s","notes":"%s","ad_tag":"%s","max_devices":%s,"tls_domain":"%s","canary":%s,"rate_limit_up_bps":%s,"rate_limit_down_bps":%s,"total_in":%s,"total_out":%s,"total_bytes":%s,"ip_history":[%s]}' \
            "$_ln" "$_sn" "$_en" "${_mc:-0}" "${_mi:-0}" "${_q:-0}" "$_xn" "$_nn" "${_at//[^0-9a-f]/}" "${_md:-0}" "${_dom//[^a-z0-9.-]/}" "$([ "$_can" = true ] && echo true || echo false)" "${_ru:-0}" "${_rd:-0}" \
            "${_TDB_IN[$_n]:-0}" "${_TDB_OUT[$_n]:-0}" "${_TDB_TOTAL[$_n]:-0}" "${_IP_HIST[$_n]:-}"
    done <<< "$_rows"
    printf ']\n'
}

mtdd_user_show_limits() {
    local _label="$1"
    [ -n "$_label" ] || { mtdd_users_list; return; }
    local _row; _row=$(_mtdd_user_row "$_label")
    [ -n "$_row" ] || { log_error "Пользователь '${_label}' не найден у mtdd"; return 1; }
    local _n _en _sec _mc _mi _q _ex _note _ru _rd _c _ips _c2s _s2c _qu _dom _md _dc _at _rest
    IFS='|' read -r _n _en _sec _mc _mi _q _ex _note _ru _rd _c _ips _c2s _s2c _qu _dom _md _dc _at _rest <<< "$_row"
    echo ""
    echo -e "  ${BOLD}Лимиты '${_label}':${NC}"
    echo -e "    Соединений   : $([ "${_mc:-0}" != 0 ] && echo "$_mc" || echo '—')"
    echo -e "    Уникальных IP: $([ "${_mi:-0}" != 0 ] && echo "$_mi" || echo '—')"
    echo -e "    Квота, байт  : $([ "${_q:-0}" != 0 ] && echo "$_q (израсходовано ${_qu:-0})" || echo '—')"
    echo -e "    Истекает     : ${_ex:-—}"
    echo -e "    Скорость     : $([ "${_ru:-0}" != 0 ] || [ "${_rd:-0}" != 0 ] && echo "↑$(_rate_human "$_ru") ↓$(_rate_human "$_rd")" || echo '—')"
    echo -e "    Устройств    : $([ "${_md:-0}" != 0 ] && echo "${_md} (подключено ${_dc:-0})" || echo "— (подключено ${_dc:-0})")"
    [ -n "$_note" ] && echo -e "    Заметка      : ${_note}"
    [ -n "$_at" ] && echo -e "    Рекл. тег    : ${_at}"
    [ -n "$_dom" ] && echo -e "    Свой SNI     : ${_dom}"
    echo ""
}

mtdd_users_export() {
    local _rows _n=0 _out="" _name _en _sec _mc _mi _q _ex _note _ru _rd _c _ips _c2s _s2c _qu _dom _md _dc _at _rest
    _rows=$(_mtdd_py users-tsv 2>/dev/null) || { log_error "$(mtdd_api_unavailable_reason)"; return 1; }
    while IFS='|' read -r _name _en _sec _mc _mi _q _ex _note _ru _rd _c _ips _c2s _s2c _qu _dom _md _dc _at _rest; do
        [ -n "$_name" ] || continue
        local _rt=""
        { [ "${_ru:-0}" != 0 ] || [ "${_rd:-0}" != 0 ]; } && _rt="${_ru:-0}:${_rd:-0}"
        _out+="${_name}|${_sec}|${_en}|${_mc:-0}|${_mi:-0}|${_q:-0}|${_ex:-0}|${_note}|${_at}|${_rt}"$'\n'
        _n=$((_n + 1))
    done <<< "$_rows"
    _secret_export_write "${1:-}" "$_out" "$_n"
}

mtdd_users_import() {
    local _file; _file=$(_secret_import_source "${1:-}") || return 1
    local _added=0 _dup=0 _bad=0 _line _ex _body _existing
    local _IMP_L _IMP_K _IMP_CR _IMP_EN _IMP_MC _IMP_MI _IMP_Q _IMP_EX _IMP_N _IMP_AT _IMP_RT
    _existing=$(_mtdd_py users-tsv --no-links 2>/dev/null) || { log_error "$(mtdd_api_unavailable_reason)"; return 1; }
    _existing=$(cut -d'|' -f1 <<< "$_existing")
    local MTDD_FULL_KNOWN=1
    _mtdd_py full 2>/dev/null || MTDD_FULL_KNOWN=0
    while IFS= read -r _line || [ -n "$_line" ]; do
        [[ "$_line" =~ ^[[:space:]]*# ]] && continue
        [[ "$_line" =~ ^[[:space:]]*$ ]] && continue
        _secret_parse_line "$_line" || { _bad=$((_bad + 1)); continue; }
        grep -qxF "$_IMP_L" <<< "$_existing" && { _dup=$((_dup + 1)); continue; }
        _ex=$(_normalize_expiry "$_IMP_EX" 2>/dev/null) || _ex="0"
        _body=$(mtdd_user_body "$_IMP_L" "$_IMP_K" "$_IMP_EN" "$_IMP_MC" "$_IMP_MI" "$_IMP_Q" "$_ex" "$_IMP_N" "$_IMP_RT" "$_IMP_AT") \
            || { _bad=$((_bad + 1)); continue; }
        if _mtdd_call POST /v1/users "$_body" >/dev/null; then
            _added=$((_added + 1)); _existing+=$'\n'"$_IMP_L"
        else
            log_warn "${_IMP_L}: ${MTDD_LAST_ERROR}"
            case "$MTDD_LAST_ERROR" in duplicate_*) _dup=$((_dup + 1)) ;; *) _bad=$((_bad + 1)) ;; esac
        fi
    done < "$_file"
    [ "${1:-}" != "-" ] || rm -f "$_file"
    log_success "Импортировано: ${_added}, пропущено дубликатов: ${_dup}, строк с ошибкой: ${_bad}"
}

# Тело POST /v1/users из полей формата secrets.conf. На старой сборке mtdd
# (без политик) отправляются только имя, секрет и лимит соединений.
# Аргументы: метка ключ вкл соед ip квота срок(RFC3339|0) заметка скорость(бит:бит)
mtdd_user_body() {
    # Импорт зовёт это на каждого пользователя: полнота API выясняется один раз
    # (MTDD_FULL_KNOWN=1|0), а не запросом на каждую строку.
    local _full="${MTDD_FULL_KNOWN:-}"
    if [ -z "$_full" ]; then _full=1; _mtdd_py full 2>/dev/null || _full=0; fi
    # Ключ (второй аргумент) — через окружение, не в аргументах процесса.
    local _lab="${1:-}" _key="${2:-}"
    shift 2 2>/dev/null || shift $#
    MTDD_KEY="$_key" python3 -I - "$_full" "$_lab" "" "$@" <<'PY'
import json, os, sys
full = sys.argv[1] == "1"
lab, key, en, mc, mi, q, ex, note, rt, at = (sys.argv[2:] + [""] * 10)[:10]
key = os.environ.get("MTDD_KEY", "")
def pos(v):
    try:
        v = int(v)
        return v if v > 0 else None
    except ValueError:
        return None
b = {"name": lab, "secret": key.lower()}
if pos(mc): b["max_connections"] = pos(mc)
if full:
    b["enabled"] = en != "false"
    if pos(mi): b["max_unique_ips"] = pos(mi)
    if pos(q): b["data_quota_bytes"] = pos(q)
    if ex and ex != "0": b["expires_at"] = ex
    if note: b["note"] = note[:200]
    if len(at) == 32: b["ad_tag"] = at.lower()
    if ":" in rt:
        up, down = rt.split(":", 1)
        for k, v in (("rate_limit_up_bytes_per_sec", up), ("rate_limit_down_bytes_per_sec", down)):
            if pos(v):
                byt = pos(v) // 8
                if byt < 1024:
                    sys.stderr.write("скорость меньше 8192 бит/с — mtdd её не примет\n"); sys.exit(1)
                b[k] = byt
else:
    # Выключенный пользователь на такой сборке стал бы включённым — то есть
    # получил бы доступ. Его не заводим, а говорим почему.
    if en == "false":
        sys.stderr.write("%s: выключен, а эта сборка mtdd не умеет выключать — не заведён (обновите сборку: mtproxyl engine update main)\n" % lab)
        sys.exit(1)
    lost = [n for n, v in (("IP", pos(mi)), ("квота", pos(q)), ("срок", ex not in ("", "0")),
                            ("заметка", note), ("скорость", ":" in rt), ("рекл. тег", len(at) == 32)) if v]
    if lost:
        sys.stderr.write("%s: старая сборка mtdd не хранит — %s (обновите сборку: mtproxyl engine update main)\n" % (lab, ", ".join(lost)))
print(json.dumps(b, ensure_ascii=False))
PY
}

# Подкоманды 'mtproxyl secret …' для цели mtdd. Набор тот же, что у telemt.
handle_mtdd_user_command() {
    local subcmd="${1:-list}"; shift 2>/dev/null || true
    case "$subcmd" in
        add)       check_root; mtdd_user_add "${1:-}" "${2:-}" ;;
        remove)    check_root; mtdd_user_remove "${1:-}" ;;
        list)      if [ "${1:-}" = "--json" ]; then mtdd_users_list_json; else mtdd_users_list; fi ;;
        rotate)    check_root; mtdd_user_rotate "${1:-}" "${2:-}" ;;
        enable)    check_root; mtdd_user_toggle "${1:-}" enable ;;
        disable)   check_root; mtdd_user_toggle "${1:-}" disable ;;
        rename)    check_root; mtdd_user_rename "${1:-}" "${2:-}" ;;
        setlimits) check_root; local _l="${1:-}"; shift 2>/dev/null || true
                   mtdd_user_setlimits "$_l" "${1:-}" "${2:-}" "${3:-}" "${4:-}" ;;
        limits)    mtdd_user_show_limits "${1:-}" ;;
        adtag)     check_root; mtdd_user_adtag "${1:-}" "${2:-}" ;;
        devices)   mtdd_user_devices "${1:-}" ;;
        setdevices) check_root; mtdd_user_setdevices "${1:-}" "${2:-}" ;;
        note)      check_root; mtdd_user_note "$@" ;;
        setrate)   check_root; mtdd_user_setrate "${1:-}" "${2:-0}" "${3:-0}" ;;
        reset-quota) check_root; mtdd_user_reset_quota "${1:-}" ;;
        api-view)  secret_api_view_json true "${1:-}" ;;
        export)    check_root; mtdd_users_export "${1:--}" ;;
        import)    check_root; mtdd_users_import "${1:-}" ;;
        link|qr)
            local _link; _link=$(mtdd_user_link "${1:-}") || { log_error "Пользователь '${1:-}' не найден у mtdd"; return 1; }
            _echo_links "$_link"
            echo "" ;;
        clone)     log_error "Клонирование недоступно в реаниматоре"; return 1 ;;
        *)
            echo -e "  ${BOLD}Пользователи mtdd (реаниматор):${NC}"
            echo -e "  ${DIM}Хранит сам mtdd, правки идут через его API и применяются сразу${NC}"
            echo ""
            echo -e "    ${GREEN}secret add${NC} <метка> [ключ]  Добавить"
            echo -e "    ${GREEN}secret remove${NC} <метка>      Удалить"
            echo -e "    ${GREEN}secret list${NC}                Список"
            echo -e "    ${GREEN}secret rotate${NC} <метка> [ключ] Обновить ключ"
            echo -e "    ${GREEN}secret enable|disable${NC} <метка>"
            echo -e "    ${GREEN}secret rename${NC} <из> <в>     Переименовать"
            echo -e "    ${GREEN}secret limits${NC} [метка]      Лимиты"
            echo -e "    ${GREEN}secret setlimits${NC} <метка> <соед> <ip> <квота> [срок]"
            echo -e "    ${GREEN}secret setrate${NC} <метка> <вверх> <вниз>  бит/с (10M, 512k, 0 — без)"
            echo -e "    ${GREEN}secret setdevices${NC} <метка> <N|0>  Лимит устройств"
            echo -e "    ${GREEN}secret devices${NC} <метка>     Устройства пользователя"
            echo -e "    ${GREEN}secret adtag${NC} <метка> <32hex|remove>  Свой рекламный тег"
            echo -e "    ${GREEN}secret note${NC} <метка> [текст|-]"
            echo -e "    ${GREEN}secret reset-quota${NC} <метка>"
            echo -e "    ${GREEN}secret link${NC} <метка>"
            echo -e "    ${GREEN}secret export${NC} [файл|-] · ${GREEN}secret import${NC} <файл|->" ;;
    esac
}

# ── tune для mtdd ──────────────────────────────────────────────
# Старое имя «Экспертных параметров mtdd» (lib/mtdd_expert.sh): тот же
# каталог, умолчания и проверки. Список DC можно и в прежнем виде [1,2].
mtdd_handle_tune() {
    local _sub="${1:-list}"; shift 2>/dev/null || true
    case "$_sub" in
        list) mtdd_expert_show ;;
        get)
            [ -n "${1:-}" ] || { mtdd_expert_show; return; }
            local _v; _v=$(mtdd_cfg_get "$1")
            [ -n "$_v" ] && echo "  ${1} = ${_v}" || echo -e "  ${DIM}${1}: по умолчанию${NC}" ;;
        set)
            check_root
            local _k="${1:-}" _v="${2:-}"
            [ -n "$_k" ] && [ -n "$_v" ] || { log_error "Использование: tune set <параметр> <значение>"; return 1; }
            [ "$_k" = direct_fallback_dcs ] && { _v="${_v#[}"; _v="${_v%]}"; }
            mtdd_expert_set "$_k" "$_v" ;;
        clear)
            check_root
            [ -n "${1:-}" ] || { log_error "Использование: tune clear <параметр>|all"; return 1; }
            mtdd_expert_clear "$1" ;;
        *) log_error "Использование: mtproxyl tune list|get|set|clear (или mtproxyl expert …)" ; return 1 ;;
    esac
}

# Правка конфига в редакторе: копия → редактор → проверка mtdd → замена.
# Неудачная проверка оставляет рабочий конфиг нетронутым, а правку — в копии.
mtdd_edit_config() {
    local _editor="$1" _tmp
    _tmp=$(_mktemp) || return 1
    cp "$DETECTED_CONFIG_PATH" "$_tmp" || return 1
    "$_editor" "$_tmp"
    if cmp -s "$_tmp" "$DETECTED_CONFIG_PATH"; then
        log_info "Изменений нет — перезапуск не требуется"
        rm -f "$_tmp"; return 0
    fi
    if ! mtdd_config_write_file "$_tmp"; then
        local _keep; _keep="${BACKUP_DIR}/mtdd-config.rejected-$(date +%Y%m%d-%H%M%S).json"
        mkdir -p "$BACKUP_DIR"; cp "$_tmp" "$_keep" 2>/dev/null && chmod 600 "$_keep"
        log_warn "Рабочий конфиг не изменён. Ваша правка сохранена: ${_keep}"
        rm -f "$_tmp"; return 1
    fi
    rm -f "$_tmp"
    log_success "Конфиг mtdd изменён"
    mtdd_running || { log_info "mtdd не запущен — изменения применятся при запуске"; return 0; }
    local _r; read_line _r "  ${BOLD}Перезапустить mtdd, чтобы применить изменения? [Y/n]:${NC} "
    [[ "$_r" =~ ^[nN] ]] && { log_info "Перезапуск отложен"; return 0; }
    mtdd_restart && mtdd_wait_api 15 && log_success "mtdd перезапущен и отвечает" \
        || log_error "mtdd не поднялся — откатить: mtproxyl target-config write < ${TARGET_CONFIG_BACKUP}"
}

# ── Selfmask ───────────────────────────────────────────────────
# Тот же смысл, что [censorship] telemt: неаутентифицированный ClientHello
# mtdd отправляет на fallback_host:fallback_port (заглушку на хосте), если
# fallback_port задан. unknown_sni_action у mtdd нет — чужой SNI тоже уходит
# в fallback. Снимок хранит прежние значения; пусто — ключа не было, и при
# откате он снимается (у mtdd «нет ключа» — это его значение по умолчанию).
# Снимок делается один раз: повторное применение (другой домен) записало бы в
# «прежние» значения самого Selfmask. masking лежит в SELFMASK_PREV_MASKING_ENABLED —
# файл настроек у каждого режима свой, в Reanimator эта переменная свободна.
mtdd_selfmask_snapshot() {
    [ "${SELFMASK_PREV_SAVED:-false}" = "true" ] && return 0
    SELFMASK_PREV_DOMAIN=$(mtdd_cfg_get tls_domain)
    SELFMASK_PREV_MASKING_ENABLED=$(mtdd_cfg_get masking)
    SELFMASK_PREV_MASK_HOST=$(mtdd_cfg_get fallback_host)
    SELFMASK_PREV_MASK_PORT=$(mtdd_cfg_get fallback_port)
    SELFMASK_PREV_UNKNOWN_SNI=""
    SELFMASK_PREV_PUBLIC_HOST=$(mtdd_cfg_get public_host)
    SELFMASK_PREV_SAVED="true"
    return 0
}

_mtdd_restore_pair() {
    local _k="$1" _v="$2"
    if [ -z "$_v" ]; then
        printf '%s=@unset\n' "$_k"
    elif [[ "$_v" =~ ^([0-9]+|true|false)$ ]]; then
        printf '%s=%s\n' "$_k" "$_v"
    else
        printf '%s=%s\n' "$_k" "$(_mtdd_json_str "$_v")"
    fi
}

mtdd_selfmask_restore() {
    local -a _pairs=()
    # tls_domain у mtdd обязателен: без прежнего значения оставляем текущий.
    [ -n "${SELFMASK_PREV_DOMAIN:-}" ] && _pairs+=("$(_mtdd_restore_pair tls_domain "$SELFMASK_PREV_DOMAIN")")
    _pairs+=("$(_mtdd_restore_pair fallback_host "${SELFMASK_PREV_MASK_HOST:-}")")
    _pairs+=("$(_mtdd_restore_pair fallback_port "${SELFMASK_PREV_MASK_PORT:-}")")
    _pairs+=("$(_mtdd_restore_pair public_host "${SELFMASK_PREV_PUBLIC_HOST:-}")")
    _pairs+=("$(_mtdd_restore_pair masking "${SELFMASK_PREV_MASKING_ENABLED:-}")")
    local _ok=true
    mtdd_config_set "${_pairs[@]}" || _ok=false
    SELFMASK_PREV_SAVED="false"
    SELFMASK_PREV_DOMAIN=""; SELFMASK_PREV_MASK_HOST=""; SELFMASK_PREV_MASK_PORT=""
    SELFMASK_PREV_UNKNOWN_SNI=""; SELFMASK_PREV_PUBLIC_HOST=""; SELFMASK_PREV_MASKING_ENABLED=""
    if [ "$_ok" = true ]; then
        log_success "Конфиг mtdd возвращён к состоянию до Selfmask"
        return 0
    fi
    log_warn "Не удалось вернуть прежние параметры — проверьте tls_domain/fallback_* в ${DETECTED_CONFIG_PATH}"
    return 1
}

mtdd_selfmask_apply() {
    local _old_domain; _old_domain=$(mtdd_cfg_get tls_domain)
    echo ""
    echo -e "  ${BOLD}Нужно применить в конфиге mtdd (${DETECTED_CONFIG_PATH:-—}):${NC}"
    echo -e "    \"tls_domain\": \"${SELFMASK_DOMAIN}\"${_old_domain:+  ${DIM}(было: ${_old_domain})${NC}}"
    echo -e "    \"masking\": true"
    echo -e "    \"fallback_host\": \"127.0.0.1\""
    echo -e "    \"fallback_port\": ${SELFMASK_NGINX_BACKEND_PORT}"
    echo -e "    \"public_host\": \"${SELFMASK_DOMAIN}\"  ${DIM}(иначе ссылки будут с IP, а не с доменом)${NC}"
    echo ""
    if [ -n "$_old_domain" ] && [ "$_old_domain" != "${SELFMASK_DOMAIN}" ]; then
        log_warn "Смена SNI-домена меняет FakeTLS-ссылки — старые ee-ссылки перестанут работать"
        echo ""
    fi
    [ -n "${DETECTED_CONFIG_PATH:-}" ] && [ -f "${DETECTED_CONFIG_PATH}" ] || {
        log_warn "Конфиг mtdd не найден — примените параметры выше вручную и перезапустите mtdd"
        return 1
    }
    local _yn; read_line _yn "  ${BOLD}Применить в ${DETECTED_CONFIG_PATH} и перезапустить mtdd? [Y/n]:${NC} "
    [[ "$_yn" =~ ^[nN] ]] && { log_info "Пропущено — примените параметры вручную и перезапустите mtdd"; return 0; }

    # Снимок уже был (повторное применение) — при сбое он остаётся как есть.
    local _had_snap="${SELFMASK_PREV_SAVED:-false}"
    mtdd_selfmask_snapshot
    if mtdd_config_set "tls_domain=$(_mtdd_json_str "$SELFMASK_DOMAIN")" "masking=true" \
        "fallback_host=\"127.0.0.1\"" "fallback_port=${SELFMASK_NGINX_BACKEND_PORT}" \
        "public_host=$(_mtdd_json_str "$SELFMASK_DOMAIN")"; then
        log_success "Параметры selfmask применены в конфиге mtdd"
    else
        [ "$_had_snap" = "true" ] || SELFMASK_PREV_SAVED="false"
        log_warn "mtdd не принял параметры selfmask — конфиг не изменён"
        return 1
    fi
    if mtdd_running; then
        mtdd_restart
        mtdd_wait_api 15 || log_warn "mtdd пока не отвечает — проверьте: journalctl -u ${MTDD_UNIT} -n 20"
    else
        log_info "mtdd не запущен — запустите его, чтобы изменения вступили в силу"
        return 0
    fi
    _SELFMASK_LINKS_PENDING="true"
}

# ── Версия mtdd: каналы main/dev ───────────────────────────────
# main — нумерованные релизы vX.Y.Z, свежий всегда releases/latest
# (channel-main больше не обновляется). dev — один пререлиз channel-dev,
# CI перезаливает в него бинарник; дата релиза при этом не меняется, поэтому
# показываем дату самого файла (updated_at ассета). Сборку на диске узнаём
# по sha256: у старых сборок --version одинаков.
MTDD_ASSET="mtdd-linux-x86_64"
MTDD_PREV_BIN="${MTDD_ENGINE_DIR}/mtdd.prev"
MTDD_PREV_LABEL="${MTDD_ENGINE_DIR}/mtdd.prev.label"

# Строки «канал|дата ISO|размер|url бинарника|url SHA256SUMS|версия» для
# main и dev. Версия: «1.0.0» из тега main, «dev-<sha>» из описания channel-dev.
# Ответ GitHub кэшируется на 10 минут: карточка движка в панели открывает
# его дважды, а без токена у API GitHub 60 запросов в час на адрес.
# Обновление движка берёт свежий (MTDD_CHANNELS_FRESH=1).
mtdd_channels() {
    local _cache="${INSTALL_DIR:-/opt/mtproxyl}/cache/mtdd_channels.v4" _rows
    if [ "${MTDD_CHANNELS_FRESH:-0}" != 1 ] && [ -s "$_cache" ] \
        && [ $(( $(date +%s) - $(stat -c %Y "$_cache" 2>/dev/null || echo 0) )) -lt 600 ]; then
        cat "$_cache"; return 0
    fi
    _rows=$(_mtdd_channels_fetch)
    if [ -n "$_rows" ]; then
        { mkdir -p "${_cache%/*}" && printf '%s\n' "$_rows" > "${_cache}.tmp" && mv -f "${_cache}.tmp" "$_cache"; } 2>/dev/null || rm -f "${_cache}.tmp" 2>/dev/null
        printf '%s\n' "$_rows"
    fi
}

_mtdd_valid_version() { [[ "$1" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+(-mtproxyl\.[0-9]+)?$ ]]; }

_mtdd_channels_fetch() {
    python3 -I - "$MTDD_REPO" "$MTDD_ASSET" "${1:-all}" <<'PY'
import json, re, sys, urllib.request
repo, asset = sys.argv[1:3]
want = sys.argv[3] if len(sys.argv) > 3 else "all"
api = "https://api.github.com/repos/%s/releases/" % repo
pattern = r"v?([0-9]+\.[0-9]+\.[0-9]+(?:-mtproxyl\.[0-9]+)?)"
def fetch(url):
    req = urllib.request.Request(url, headers={"Accept":"application/vnd.github+json", "User-Agent":"mtproxyl"})
    with urllib.request.urlopen(req, timeout=10) as r:
        return json.load(r)
def row(tag, rel, version):
    if rel.get("draft"):
        return
    bins = {a.get("name"):a for a in rel.get("assets") or []}
    b, sums = bins.get(asset), bins.get("SHA256SUMS")
    if b and sums:
        print("%s|%s|%s|%s|%s|%s" % (tag, b.get("updated_at") or "", b.get("size") or 0,
            b.get("browser_download_url") or "", sums.get("browser_download_url") or "", version))
def pinned(version):
    if "-mtproxyl." in version and repo == "ugDeDe/mtdd":
        url="https://api.github.com/repos/Liafanx/MTProxyL/releases/tags/mtdd-"+version
    else:
        url=api+"tags/v"+version
    rel=fetch(url)
    expected="mtdd-"+version if "Liafanx/MTProxyL" in url else "v"+version
    if rel.get("tag_name") != expected:
        raise ValueError("unexpected release tag")
    row(version, rel, version)
if want != "all":
    match=re.fullmatch(pattern, want)
    if match:
        try:pinned(match[1])
        except Exception:pass
else:
    fixed=None
    for channel, url in (("main",api+"latest"),("dev",api+"tags/channel-dev")):
        try:
            rel=fetch(url)
            if channel == "main":
                version=re.sub(r"^v", "", rel.get("tag_name") or "")
                if repo == "ugDeDe/mtdd" and version in ("1.0.0","1.0.1"):
                    rel=fetch("https://api.github.com/repos/Liafanx/MTProxyL/releases/tags/mtdd-1.0.1-mtproxyl.1")
                    version="1.0.1-mtproxyl.1"
                    fixed=rel
            else:
                match=re.search(r"build:\s*([^\s(]+)",rel.get("body") or "")
                version=match[1].rstrip(".") if match else ""
            if not re.fullmatch(r"[0-9A-Za-z._-]{1,40}",version):version=""
            row(channel,rel,version)
        except Exception:continue
    if fixed:row("1.0.1-mtproxyl.1",fixed,"1.0.1-mtproxyl.1")
    for page in range(1,11):
        try:releases=fetch(api.rstrip("/")+"?per_page=100&page="+str(page))
        except Exception:break
        if not isinstance(releases,list):break
        for rel in releases:
            match=re.fullmatch(pattern,rel.get("tag_name") or "")
            if match and not rel.get("prerelease"):row(match[1],rel,match[1])
        if len(releases)<100:break
PY
}

# «29.10.2026» из ISO-времени.
_mtdd_date_ru() {
    local _d="${1%%T*}"
    [[ "$_d" =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})$ ]] || { echo "${1:-—}"; return; }
    echo "${BASH_REMATCH[3]}.${BASH_REMATCH[2]}.${BASH_REMATCH[1]}"
}

_mtdd_days_between() {
    local _a _b
    _a=$(date -d "$1" +%s 2>/dev/null) || return 1
    _b=$(date -d "$2" +%s 2>/dev/null) || return 1
    echo $(( (_b - _a) / 86400 ))
}

# Список каналов для человека, с пометками. Номер строки = номер выбора.
mtdd_print_channels() {
    local _rows="$1" _main_date _dev_date _n=0 _ch _date _size _u _s _ver _note
    _main_date=$(awk -F'|' '$1 == "main" { print $2 }' <<< "$_rows")
    _dev_date=$(awk -F'|' '$1 == "dev" { print $2 }' <<< "$_rows")
    while IFS='|' read -r _ch _date _size _u _s _ver; do
        [ -n "$_ch" ] || continue
        _n=$((_n + 1))
        _note=""
        if [ "$_ch" = "main" ]; then
            _note="основной"
        elif [ "$_ch" = dev ]; then
            _note="тестовый"
            if [ -n "$_main_date" ] && [ -n "$_dev_date" ]; then
                local _dd; _dd=$(_mtdd_days_between "$_main_date" "$_dev_date" 2>/dev/null)
                [ -n "$_dd" ] && [ "$_dd" -gt 0 ] && _note+=", свежее main на ${_dd} дн."
            fi
        fi
        [ -n "$_note" ] || _note="опубликованная версия"
        printf "  ${DIM}[%d]${NC} ${BOLD}%-5s${NC} %-14s бинарник от %s  %s МБ  ${DIM}(%s)${NC}\n" \
            "$_n" "$_ch" "${_ver:-}" "$(_mtdd_date_ru "$_date")" "$(awk -v b="$_size" 'BEGIN{printf "%.1f", b/1048576}')" "$_note"
    done <<< "$_rows"
}

# Интерактивный выбор канала. По умолчанию main. Печатает канал в stdout.
mtdd_pick_channel() {
    local _rows; _rows=$(mtdd_channels)
    if [ -z "$_rows" ]; then
        log_warn "GitHub не ответил — даты сборок неизвестны" >&2
        _rows=$'main||0||\ndev||0||'
    fi
    {
        echo ""
        echo -e "  ${BOLD}Версия mtdd (main — последняя стабильная)${NC}"
        mtdd_print_channels "$_rows"
    } >&2
    local _c; read_line _c "  ${BOLD}Выбор [main — последняя]:${NC} " >&2
    [ -n "$_c" ] || { echo main; return 0; }
    if [[ "${_c:-1}" =~ ^[0-9]+$ ]]; then
        local _picked; _picked=$(awk -F'|' -v n="${_c:-1}" 'NR == n {print $1}' <<< "$_rows")
        [ -n "$_picked" ] || { log_error "Нет такой версии" >&2; return 1; }
        echo "$_picked"
    elif [ "$_c" = main ] || [ "$_c" = dev ] || _mtdd_valid_version "$_c"; then
        echo "${_c#v}"
    else
        log_error "Укажите номер строки, main, dev или версию" >&2; return 1
    fi
}

_mtdd_sha() { sha256sum "$1" 2>/dev/null | awk '{print $1}'; }

# Какая сборка стоит: «main от 29.10.2026», если sha совпал с каналом.
mtdd_build_label() {
    local _bin="${1:-$(mtdd_bin)}" _sha _rows _ch _date _size _u _s _ver _sums
    [ -x "$_bin" ] || { echo "не установлен"; return; }
    _sha=$(_mtdd_sha "$_bin")
    local _actual; _actual=$("$_bin" --version 2>/dev/null | sed -n "s/^mtdd //p" | head -n 1)
    _rows=$(mtdd_channels 2>/dev/null)
    while IFS='|' read -r _ch _date _size _u _s _ver; do
        [ -n "$_s" ] || continue
        [ "$_ver" = "$_actual" ] || continue
        _sums=$(curl -fsSL --max-time 10 "$_s" 2>/dev/null) || continue
        if grep -q "^${_sha}[[:space:]]" <<< "$_sums"; then
            if [ "$_ch" = "$_ver" ]; then echo "${_ver} от $(_mtdd_date_ru "$_date")"
            else echo "${_ch}${_ver:+ ${_ver}} от $(_mtdd_date_ru "$_date")"; fi
            return
        fi
    done <<< "$_rows"
    echo "сборка ${_sha:0:12}"
}

mtdd_engine_unsupported_reason() {
    mtdd_unit_exists || { echo "Нет службы ${MTDD_UNIT} — запустить новую сборку нечем"; return; }
    [ "$(uname -m)" = "x86_64" ] || { echo "Сборки mtdd есть только для x86_64"; return; }
    local _b; _b=$(mtdd_bin)
    [ -x "$_b" ] || { echo "Не найден бинарник mtdd: ${_b}"; return; }
    [ "$(od -An -tx1 -N4 "$_b" 2>/dev/null | tr -d ' \n')" = "7f454c46" ] || echo "ExecStart службы — не бинарник mtdd: ${_b}"
}

# mtdd поднялся: служба активна с тем же PID 5 секунд подряд и API отвечает.
_mtdd_healthy() {
    local _i _pid _last="" _stable=0
    for _i in $(seq 1 30); do
        sleep 1
        if mtdd_running; then
            _pid=$(systemctl show "$MTDD_UNIT" -p MainPID --value 2>/dev/null)
            if [ -n "$_pid" ] && [ "$_pid" != 0 ] && [ "$_pid" = "$_last" ]; then _stable=$((_stable + 1)); else _stable=0; fi
            _last="$_pid"
            [ "$_stable" -ge 5 ] && break
        else
            _stable=0; _last=""
        fi
    done
    [ "$_stable" -ge 5 ] && mtdd_wait_api 20
}

# Manager: вернуть конфиг, собранный под прежнюю сборку.
_mtdd_mgr_config_back() {
    mtdd_mgr_active || return 0
    [ -f "${MTDD_ENGINE_DIR}/config.cur" ] && mv -f "${MTDD_ENGINE_DIR}/config.cur" "$MTDD_MGR_CONFIG"
    return 0
}

_mtdd_place() {
    local _src="$1" _bin="$2"
    install -m 0755 "$_src" "${_bin}.mtproxyl-new" || return 1
    chown --reference="$_bin" "${_bin}.mtproxyl-new" 2>/dev/null || true
    chmod --reference="$_bin" "${_bin}.mtproxyl-new" 2>/dev/null || true
    mv -f "${_bin}.mtproxyl-new" "$_bin"
}

# Ставит файл вместо бинарника mtdd и перезапускает службу. Не поднялся —
# прежний возвращается на место; заменённый уходит в «предыдущую» только при успехе.
_mtdd_switch() {
    local _src="$1" _label="$2" _bin _cur_label
    _bin=$(mtdd_bin)
    _cur_label=$(mtdd_build_label "$_bin")
    # Проверка до замены: свежий бинарник должен принять текущий конфиг
    # (у разных сборок разный набор ключей, неизвестный ключ — ошибка).
    local _chk _mgr=false
    mtdd_mgr_active && _mgr=true
    mkdir -p "$MTDD_ENGINE_DIR" && chmod 700 "$MTDD_ENGINE_DIR"
    if [ "$_mgr" = true ]; then
        declare -F load_secrets >/dev/null && load_secrets
        declare -F load_upstreams >/dev/null && load_upstreams
        # Manager сам собирает конфиг — под набор ключей новой сборки (у main
        # нет метрик и квот). Прежний конфиг вернётся вместе с бинарником.
        cp -p "$MTDD_MGR_CONFIG" "${MTDD_ENGINE_DIR}/config.cur" 2>/dev/null || true
        if ! MTDD_MGR_CHECK_BIN="$_src" generate_mtdd_config; then
            rm -f "${MTDD_ENGINE_DIR}/config.cur"
            log_error "Сборка ${_label} не принимает конфиг mtdd"
            log_info "Неизвестный ей ключ задан через tune или media: mtproxyl tune clear <ключ> / mtproxyl media off"
            log_info "Рабочий бинарник не тронут"
            return 1
        fi
    elif ! _chk=$(MTDD_BIN="$_src" MTDD_CONFIG="$DETECTED_CONFIG_PATH" python3 -I -c "$(_mtdd_py_src)" cfg-check "$DETECTED_CONFIG_PATH" 2>&1); then
        log_error "Сборка ${_label} не принимает текущий конфиг mtdd: ${_chk}"
        log_info "Рабочий бинарник не тронут"
        return 1
    fi
    cp -f "$_bin" "${MTDD_ENGINE_DIR}/mtdd.cur" || { _mtdd_mgr_config_back; log_error "Не удалось сохранить текущий бинарник"; return 1; }
    _mtdd_place "$_src" "$_bin" || { rm -f "${MTDD_ENGINE_DIR}/mtdd.cur" "${_bin}.mtproxyl-new"; _mtdd_mgr_config_back; log_error "Не удалось заменить ${_bin}"; return 1; }
    log_info "Перезапуск ${MTDD_UNIT}..."
    systemctl restart "$MTDD_UNIT" >/dev/null 2>&1 || true
    if _mtdd_healthy; then
        mv -f "${MTDD_ENGINE_DIR}/mtdd.cur" "$MTDD_PREV_BIN"
        printf '%s\n' "$_cur_label" > "$MTDD_PREV_LABEL"
        rm -f "${MTDD_ENGINE_DIR}/config.cur"
        # Набор возможностей сборки мог смениться (выключенные, лимиты).
        [ "$_mgr" = true ] && { mtdd_mgr_sync_users || log_warn "Пользователи доставлены в mtdd не полностью"; }
        log_success "mtdd ${_label} работает: ${_bin}. Конфиг и пользователи не менялись"
        return 0
    fi
    log_error "mtdd ${_label} не поднялся — возвращаем прежнюю сборку (${_cur_label})"
    journalctl -u "$MTDD_UNIT" -n 5 --no-pager -o cat 2>/dev/null | sed 's/^/    /'
    _mtdd_place "${MTDD_ENGINE_DIR}/mtdd.cur" "$_bin" || true
    rm -f "${MTDD_ENGINE_DIR}/mtdd.cur"
    _mtdd_mgr_config_back
    systemctl restart "$MTDD_UNIT" >/dev/null 2>&1 || true
    if _mtdd_healthy; then log_info "Прежняя сборка снова работает"; else log_warn "Прежняя сборка тоже не поднялась — journalctl -u ${MTDD_UNIT} -n 50"; fi
    return 1
}

# Скачать свежий бинарник канала и сверить sha256 с SHA256SUMS релиза.
_mtdd_fetch_channel() {
    local _ch="$1" _dir="$2" _rows _row _url _sums
    case "$_ch" in
        ""|latest) _ch=main ;;
        main|dev) ;;
        *) _mtdd_valid_version "$_ch" || { log_error "Некорректная версия mtdd: ${_ch}"; return 1; }; _ch="${_ch#v}" ;;
    esac
    if [ "$_ch" = main ] || [ "$_ch" = dev ]; then
        _rows=$(MTDD_CHANNELS_FRESH=1 mtdd_channels) || true
    else
        _rows=$(_mtdd_channels_fetch "$_ch") || true
    fi
    _row=$(awk -F'|' -v c="$_ch" '$1 == c' <<< "$_rows")
    [ -n "$_row" ] || { log_error "Канал ${_ch}: сборка не найдена в релизах ${MTDD_REPO}"; return 1; }
    IFS='|' read -r _ _ _ _url _sums _ <<< "$_row"
    log_info "Скачивание mtdd (${_ch})..."
    curl -fsSL --max-time 120 -o "${_dir}/${MTDD_ASSET}" "$_url" || { log_error "Не удалось скачать бинарник"; return 1; }
    curl -fsSL --max-time 30 -o "${_dir}/SHA256SUMS" "$_sums" || { log_error "Не удалось скачать SHA256SUMS"; return 1; }
    ( cd "$_dir" && grep "  ${MTDD_ASSET}\$" SHA256SUMS | sha256sum -c --status - ) \
        || { log_error "sha256 бинарника не совпал с SHA256SUMS — файл не установлен"; return 1; }
    chmod 755 "${_dir}/${MTDD_ASSET}"
    "${_dir}/${MTDD_ASSET}" --version 2>/dev/null | grep -q '^mtdd ' \
        || { log_error "Скачанный mtdd не запускается на этом сервере"; return 1; }
    if _mtdd_valid_version "$_ch"; then
        local _actual; _actual=$("${_dir}/${MTDD_ASSET}" --version 2>/dev/null)
        [ "$_actual" = "mtdd $_ch" ] || { log_error "Версия скачанного mtdd не совпала с ${_ch}"; return 1; }
    fi
    MTDD_FETCH_DATE=$(awk -F'|' -v c="$_ch" '$1 == c { print $2 }' <<< "$_rows")
}

mtdd_engine_update() {
    local _ch="${1:-}" _reason
    _reason=$(mtdd_engine_unsupported_reason)
    [ -z "$_reason" ] || { log_error "$_reason"; return 1; }
    check_root
    case "$_ch" in
        ""|latest) _ch=main ;;
        main|dev) ;;
        *) _mtdd_valid_version "$_ch" || { log_error "Версия mtdd: latest, main, dev или X.Y.Z"; return 1; }; _ch="${_ch#v}" ;;
    esac
    local _tmpd _date _rc=0
    # Не в /tmp: там бывает noexec, а новую сборку запускают для проверки.
    mkdir -p "$MTDD_ENGINE_DIR" && chmod 700 "$MTDD_ENGINE_DIR" || return 1
    _tmpd=$(mktemp -d "${MTDD_ENGINE_DIR}/.dl.XXXXXX") || return 1
    MTDD_FETCH_DATE=""
    _mtdd_fetch_channel "$_ch" "$_tmpd" || { rm -rf "$_tmpd"; return 1; }
    _date="$MTDD_FETCH_DATE"
    if [ "$(_mtdd_sha "${_tmpd}/${MTDD_ASSET}")" = "$(_mtdd_sha "$(mtdd_bin)")" ]; then
        log_info "Уже стоит свежая сборка ${_ch} от $(_mtdd_date_ru "$_date")"
        rm -rf "$_tmpd"; echo "$_ch" > "$MTDD_CHANNEL_FILE" 2>/dev/null; return 0
    fi
    _mtdd_switch "${_tmpd}/${MTDD_ASSET}" "${_ch} от $(_mtdd_date_ru "$_date")" || _rc=$?
    [ $_rc -eq 0 ] && echo "$_ch" > "$MTDD_CHANNEL_FILE" 2>/dev/null
    rm -rf "$_tmpd"
    return $_rc
}

mtdd_engine_rollback() {
    local _want="${1:-}" _reason
    _reason=$(mtdd_engine_unsupported_reason)
    [ -z "$_reason" ] || { log_error "$_reason"; return 1; }
    check_root
    if [ -n "$_want" ] && [ "$_want" != --yes ]; then
        mtdd_engine_update "$_want"; return
    fi
    [ -x "$MTDD_PREV_BIN" ] || { log_error "Предыдущей сборки на диске нет — откатывать не к чему"; return 1; }
    local _prev; _prev=$(cat "$MTDD_PREV_LABEL" 2>/dev/null)
    if [ "$_want" != "--yes" ]; then
        echo ""
        echo -e "  ${BOLD}Текущая:${NC}    $(mtdd_build_label)"
        echo -e "  ${BOLD}Предыдущая:${NC} ${_prev:-неизвестна}"
        local _yn; read_line _yn "  ${BOLD}Откатиться? [y/N]:${NC} "
        [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }
    fi
    local _tmp _rc=0
    _tmp=$(mktemp "${MTDD_ENGINE_DIR}/.prev.XXXXXX") || return 1
    # mktemp создаёт 0600, cp права не меняет — проверка не смогла бы запустить копию.
    cp -f "$MTDD_PREV_BIN" "$_tmp" && chmod 755 "$_tmp" || { rm -f "$_tmp"; return 1; }
    _mtdd_switch "$_tmp" "${_prev:-предыдущая}" || _rc=$?
    rm -f "$_tmp"
    return $_rc
}

mtdd_engine_status() {
    local _reason; _reason=$(mtdd_engine_unsupported_reason)
    if mtdd_mgr_active; then
        echo -e "  ${BOLD}Движок mtdd${NC} ${DIM}(сменить на telemt: mtproxyl engine kind telemt)${NC}"
        echo -e "  ${DIM}Служба:${NC}      ${MTDD_UNIT}"
    else
        echo -e "  ${BOLD}Движок цели Reanimator: mtdd${NC}"
    fi
    [ -z "$_reason" ] || { echo -e "  ${DIM}${_reason}${NC}"; return 0; }
    echo -e "  ${DIM}Сборка:${NC}      $(mtdd_build_label)"
    echo -e "  ${DIM}Бинарник:${NC}    $(mtdd_bin)"
    echo -e "  ${DIM}Конфиг:${NC}      ${DETECTED_CONFIG_PATH:-—} ${DIM}(при смене сборки не меняется)${NC}"
    [ -x "$MTDD_PREV_BIN" ] && echo -e "  ${DIM}Для отката:${NC}  $(cat "$MTDD_PREV_LABEL" 2>/dev/null || echo предыдущая)"
    echo ""
    echo -e "  ${BOLD}Сборки в релизах:${NC}"
    mtdd_print_channels "$(mtdd_channels)"
}

# Документ для панели — та же форма, что target_engine_versions_json.
mtdd_engine_versions_json() {
    local _reason _bin="" _cur="" _rows _version=""
    _reason=$(mtdd_engine_unsupported_reason)
    if [ -z "$_reason" ]; then _bin=$(mtdd_bin); _cur=$(mtdd_build_label "$_bin"); fi
    [ -n "$_bin" ] && _version=$("$_bin" --version 2>/dev/null | sed -n "s/^mtdd //p" | head -n 1)
    printf '{"current_version":"%s",' "$(json_escape "$_version")"
    # Manager: свой движок, не цель — панель показывает службу и смену движка.
    local _backend=target _target=true
    mtdd_mgr_active && { _backend=mtdd; _target=false; }
    printf '"backend":"%s","engine_kind":"mtdd","target":%s,"service":"%s","supported":%s,"reason":"%s","bin_path":"%s","config_path":"%s","current":"%s","binary":true,"docker_available":false,"custom":false,"custom_url":"",' \
        "$_backend" "$_target" "$(json_escape "${MTDD_UNIT%.service}")" \
        "$([ -z "$_reason" ] && echo true || echo false)" "$(json_escape "$_reason")" \
        "$(json_escape "$_bin")" "$(json_escape "${DETECTED_CONFIG_PATH:-}")" "$(json_escape "$_cur")"
    printf '"local":['
    if [ -z "$_reason" ]; then
        printf '"%s"' "$(json_escape "$_cur")"
        [ -x "$MTDD_PREV_BIN" ] && printf ',"%s"' "$(json_escape "$(cat "$MTDD_PREV_LABEL" 2>/dev/null || echo previous)")"
    fi
    printf '],"releases":['
    local _f=1 _ch _date _size _u _s _ver
    if [ -z "$_reason" ]; then
        _rows=$(mtdd_channels 2>/dev/null)
        while IFS='|' read -r _ch _date _size _u _s _ver; do
            [ -n "$_ch" ] || continue
            [ $_f -eq 1 ] || printf ','
            _f=0
            printf '{"tag":"%s","name":"%s","date":"%s","version":"%s"}' "$_ch" \
                "$(case "$_ch" in main) echo "Последняя стабильная: ${_ver}" ;; dev) echo "dev ${_ver} — тестовый канал" ;; *) echo "mtdd ${_ver}" ;; esac)" "${_date%%T*}" "$_ver"
        done <<< "$_rows"
    fi
    printf ']}\n'
}

mtdd_handle_engine() {
    local _sub="${1:-status}"; shift 2>/dev/null || true
    case "$_sub" in
        status)   if [ "${1:-}" = "--json" ]; then mtdd_engine_versions_json; else mtdd_engine_status; fi ;;
        versions) mtdd_engine_versions_json ;;
        list)
            echo ""; draw_header "СБОРКИ MTDD"; echo ""
            local _rows; _rows=$(mtdd_channels)
            [ -n "$_rows" ] || { log_error "Не удалось получить список с GitHub"; return 1; }
            mtdd_print_channels "$_rows"
            echo -e "  ${DIM}Сейчас: $(mtdd_build_label)${NC}"
            echo "" ;;
        update)
            if [ -n "${1:-}" ]; then mtdd_engine_update "$1"; else local _pick; _pick=$(mtdd_pick_channel) || return 1; mtdd_engine_update "$_pick"; fi ;;
        rollback) mtdd_engine_rollback "${1:-}" ;;
        *) log_error "Для mtdd: mtproxyl engine status|list|update [latest|main|dev|X.Y.Z]|rollback [X.Y.Z]$(mtdd_mgr_active && echo '|kind telemt')"; return 1 ;;
    esac
}

# ── Установка и удаление mtdd официальным установщиком ─────────
# Установщик берётся из ветки того же канала, что и бинарник: так их версии
# совпадают. Запускаем с чистым окружением — наши INSTALL_DIR, VERSION и
# прочие имена ему ни к чему.
_mtdd_installer_url() { echo "https://raw.githubusercontent.com/${MTDD_REPO}/${1:-main}/install.sh"; }

_mtdd_fetch_installer() {
    local _ch="$1" _tmp
    _tmp=$(mktemp "${TMPDIR:-/tmp}/mtdd-install.XXXXXX") || return 1
    log_info "Загрузка установщика mtdd ($(_mtdd_installer_url "$_ch"))..." >&2
    if ! curl -fsSL --max-time 60 -o "$_tmp" "$(_mtdd_installer_url "$_ch")" || [ ! -s "$_tmp" ]; then
        rm -f "$_tmp"; log_error "Не удалось загрузить установщик mtdd"; return 1
    fi
    head -1 "$_tmp" | grep -q '^#!.*bash' || { rm -f "$_tmp"; log_error "Загруженный файл не похож на установщик mtdd"; return 1; }
    echo "$_tmp"
}

_mtdd_run_installer() {
    local _script="$1"; shift
    local _rc=0
    echo ""
    echo -e "  ${DIM}$(_repeat '─' 60)${NC}"
    env -i PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}" HOME="${HOME:-/root}" \
        TERM="${TERM:-xterm}" LANG="${LANG:-C.UTF-8}" USER=root LOGNAME=root \
        ${NO_COLOR:+NO_COLOR=1} bash "$_script" "$@" || _rc=$?
    echo -e "  ${DIM}$(_repeat '─' 60)${NC}"
    echo ""
    return $_rc
}

# install_original_mtdd [--channel main|dev] [--yes] [--no-tune] [-- аргументы установщика]
# Без аргументов установщика он сам спросит домен, ad-tag, порт, имя и адрес.
install_original_mtdd() {
    local _ch="" _yes=false _skip_tune=false
    local -a _args=()
    while [ $# -gt 0 ]; do
        case "$1" in
            --channel) _ch="${2:-}"; shift 2 ;;
            --yes)     _yes=true; shift ;;
            --no-tune) _skip_tune=true; shift ;;
            --)        shift; _args=("$@"); break ;;
            *)         log_error "Неизвестный аргумент: $1"; return 1 ;;
        esac
    done
    if [ "${MTPROXYL_MODE:-manager}" != "reanimator" ]; then
        log_error "Установка mtdd доступна только в режиме reanimator: mtproxyl mode reanimator"
        return 1
    fi
    check_root
    if mtdd_unit_exists; then
        log_info "mtdd уже установлен (${MTDD_UNIT}). Свежая сборка: mtproxyl engine update"
        return 0
    fi
    [ "$(uname -m)" = "x86_64" ] || { log_error "Сборки mtdd есть только для Linux x86_64, здесь $(uname -m)"; return 1; }
    command -v systemctl &>/dev/null || { log_error "mtdd ставится службой systemd, а systemd здесь нет"; return 1; }
    local _need
    for _need in curl python3 sha256sum; do
        command -v "$_need" &>/dev/null || { log_error "Установщику mtdd нужен ${_need}"; return 1; }
    done

    if [ "$_yes" != true ]; then
        draw_header "УСТАНОВКА MTDD"
        echo ""
        echo -e "  Будет запущен официальный установщик проекта mtdd (${MTDD_REPO})."
        echo -e "  ${DIM}Он спросит домен FakeTLS, рекламный тег (32 hex, по желанию),${NC}"
        echo -e "  ${DIM}порт, имя первого пользователя и публичный адрес; поставит${NC}"
        echo -e "  ${DIM}/usr/local/bin/mtdd, /etc/mtdd/config.json и службу ${MTDD_UNIT}${NC}"
        echo -e "  ${DIM}с API на 127.0.0.1:9090. Сетевой тюнинг предлагается отдельно [y/N].${NC}"
        echo ""
        echo -e "  ${DIM}У mtdd нет WEB Proxy и upstream-маршрутов (WARP, AWG, донор).${NC}"
        echo ""
    fi
    [ -n "$_ch" ] || { if [ "$_yes" = true ]; then _ch=main; else _ch=$(mtdd_pick_channel); fi; }
    case "$_ch" in latest) _ch=main ;; main|dev) ;; *) _mtdd_valid_version "$_ch" || { log_error "Версия mtdd: main, dev или X.Y.Z"; return 1; }; _ch="${_ch#v}" ;; esac
    if [ "$_yes" != true ]; then
        local _yn; read_line _yn "  ${BOLD}Запустить установщик mtdd (канал ${_ch})? [y/N]:${NC} "
        [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 1; }
    fi

    local _script _rc=0
    local _branch=main
    [ "$_ch" = dev ] && _branch=dev
    _script=$(_mtdd_fetch_installer "$_branch") || return 1
    if _mtdd_valid_version "$_ch"; then
        _args+=(--version "${_ch%%-mtproxyl.*}")
    fi
    _mtdd_installer_skip_network "$_script" || { rm -f "$_script"; return 1; }
    _mtdd_run_installer "$_script" --branch "$_branch" "${_args[@]}" || _rc=$?
    rm -f "$_script"
    [ "$_rc" -eq 0 ] || { log_warn "Установщик mtdd завершился с кодом ${_rc}"; return 1; }
    echo "$_ch" > "$MTDD_CHANNEL_FILE" 2>/dev/null || true

    log_info "Повторное обнаружение цели..."
    if ! run_target_detection || ! _target_is_mtdd; then
        log_warn "mtdd установлен, но цель не определилась — проверьте: systemctl status ${MTDD_UNIT}"
        save_detect_settings
        return 1
    fi
    save_detect_settings
    if [ "$_ch" = main ] || [[ "$_ch" == *-mtproxyl.* ]]; then
        mtdd_engine_update "$_ch" || return 1
    fi
    if [ "$_yes" != true ] && [ "$_skip_tune" != true ]; then
        mtdd_net_install_wizard || return 1
    fi
    if [ "$_yes" = true ]; then
        PROXY_PORT="${DETECTED_PORT:-$PROXY_PORT}"; save_settings
    else
        sync_port_from_target || true
    fi
    mtdd_wait_api 15 >/dev/null 2>&1 || log_warn "API mtdd пока не отвечает — $(mtdd_api_unavailable_reason)"
    return 0
}

# Удаление штатной командой mtdd: служба и бинарники; данные — по вопросу
# установщика (или сразу с --yes).
uninstall_original_mtdd() {
    if [ "${MTPROXYL_MODE:-manager}" != "reanimator" ]; then
        log_error "Удаление mtdd доступно только в режиме reanimator"
        return 1
    fi
    check_root
    mtdd_unit_exists || [ -x "$MTDD_BIN_DEFAULT" ] || { log_info "mtdd на сервере не найден"; return 0; }
    draw_header "УДАЛЕНИЕ MTDD"
    echo ""
    echo -e "  ${DIM}Штатная команда mtdd остановит службу и удалит бинарники;${NC}"
    echo -e "  ${DIM}конфиг, токен и пользователей она удалит только с подтверждением.${NC}"
    echo -e "  ${RED}Ссылки пользователей перестанут работать сразу.${NC}"
    echo ""
    local _yn; read_line _yn "  ${BOLD}Удалить mtdd? [y/N]:${NC} "
    [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 1; }
    local _ctl="/usr/local/bin/mtdd-ctl" _tmp="" _rc=0
    if [ ! -x "$_ctl" ]; then
        _tmp=$(_mtdd_fetch_installer "$(cat "$MTDD_CHANNEL_FILE" 2>/dev/null || echo main)") || return 1
        _ctl="$_tmp"
    fi
    mtdd_net_disable || { [ -z "$_tmp" ] || rm -f "$_tmp"; return 1; }
    _mtdd_run_installer "$_ctl" uninstall "$@" || _rc=$?
    [ -n "$_tmp" ] && rm -f "$_tmp"
    [ "$_rc" -eq 0 ] || { log_warn "Удаление mtdd завершилось с кодом ${_rc}"; return 1; }
    rm -rf "$MTDD_ENGINE_DIR" "$MTDD_CHANNEL_FILE"
    run_target_detection >/dev/null 2>&1 || { DETECTED_MODE="unknown"; DETECTED_CONFIG_PATH=""; }
    save_detect_settings
    log_success "mtdd удалён"
}

# Лимиты CPU и памяти службы mtdd — drop-in, сам юнит установщика не трогаем.
# Пустые PROXY_CPUS и PROXY_MEMORY снимают drop-in.
MTDD_LIMITS_DROPIN="/etc/systemd/system/${MTDD_UNIT}.d/mtproxyl-limits.conf"
mtdd_apply_limits() {
    local _q="" _mm="" _body=""
    _q=$(_binengine_cpu_quota 2>/dev/null) && _body+="CPUQuota=${_q}"$'\n'
    _mm=$(_binengine_memory_max 2>/dev/null) && _body+="MemoryMax=${_mm}"$'\n'
    if [ -z "$_body" ]; then
        [ -f "$MTDD_LIMITS_DROPIN" ] || return 0
        rm -f "$MTDD_LIMITS_DROPIN"
    else
        mkdir -p "$(dirname "$MTDD_LIMITS_DROPIN")"
        printf '# MTProxyL: лимиты службы mtdd\n[Service]\n%s' "$_body" > "$MTDD_LIMITS_DROPIN"
    fi
    systemctl daemon-reload 2>/dev/null || true
    mtdd_restart >/dev/null 2>&1 || true
    [ -n "$_body" ] && log_success "Лимиты mtdd:${_q:+ CPU ${_q}}${_mm:+, память ${_mm}}"
    return 0
}
