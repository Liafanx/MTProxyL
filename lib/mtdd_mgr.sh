#!/bin/bash
# MTProxyL — mtdd как движок режима Manager (ENGINE_KIND=mtdd).
#
# Как и с telemt, менеджер сам ставит прокси и владеет его настройками и
# пользователями: бинарник канала main/dev скачивается из оригинальной репы
# ugDeDe/mtdd (сверка sha256), служба, конфиг и токен API — свои. Официальный
# установщик mtdd здесь не запускается: он оставил бы рядом свой менеджер
# mtdd-ctl (второго хозяина пользователей) и свои правки sysctl.
#
# Источник истины по пользователям — secrets.conf. mtdd не перечитывает
# пользователей по SIGHUP (main.cpp), поэтому каждое изменение доносится
# синхронизацией через его API (mtdd_mgr_sync_users), без рестарта.
#
# Работу с API, правку JSON-конфига, смену сборки и медиа-лимиты делает
# адаптер из lib/mtdd.sh: mtdd_mgr_ctx указывает ему на свои пути.

MTDD_MGR_STANDARD="mtproxyl-mtdd"
MTDD_MGR_DIR="${INSTALL_DIR}/mtdd"
MTDD_MGR_STATE="${MTDD_MGR_DIR}/state"
MTDD_MGR_CONFIG="${MTDD_MGR_DIR}/config.json"
MTDD_MGR_ENV="${MTDD_MGR_DIR}/credentials.env"
# Свои ключи конфига mtdd («Тюнинг mtdd», медиа-лимиты): поверх того, что
# менеджер собирает из своих настроек.
MTDD_MGR_TUNE="${MTDD_MGR_DIR}/tune.json"

# Имя службы, бинарника и системного пользователя — одно: стандартно
# mtproxyl-mtdd или случайное — тогда оно лежит в MTDD_SERVICE_NAME.
mtdd_mgr_names() {
    local _n="$MTDD_MGR_STANDARD"
    [ -n "${MTDD_SERVICE_NAME:-}" ] && _n="$MTDD_SERVICE_NAME"
    MTDD_MGR_SERVICE="$_n"
    MTDD_MGR_USER="$_n"
    MTDD_MGR_BIN="${MTDD_MGR_DIR}/${_n}"
    MTDD_MGR_UNIT_FILE="/etc/systemd/system/${_n}.service"
}
mtdd_mgr_names

# Указать адаптеру lib/mtdd.sh на mtdd менеджера. Зовётся после загрузки
# настроек и обнаружения цели (оно бы вернуло путь цели реаниматора).
mtdd_mgr_ctx() {
    if ! mtdd_mgr_active; then
        # Вернуть адаптеру цель Reanimator: иначе детект после ухода из
        # Manager+mtdd нашёл бы mtdd самого менеджера.
        if [ "${_MTDD_MGR_CTX_ON:-false}" = true ]; then
            MTDD_UNIT="$_MTDD_S1_UNIT"; MTDD_BIN_DEFAULT="$_MTDD_S1_BIN"
            MTDD_CONFIG_DEFAULT="$_MTDD_S1_CONFIG"; MTDD_ENV_DEFAULT="$_MTDD_S1_ENV"
            MTDD_ENGINE_DIR="$_MTDD_S1_ENGINE_DIR"
            MTDD_PREV_BIN="${MTDD_ENGINE_DIR}/mtdd.prev"; MTDD_PREV_LABEL="${MTDD_ENGINE_DIR}/mtdd.prev.label"
            _MTDD_MGR_CTX_ON=false
        fi
        [ "${DETECTED_CONFIG_PATH:-}" = "$MTDD_MGR_CONFIG" ] && DETECTED_CONFIG_PATH=""
        return 0
    fi
    if [ "${_MTDD_MGR_CTX_ON:-false}" != true ]; then
        _MTDD_S1_UNIT="$MTDD_UNIT"; _MTDD_S1_BIN="$MTDD_BIN_DEFAULT"
        _MTDD_S1_CONFIG="$MTDD_CONFIG_DEFAULT"; _MTDD_S1_ENV="$MTDD_ENV_DEFAULT"
        _MTDD_S1_ENGINE_DIR="$MTDD_ENGINE_DIR"
        _MTDD_MGR_CTX_ON=true
    fi
    mtdd_mgr_names
    MTDD_UNIT="${MTDD_MGR_SERVICE}.service"
    MTDD_BIN_DEFAULT="$MTDD_MGR_BIN"
    MTDD_CONFIG_DEFAULT="$MTDD_MGR_CONFIG"
    MTDD_ENV_DEFAULT="$MTDD_MGR_ENV"
    MTDD_ENGINE_DIR="${MTDD_MGR_DIR}/prev"
    MTDD_PREV_BIN="${MTDD_ENGINE_DIR}/mtdd.prev"
    MTDD_PREV_LABEL="${MTDD_ENGINE_DIR}/mtdd.prev.label"
    DETECTED_CONFIG_PATH="$MTDD_MGR_CONFIG"
    return 0
}

# Почему mtdd здесь не поставить. Пусто — можно.
mtdd_mgr_unsupported_reason() {
    [ "$(uname -m)" = "x86_64" ] || { echo "сборки mtdd есть только для Linux x86_64, здесь $(uname -m)"; return; }
    command -v systemctl >/dev/null 2>&1 || { echo "mtdd работает службой systemd, а её здесь нет"; return; }
    command -v python3 >/dev/null 2>&1 || { echo "нужен python3"; return; }
    command -v useradd >/dev/null 2>&1 || echo "нужен useradd (пакет passwd)"
}

