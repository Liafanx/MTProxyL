#!/bin/bash
# MTProxyL — обслуживание TLS-сертификатов (Selfmask, WEB, mtdd, панель, API).

CERTS_DEPLOY_HOOK_REV=2

_certs_panel_cfg() {
    printf '%s/config.toml\n' "${PANEL_CONFIG_DIR:-/etc/mtproxyl-panel}"
}

_certs_record_change() {
    declare -F _change_event >/dev/null || return 0
    local _status="$1" _action="$2" _label="$3" _src="cli" _row
    if declare -F _change_source >/dev/null; then
        _src=$(_change_source 2>/dev/null || echo cli)
    fi
    _row=$(jq -cn \
        --arg source "$_src" \
        --arg action "$_action" \
        --arg status "$_status" \
        --arg label "$_label" \
        '{at:(now|todate),source:$source,action:$action,status:$status,seconds:0,fields:[{key:$label,before:"",after:""}],total:1}') || return 0
    _change_event "$_row" || true
}

_certs_same_dir() {
    local _a="${1:-}" _b="${2:-}"
    [ -n "$_a" ] && [ -n "$_b" ] || return 1
    [ "$(readlink -f -- "$_a" 2>/dev/null || printf '%s' "$_a")" = "$(readlink -f -- "$_b" 2>/dev/null || printf '%s' "$_b")" ]
}