# ── Каталоги, пользователь, токен ─────────────────────────────
# Каталог движка 0750 root:<служба>: служба читает конфиг и бинарник, но не
# пишет туда. Состояние (users.json, квоты) — 0700 самой службы: mtdd требует
# именно так (UserStore::open).
_mtdd_mgr_prepare_dirs() {
    if ! getent passwd "$MTDD_MGR_USER" >/dev/null 2>&1; then
        useradd --system --user-group --home-dir "$MTDD_MGR_STATE" --shell /usr/sbin/nologin "$MTDD_MGR_USER" \
            || { log_error "Не удалось создать системного пользователя ${MTDD_MGR_USER}"; return 1; }
    fi
    install -d -m 0750 -o root -g "$MTDD_MGR_USER" "$MTDD_MGR_DIR" || return 1
    install -d -m 0700 -o "$MTDD_MGR_USER" -g "$MTDD_MGR_USER" "$MTDD_MGR_STATE" || return 1
    # После смены имени службы users.json остался бы у прежнего пользователя.
    chown -R "$MTDD_MGR_USER:$MTDD_MGR_USER" "$MTDD_MGR_STATE" 2>/dev/null || true
    if [ ! -s "$MTDD_MGR_ENV" ]; then
        local _tok; _tok=$(od -An -tx1 -N32 /dev/urandom | tr -d ' \n')
        [ ${#_tok} -eq 64 ] || { log_error "Не удалось сгенерировать токен API mtdd"; return 1; }
        ( umask 077; printf 'MTDD_API_TOKEN=%s\n' "$_tok" > "$MTDD_MGR_ENV" ) || return 1
    fi
    # systemd читает EnvironmentFile сам, до смены пользователя: файл — только root.
    chown root:root "$MTDD_MGR_ENV" 2>/dev/null; chmod 600 "$MTDD_MGR_ENV"
}

# ── Конфиг ─────────────────────────────────────────────────────
# Ключи, которые собирает менеджер из своих настроек. В tune.json их не
# пускаем: иначе «Тюнинг mtdd» спорил бы с портом, доменом, маскировкой.
MTDD_MGR_MANAGED_KEYS="own_tls proxy_host proxy_port public_host public_port control_host control_port allow_remote_control api_token_env api_read_token_env metrics_host metrics_port metrics_token_env tls_domain ad_tag users_path usage_state_path unique_ip_stats_path masking fallback_host fallback_port me_config_path me_secret_path proxy_protocol proxy_protocol_allow upstreams masking_scope me_nat_ip"

# Ключи, без которых сборка всё равно работает: старый main их не знает.
MTDD_MGR_OPTIONAL_KEYS="usage_state_path metrics_host metrics_port unique_ip_stats_path"

_mtdd_mgr_is_managed_key() {
    case " ${MTDD_MGR_MANAGED_KEYS} " in *" $1 "*) return 0 ;; esac
    return 1
}

# Маршруты из upstreams.conf строками «имя|тип|адрес|логин|пароль|вес|интерфейс|вкл|области».
# Донор, WARP (вариант C) и upstream-меню пишут туда же, что и для telemt.
_mtdd_mgr_upstream_rows() {
    if declare -F load_upstreams >/dev/null && [ "${#UPSTREAM_NAMES[@]}" -eq 0 ]; then
        load_upstreams 2>/dev/null || true
    fi
    local _i
    for _i in "${!UPSTREAM_NAMES[@]}"; do
        printf '%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${UPSTREAM_NAMES[$_i]}" "${UPSTREAM_TYPES[$_i]}" \
            "${UPSTREAM_ADDRS[$_i]:-}" "${UPSTREAM_USERS[$_i]:-}" "${UPSTREAM_PASSES[$_i]:-}" \
            "${UPSTREAM_WEIGHTS[$_i]:-10}" "${UPSTREAM_IFACES[$_i]:-}" "${UPSTREAM_ENABLED[$_i]:-true}" \
            "${UPSTREAM_SCOPES[$_i]:-}"
    done
}

# «direct|nat_ip»: direct=1 — ME невозможен (WARP или AWG с выключенным ME),
# все DC идут маршрутом Direct; nat_ip — внешний адрес выхода AWG для ME.
_mtdd_mgr_route_state() {
    local _direct=0 _awg=""
    [ "${WARP_ENABLED:-false}" = true ] && _direct=1
    [ "${VLESS_ENABLED:-false}" = true ] && [ "${VLESS_DANTE_PORT:-0}" = 0 ] && _direct=1
    if declare -F awg_load >/dev/null && [ -f "$(_awg_state_file 2>/dev/null)" ]; then
        _awg=$(awg_load 2>/dev/null; echo "${AWG_ENABLED}|${AWG_ME_MODE}|${AWG_EGRESS_IP}|${AWG_ME_DISABLED}")
    fi
    local _en _mode _ip _dis
    IFS='|' read -r _en _mode _ip _dis <<< "$_awg"
    [ "$_en" = true ] && [ "$_dis" = manager ] && _direct=1
    [ "$_en" = true ] && [ "$_mode" = natip ] || _ip=""
    echo "${_direct}|${_ip}"
}

# Кандидат конфига → файл $1. Второй аргумент 0 — без usage_state_path:
# сборка до квот (старый main) такой ключ не знает и не стартует.
_mtdd_mgr_render() {
    local _out="$1" _usage="${2:-1}" _pub="" _fb_host="" _fb_port=""
    local _web_json='{}' _web_split=false _web_direct=false _web_tls_dir="" _web_decoy_port="" _web_fallback_port=""
    if [ "${WEB_ENABLED:-false}" = true ]; then
        _web_json=$(mtdd_web_defaults_json) || return 1
        web_layout_is_split && _web_split=true
        if mtdd_web_direct_active; then
            mtdd_web_direct_validate || return 1
            _web_direct=true
            _web_tls_dir=$(mtdd_web_direct_tls_dir)
            _web_decoy_port=$(mtdd_web_direct_decoy_port)
            if [ "${SELFMASK_ENABLED:-false}" = true ] && [ "${SELFMASK_DOMAIN:-}" = "${PROXY_DOMAIN:-}" ]; then
                _web_fallback_port="${WEB_TLS_PORT:-15444}"
            fi
        fi
    fi
    # Адрес в ссылках mtdd. Без CUSTOM_IP — прежний из конфига: иначе каждая
    # правка пользователя ходила бы в сеть, а сменившийся ответ давал бы
    # перезапуск. Заново спрашиваем при запуске (MTDD_MGR_REFRESH_IP=1).
    _pub=$(proxy_public_host 2>/dev/null) || _pub=""
    if [ -z "$_pub" ] && [ "${MTDD_MGR_REFRESH_IP:-0}" != 1 ] && [ -f "$MTDD_MGR_CONFIG" ]; then
        _pub=$(jq -r '.public_host // empty' "$MTDD_MGR_CONFIG" 2>/dev/null)
    fi
    [ -n "$_pub" ] || _pub=$(get_public_ip 2>/dev/null) || _pub=""
    case "$_pub" in *:*) _pub="" ;; esac
    # telemt маскирует на mask_host:mask_port (по умолчанию — сам домен:443).
    # У mtdd то же по умолчанию (fallback_port 0 — реальный сервер SNI);
    # свой адрес (Selfmask, свой сайт) пинуется через fallback_host/port.
    local _dom="${PROXY_DOMAIN:-cloudflare.com}"
    if [ -n "${MASKING_HOST:-}" ] && { [ "$MASKING_HOST" != "$_dom" ] || [ "${MASKING_PORT:-443}" != 443 ]; }; then
        _fb_host="$MASKING_HOST"; _fb_port="${MASKING_PORT:-443}"
    fi
    local _own_dir=""
    if [ "${MTDD_OWN_TLS:-false}" = true ] && mtdd_own_tls_active; then
        if [ "${WEB_ENABLED:-false}" = true ] && [ "$_web_direct" != true ]; then
            log_error "Сначала отключите Selfmask own_tls или включите прямой WEB"; return 1
        fi
        _own_dir="$MTDD_MGR_DIR/own-tls/current"
    fi
    local _mg_bind="${PROXY_BIND_IP:-0.0.0.0}"
    local _mtdd_pub_scope=public
    if [ "${WEB_ENABLED:-false}" = true ] && [ "$_web_direct" != true ] && { [ "$_web_split" != true ] || [ "${PROXY_MODE:-mtproto}" = web ]; }; then
        _mtdd_pub_scope=front
    fi
    if [ "${PROXY_IPV6:-auto}" = true ]; then
        proxy_ipv6_check true mtdd "${PROXY_BIND_IP:-}" "$_mtdd_pub_scope" || return 1
        [ "$_mtdd_pub_scope" != public ] || _mg_bind="::"
    fi
    MG_OWN_DIR="$_own_dir" MG_PORT="${PROXY_PORT:-443}" MG_BIND="$_mg_bind" MG_IPV6="${PROXY_IPV6:-auto}" MG_PUB="$_pub" MG_LINK_PORT="$(proxy_link_port 2>/dev/null)" \
    MG_API_PORT="${PROXY_API_PORT:-9091}" MG_METRICS_PORT="${PROXY_METRICS_PORT:-9090}" \
    MG_DOMAIN="$_dom" MG_TAG="${AD_TAG:-}" MG_MASK="${MASKING_ENABLED:-true}" \
    MG_FB_HOST="$_fb_host" MG_FB_PORT="$_fb_port" MG_STATE="$MTDD_MGR_STATE" MG_USAGE="$_usage" \
    MG_UPSTREAMS="$(_mtdd_mgr_upstream_rows)" MG_ROUTE="$(_mtdd_mgr_route_state)" \
    MG_WEB_ENABLED="${WEB_ENABLED:-false}" MG_PROXY_MODE="${PROXY_MODE:-mtproto}" \
    MG_WEB_SPLIT="$_web_split" MG_WEB_DIRECT="$_web_direct" MG_WEB_TLS_DIR="$_web_tls_dir" \
    MG_WEB_FALLBACK_PORT="$_web_fallback_port" MG_WEB_DECOY_PORT="$_web_decoy_port" \
    MG_WEB_JSON="$_web_json" MG_WEB_MTPORT="${WEB_MTPROXY_PORT:-15443}" \
    MG_MANAGED="$MTDD_MGR_MANAGED_KEYS" \
    MG_PP="${PROXY_PROTOCOL:-false}" MG_PP_ALLOW="${PROXY_PROTOCOL_TRUSTED_CIDRS:-}" \
        python3 -I - "$_out" "$MTDD_MGR_TUNE" <<'PY'
import json, os, sys
e = os.environ
port = int(e["MG_PORT"])
c = {
    "proxy_host": e["MG_BIND"], "proxy_port": port,
    "control_host": "127.0.0.1", "control_port": int(e["MG_API_PORT"]),
    "api_token_env": "MTDD_API_TOKEN",
    "metrics_host": "127.0.0.1", "metrics_port": int(e["MG_METRICS_PORT"]),
    "tls_domain": e["MG_DOMAIN"],
    "users_path": e["MG_STATE"] + "/users.json",
    "masking": e["MG_MASK"] == "true",
}
# Тег необязателен с mtdd 1.0.0: без него прокси работает без спонсорского канала.
if e["MG_TAG"]:
    c["ad_tag"] = e["MG_TAG"]
if e["MG_PUB"]:
    c["public_host"] = e["MG_PUB"]
lp = e["MG_LINK_PORT"]
if lp.isdigit() and int(lp) != port:
    c["public_port"] = int(lp)
if e["MG_FB_HOST"]:
    c["fallback_host"] = e["MG_FB_HOST"]
    c["fallback_port"] = int(e["MG_FB_PORT"])
# PROXY protocol (mtdd 1.0.0+): доверенные адреса фронта — из настроек,
# пусто — по умолчанию mtdd (127.0.0.0/8, ::1), как 127.0.0.1/32 у telemt.
if e["MG_PP"] == "true":
    c["proxy_protocol"] = True
    allow = [x for x in e["MG_PP_ALLOW"].replace(",", " ").split() if x]
    if allow:
        c["proxy_protocol_allow"] = allow
if e["MG_USAGE"] == "1":
    c["usage_state_path"] = e["MG_STATE"] + "/usage.json"
    # История уникальных IP (HyperLogLog, без самих адресов) переживает перезапуск.
    c["unique_ip_stats_path"] = e["MG_STATE"] + "/unique_ips.json"
# Ёмкость — как у установщика mtdd: бюджет буферов от памяти.
try:
    ram = next(int(l.split()[1]) * 1024 for l in open("/proc/meminfo") if l.startswith("MemTotal:"))
except (OSError, StopIteration, ValueError):
    ram = 0
if ram:
    c["global_buffer_bytes"] = max(64 << 20, min(ram // 4, 1 << 30))
c["me_connections_per_dc"] = 16
if e.get("MG_IPV6") == "false":
    c["me_ipv6"] = "off"
managed = set(e["MG_MANAGED"].split())
try:
    with open(sys.argv[2]) as f:
        tune = json.load(f)
except FileNotFoundError:
    tune = {}
except (OSError, ValueError) as ex:
    sys.stderr.write("tune.json не прочитан: %s\n" % ex); sys.exit(1)
for k, v in (tune.items() if isinstance(tune, dict) else []):
    if k not in managed:
        c[k] = v
# Маршруты (mtdd 1.0.0+). Формат повторяет [[upstreams]] telemt; socks4 и
# shadowsocks у mtdd нет. Один простой direct — то же, что без ключа.
ups, local_scope = [], False
for line in e["MG_UPSTREAMS"].splitlines():
    n, t, a, u, pw, w, ifc, en, sc = (line.split("|") + [""] * 9)[:9]
    if not n or en != "true":
        continue
    if t not in ("direct", "socks5"):
        sys.stderr.write("upstream %s: тип %s у mtdd нет (только direct и socks5)\n" % (n, t)); sys.exit(1)
    item = {"name": n, "type": t}
    if w.isdigit() and 1 <= int(w) <= 65535:
        item["weight"] = int(w)
    if ifc:
        item["interface"] = ifc
    scopes = [x.strip() for x in sc.split(",") if x.strip()]
    if scopes:
        item["scopes"] = scopes
        local_scope = local_scope or "local" in scopes
    if t == "socks5":
        item["address"] = a
        if u:
            item["username"], item["password"] = u, pw
    ups.append(item)
if any(x["type"] != "direct" or "interface" in x or "scopes" in x for x in ups) or len(ups) > 1:
    c["upstreams"] = ups
    # Локальная заглушка маскировки через туннель недостижима — как
    # tls_fetch_scope = "local" у telemt.
    if local_scope:
        c["masking_scope"] = "local"
direct, nat_ip = (e["MG_ROUTE"].split("|") + ["", ""])[:2]
if nat_ip:
    c["me_nat_ip"] = nat_ip
if direct == "1":
    # ME через WARP невозможен (симметричный NAT): все DC — маршрутом Direct.
    # Рекламный тег на нём не передаётся.
    c["direct_fallback_enabled"] = True
    c["direct_fallback_dcs"] = [1, 2, 3, 4, 5, -1, -2, -3, -4, -5]
if e["MG_WEB_ENABLED"] == "true":
    web = dict(c.get("web") or {})
    web.pop("base_path", None)
    web.pop("carrier", None)
    web.pop("carriers", None)
    web.update(json.loads(e["MG_WEB_JSON"]))
    web["enabled"] = True
    c["web"] = web
    modes = [m for m in c.get("modes", ["ee"]) if m != "web"]
    c["modes"] = (["web"] if e["MG_PROXY_MODE"] == "web" else modes + ["web"])
    if e["MG_WEB_DIRECT"] == "true":
        if e["MG_PROXY_MODE"] == "web":
            c["masking"] = True
        c["proxy_port"] = 443
        c["proxy_protocol"] = False
        c.pop("proxy_protocol_allow", None)
        if e["MG_WEB_FALLBACK_PORT"]:
            c["fallback_host"] = "127.0.0.1"
            c["fallback_port"] = int(e["MG_WEB_FALLBACK_PORT"])
            c["fallback_proxy_protocol"] = True
        web["decoy"] = "127.0.0.1:" + e["MG_WEB_DECOY_PORT"]
        web["tls_cert_path"] = e["MG_WEB_TLS_DIR"] + "/fullchain.pem"
        web["tls_key_path"] = e["MG_WEB_TLS_DIR"] + "/privkey.pem"
    elif e["MG_WEB_SPLIT"] != "true" or e["MG_PROXY_MODE"] == "web":
        c["proxy_host"] = "127.0.0.1"
        c["proxy_port"] = int(e["MG_WEB_MTPORT"])
        c["public_port"] = port
        c["proxy_protocol"] = e["MG_PROXY_MODE"] != "web" or bool(web.get("tls_cert_path"))
        if c["proxy_protocol"]:
            c["proxy_protocol_allow"] = ["127.0.0.1/32", "::1/128"]
    if c.get("proxy_protocol") and e["MG_WEB_SPLIT"] == "true" and e["MG_BIND"] not in ("0.0.0.0", "::"):
        trusted = c.setdefault("proxy_protocol_allow", ["127.0.0.1/32", "::1/128"])
        own = e["MG_BIND"] + "/32"
        if own not in trusted:
            trusted.append(own)
elif "web" in c:
    c["web"]["enabled"] = False
    if "carriers" in c["web"]:
        c["web"].pop("carrier", None)
    if "modes" in c:
        c["modes"] = [m for m in c["modes"] if m != "web"] or ["ee"]
# rtc_listen без явного выбора WebRTC меняет приоритет в mtdd. tune.json сохраняем.
if "web" in c and (not c["web"].get("enabled") or "webrtc" not in c["web"].get("carriers", [])):
    web = c["web"]
    for key in list(web):
        if key.startswith(("rtc_", "max_rtc_")):
            del web[key]
    if not web.get("enabled"):
        web.pop("carriers", None)
if e["MG_OWN_DIR"]:
    if "ee" not in c.get("modes", ["ee"]) or not c.get("masking", True):
        sys.exit("own_tls требует ee и masking=true")
    root = e["MG_OWN_DIR"]
    c["own_tls"] = dict(cert_path=root+"/fullchain.pem", key_path=root+"/privkey.pem", site="127.0.0.1:15083")
    for key in ("fallback_host", "fallback_port", "fallback_proxy_protocol"):
        c.pop(key, None)
with open(sys.argv[1], "w") as f:
    f.write(json.dumps(c, indent=2, ensure_ascii=False) + "\n")
PY
}

# Что поменялось между конфигами: same — ничего, hot — только ключи, которые
# mtdd берёт по SIGHUP, restart — остальное.
_mtdd_mgr_diff_kind() {
    python3 -I - "$1" "$2" <<'PY'
import json, sys
try:
    old = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    print("restart"); sys.exit(0)
new = json.load(open(sys.argv[2]))
hot = {"shaping", "me_connections_per_dc_total", "me_clients_per_writer", "me_connections_per_dc", "media_user_rate_kbps", "media_total_rate_kbps"}
changed = {k for k in set(old) | set(new) if old.get(k) != new.get(k)}
print("same" if not changed else ("hot" if changed <= hot else "restart"))
PY
}

# Собрать конфиг mtdd из настроек менеджера и tune.json, проверить бинарником
# и положить на место. MTDD_MGR_CONFIG_CHANGE: same | hot | restart.
generate_mtdd_config() {
    MTDD_MGR_CONFIG_CHANGE="same"
    mtdd_mgr_names
    [ -x "${MTDD_MGR_CHECK_BIN:-$MTDD_MGR_BIN}" ] || { log_error "mtdd не установлен: нет ${MTDD_MGR_BIN}"; return 1; }
    _mtdd_mgr_prepare_dirs || return 1
    local _cand _why _key _try _ok=false
    _cand=$(mktemp "${MTDD_MGR_DIR}/.config.XXXXXX") || return 1
    _mtdd_mgr_render "$_cand" 1 || { rm -f "$_cand"; log_error "Не удалось собрать конфиг mtdd"; return 1; }
    # Сборки отличаются набором ключей: у main нет метрик Prometheus и квот.
    # Необязательный ключ, которого сборка не знает, снимаем и проверяем снова;
    # любой другой отказ — ошибка (в том числе неизвестный ключ из tune.json).
    for _try in 1 2 3 4 5 6; do
        _why=$(MTDD_BIN="${MTDD_MGR_CHECK_BIN:-$MTDD_MGR_BIN}" MTDD_CONFIG="$_cand" MTDD_ENV_FILE="$MTDD_MGR_ENV" \
            python3 -I -c "$(_mtdd_py_src)" cfg-check "$_cand" 2>&1) && { _ok=true; break; }
        _why="${_why:-проверка не прошла}"
        # При откате на 1.0.2 даже http2=false не распознаётся. Оригинал остаётся в tune.json.
        if [[ "$_why" == *"unknown web option: http2" ]] && jq -e '.web | has("http2")' "$_cand" >/dev/null; then
            jq 'del(.web.http2)' "$_cand" > "${_cand}.n" && mv -f "${_cand}.n" "$_cand" ||
                { rm -f "$_cand" "${_cand}.n"; log_error "Не удалось адаптировать конфиг WEB"; return 1; }
            continue
        fi
        _key=$(sed -n 's/.*unknown configuration option: \([a-z_]*\).*/\1/p' <<< "$_why" | head -1)
        case " ${MTDD_MGR_OPTIONAL_KEYS} " in
            *" ${_key:-—} "*)
                jq --arg k "$_key" 'del(.[$k])' "$_cand" > "${_cand}.n" && mv -f "${_cand}.n" "$_cand" \
                    || { rm -f "$_cand" "${_cand}.n"; log_error "Не удалось собрать конфиг mtdd"; return 1; } ;;
            *)  rm -f "$_cand"; log_error "mtdd не принял конфиг: ${_why}"
                if [ -z "${AD_TAG:-}" ] && grep -qi 'ad_tag' <<< "$_why"; then
                    log_info "Эта сборка mtdd требует рекламный тег. Обновите сборку (mtproxyl engine update main) или задайте тег: mtproxyl settings set AD_TAG <32 hex>"
                elif grep -qE 'unknown (configuration|web) option:' <<< "$_why"; then
                    log_info "Эта сборка mtdd не поддерживает указанный параметр. Обновите mtdd (mtproxyl engine update) или сбросьте параметр через mtproxyl tune clear"
                fi
                return 1 ;;
        esac
    done
    [ "$_ok" = true ] || { rm -f "$_cand"; log_error "mtdd не принял конфиг: ${_why}"; return 1; }
    # Сборка без квот знает unique_ip_stats_path, но читает только свой формат:
    # файл, дописанный сборкой с квотами, она отвергает и не стартует (откат).
    # Историю на диске ведёт только сборка с квотами.
    if ! jq -e 'has("usage_state_path")' "$_cand" >/dev/null 2>&1; then
        jq 'del(.unique_ip_stats_path)' "$_cand" > "${_cand}.n" && mv -f "${_cand}.n" "$_cand" \
            || { rm -f "$_cand" "${_cand}.n"; log_error "Не удалось собрать конфиг mtdd"; return 1; }
    fi
    MTDD_MGR_CONFIG_CHANGE=$(_mtdd_mgr_diff_kind "$MTDD_MGR_CONFIG" "$_cand")
    if [ "$MTDD_MGR_CONFIG_CHANGE" = "same" ]; then
        rm -f "$_cand"; return 0
    fi
    chown root:"$MTDD_MGR_USER" "$_cand" && chmod 640 "$_cand" && mv -f "$_cand" "$MTDD_MGR_CONFIG" \
        || { rm -f "$_cand"; log_error "Не удалось записать ${MTDD_MGR_CONFIG}"; return 1; }
    return 0
}

# Примет ли сборка конфиг из текущих настроек — на копии, без записи и
# перезапуска (settings set откатывает только то, что сборка отвергла).
mtdd_mgr_config_check() {
    mtdd_mgr_names
    local _tmp _rc
    _tmp=$(mktemp "${MTDD_MGR_DIR}/.check.XXXXXX") || return 1
    [ -f "$MTDD_MGR_CONFIG" ] && cp -p "$MTDD_MGR_CONFIG" "$_tmp"
    MTDD_MGR_CONFIG="$_tmp" generate_mtdd_config; _rc=$?
    rm -f "$_tmp"
    return $_rc
}

# ── Служба ─────────────────────────────────────────────────────
# Как юнит установщика mtdd: свой пользователь, порт ниже 1024 через
# capability, система только для чтения кроме каталога состояния. CPU/RAM —
# те же настройки, что у telemt (PROXY_CPUS, PROXY_MEMORY).
mtdd_mgr_write_unit() {
    mtdd_mgr_names
    local _cpu _mem _limits=""
    _cpu=$(_binengine_cpu_quota 2>/dev/null) && _limits+="CPUQuota=${_cpu}"$'\n'
    _mem=$(_binengine_memory_max 2>/dev/null) && _limits+="MemoryMax=${_mem}"$'\n'
    cat > "${MTDD_MGR_UNIT_FILE}.tmp" <<EOF || return 1
[Unit]
Description=MTProxyL mtdd MTProto proxy
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${MTDD_MGR_USER}
Group=${MTDD_MGR_USER}
EnvironmentFile=${MTDD_MGR_ENV}
ExecStart=${MTDD_MGR_BIN} --config ${MTDD_MGR_CONFIG}
ExecReload=/bin/kill -HUP \$MAINPID
Restart=always
RestartSec=3
LimitNOFILE=1048576
TasksMax=4096
OOMScoreAdjust=-200
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
PrivateTmp=true
ProtectHome=true
ProtectSystem=strict
ReadWritePaths=${MTDD_MGR_STATE}
${_limits}
[Install]
WantedBy=multi-user.target
EOF
    mv -f "${MTDD_MGR_UNIT_FILE}.tmp" "$MTDD_MGR_UNIT_FILE" || return 1
    systemctl daemon-reload 2>/dev/null || true
    systemctl enable "${MTDD_MGR_SERVICE}.service" >/dev/null 2>&1 || true
}