_certs_collect_targets() {
    local _sm_dir="" _web_dir="" _pub_port="${PROXY_PORT:-443}"
    if [ "${MTPROXYL_MODE:-manager}" = reanimator ] && [ -n "${DETECTED_PORT:-}" ]; then
        _pub_port="$DETECTED_PORT"
    elif declare -F web_is_only_mode >/dev/null && web_is_only_mode 2>/dev/null; then
        _pub_port=$(web_public_port 2>/dev/null || echo 443)
    fi

    if [ "${SELFMASK_ENABLED:-false}" = true ] && [ -n "${SELFMASK_DOMAIN:-}" ]; then
        _sm_dir=$(_selfmask_cert_dir 2>/dev/null || true)
        local _sm_live_port="$_pub_port"
        if [ "${SELFMASK_CERT_MODE:-letsencrypt}" = selfsigned ] && { ! declare -F mtdd_own_tls_active >/dev/null || ! mtdd_own_tls_active; }; then
            _sm_live_port="${SELFMASK_NGINX_BACKEND_PORT:-8444}"
        fi
        printf 'selfmask\tSelfmask\t%s\t%s\t%s\t%s/fullchain.pem\t%s/privkey.pem\t%s\t\n' \
            "$SELFMASK_DOMAIN" "$SELFMASK_DOMAIN" "${SELFMASK_CERT_MODE:-letsencrypt}" \
            "$_sm_dir" "$_sm_dir" "$_sm_live_port"
    fi

    if declare -F web_is_enabled >/dev/null && web_is_enabled 2>/dev/null; then
        local _wd _whosts _wport _wmode=letsencrypt _wcert="" _wkey=""
        _wd=$(web_domain 2>/dev/null || true)
        _whosts=$(web_exact_hostnames 2>/dev/null | paste -sd, - || true)
        _wport=$(web_public_port 2>/dev/null || echo 443)
        if declare -F web_frontend_has_haproxy >/dev/null && web_frontend_has_haproxy 2>/dev/null; then
            _wport=""
        fi
        if [ -n "${WEB_MTDD_TLS_CERT:-}" ]; then
            _wmode=external
            _wcert="$WEB_MTDD_TLS_CERT"
            _wkey="${WEB_MTDD_TLS_KEY:-}"
        else
            _web_dir=$(web_cert_dir 2>/dev/null || true)
            _wcert="${_web_dir:+${_web_dir}/fullchain.pem}"
            _wkey="${_web_dir:+${_web_dir}/privkey.pem}"
        fi
        if [ -n "$_wd" ]; then
            printf 'web\tWEB Proxy\t%s\t%s\t%s\t%s\t%s\t%s\t\n' \
                "$_wd" "${_whosts:-$_wd}" "$_wmode" "$_wcert" "$_wkey" "$_wport"
        fi
    fi

    if [ "${MTDD_OWN_TLS:-false}" = true ] && declare -F mtdd_mgr_active >/dev/null && mtdd_mgr_active; then
        local _od="${MTDD_MGR_DIR:-${INSTALL_DIR}/mtdd}/own-tls/current"
        local _src="${_sm_dir:+${_sm_dir}/fullchain.pem}"
        printf 'mtdd_own_tls\tmtdd · Свой TLS\t%s\t%s\tmtdd_copy\t%s/fullchain.pem\t%s/privkey.pem\t%s\t%s\n' \
            "${SELFMASK_DOMAIN:-}" "${SELFMASK_DOMAIN:-}" "$_od" "$_od" "$_pub_port" "$_src"
    fi

    if [ "${MTDD_WEB_DIRECT:-false}" = true ] && declare -F web_is_enabled >/dev/null && web_is_enabled 2>/dev/null; then
        local _wd2 _dd="${MTDD_MGR_DIR:-${INSTALL_DIR}/mtdd}/web-tls/current" _wsrc=""
        _wd2=$(web_domain 2>/dev/null || true)
        if [ -n "${WEB_MTDD_TLS_CERT:-}" ]; then _wsrc="$WEB_MTDD_TLS_CERT"; else _wsrc="${_web_dir:+${_web_dir}/fullchain.pem}"; fi
        printf 'mtdd_web_direct\tmtdd · Прямой WEB TLS\t%s\t%s\tmtdd_copy\t%s/fullchain.pem\t%s/privkey.pem\t%s\t%s\n' \
            "$_wd2" "$_wd2" "$_dd" "$_dd" "$(web_public_port 2>/dev/null || echo 443)" "$_wsrc"
    fi

    local _pcfg; _pcfg=$(_certs_panel_cfg)
    if [ -r "$_pcfg" ]; then
        local _pcert _pkey _pacme _plisten _pport="" _pdom="" _pmode=panel_file
        _pcert=$(grep -oE '^[[:space:]]*cert_file[[:space:]]*=[[:space:]]*"[^"]+"' "$_pcfg" 2>/dev/null | head -1 | sed 's/.*"\([^"]*\)".*/\1/' || true)
        _pkey=$(grep -oE '^[[:space:]]*key_file[[:space:]]*=[[:space:]]*"[^"]+"' "$_pcfg" 2>/dev/null | head -1 | sed 's/.*"\([^"]*\)".*/\1/' || true)
        _pacme=$(grep -oE '^[[:space:]]*acme_domain[[:space:]]*=[[:space:]]*"[^"]+"' "$_pcfg" 2>/dev/null | head -1 | sed 's/.*"\([^"]*\)".*/\1/' || true)
        _plisten=$(grep -oE '^[[:space:]]*listen[[:space:]]*=[[:space:]]*"[^"]+"' "$_pcfg" 2>/dev/null | head -1 | sed 's/.*"\([^"]*\)".*/\1/' || true)
        _pport="${_plisten##*:}"
        [[ "$_pport" =~ ^[0-9]+$ ]] || _pport=""
        if [ -n "$_pacme" ]; then
            _pmode=panel_acme; _pdom="$_pacme"
        fi
        if [ -n "$_pcert" ] || [ -n "$_pacme" ]; then
            printf 'panel\tВеб-панель\t%s\t%s\t%s\t%s\t%s\t%s\t\n' \
                "$_pdom" "$_pdom" "$_pmode" "$_pcert" "$_pkey" "$_pport"
        fi
    fi

    if [ "${API_TLS:-off}" = selfmask ] && [ -d "${API_TLS_DIR:-${INSTALL_DIR}/api/tls}" ]; then
        local _ad="${API_TLS_DIR:-${INSTALL_DIR}/api/tls}"
        local _asrc="${_sm_dir:+${_sm_dir}/fullchain.pem}"
        printf 'api\tAPI управления\t%s\t%s\tapi_copy\t%s/cert.pem\t%s/key.pem\t%s\t%s\n' \
            "${SELFMASK_DOMAIN:-}" "${SELFMASK_DOMAIN:-}" "$_ad" "$_ad" "${API_LISTEN_PORT:-}" "$_asrc"
    fi
}