# ── Бинарник ───────────────────────────────────────────────────
# Свежий бинарник канала из ugDeDe/mtdd (sha256 по SHA256SUMS релиза).
mtdd_mgr_fetch() {
    local _ch="${1:-main}" _current="${2:-}" _tmpd _rc=0 _old="" _label=""
    case "$_ch" in latest) _ch=main ;; main|dev) ;; *) _mtdd_valid_version "$_ch" || { log_error "Версия mtdd: main, dev или X.Y.Z"; return 1; }; _ch="${_ch#v}" ;; esac
    mtdd_mgr_names
    # Не в /tmp: там бывает noexec, а скачанное запускается (--version).
    mkdir -p "$MTDD_MGR_DIR" || return 1
    _tmpd=$(mktemp -d "${MTDD_MGR_DIR}/.dl.XXXXXX") || return 1
    MTDD_FETCH_DATE=""
    if _mtdd_fetch_channel "$_ch" "$_tmpd"; then
        if [ "$_current" = --own-tls ] && ! MTDD_MGR_CHECK_BIN="${_tmpd}/${MTDD_ASSET}" mtdd_supports own_tls; then
            log_error "Сборка mtdd ($_ch) не поддерживает own_tls для Selfmask. Выберите другую версию через --mtdd-channel"
            rm -rf "$_tmpd"
            return 1
        fi
        if [ "$_current" = --current ] && ! _mtdd_mgr_current_binary_ok "${_tmpd}/${MTDD_ASSET}"; then
            log_error "mtdd (${_ch}): $_MTDD_COMPAT_ERROR"
            rm -rf "$_tmpd"
            return 1
        fi
        if [ "$_current" = --current ] && [ -x "$MTDD_MGR_BIN" ]; then
            _old="${_tmpd}/mtdd.prev"
            _label=$(mtdd_mgr_version)
            mkdir -p "${MTDD_MGR_DIR}/prev" && chmod 700 "${MTDD_MGR_DIR}/prev" \
                && cp -p "$MTDD_MGR_BIN" "$_old" || { rm -rf "$_tmpd"; log_error 'Не удалось сохранить прежний бинарник mtdd'; return 1; }
        fi
        if [ -n "$_old" ]; then
            mv -f "$_old" "${MTDD_MGR_DIR}/prev/mtdd.prev" \
                && printf '%s\n' "$_label" > "${MTDD_MGR_DIR}/prev/mtdd.prev.label" \
                || { rm -rf "$_tmpd"; log_error 'Не удалось сохранить прежний бинарник mtdd'; return 1; }
        fi
        install -m 0755 "${_tmpd}/${MTDD_ASSET}" "${MTDD_MGR_BIN}.mtproxyl-new" \
            && mv -f "${MTDD_MGR_BIN}.mtproxyl-new" "$MTDD_MGR_BIN" || _rc=1
        [ $_rc -eq 0 ] && echo "$_ch" > "$MTDD_CHANNEL_FILE" 2>/dev/null
        [ $_rc -eq 0 ] && log_success "mtdd ${_ch} от $(_mtdd_date_ru "$MTDD_FETCH_DATE") скачан: ${MTDD_MGR_BIN}"
    else
        _rc=1
    fi
    rm -rf "$_tmpd"
    return $_rc
}

# ── Состояние и жизненный цикл ─────────────────────────────────
# Состояние, причина падения, аптайм, остановка — те же функции, что у
# бинарника telemt (lib/binengine.sh), с именем службы mtdd на время вызова.
_mtdd_mgr_as() {
    mtdd_mgr_names
    ENGINE_SERVICE="$MTDD_MGR_SERVICE" ENGINE_UNIT_FILE="$MTDD_MGR_UNIT_FILE" "$@"
}
mtdd_mgr_state()          { _mtdd_mgr_as binengine_state; }
mtdd_mgr_running()        { _mtdd_mgr_as binengine_running; }
mtdd_mgr_problem()        { _mtdd_mgr_as binengine_problem; }
mtdd_mgr_uptime()         { _mtdd_mgr_as binengine_uptime; }
mtdd_mgr_stop()           { _mtdd_mgr_as binengine_stop; }
mtdd_mgr_remove_service() { _mtdd_mgr_as binengine_remove_service; }

# «1.0.0 (main)» — без сети: статус зовёт это часто.
mtdd_mgr_version() {
    mtdd_mgr_names
    local _v _ch
    _v=$("$MTDD_MGR_BIN" --version 2>/dev/null | awk '{print $NF; exit}')
    _ch=$(cat "$MTDD_CHANNEL_FILE" 2>/dev/null)
    echo "${_v:-unknown}${_ch:+ (${_ch})}"
}

MTDD_MGR_CURRENT_MIN_VERSION="1.0.1"

# Версия и проверка схемы: метки main/dev могут не совпадать с возможностями файла.
_mtdd_mgr_current_binary_ok() {
    local _bin="$1" _v _probe _reason _rc=0
    _MTDD_COMPAT_ERROR=""
    if ! _v=$("$_bin" --version 2>&1); then
        _MTDD_COMPAT_ERROR="не удалось определить версию: ${_v:0:240}"
        return 1
    fi
    if [[ "$_v" =~ ^mtdd[[:space:]]+([0-9]+\.[0-9]+\.[0-9]+)([-+[:space:]].*)?$ ]]; then
        if ! _version_ge "${BASH_REMATCH[1]}" "$MTDD_MGR_CURRENT_MIN_VERSION"; then
            _MTDD_COMPAT_ERROR="установлен $_v, нужен mtdd ${MTDD_MGR_CURRENT_MIN_VERSION}+ с WEB и modes"
            return 1
        fi
    elif ! [[ "$_v" =~ ^mtdd[[:space:]]+dev-[0-9a-fA-F]{7,64}$ ]]; then
        _MTDD_COMPAT_ERROR="неизвестный формат версии: ${_v:0:120}"
        return 1
    fi
    _probe=$(mktemp "${MTDD_MGR_DIR}/.compat.XXXXXX") || { _MTDD_COMPAT_ERROR="не удалось создать файл проверки"; return 1; }
    jq -nc --arg users "${_probe}.users" '{tls_domain:"example.org",public_host:"127.0.0.1",proxy_host:"127.0.0.1",
        proxy_port:14443,control_host:"127.0.0.1",control_port:19090,metrics_port:0,workers:1,users_path:$users,
        api_token_env:"MTPROXYL_MTDD_COMPAT_TOKEN",modes:["ee","web"],me_ipv6:"auto",
        web:{enabled:true,listen:"127.0.0.1:18080",hosts:["web.example.org"],decoy:"127.0.0.1:18081"},
        shaping:{media_download:{user_kbps:0},media_upload:{user_kbps:0}}}' > "$_probe" \
        || { rm -f "$_probe"; _MTDD_COMPAT_ERROR="не удалось собрать проверочный конфиг"; return 1; }
    _reason=$(MTPROXYL_MTDD_COMPAT_TOKEN="" "$_bin" --config "$_probe" --check-config 2>&1) || _rc=$?
    rm -f "$_probe"
    if [ "$_rc" != 0 ]; then
        _MTDD_COMPAT_ERROR="$_v, проверка WEB и modes завершилась с кодом $_rc. ${_reason:0:600}"
        return 1
    fi
    return 0
}

mtdd_mgr_ensure_installed() {
    mtdd_mgr_names
    local _current="${1:-}" _ch="${2:-}" _why
    [ "${WEB_ENABLED:-false}" != true ] || _current=--current
    # Явный выбор при смене движка важнее прежнего файла и канала.
    if [ -z "$_ch" ]; then
        if [ -x "$MTDD_MGR_BIN" ]; then
            [ "$_current" = --current ] || return 0
            _mtdd_mgr_current_binary_ok "$MTDD_MGR_BIN" && return 0
            log_info "$_MTDD_COMPAT_ERROR. Проверяем обновление mtdd"
        fi
        _ch=$(cat "$MTDD_CHANNEL_FILE" 2>/dev/null || true)
        case "$_ch" in main|dev) ;; *) _mtdd_valid_version "$_ch" || _ch=main ;; esac
    fi
    _why=$(mtdd_mgr_unsupported_reason)
    [ -z "$_why" ] || { log_error "mtdd здесь не поставить: ${_why}"; return 1; }
    mtdd_mgr_fetch "$_ch" "$_current"
}

# Конфиг, служба, запуск, ожидание API, пользователи.
mtdd_mgr_launch() {
    mtdd_mgr_ctx
    MTDD_MGR_REFRESH_IP=1 generate_mtdd_config || return 1
    mtdd_mgr_write_unit || { log_error "Не удалось записать ${MTDD_MGR_UNIT_FILE}"; return 1; }
    log_info "Запуск mtdd ($(mtdd_mgr_version))..."
    systemctl restart "$MTDD_MGR_SERVICE" 2>/dev/null || {
        log_error "Не удалось запустить ${MTDD_MGR_SERVICE}"
        journalctl -u "$MTDD_MGR_SERVICE" -n 10 --no-pager 2>/dev/null | sed 's/^/    /'
        return 1
    }
    mtdd_wait_api 20 || {
        log_error "mtdd запущен, но API не отвечает: $(mtdd_api_unavailable_reason)"
        journalctl -u "$MTDD_MGR_SERVICE" -n 10 --no-pager 2>/dev/null | sed 's/^/    /'
        return 1
    }
    mtdd_mgr_sync_users
}

# То, что у telemt делает перегенерация конфига + SIGHUP: конфиг mtdd
# (горячие ключи — reload, остальное — рестарт), затем пользователи.
mtdd_mgr_reload_config() {
    mtdd_mgr_ctx
    generate_mtdd_config || return 1
    if [ "$(shaping_config 2>/dev/null | jq -r '.enabled' 2>/dev/null)" = true ]; then
        shaping_restore 2>/dev/null || log_warn 'Не удалось обновить правила ограничения скорости'
    fi
    flush_traffic_to_disk 2>/dev/null || true
    # Не запущен — пользователей заведёт запуск.
    mtdd_mgr_running || return 0
    # Сборка без полного API (старый main) SIGHUP не ловит и от него падает.
    [ "$MTDD_MGR_CONFIG_CHANGE" = hot ] && ! _mtdd_py full 2>/dev/null && MTDD_MGR_CONFIG_CHANGE=restart
    case "$MTDD_MGR_CONFIG_CHANGE" in
        hot)     systemctl reload "$MTDD_MGR_SERVICE" 2>/dev/null || true ;;
        restart) log_info "Изменились настройки, которые mtdd применяет только перезапуском"
                 systemctl restart "$MTDD_MGR_SERVICE" 2>/dev/null || { log_error "Не удалось перезапустить ${MTDD_MGR_SERVICE}"; return 1; }
                 mtdd_wait_api 20 || { log_error "mtdd не отвечает после перезапуска"; return 1; } ;;
    esac
    mtdd_mgr_sync_users || return 1
    log_info "Конфиг обновлён"
}

# secrets.conf → mtdd. Без полного API выключенные не заводятся (и снимаются).
# ── Поля пользователя mtdd (Manager) ───────────────────────────
# devices.conf рядом с secrets.conf: «метка|устройства|домен FakeTLS|ловушка».
# Отдельный файл, а не поле secrets.conf: у telemt этих полей нет, а старая
# версия MTProxyL (откат) на новых полях потеряла бы скорость пользователей.
# Хвостовые пустые поля не пишутся — старая строка «метка|N» читается как раньше.
mtdd_devices_file() { echo "${INSTALL_DIR}/devices.conf"; }

# Строка пользователя «устройства|домен|ловушка»; пусто, если строки нет.
_mtdd_extra_row() {
    awk -F'|' -v u="$1" '$1 == u { print $2 "|" $3 "|" $4; exit }' "$(mtdd_devices_file)" 2>/dev/null
}