_certs_renewal_json() {
    local _cb=false _sched=none _sched_active=false _next="" _hook="${SELFMASK_DEPLOY_HOOK:-/etc/letsencrypt/renewal-hooks/deploy/mtproxyl-selfmask.sh}"
    local _hook_exists=false _hook_current=false _p80_status=free _p80_holder="" _le_count=0
    local _le_dir="${CERTS_LE_RENEWAL_DIR:-/etc/letsencrypt/renewal}"
    command -v certbot >/dev/null 2>&1 && _cb=true
    if [ -d "$_le_dir" ]; then
        _le_count=$(find "$_le_dir" -maxdepth 1 -name '*.conf' 2>/dev/null | wc -l | tr -d ' ')
    fi
    if systemctl is-enabled certbot.timer &>/dev/null 2>&1; then
        _sched=systemd
        if systemctl is-active certbot.timer &>/dev/null 2>&1; then
            _sched_active=true
            _next=$(systemctl show certbot.timer -p NextElapseUSecRealtime --value 2>/dev/null || true)
        fi
    elif [ -f /etc/cron.d/certbot ]; then
        _sched=cron.d; _sched_active=true; _next="по расписанию /etc/cron.d/certbot"
    elif crontab -l 2>/dev/null | grep -q "certbot renew"; then
        _sched=crontab; _sched_active=true; _next="ежедневно в 03:00 (crontab)"
    fi
    if [ -x "$_hook" ]; then
        _hook_exists=true
        grep -q "MTPROXYL_DEPLOY_HOOK_REV=${CERTS_DEPLOY_HOOK_REV}" "$_hook" 2>/dev/null && _hook_current=true
    fi
    local _ss80
    _ss80=$(ss -tlnp 'sport = :80' 2>/dev/null | awk 'NR>1 {print}' | head -1 || true)
    if [ -n "$_ss80" ]; then
        _p80_holder=$(sed -n 's/.*users:(("\([^"]*\)".*/\1/p' <<< "$_ss80" | head -1)
        case "$_p80_holder" in
            nginx|caddy|haproxy) _p80_status=managed ;;
            *) _p80_status=busy ;;
        esac
    fi
    jq -cn \
        --argjson certbot_installed "$_cb" \
        --argjson renewal_configs "${_le_count:-0}" \
        --arg scheduler "$_sched" \
        --argjson scheduler_active "$_sched_active" \
        --arg next_run "$_next" \
        --arg deploy_hook_path "$_hook" \
        --argjson deploy_hook_exists "$_hook_exists" \
        --argjson deploy_hook_current "$_hook_current" \
        --arg port80_status "$_p80_status" \
        --arg port80_holder "$_p80_holder" \
        '{
            certbot_installed: $certbot_installed,
            renewal_configs: $renewal_configs,
            scheduler: $scheduler,
            scheduler_active: $scheduler_active,
            next_run: $next_run,
            deploy_hook_path: $deploy_hook_path,
            deploy_hook_exists: $deploy_hook_exists,
            deploy_hook_current: $deploy_hook_current,
            port80_status: $port80_status,
            port80_holder: $port80_holder
        }'
}

certs_status_json() {
    local _targets _renewal _bind="${PROXY_BIND_IP:-127.0.0.1}" _ipv6="${PROXY_IPV6:-auto}"
    _targets=$(_certs_collect_targets)
    _renewal=$(_certs_renewal_json)
    python3 -I - "$_bind" "$_renewal" "$_ipv6" "$_targets" <<'PY'
import datetime, json, os, re, subprocess, sys

bind_ip = sys.argv[1] or "127.0.0.1"
renewal = json.loads(sys.argv[2])
ipv6_mode = sys.argv[3] if len(sys.argv) > 3 else "auto"
targets_raw = sys.argv[4] if len(sys.argv) > 4 else ""
now = datetime.datetime.now(datetime.timezone.utc)

def run(cmd, timeout=4):
    try:
        r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=timeout)
        return r.returncode, r.stdout, r.stderr
    except Exception:
        return 1, "", ""