# mtdd_extra_get МЕТКА ПОЛЕ — 2: устройства, 3: домен, 4: ловушка.
mtdd_extra_get() {
    local _row; _row=$(_mtdd_extra_row "$1"); [ -n "$_row" ] || return 0
    printf '%s\n' "$_row" | cut -d'|' -f"${2:-2}"
}

# mtdd_extra_set МЕТКА ПОЛЕ ЗНАЧЕНИЕ — остальные поля сохраняются.
mtdd_extra_set() {
    local _f _tmp _row _dev="" _dom="" _can="" _line
    _f=$(mtdd_devices_file)
    _row=$(_mtdd_extra_row "$1")
    if [ -n "$_row" ]; then
        _dev=${_row%%|*}; _row=${_row#*|}
        _dom=${_row%%|*}; _can=${_row#*|}
    fi
    case "${2:-}" in
        2) _dev="${3:-}" ;;
        3) _dom="${3:-}" ;;
        4) _can="${3:-}" ;;
        *) log_error "mtdd_extra_set: поле 2..4"; return 1 ;;
    esac
    [ "$_dev" = 0 ] && _dev=""
    _tmp=$(_mktemp "$INSTALL_DIR") || return 1
    { [ -f "$_f" ] && awk -F'|' -v u="$1" '$1 != u' "$_f"
      _line="$1|$_dev|$_dom|$_can"
      while [ "${_line%|}" != "$_line" ]; do _line=${_line%|}; done
      [ "$_line" != "$1" ] && printf '%s\n' "$_line"
      true; } > "$_tmp"
    chmod 600 "$_tmp" && mv -f "$_tmp" "$_f"
}

# mtdd_extra_drop МЕТКА — убрать строку целиком.
mtdd_extra_drop() {
    local _f _tmp; _f=$(mtdd_devices_file); [ -f "$_f" ] || return 0
    _tmp=$(_mktemp "$INSTALL_DIR") || return 1
    awk -F'|' -v u="$1" '$1 != u' "$_f" > "$_tmp" && chmod 600 "$_tmp" && mv -f "$_tmp" "$_f"
}

# Поля всех пользователей одним чтением (для таблиц: без форков на каждого).
# Пусто, если движок не mtdd в Manager.
declare -gA _MTDD_DEV=() _MTDD_DOM=() _MTDD_CAN=()
mtdd_devices_load() {
    _MTDD_DEV=(); _MTDD_DOM=(); _MTDD_CAN=()
    declare -F mtdd_mgr_active >/dev/null && mtdd_mgr_active || return 0
    local _f _l _n _d _c; _f=$(mtdd_devices_file)
    [ -f "$_f" ] || return 0
    while IFS='|' read -r _l _n _d _c; do
        [ -n "$_l" ] || continue
        [ "${_l#\#}" != "$_l" ] && continue
        [[ "$_n" =~ ^[0-9]+$ ]] && [ "$_n" != 0 ] && _MTDD_DEV[$_l]="$_n"
        [ -n "$_d" ] && _MTDD_DOM[$_l]="$_d"
        [ -n "$_c" ] && _MTDD_CAN[$_l]="$_c"
    done < "$_f"
    return 0
}

mtdd_devices_get() { mtdd_extra_get "$1" 2; }

# mtdd_devices_put МЕТКА N — 0 снимает лимит.
mtdd_devices_put() { mtdd_extra_set "$1" 2 "${2:-0}"; }

mtdd_devices_rename() {
    local _row; _row=$(_mtdd_extra_row "$1"); [ -n "$_row" ] || return 0
    local _n _d _c; _n=${_row%%|*}; _row=${_row#*|}; _d=${_row%%|*}; _c=${_row#*|}
    mtdd_extra_set "$2" 2 "$_n" && mtdd_extra_set "$2" 3 "$_d" && mtdd_extra_set "$2" 4 "$_c" \
        && mtdd_extra_drop "$1"
}

mtdd_devices_drop() { mtdd_extra_drop "$1"; }

_mtdd_secret_label_exists() {
    local _i; for _i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_LABELS[$_i]}" = "$1" ] && return 0
    done
    return 1
}

secret_set_devices() {
    local _label="$1" _n
    mtdd_mgr_active || { log_error "Лимит устройств есть только у движка mtdd"; return 1; }
    _mtdd_secret_label_exists "$_label" || { log_error "Секрет '${_label}' не найден"; return 1; }
    _n=$(_mtdd_devices_value "${2:-}") || return 1
    local _old; _old=$(mtdd_devices_get "$_label")
    mtdd_devices_put "$_label" "$_n" || { log_error "Не удалось сохранить $(mtdd_devices_file)"; return 1; }
    if ! mtdd_mgr_sync_users; then
        mtdd_devices_put "$_label" "${_old:-0}"
        return 1
    fi
    if [ "$_n" -eq 0 ]; then log_success "Лимит устройств снят с '${_label}'"
    else log_success "Лимит устройств '${_label}': ${_n}"; fi
}

# Персональный FakeTLS-домен (mtdd 1.0.0+): ссылка и маскировка пользователя
# идут с ним вместо общего домена сервера.
_mtdd_domain_value() {
    local _d="${1,,}"
    case "$_d" in
        remove|none|-|0) echo ""; return 0 ;;
    esac
    [ -n "$_d" ] && [ "${#_d}" -le 253 ] && [[ "$_d" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$ ]] \
        && [[ "$_d" == *.* ]] && [[ "$_d" != *..* ]] \
        || { log_error "Домен: DNS-имя в нижнем регистре, например example.org (убрать — remove)"; return 1; }
    echo "$_d"
}

secret_set_domain() {
    local _label="$1" _dom _old
    mtdd_mgr_active || { log_error "Персональный домен есть только у движка mtdd"; return 1; }
    _mtdd_secret_label_exists "$_label" || { log_error "Секрет '${_label}' не найден"; return 1; }
    if [ -z "${2:-}" ]; then mtdd_domain_show "$_label"; return 0; fi
    _dom=$(_mtdd_domain_value "$2") || return 1
    _old=$(mtdd_extra_get "$_label" 3)
    mtdd_extra_set "$_label" 3 "$_dom" || { log_error "Не удалось сохранить $(mtdd_devices_file)"; return 1; }
    if ! mtdd_mgr_sync_users; then
        mtdd_extra_set "$_label" 3 "$_old"
        return 1
    fi
    if [ -n "$_dom" ]; then log_success "Домен '${_label}': ${_dom}"
    else log_success "Домен снят с '${_label}' — общий домен сервера"; fi
}

mtdd_domain_show() {
    local _d; _d=$(mtdd_extra_get "$1" 3)
    echo -e "  ${BOLD}${1}:${NC} ${_d:-общий домен сервера}"
}

# Пользователь-ловушка (canary): каждое подключение пишется признаком canary.
secret_set_canary() {
    local _label="$1" _v _old
    mtdd_mgr_active || { log_error "Ловушка есть только у движка mtdd"; return 1; }
    _mtdd_secret_label_exists "$_label" || { log_error "Секрет '${_label}' не найден"; return 1; }
    case "${2:-}" in
        '') [ -n "$(mtdd_extra_get "$_label" 4)" ] && echo "  ${_label}: ловушка включена" || echo "  ${_label}: ловушка выключена"
            return 0 ;;
        on|true|yes|1)  _v=1 ;;
        off|false|no|0|remove) _v="" ;;
        *) log_error "Ловушка: on или off"; return 1 ;;
    esac
    _old=$(mtdd_extra_get "$_label" 4)
    mtdd_extra_set "$_label" 4 "$_v" || { log_error "Не удалось сохранить $(mtdd_devices_file)"; return 1; }
    if ! mtdd_mgr_sync_users; then
        mtdd_extra_set "$_label" 4 "$_old"
        return 1
    fi
    [ -n "$_v" ] && log_success "Ловушка '${_label}': включена" || log_success "Ловушка '${_label}': выключена"
}

secret_show_devices() {
    mtdd_mgr_active || { log_error "Устройства показывает только движок mtdd"; return 1; }
    mtdd_mgr_ctx
    mtdd_user_devices "${1:-}"
}

mtdd_mgr_sync_users() {
    mtdd_mgr_ctx
    [ -f "$SECRETS_FILE" ] || { log_warn "Нет ${SECRETS_FILE} — пользователей не к чему приводить"; return 0; }
    local _out _rc
    _out=$(MTDD_DEVICES_FILE="$(mtdd_devices_file)" _mtdd_py sync < "$SECRETS_FILE" 2>&1); _rc=$?
    if [ $_rc -ne 0 ] && ! jq -e . >/dev/null 2>&1 <<< "$_out"; then
        log_error "Пользователи не доставлены в mtdd: ${_out}"
        return 1
    fi
    local _skipped _errors
    _skipped=$(jq -r '.skipped | join(", ")' <<< "$_out" 2>/dev/null)
    _errors=$(jq -r '.errors[]' <<< "$_out" 2>/dev/null)
    if [ -n "$_skipped" ]; then
        log_warn "Выключены, а эта сборка mtdd выключать не умеет — в mtdd не заведены: ${_skipped}"
        log_info "Полная сборка: mtproxyl engine update main (v1.0.0 и новее) или dev"
    fi
    if [ -n "$_errors" ]; then
        log_error "Не все изменения дошли до mtdd:"
        printf '%s\n' "$_errors" | sed 's/^/    /'
        return 1
    fi
    # Сборка без полного API знает только лимит соединений: говорим, у кого
    # из пользователей заданное сейчас не действует, а не про всех подряд.
    if [ "$(jq -r '.full_api' <<< "$_out" 2>/dev/null)" = false ]; then
        local _lost
        _lost=$(awk -F'|' '!/^[[:space:]]*#/ && NF >= 2 && \
            (($6 != "" && $6 != "0") || ($7 != "" && $7 != "0") || ($8 != "" && $8 != "0") || $9 != "" || $10 != "" || $11 != "") \
            { printf "%s%s", (n++ ? ", " : ""), $1 }' "$SECRETS_FILE")
        [ -n "$_lost" ] && log_warn "Эта сборка mtdd знает только лимит соединений — лимит IP, квота, срок, заметка, скорость и свой рекл. тег не действуют у: ${_lost} (обновите сборку: mtproxyl engine update main)"
    fi
    return 0
}

# ── «Тюнинг mtdd» в Manager ────────────────────────────────────
# ключ=JSON|@unset → tune.json, затем конфиг пересобирается и проверяется
# бинарником; не принят — tune.json возвращается как был. Ключи, которые
# менеджер собирает из своих настроек, сюда не пускаем.
mtdd_mgr_tune_pairs() {
    mtdd_mgr_names
    local _pair _key
    for _pair in "$@"; do
        _key="${_pair%%=*}"
        if _mtdd_mgr_is_managed_key "${_key%%.*}"; then
            log_error "${_key} — настройка MTProxyL, а не тюнинг mtdd (порт, домен, маскировка, ad-tag — mtproxyl settings)"
            return 1
        fi
    done
    _mtdd_mgr_prepare_dirs || return 1
    local _bak=""
    [ -f "$MTDD_MGR_TUNE" ] && { _bak=$(mktemp "${MTDD_MGR_DIR}/.tune.XXXXXX") && cp -p "$MTDD_MGR_TUNE" "$_bak"; }
    python3 -I - "$MTDD_MGR_TUNE" "$@" <<'PY' || { [ -n "$_bak" ] && rm -f "$_bak"; log_error "Значение — JSON: число, true/false или \"строка\""; return 1; }
import json, os, sys
path = sys.argv[1]
try:
    tune = json.load(open(path))
except FileNotFoundError:
    tune = {}
def cleanup_empty(obj, parts):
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
for pair in sys.argv[2:]:
    k, v = pair.split("=", 1)
    parts = k.split(".")
    if v == "@unset":
        target = tune
        ok = True
        for part in parts[:-1]:
            target = target.get(part)
            if not isinstance(target, dict):
                ok = False
                break
        if ok:
            target.pop(parts[-1], None)
            cleanup_empty(tune, parts)
        continue
    val = json.loads(v)
    # mtdd запрещает media_*_rate_kbps одновременно с shaping.media_download.
    if k.startswith("shaping.media_download.") or (k == "shaping" and isinstance(val, dict) and "media_download" in val):
        tune.pop("media_user_rate_kbps", None)
        tune.pop("media_total_rate_kbps", None)
    elif k in ("media_user_rate_kbps", "media_total_rate_kbps"):
        sh = tune.get("shaping")
        if isinstance(sh, dict):
            sh.pop("media_download", None)
            if not sh:
                tune.pop("shaping", None)
    target = tune
    for part in parts[:-1]:
        target = target.setdefault(part, {})
        if not isinstance(target, dict):
            raise ValueError("Объект ожидается в " + k)
    target[parts[-1]] = val
tmp = path + ".tmp"
with open(tmp, "w") as f:
    f.write(json.dumps(tune, indent=2, ensure_ascii=False) + "\n")
os.chmod(tmp, 0o600)
os.replace(tmp, path)
PY
    if ! generate_mtdd_config; then
        if [ -n "$_bak" ]; then mv -f "$_bak" "$MTDD_MGR_TUNE"; else rm -f "$MTDD_MGR_TUNE"; fi
        return 1
    fi
    [ -n "$_bak" ] && rm -f "$_bak"
    return 0
}

# ── Смена движка Manager: telemt ⇄ mtdd ────────────────────────
# Пользователи живут в secrets.conf, поэтому ключи и ссылки переезжают сами:
# новый движок получает тот же список при запуске. Чего у mtdd нет — то
# мешает переходу, а не теряется молча.
mtdd_mgr_switch_blockers() {
    local _why; _why=$(mtdd_mgr_unsupported_reason)
    [ -n "$_why" ] && echo "$_why"
    [ "${SUPEREXPERT_ENABLED:-false}" = true ] && echo "включён Супер эксперт — это конфиг telemt"
    [ -n "${MASKING_HOST:-}" ] && [ "$MASKING_HOST" != "${PROXY_DOMAIN:-}" ] && [ "${MASKING_PORT:-443}" = "${PROXY_PORT:-443}" ] \
        && echo "mask backend ${MASKING_HOST}:${MASKING_PORT:-443} на порту прокси — у mtdd порт маскировки должен отличаться от порта прокси"
    if declare -F load_upstreams >/dev/null; then
        load_upstreams 2>/dev/null
        local _i _up=""
        for _i in "${!UPSTREAM_NAMES[@]}"; do
            case "${UPSTREAM_TYPES[$_i]}" in socks4|shadowsocks)
                [ "${UPSTREAM_ENABLED[$_i]:-true}" = true ] && _up+="${UPSTREAM_NAMES[$_i]} " ;;
            esac
        done
        [ -n "$_up" ] && echo "включены upstream socks4/shadowsocks (${_up% }) — у mtdd только direct и socks5"
    fi
    # Скорость mtdd считает в байтах/с и не ниже 1024.
    local _n _r _a _b _slow=""
    for _n in "${!SECRETS_LABELS[@]}"; do
        _r="${SECRETS_RATE[$_n]:-}"; [ -n "$_r" ] || continue
        IFS=: read -r _a _b <<< "$_r"
        { [[ "${_a:-0}" =~ ^[0-9]+$ ]] && [ "${_a:-0}" -gt 0 ] && [ "$_a" -lt 8192 ]; } \
            || { [[ "${_b:-0}" =~ ^[0-9]+$ ]] && [ "${_b:-0}" -gt 0 ] && [ "$_b" -lt 8192 ]; } \
            && _slow+="${SECRETS_LABELS[$_n]} "
    done
    [ -n "$_slow" ] && echo "скорость ниже 8192 бит/с у: ${_slow% } — mtdd такую не принимает"
    return 0
}

_engine_kind_set() {
    ENGINE_KIND="$1"
    mtdd_mgr_ctx
}

# Смена движка пересобирает его конфиг с нуля. Selfmask при этом остаётся
# установленным, но его настройки (masking/fallback на локальный фронтенд) надо
# применить заново — иначе после telemt → mtdd маскировка пропадает.
_selfmask_refresh_after_engine_switch() {
    [ "${SELFMASK_ENABLED:-false}" = true ] || return 0
    declare -F _selfmask_configure_nginx >/dev/null || return 0
    if ! _selfmask_configure_nginx >/dev/null 2>&1; then
        log_warn "Selfmask: не удалось пересобрать конфиг фронтенда"
    fi
    if [ -n "${SELFMASK_DOMAIN:-}" ] && declare -F _selfmask_apply_mtproxyl_settings >/dev/null; then
        _selfmask_apply_mtproxyl_settings >/dev/null 2>&1 \
            || log_warn "Selfmask: настройки не применились, проверьте mtproxyl selfmask"
    fi
    return 0
}