def parse_x509(pem_file=None, pem_text=None):
    cmd = ["openssl", "x509", "-noout", "-subject", "-issuer", "-dates", "-fingerprint", "-sha256", "-ext", "subjectAltName"]
    if pem_file:
        cmd.extend(["-in", pem_file])
        rc, out, _ = run(cmd)
    else:
        try:
            r = subprocess.run(cmd, input=pem_text, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=4)
            rc, out = r.returncode, r.stdout
        except Exception:
            return None
    if rc != 0 or not out:
        return None
    info = {"sans": [], "issuer": "", "subject": "", "cn": "", "not_before": "", "not_after": "", "days_left": None, "fingerprint": ""}
    for line in out.splitlines():
        s = line.strip()
        if s.startswith("subject="):
            info["subject"] = s[8:].strip()
            m_cn = re.search(r"CN\s*=\s*([^,/]+)", s)
            if m_cn:
                info["cn"] = m_cn.group(1).strip()
        elif s.startswith("issuer="):
            m_cn = re.search(r"CN\s*=\s*([^,/]+)", s)
            m_o = re.search(r"(?:^|[,\s/])O\s*=\s*([^,/]+)", s)
            if m_o and m_cn and m_o.group(1).strip() != m_cn.group(1).strip():
                info["issuer"] = f"{m_o.group(1).strip()} ({m_cn.group(1).strip()})"
            elif m_cn:
                info["issuer"] = m_cn.group(1).strip()
            elif m_o:
                info["issuer"] = m_o.group(1).strip()
            else:
                info["issuer"] = s[7:].strip()
        elif s.startswith("notBefore="):
            try:
                dt = datetime.datetime.strptime(s[10:].strip(), "%b %d %H:%M:%S %Y %Z").replace(tzinfo=datetime.timezone.utc)
                info["not_before"] = dt.isoformat().replace("+00:00", "Z")
            except ValueError:
                pass
        elif s.startswith("notAfter="):
            try:
                dt = datetime.datetime.strptime(s[9:].strip(), "%b %d %H:%M:%S %Y %Z").replace(tzinfo=datetime.timezone.utc)
                info["not_after"] = dt.isoformat().replace("+00:00", "Z")
                info["days_left"] = int((dt - now).total_seconds() // 86400)
            except ValueError:
                pass
        elif "Fingerprint=" in s:
            info["fingerprint"] = s.split("Fingerprint=", 1)[1].strip()
        elif "DNS:" in s or "IP Address:" in s:
            for item in re.findall(r"DNS:([^,\s]+)", s):
                if item not in info["sans"]:
                    info["sans"].append(item)
    return info

def pubkey_hash(cmd):
    rc, out, _ = run(cmd)
    return out.strip() if rc == 0 else ""

def match_san(host, sans):
    h = host.lower().rstrip(".")
    for s in sans:
        sl = s.lower().rstrip(".")
        if sl == h:
            return True
        if sl.startswith("*.") and "." in h and h.split(".", 1)[1] == sl[2:]:
            return True
    return False

def format_connect(host, port):
    if ":" in host and not host.startswith("["):
        return f"[{host}]:{port}"
    return f"{host}:{port}"

def probe_live(port, sni):
    if not port or not port.isdigit():
        return None
    hosts = ["127.0.0.1"]
    if bind_ip and bind_ip not in hosts:
        hosts.append(bind_ip)
    if ipv6_mode != "false" and "::1" not in hosts:
        hosts.append("::1")
    for host in hosts:
        cmd = ["openssl", "s_client", "-connect", format_connect(host, port)]
        if sni:
            cmd.extend(["-servername", sni])
        try:
            r = subprocess.run(cmd, input="", stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=3)
        except Exception:
            continue
        m = re.search(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", r.stdout, re.S)
        if m:
            parsed = parse_x509(pem_text=m.group(0))
            if parsed and parsed["fingerprint"]:
                return parsed
    return None

certs = []
le_needed = False
for raw in targets_raw.splitlines():
    if not raw.strip():
        continue
    parts = (raw.split("\t") + [""] * 9)[:9]
    cid, title, domain, expected_csv, mode, cert_path, key_path, live_port, source_cert = parts
    if mode == "letsencrypt":
        le_needed = True
    expected = [x for x in expected_csv.split(",") if x]
    problems = []
    exists = bool(cert_path and os.path.isfile(cert_path))
    parsed = parse_x509(pem_file=cert_path) if exists else None
    key_matches = None
    if exists and key_path:
        if not os.path.isfile(key_path):
            key_matches = False
            problems.append("Приватный ключ не найден")
        else:
            cpub = pubkey_hash(["openssl", "x509", "-in", cert_path, "-pubkey", "-noout"])
            kpub = pubkey_hash(["openssl", "pkey", "-in", key_path, "-passin", "pass:", "-pubout"])
            key_matches = bool(cpub and kpub and cpub == kpub)
            if not key_matches:
                problems.append("Приватный ключ не совпадает с сертификатом")

    live_check = "skip"
    live_info = None
    sni_hint = domain or (parsed["sans"][0] if parsed and parsed["sans"] else (parsed["cn"] if parsed else ""))
    if live_port:
        live_info = probe_live(live_port, sni_hint)
        if not parsed and mode == "panel_acme" and live_info:
            parsed = live_info
            exists = True
            live_check = "match"
        elif parsed and live_info:
            if live_info["fingerprint"] == parsed["fingerprint"]:
                live_check = "match"
            else:
                live_check = "mismatch"
                problems.append(f"На порту {live_port} отдаётся другой сертификат — нажмите «Применить сертификаты»")
        elif parsed:
            live_check = "unreachable"

    source_synced = None
    if source_cert and os.path.isfile(source_cert) and parsed:
        src_parsed = parse_x509(pem_file=source_cert)
        if src_parsed:
            source_synced = (src_parsed["fingerprint"] == parsed["fingerprint"])
            if not source_synced:
                problems.append("Копия отстаёт от исходного сертификата — нажмите «Применить сертификаты»")

    san_ok = True
    if parsed and expected:
        cand_names = list(parsed["sans"])
        if not cand_names and parsed["cn"]:
            cand_names.append(parsed["cn"])
        missing = [h for h in expected if not match_san(h, cand_names)]
        if missing:
            san_ok = False
            problems.append("В сертификате нет домена: " + ", ".join(missing))

    status = "ok"
    days_left = parsed["days_left"] if parsed else None
    if not exists or not parsed:
        status = "error"
        problems.insert(0, "Файл сертификата не найден или повреждён")
    elif key_matches is False or not san_ok:
        status = "error"
    elif days_left is not None and days_left <= 0:
        status = "expired"
        problems.insert(0, "Срок действия сертификата истёк")
    elif days_left is not None and days_left < 14:
        status = "urgent"
        problems.append(f"Истекает менее чем через 14 дней (осталось {days_left} дн.)")
    elif days_left is not None and days_left < 30:
        status = "warn"
        problems.append(f"Скоро истекает (осталось {days_left} дн.)")
    elif live_check == "mismatch" or source_synced is False:
        status = "warn"

    certs.append({
        "id": cid,
        "role": cid,
        "title": title,
        "domain": domain or (parsed["sans"][0] if parsed and parsed["sans"] else (parsed["cn"] if parsed else "")),
        "domains": parsed["sans"] if parsed else [],
        "mode": mode,
        "cert_path": cert_path,
        "exists": exists,
        "key_matches": key_matches,
        "san_ok": san_ok,
        "issuer": parsed["issuer"] if parsed else "",
        "not_before": parsed["not_before"] if parsed else "",
        "not_after": parsed["not_after"] if parsed else "",
        "days_left": days_left,
        "fingerprint": parsed["fingerprint"][:29] if parsed and parsed["fingerprint"] else "",
        "live_port": int(live_port) if live_port.isdigit() else 0,
        "live_check": live_check,
        "source_synced": source_synced,
        "status": status,
        "problems": problems,
    })

renewal["letsencrypt_needed"] = le_needed
days_vals = [c["days_left"] for c in certs if c["days_left"] is not None]
counts = {"ok": 0, "warn": 0, "urgent": 0, "error": 0}
for c in certs:
    if c["status"] == "ok":
        counts["ok"] += 1
    elif c["status"] == "warn":
        counts["warn"] += 1
    elif c["status"] == "urgent":
        counts["urgent"] += 1
    else:
        counts["error"] += 1

renewal_warn = bool(le_needed and (not renewal["certbot_installed"] or not renewal["scheduler_active"] or not renewal["deploy_hook_current"]))
summary = {
    "total": len(certs),
    "ok": counts["ok"],
    "warn": counts["warn"],
    "urgent": counts["urgent"],
    "error": counts["error"],
    "min_days_left": min(days_vals) if days_vals else None,
    "needs_attention": bool(counts["warn"] or counts["urgent"] or counts["error"] or renewal_warn),
}
print(json.dumps({"certs": certs, "renewal": renewal, "summary": summary}, ensure_ascii=False))
PY
}

certs_show_status() {
    local _json; _json=$(certs_status_json) || return 1
    python3 -I - "$_json" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
certs, ren, summ = d["certs"], d["renewal"], d["summary"]
print("")
print("  ► СЕРТИФИКАТЫ И АВТОПРОДЛЕНИЕ")
print("  ─────────────────────────────")
if not certs:
    print("  Активных TLS-сертификатов не найдено (Selfmask, WEB и HTTPS панели не настроены).")
else:
    st_lbl = {"ok": "OK", "warn": "ВНИМАНИЕ", "urgent": "СРОЧНО", "expired": "ИСТЁК", "error": "ОШИБКА"}
    live_lbl = {"match": "совпадает", "mismatch": "ДРУГОЙ на порту", "unreachable": "порт недоступен", "skip": "—"}
    for c in certs:
        days = f"{c['days_left']} дн." if c["days_left"] is not None else "—"
        na = c["not_after"][:10] if c["not_after"] else "—"
        print(f"  [{st_lbl.get(c['status'], c['status'])}] {c['title']} ({c['mode']}): {c['domain'] or '—'}")
        print(f"       Издатель: {c['issuer'] or '—'} · До: {na} ({days}) · Живой порт {c['live_port'] or '—'}: {live_lbl.get(c['live_check'], c['live_check'])}")
        if c["cert_path"]:
            print(f"       Файл: {c['cert_path']}")
        for p in c["problems"]:
            print(f"       ! {p}")
print("")
print("  Автопродление:")
print(f"    certbot:     {'установлен' if ren['certbot_installed'] else 'не установлен'} (конфигов renewal: {ren['renewal_configs']})")
print(f"    Расписание:  {ren['scheduler']} ({'активно' if ren['scheduler_active'] else 'не активно'}){(' · ' + ren['next_run']) if ren['next_run'] else ''}")
hook_st = "актуален" if ren["deploy_hook_current"] else ("устарел — выполните mtproxyl certs repair-renew" if ren["deploy_hook_exists"] else "отсутствует")
print(f"    Deploy-hook: {hook_st}")
p80 = {"free": "свободен", "managed": f"занят нашим {ren['port80_holder'] or 'фронтендом'}", "busy": f"занят: {ren['port80_holder'] or '?'}"}
print(f"    Порт 80:     {p80.get(ren['port80_status'], ren['port80_status'])}")
print("")
PY
}

_certs_panel_match_source() {
    local _panel_crt="$1" _cand="$2"
    [ -n "$_cand" ] && [ -f "${_cand}/fullchain.pem" ] && [ -f "${_cand}/privkey.pem" ] || return 1
    if [ ! -f "$_panel_crt" ]; then
        return 0
    fi
    local _pnames _cnames _n
    _pnames=$(openssl x509 -in "$_panel_crt" -noout -text 2>/dev/null \
        | grep -oE 'DNS:[^,[:space:]]+' | cut -d: -f2 | sort -u || true)
    [ -n "$_pnames" ] || return 1
    _cnames=$(openssl x509 -in "${_cand}/fullchain.pem" -noout -text 2>/dev/null \
        | grep -oE 'DNS:[^,[:space:]]+' | cut -d: -f2 | sort -u || true)
    while IFS= read -r _n; do
        [ -n "$_n" ] || continue
        grep -Fxq "$_n" <<< "$_cnames" && return 0
    done <<< "$_pnames"
    return 1
}

certs_apply() {
    check_root
    local _from_hook=""
    if [ "${1:-}" = "--from-hook" ]; then _from_hook="${2:-}"; fi
    local _ok=true _sm_dir="" _web_dir=""
    _sm_dir=$(_selfmask_cert_dir 2>/dev/null || true)
    if declare -F web_is_enabled >/dev/null && web_is_enabled 2>/dev/null; then
        _web_dir=$(web_cert_dir 2>/dev/null || true)
    fi

    if [ -z "$_from_hook" ] && [ "${SELFMASK_ENABLED:-false}" = true ] && [ "${SELFMASK_CERT_MODE:-letsencrypt}" = external ]; then
        if ! _selfmask_external_validate "$_sm_dir" "${SELFMASK_DOMAIN:-}"; then
            log_error "Внешний сертификат Selfmask не прошёл проверку"
            return 1
        fi
    fi

    if declare -F mtdd_own_tls_active >/dev/null && mtdd_own_tls_active; then
        log_info "Синхронизация mtdd own_tls..."
        mtdd_web_direct_sync_cert "${_from_hook}" own || _ok=false
    fi

    if declare -F mtdd_web_direct_active >/dev/null && mtdd_web_direct_active; then
        log_info "Синхронизация mtdd прямой WEB TLS..."
        mtdd_web_direct_sync_cert "${_from_hook}" || _ok=false
    fi

    local _need_front_reload=true
    if [ -n "$_from_hook" ]; then
        _need_front_reload=false
        if { [ -n "$_sm_dir" ] && _certs_same_dir "$_from_hook" "$_sm_dir"; } \
           || { [ -n "$_web_dir" ] && _certs_same_dir "$_from_hook" "$_web_dir"; }; then
            _need_front_reload=true
        fi
    fi
    if [ "$_need_front_reload" = true ] && declare -F front_is_active >/dev/null && front_is_active 2>/dev/null; then
        local _fsvc; _fsvc=$(front_service 2>/dev/null || true)
        if [ -n "$_fsvc" ]; then
            log_info "Перезагрузка фронтенда (${_fsvc})..."
            systemctl reload "$_fsvc" 2>/dev/null || systemctl restart "$_fsvc" || _ok=false
        fi
    fi

    if [ "${API_TLS:-off}" = selfmask ] && systemctl is-active --quiet "${API_SERVICE:-mtproxyl-api.service}" 2>/dev/null; then
        if [ -z "$_from_hook" ] || { [ -n "$_sm_dir" ] && _certs_same_dir "$_from_hook" "$_sm_dir"; }; then
            local _api_crt="${API_TLS_DIR:-${INSTALL_DIR}/api/tls}/cert.pem" _afp_old="" _afp_new=""
            [ -f "$_api_crt" ] && _afp_old=$(openssl x509 -in "$_api_crt" -noout -fingerprint -sha256 2>/dev/null || true)
            log_info "Синхронизация сертификата API управления..."
            if _api_sync_tls; then
                _afp_new=$(openssl x509 -in "$_api_crt" -noout -fingerprint -sha256 2>/dev/null || true)
                if [ -z "$_from_hook" ] || [ "$_afp_new" != "$_afp_old" ]; then
                    systemctl restart "${API_SERVICE:-mtproxyl-api.service}" || _ok=false
                fi
            else
                _ok=false
            fi
        fi
    fi

    local _pcfg _pcerts="${PANEL_CERTS_DIR:-/var/lib/mtproxyl-panel/certs}"
    _pcfg=$(_certs_panel_cfg)
    if [ -f "$_pcfg" ] && grep -q "^cert_file *= *\"${_pcerts}/panel.crt\"" "$_pcfg" 2>/dev/null; then
        local _src_dir="" _cand
        if [ -n "$_from_hook" ]; then
            if _certs_panel_match_source "${_pcerts}/panel.crt" "$_from_hook"; then
                _src_dir="$_from_hook"
            fi
        else
            for _cand in "$_sm_dir" "$_web_dir"; do
                if _certs_panel_match_source "${_pcerts}/panel.crt" "$_cand"; then
                    _src_dir="$_cand"; break
                fi
            done
        fi
        if [ -n "$_src_dir" ]; then
            local _fp_old="" _fp_new=""
            [ -f "${_pcerts}/panel.crt" ] && _fp_old=$(openssl x509 -in "${_pcerts}/panel.crt" -noout -fingerprint -sha256 2>/dev/null || true)
            _fp_new=$(openssl x509 -in "${_src_dir}/fullchain.pem" -noout -fingerprint -sha256 2>/dev/null || true)
            if [ -n "$_fp_new" ] && [ "$_fp_new" != "$_fp_old" ]; then
                log_info "Обновление сертификата веб-панели..."
                if install -o mtproxyl-panel -g mtproxyl-panel -m 0644 "${_src_dir}/fullchain.pem" "${_pcerts}/panel.crt" \
                   && install -o mtproxyl-panel -g mtproxyl-panel -m 0600 "${_src_dir}/privkey.pem" "${_pcerts}/panel.key"; then
                    systemctl restart "${PANEL_SERVICE:-mtproxyl-panel}" 2>/dev/null || _ok=false
                else
                    _ok=false
                fi
            fi
        fi
    fi

    if [ "${SELFMASK_ENABLED:-false}" = true ] && [ -n "$_sm_dir" ] && [ -f "${_sm_dir}/fullchain.pem" ] \
       && [ "${MTPROXYL_MODE:-manager}" = manager ] && ! _superexpert_active 2>/dev/null; then
        if [ -z "$_from_hook" ] || _certs_same_dir "$_from_hook" "$_sm_dir"; then
            local _new_len; _new_len=$(tls_cert_len_from_file "${_sm_dir}/fullchain.pem" 2>/dev/null || true)
            if [[ "$_new_len" =~ ^[0-9]+$ ]] && [ "$_new_len" -ge 512 ] && [ "$_new_len" -le 65536 ] \
               && [ "$_new_len" != "${FAKE_CERT_LEN:-2048}" ]; then
                FAKE_CERT_LEN="$_new_len"
                save_settings || true
                if is_proxy_running 2>/dev/null; then
                    load_secrets; load_upstreams
                    reload_proxy_config 2>/dev/null || true
                fi
            fi
        fi
    fi

    if [ -z "$_from_hook" ]; then
        _certs_record_change "$([ "$_ok" = true ] && echo ok || echo error)" "certs" "Применение сертификатов в службы"
    fi
    if [ "$_ok" = true ]; then
        log_success "Сертификаты применены во все активные службы"
        return 0
    fi
    log_error "Часть служб не удалось обновить — проверьте mtproxyl certs status"
    return 1
}

certs_check() {
    certs_show_status
    local _le_dir="${CERTS_LE_RENEWAL_DIR:-/etc/letsencrypt/renewal}" _has_le=false
    if [ -d "$_le_dir" ] && [ -n "$(find "$_le_dir" -maxdepth 1 -name '*.conf' 2>/dev/null | head -1)" ]; then
        _has_le=true
    fi
    if [ "$_has_le" != true ]; then
        log_info "Конфигураций Let's Encrypt (${_le_dir}/*.conf) нет — dry-run certbot не требуется"
        return 0
    fi
    if ! command -v certbot >/dev/null 2>&1; then
        log_error "certbot не установлен — автопродление Let's Encrypt невозможно"
        return 1
    fi
    check_root
    log_info "Запуск пробного продления (certbot renew --dry-run)..."
    if certbot renew --dry-run; then
        log_success "Пробное продление Let's Encrypt (dry-run) прошло успешно"
        return 0
    fi
    log_error "Пробное продление (dry-run) завершилось с ошибкой — проверьте DNS, порт 80 и webroot"
    return 1
}

certs_renew() {
    check_root
    local _force=false _le_dir="${CERTS_LE_RENEWAL_DIR:-/etc/letsencrypt/renewal}"
    [ "${1:-}" != "--force" ] || _force=true
    if ! command -v certbot >/dev/null 2>&1; then
        log_error "certbot не установлен"
        return 1
    fi
    if [ ! -d "$_le_dir" ] || [ -z "$(find "$_le_dir" -maxdepth 1 -name '*.conf' 2>/dev/null | head -1)" ]; then
        log_error "Нет сертификатов Let's Encrypt для продления"
        return 1
    fi
    _selfmask_install_deploy_hook 2>/dev/null || true
    local -a _args=(renew)
    [ "$_force" != true ] || _args+=(--force-renewal)
    log_info "Запуск certbot ${_args[*]}..."
    if ! certbot "${_args[@]}"; then
        _certs_record_change error "certs" "Продление сертификатов Let's Encrypt${_force:+ (--force)}"
        log_error "Продление certbot завершилось с ошибкой"
        return 1
    fi
    certs_apply || return 1
    _certs_record_change ok "certs" "Продление сертификатов Let's Encrypt${_force:+ (--force)}"
    log_success "Продление сертификатов завершено"
}

certs_repair_renew() {
    check_root
    _selfmask_setup_renewal || return 1
    if systemctl list-unit-files certbot.timer &>/dev/null 2>&1; then
        systemctl enable --now certbot.timer >/dev/null 2>&1 || true
    fi
    _certs_record_change ok "certs" "Обновление deploy-hook и автопродления"
    log_success "Автопродление и deploy-hook обновлены"
}

tui_certs_menu() {
    while true; do
        clear_screen
        certs_show_status
        echo -e "  ${CYAN}[1]${NC}  Проверить продление (certbot --dry-run)"
        echo -e "  ${CYAN}[2]${NC}  Применить сертификаты с диска в службы"
        echo -e "  ${CYAN}[3]${NC}  Продлить сертификаты Let's Encrypt"
        echo -e "  ${YELLOW}[4]${NC}  Принудительно перевыпустить (--force)"
        echo -e "  ${CYAN}[5]${NC}  Починить / обновить автопродление и хук"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        declare -F tui_show_notice >/dev/null && tui_show_notice
        local _c; _c=$(read_choice "выбор" "0")
        case "$_c" in
            1) certs_check || true; press_any_key ;;
            2) certs_apply || true; press_any_key ;;
            3) certs_renew || true; press_any_key ;;
            4)
                echo -en "  ${YELLOW}Принудительный перевыпуск расходует лимиты Let's Encrypt. Продолжить? [y/N]:${NC} "
                local _y; read_line _y
                [[ "${_y,,}" == y || "${_y,,}" == yes ]] && { certs_renew --force || true; }
                press_any_key ;;
            5) certs_repair_renew || true; press_any_key ;;
            0|""|q|Q) return ;;
            *) declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${_c}" ;;
        esac
    done
}

handle_certs_command() {
    local _sub="${1:-status}"; shift || true
    case "$_sub" in
        status)
            if [ "${1:-}" = "--json" ]; then certs_status_json; else certs_show_status; fi ;;
        check|dry-run)
            certs_check ;;
        renew)
            certs_renew "${1:-}" ;;
        apply)
            certs_apply "$@" ;;
        repair-renew)
            certs_repair_renew ;;
        menu)
            tui_certs_menu ;;
        *)
            echo "Использование: mtproxyl certs [status [--json] | check | renew [--force] | apply | repair-renew | menu]"
            return 1 ;;
    esac
}