engine_switch_kind() {
    local _to="${1:-}" _yes="" _channel=""
    _require_manager_mode || return 1
    if [ -z "$_to" ]; then
        echo -e "  ${DIM}Движок Manager:${NC} ${ENGINE_KIND:-telemt}"
        echo -e "  ${DIM}Сменить: mtproxyl engine kind telemt или mtproxyl engine kind mtdd [--mtdd-channel main|dev|X.Y.Z]${NC}"
        return 0
    fi
    case "$_to" in telemt|mtdd) ;; *) log_error "Движок: telemt или mtdd"; return 1 ;; esac
    shift
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --yes|--plan)
                [ -z "$_yes" ] || { log_error "Выберите --plan или --yes"; return 1; }
                _yes="$1" ;;
            --mtdd-channel)
                if [ "$_to" != mtdd ] || [ -n "$_channel" ] || [ -z "${2:-}" ]; then
                    log_error "--mtdd-channel применяется только при переходе на mtdd и требует значения"
                    return 1
                fi
                case "$2" in
                    main|dev) _channel="$2" ;;
                    *) _mtdd_valid_version "$2" || { log_error "Версия mtdd: main, dev или X.Y.Z"; return 1; }
                       _channel="${2#v}" ;;
                esac
                shift ;;
            *) log_error "Неизвестный аргумент смены движка: $1"; return 1 ;;
        esac
        shift
    done
    check_root
    [ "${ENGINE_KIND:-telemt}" = "$_to" ] && { log_info "Движок уже ${_to}"; return 0; }
    load_secrets
    if declare -F load_upstreams >/dev/null; then load_upstreams || return 1; fi
    if [ "$_yes" = --plan ]; then
        local _blockers="" _changes
        _blockers=$( { [ "$_to" != mtdd ] || mtdd_mgr_switch_blockers; engine_web_switch_blockers "$_to"; } )
        _changes=$(engine_web_changes "$_to")
        jq -nc --arg from "${ENGINE_KIND:-telemt}" --arg to "$_to" --arg blockers "$_blockers" --arg changes "$_changes" \
            --arg channel "${_channel:-main}" \
            '{from:$from,to:$to,mtdd_channel:(if $to=="mtdd" then $channel else null end),blockers:($blockers|split("\n")|map(select(length>0))),changes:($changes|split("\n")|map(select(length>0)))}'
        return
    fi
    local _b; _b=$( { [ "$_to" != mtdd ] || mtdd_mgr_switch_blockers; engine_web_switch_blockers "$_to"; } )
    if [ -n "$_b" ]; then
        log_error "Перейти на ${_to} сейчас нельзя:"
        sed 's/^/    • /' <<< "$_b"
        return 1
    fi
    local _from="${ENGINE_KIND:-telemt}"
    local _changes; _changes=$(engine_web_changes "$_to")
    [ -z "$_changes" ] || printf '%s\n' "$_changes" | sed 's/^/    • /'
    if [ "$_to" = mtdd ] && [ -z "$_channel" ]; then
        if [ "$_yes" = --yes ]; then _channel=main
        else _channel=$(mtdd_pick_channel) || return 1
        fi
    fi
    if [ "$_yes" != "--yes" ]; then
        echo ""
        echo -e "  ${BOLD}Смена движка: ${_from} → ${_to}${_channel:+ ($_channel)}${NC}"
        echo -e "  ${DIM}Ключи, ссылки, лимиты и статистика сохранятся; прокси перезапустится.${NC}"
        echo -e "  ${DIM}Не поднимется — вернётся ${_from}.${NC}"
        local _yn; read_line _yn "  ${BOLD}Продолжить? [y/N]:${NC} "
        [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }
    fi
    # Бинарник mtdd — до остановки telemt: сеть подведёт, а прокси не упадёт.
    if [ "$_to" = mtdd ]; then
        # Случайное имя службы у telemt — значит, его хотят и у mtdd.
        [ "${ENGINE_SERVICE_NAMING:-}" = random ] && [ -z "${MTDD_SERVICE_NAME:-}" ] \
            && MTDD_SERVICE_NAME=$(binengine_random_name)
        _engine_kind_set mtdd
        if ! mtdd_mgr_ensure_installed --current "$_channel"; then
            _engine_kind_set "$_from"
            log_error "Движок не сменён: совместимую сборку mtdd подготовить не удалось"
            return 1
        fi
        _engine_kind_set "$_from"
    else
        # Обратно на telemt. Docker мог не ставиться вовсе (установка сразу с
        # mtdd) — тогда бинарник, если он здесь возможен.
        if [ "${ENGINE_BACKEND:-binary}" = docker ] && ! command -v docker >/dev/null 2>&1 \
            && command -v systemctl >/dev/null 2>&1 && binengine_arch >/dev/null 2>&1; then
            ENGINE_BACKEND=binary
            binengine_resolve_naming
        fi
        if [ "${ENGINE_BACKEND:-binary}" = binary ] && ! binengine_ensure_installed; then
            log_error "Движок не сменён: бинарник telemt не скачался"
            return 1
        fi
    fi
    engine_web_snapshot "$_from" || return 1
    engine_web_restore "$_to"
    _engine_kind_set "$_to"
    if ! generate_telemt_config; then
        _engine_kind_set "$_from"
        engine_web_restore "$_from"
        log_error "Новый движок не принял настройки, текущая служба продолжает работать"
        return 1
    fi
    _engine_kind_set "$_from"
    local _net_was_enabled=false
    if [ "$_to" = telemt ] && { [ -f "$MTDD_NET_UNIT" ] || [ -d "$MTDD_NET_STATE" ]; }; then
        mtdd_net_is_enabled && _net_was_enabled=true
        mtdd_net_disable || { engine_web_restore "$_from"; return 1; }
    fi
    remove_own_container || true
    # Счётчики сессии у нового движка начнутся с нуля.
    _traffic_locked rm -f "${INSTALL_DIR}/relay_stats/session_snapshot" "${INSTALL_DIR}/relay_stats/user_session_snapshot" 2>/dev/null
    _engine_kind_set "$_to"
    save_settings
    # Автозапуск — до запуска, как при установке: снятие mtproxyl.service
    # зовёт «mtproxyl stop», и после старта оно остановило бы новый движок.
    install_autostart_unit >/dev/null 2>&1 || log_warn "Не удалось обновить автозапуск"
    if engine_web_prepare_start && run_proxy_container && { ! web_is_enabled || web_enable; }; then
        _selfmask_refresh_after_engine_switch
        shaping_restore 2>/dev/null || log_warn 'Не удалось восстановить ограничение скорости'
        log_success "Движок сменён: ${_from} → ${_to}"
        return 0
    fi
    log_error "${_to} не поднялся — возвращаем ${_from}"
    remove_own_container >/dev/null 2>&1 || true
    _engine_kind_set "$_from"
    engine_web_restore "$_from"
    save_settings
    install_autostart_unit >/dev/null 2>&1 || true
    if engine_web_prepare_start && run_proxy_container && { ! web_is_enabled || web_enable; }; then
        _selfmask_refresh_after_engine_switch
        shaping_restore 2>/dev/null || true
        [ "$_net_was_enabled" != true ] || mtdd_net_enable || log_warn 'Не удалось вернуть сетевую оптимизацию mtdd'
        log_info "Прокси снова работает на ${_from}"
    else
        log_error "${_from} тоже не поднялся — mtproxyl logs"
    fi
    return 1
}

# Удаление MTProxyL: служба, каталог движка с состоянием, системный пользователь.
# Пользователь — наш: заводил его _mtdd_mgr_prepare_dirs под имя службы.
mtdd_mgr_purge() {
    mtdd_mgr_names
    local _had=false
    [ -f "$MTDD_MGR_UNIT_FILE" ] && _had=true
    [ -d "$MTDD_MGR_DIR" ] && _had=true
    [ "$_had" = true ] || return 0
    log_info "Удаление движка mtdd (${MTDD_MGR_SERVICE})..."
    systemctl disable --now "$MTDD_MGR_SERVICE" &>/dev/null || true
    rm -f "$MTDD_MGR_UNIT_FILE"
    systemctl daemon-reload 2>/dev/null || true
    rm -rf "$MTDD_MGR_DIR"
    if getent passwd "$MTDD_MGR_USER" >/dev/null 2>&1; then
        userdel "$MTDD_MGR_USER" >/dev/null 2>&1 || log_warn "Не удалось удалить пользователя ${MTDD_MGR_USER}"
    fi
    rm -f "$MTDD_CHANNEL_FILE" 2>/dev/null
}

# Имя службы mtdd сменилось (переустановка): прежняя служба держала бы порт.
# Снимаются её юнит, бинарник и пользователь; состояние остаётся новой службе.
mtdd_mgr_drop_old_service() {
    local _old="$1"
    [ -n "$_old" ] && [ "$_old" != "${MTDD_MGR_SERVICE:-}" ] || return 0
    [ -f "/etc/systemd/system/${_old}.service" ] || return 0
    log_info "Снимаем прежнюю службу mtdd ${_old}"
    systemctl disable --now "$_old" &>/dev/null || true
    rm -f "/etc/systemd/system/${_old}.service" "${MTDD_MGR_DIR}/${_old}"
    systemctl daemon-reload 2>/dev/null || true
    getent passwd "$_old" >/dev/null 2>&1 && { userdel "$_old" >/dev/null 2>&1 || true; }
    return 0
}
