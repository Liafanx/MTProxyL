#!/bin/bash
# WEB mtdd использует общий frontend и отдельный HTTP backend заглушки.

# Проверяем тот же файл, который будет читать конфиг, включая кандидат обновления.
mtdd_supports() (
    local feature="$1" bin probe
    if mtdd_mgr_active; then
        bin="${MTDD_MGR_CHECK_BIN:-$MTDD_MGR_BIN}"
    else
        bin=$(mtdd_bin) || return 1
    fi
    [ -x "$bin" ] || return 1
    probe=$(mktemp) || return 1
    trap 'rm -f "$probe"' EXIT
    jq -nc --arg feature "$feature" --arg users "$probe.users" '
      {tls_domain:"example.org",public_host:"127.0.0.1",proxy_host:"127.0.0.1",proxy_port:14443,
       control_host:"127.0.0.1",control_port:19090,metrics_port:0,workers:1,users_path:$users,
       api_token_env:"MTPROXYL_PROBE_TOKEN",modes:["ee","web"],web:{enabled:true,
       listen:"127.0.0.1:18080",hosts:["web.example.org"],decoy:"127.0.0.1:18081"}}
       | if $feature=="own_tls" then .own_tls={cert_path:"/cert.pem",key_path:"/key.pem",site:"127.0.0.1:15081"}
         elif $feature=="webrtc" then .web += {carriers:["websocket","webrtc"],rtc_listen:["0.0.0.0:443"],rtc_public_ip:"192.0.2.1"}
         elif $feature=="http2" then .web += {http2:true,tls_cert_path:"/cert.pem",tls_key_path:"/key.pem"}
         elif $feature=="carriers" then .web.carriers=["websocket","https"]
         else error("unknown feature") end' > "$probe" || return 1
    MTPROXYL_PROBE_TOKEN="" "$bin" --config "$probe" --check-config >/dev/null 2>&1
)

_mtdd_carriers_filter() {
    tr ',' '\n' <<< "$1" | awk '/^(websocket|https|webrtc)$/ && !seen[$0]++' | paste -sd, -
}

_mtdd_carriers_valid() {
    [[ "$1" =~ ^(websocket|https|webrtc)(,(websocket|https|webrtc)){0,2}$ ]] &&
        [ "$1" = "$(_mtdd_carriers_filter "$1")" ] &&
        { [[ "$1" != *webrtc* ]] || [[ "$1" =~ ^(webrtc,)?websocket(,|$) ]]; }
}

_mtdd_web_transport() {
    local src="${MTDD_MGR_TUNE:-}" list="${WEB_CARRIERS:-}" first="${WEB_CARRIER:-websocket}" tcp
    mtdd_mgr_active || src="${DETECTED_CONFIG_PATH:-}"
    if [ -z "$list" ] && [ -s "$src" ]; then
        list=$(jq -er 'if .web.carriers != null then .web.carriers | join(",") else "" end' "$src") || return 1
    fi
    if [ -n "$list" ]; then
        if [[ "$list" == *-lanes* ]]; then list=$(_mtdd_carriers_filter "$list"); fi
        if [ -n "$list" ] && ! _mtdd_carriers_valid "$list"; then
            echo "mtdd: проверьте порядок и повторы web.carriers" >&2; return 1
        fi
    fi
    if [ -z "$list" ]; then
        if [ "$first" = https ]; then list=https; else list=websocket,https; fi
    fi
    # В Manager один старый список из settings.conf не включает UDP.
    local rtc="${WEB_MTDD_RTC:-}"
    if mtdd_mgr_active && [[ "$rtc" != *@* ]]; then rtc=off; fi
    if [[ "$list" == *webrtc* ]] && { [ "$rtc" = off ] || ! mtdd_supports webrtc; }; then
        list=$(tr ',' '\n' <<< "$list" | grep -vx webrtc | paste -sd, -)
    fi
    if mtdd_supports carriers; then
        jq -nc --arg list "$list" '{carriers:($list|split(","))}'
    else
        tcp="${list#webrtc,}"
        jq -nc --arg first "${tcp%%,*}" '{carrier:$first}'
    fi
}

_mtdd_rtc_json() {
    python3 -I - "$1" <<'PYRTC'
import ipaddress, json, sys
try:
    public, listeners = sys.argv[1].split("@")
    public = ipaddress.IPv4Address(public)
    if public.is_unspecified or public.is_multicast or public.is_loopback or public.is_reserved:
        raise ValueError()
    items = listeners.split(",")
    ports = set()
    for item in items:
        host, port = item.split(":")
        host = ipaddress.IPv4Address(host)
        if host.is_multicast or host.is_reserved or not port.isdecimal() or not 1 <= int(port) <= 65535:
            raise ValueError()
        ports.add(int(port))
    if not 1 <= len(items) <= 4 or len(ports) != len(items):
        raise ValueError()
    print(json.dumps({"rtc_public_ip":str(public),"rtc_listen":items}))
except ValueError:
    sys.exit("WebRTC: нужен IPv4@IPv4:порт с 1–4 адресами через запятую и разными портами")
PYRTC
}

_mtdd_valid_rtc() {
    case "$1" in ""|off|auto) return 0 ;; esac
    _mtdd_rtc_json "$1" >/dev/null
}

_mtdd_transport_options() {
    local transport="$1" rtc='{}' h2="${WEB_MTDD_HTTP2:-auto}"
    if [ "$h2" != auto ] && mtdd_supports http2; then
        if [ "$h2" = true ] && ! web_mtdd_native_tls; then
            echo "mtdd: HTTP/2 требует встроенного TLS" >&2; return 1
        fi
        transport=$(jq -c --argjson h "$h2" '.http2=$h' <<< "$transport") || return 1
    fi
    case "${WEB_MTDD_RTC:-}" in
        auto|"") ;;
        off) ;;
        *) if [[ "$transport" == *webrtc* ]] && mtdd_supports webrtc; then
               rtc=$(_mtdd_rtc_json "$WEB_MTDD_RTC") || return 1
           fi ;;
    esac
    jq -c --argjson rtc "$rtc" '. + $rtc' <<< "$transport"
}

mtdd_transport_command() {
    web_is_mtdd || { log_error "Нужен движок mtdd"; return 1; }
    local kind="$1" value="${2:-}" list="${4:-websocket,https,webrtc}"
    [[ "$kind:$value" == webrtc:off ]] || mtdd_supports "$kind" || { log_error "В этой сборке mtdd нет $kind"; return 1; }
    case "$kind:$value" in
        http2:on) web_set_param WEB_MTDD_HTTP2 true ;;
        http2:off) web_set_param WEB_MTDD_HTTP2 false ;;
        webrtc:off)
            web_set_param WEB_MTDD_RTC off ;;
        webrtc:on)
            _mtdd_carriers_valid "$list" && [[ "$list" == *webrtc* ]] || { log_error "Проверьте порядок WebRTC"; return 1; }
            _mtdd_rtc_json "${3:-}" >/dev/null || return 1
            WEB_CARRIERS="$list"; WEB_CARRIER=websocket
            web_set_param WEB_MTDD_RTC "${3:-}" ;;
        *) log_error "mtproxyl web http2 on|off или web webrtc on IPv4@IPv4:порт[,IPv4:порт] [порядок] | off"; return 1 ;;
    esac
}

mtdd_web_defaults_json() {
    local _decoy="127.0.0.1:15081" _transport
    _transport=$(_mtdd_web_transport) || return 1
    _transport=$(_mtdd_transport_options "$_transport") || return 1
    if [ "${WEB_DECOY_MODE:-empty}" = http_upstream ]; then
        _decoy=$(python3 -I - "${WEB_DECOY_UPSTREAM:-}" <<'PY'
import sys, urllib.parse
u = urllib.parse.urlsplit(sys.argv[1])
if u.scheme != 'http' or not u.hostname or u.username or u.password or u.path not in ('', '/') or u.query or u.fragment:
    raise SystemExit('mtdd: HTTP-origin должен иметь вид http://IP:порт без пути')
host = u.hostname
import ipaddress, socket
try:
    ipaddress.ip_address(host)
except ValueError:
    addresses = sorted({row[4][0] for row in socket.getaddrinfo(host, u.port or 80, type=socket.SOCK_STREAM)})
    if not addresses or any(not ipaddress.ip_address(a).is_private for a in addresses):
        raise SystemExit('mtdd: HTTP-origin должен разрешаться в частные адреса')
    host = addresses[0]
print(('[%s]' % host if ':' in host else host) + ':' + str(u.port or 80))
PY
        ) || return 1
    fi
    jq -nc --arg listen "${WEB_LISTEN_ADDR:-127.0.0.1}:${WEB_LISTEN_PORT:-15080}" \
        --argjson hosts "$(web_hostnames | jq -Rsc 'split("\n") | map(select(length > 0))')" \
        --arg path "${WEB_BASE_PATH:-}" --argjson transport "$_transport" \
        --arg trusted "${WEB_TRUSTED_PROXY_CIDRS:-127.0.0.1/32}" --arg decoy "$_decoy" \
        '$transport + {listen:$listen,hosts:$hosts,trusted_proxies:($trusted|split(",")),decoy:$decoy}
        + (if $path == "" then {} else {base_path:$path} end)'
}

mtdd_web_prepare_decoy() {
    local _unit=mtproxyl-web-decoy _port=15081 _root
    if [ "${1:-}" = own ]; then
        _unit=mtproxyl-own-tls; _port=15083
        _root="${SELFMASK_SITE_DIR:-/var/www/mtproxyl-selfmask}"
        [[ "$_root" =~ ^/[a-zA-Z0-9._/-]+$ ]] && [ -d "$_root" ] || return 1
    else
        [ "${WEB_DECOY_MODE:-empty}" != http_upstream ] || return 0
        _root=$(web_effective_decoy_dir)
    fi
    local _arch _bin
    _arch=$(_front_arch) || return 1
    _bin=$(_front_static_bin)
    if [ ! -x "$_bin" ]; then
        local _ssha=""
        _ssha=$(_front_static_sha256 "$_arch" 2>/dev/null) || true
        mkdir -p "${_bin%/*}" || return 1
        _front_download "$FRONT_HAPROXY_RELEASE_TAG" "mtproxyl-static-linux-${_arch}" "$_bin" "$_ssha" \
            && chmod 755 "$_bin" || { rm -f "$_bin"; return 1; }
    fi
    # Пути проверяются WEB-валидатором до записи unit.
    [[ "$_root" != *$'\n'* && "$_root" != *'"'* && "$_root" != *'%'* && "$_root" != *'\\'* ]] || return 1
    cat > /etc/systemd/system/${_unit}.service <<EOF
[Unit]
Description=MTProxyL WEB decoy
After=network.target

[Service]
ExecStart=${_bin} -listen 127.0.0.1:${_port} -root "${_root}"
Restart=on-failure
RestartSec=3
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=read-only
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload && systemctl enable "${_unit}.service" >/dev/null 2>&1 \
        && systemctl restart "${_unit}.service"
}

mtdd_web_links() {
    local _name="${1:-}" _url
    _url=/v1/users
    [ -z "$_name" ] || _url="/v1/users/${_name}/links"
    if [ -n "$_name" ]; then
        _mtdd_call GET "$_url" | jq -r '.links.web[]?.native'
        return "${PIPESTATUS[0]}"
    fi
    local _names _n _doc
    _names=$(_mtdd_call GET /v1/users) || return 1
    while IFS= read -r _n; do
        [ -n "$_n" ] || continue
        _doc=$(_mtdd_call GET "/v1/users/${_n}/links") || return 1
        jq -r --arg name "$_n" '.links.web[]? | "\($name): \(.native)"' <<< "$_doc"
    done < <(jq -r '.users[]?.name' <<< "$_names")
}

_engine_web_emit_kv() {
    local _k="$1" _v="${!1:-}"
    _v="${_v//\'/}"; _v="${_v//$'\r'/}"; _v="${_v//$'\n'/ }"
    printf "%s='%s'\n" "$_k" "$_v"
}

engine_web_snapshot() {
    local _to="$1" _file="${INSTALL_DIR}/cache/engine-web-${1}.conf" _entry _key _tmp
    mkdir -p "${_file%/*}" || return 1
    _tmp=$(mktemp "${_file}.XXXXXX") || return 1
    chmod 600 "$_tmp"
    {
        for _key in WEB_ENABLED PROXY_MODE MTDD_WEB_DIRECT; do _engine_web_emit_kv "$_key"; done
        for _entry in "${_WEB_SETTABLE[@]}"; do
            _key="${_entry%%|*}"
            _engine_web_emit_kv "$_key"
        done
    } > "$_tmp"
    mv -f "$_tmp" "$_file"
}

engine_web_changes() {
    local _to="$1"
    if [ -f "${INSTALL_DIR}/cache/engine-web-${_to}.conf" ]; then
        echo "Восстановление сохранённых WEB-настроек ${_to}"
    elif [ "$_to" = mtdd ] && [ "${WEB_ENABLED:-false}" = true ]; then
        case "${WEB_CARRIER:-websocket}" in https|websocket) ;; *) echo 'Смена carrier на websocket' ;; esac
        [ -z "${WEB_CARRIERS:-}" ] || echo "Носители mtdd: $(_mtdd_carriers_filter "$WEB_CARRIERS")"
        [ "${WEB_SECRET_MODE:-dd}" = dd ] || echo 'WEB-ссылки с представлением секрета dd'
        [[ "${WEB_HOSTS:-}" != *'*'* ]] || echo 'Удаление шаблонов из списка дополнительных WEB-доменов'
    fi
}

_engine_web_key_allowed() {
    local _k="$1" _entry
    case "$_k" in WEB_ENABLED|PROXY_MODE|MTDD_WEB_DIRECT) return 0 ;; esac
    for _entry in "${_WEB_SETTABLE[@]}"; do
        [ "${_entry%%|*}" = "$_k" ] && return 0
    done
    return 1
}

engine_web_restore() {
    local _to="$1" _file="${INSTALL_DIR}/cache/engine-web-${1}.conf"
    if [ -f "$_file" ] && [ ! -L "$_file" ]; then
        local _line _k _v
        while IFS= read -r _line; do
            [[ "$_line" =~ ^[[:space:]]*# ]] && continue
            [[ "$_line" =~ ^[[:space:]]*$ ]] && continue
            if [[ "$_line" =~ ^([A-Z_][A-Z0-9_]*)=\'([^\']*)\'$ ]]; then
                _k="${BASH_REMATCH[1]}"; _v="${BASH_REMATCH[2]}"
            elif [[ "$_line" =~ ^([A-Z_][A-Z0-9_]*)=\"([^\"]*)\"$ ]]; then
                _k="${BASH_REMATCH[1]}"; _v="${BASH_REMATCH[2]}"
            elif [[ "$_line" =~ ^([A-Z_][A-Z0-9_]*)=(.*)$ ]]; then
                _k="${BASH_REMATCH[1]}"; _v="${BASH_REMATCH[2]}"
                # Совместимость со старым форматом printf %q: убираем пустые кавычки и простые экраны.
                [ "$_v" = "''" ] && _v=""
                _v="${_v//\\/}"
            else
                continue
            fi
            if _engine_web_key_allowed "$_k"; then printf -v "$_k" '%s' "$_v"; fi
        done < "$_file"
        return 0
    elif [ "$_to" = mtdd ]; then
        case "${WEB_CARRIER:-websocket}" in https|websocket) ;; *) WEB_CARRIER=websocket ;; esac
        WEB_CARRIERS=$(_mtdd_carriers_filter "${WEB_CARRIERS:-}")
        if [ -n "$WEB_CARRIERS" ]; then
            local tcp="${WEB_CARRIERS#webrtc,}"
            WEB_CARRIER="${tcp%%,*}"
        fi
        WEB_SECRET_MODE=dd
        WEB_DEBUG=false; WEB_DEBUG_SIDEBAND=false
        WEB_HOSTS=$(printf '%s' "${WEB_HOSTS:-}" | tr ',' '\n' | awk 'NF && index($0,"*")==0' | paste -sd, -)
    fi
}

engine_web_switch_blockers() {
    declare -F web_is_enabled >/dev/null && web_is_enabled || return 0
    declare -F web_can_disable >/dev/null && ! web_can_disable || return 0
    if ! (engine_web_restore "$1"; web_is_enabled); then
        echo 'Возврат к профилю без WEB требует сначала освободить общий порт внешнего HAProxy'
    fi
    return 0
}

engine_web_prepare_start() {
    # Прямой WEB mtdd сам занимает :443, поэтому фронтенд нужно снять с :443 до старта движка.
    local _direct=false
    if declare -F mtdd_web_direct_active >/dev/null && mtdd_web_direct_active; then
        _direct=true
    fi
    if declare -F web_is_enabled >/dev/null && web_is_enabled && [ "$_direct" != true ]; then
        return 0
    fi
    if [ "$_direct" = true ]; then
        mtdd_web_direct_sync_cert >/dev/null 2>&1 || true
    fi
    if declare -F mtdd_own_tls_active >/dev/null && mtdd_own_tls_active; then
        mtdd_web_direct_sync_cert "" own >/dev/null 2>&1 || true
    fi
    if [ "${SELFMASK_ENABLED:-false}" = true ]; then
        _selfmask_configure_nginx && systemctl restart "$(front_service)" || return 1
    elif declare -F front_stop >/dev/null; then
        front_stop || return 1
    fi
    return 0
}

mtdd_web_target_snapshot_path() { echo "${INSTALL_DIR}/cache/mtdd-web-target-before.json"; }

mtdd_web_target_write() {
    local _snapshot _defaults _tmp _created=false
    _snapshot=$(mtdd_web_target_snapshot_path)
    _defaults=$(mtdd_web_defaults_json) || return 1
    mkdir -p "${_snapshot%/*}" || return 1
    if [ ! -f "$_snapshot" ]; then
        _created=true
        (umask 077; jq '{web,modes,proxy_host,proxy_port,proxy_protocol,proxy_protocol_allow,public_port}' \
            "$DETECTED_CONFIG_PATH" > "$_snapshot") || return 1
    fi
    _tmp=$(mktemp "${DETECTED_CONFIG_PATH}.web.XXXXXX") || return 1
    jq --argjson defaults "$_defaults" --argjson port "$(web_target_public_port)" \
        --argjson private "${WEB_MTPROXY_PORT:-15443}" \
        --argjson shared "$(web_layout_is_split && echo false || echo true)" '
        .web = ((.web // {} | del(.base_path,.carrier,.carriers) | if (($defaults.carriers // []) | index("webrtc")) then . else del(.rtc_listen,.rtc_public_ip) end) + $defaults + {enabled:true}) |
        .modes = (((.modes // ["ee"]) | map(select(. != "web"))) + ["web"]) |
        if $shared then .proxy_host="127.0.0.1" | .proxy_port=$private | .public_port=$port |
            .proxy_protocol=true | .proxy_protocol_allow=["127.0.0.1/32","::1/128"] else . end' \
        "$DETECTED_CONFIG_PATH" > "$_tmp" && mtdd_config_write_file "$_tmp"
    local _rc=$?
    rm -f "$_tmp"
    if [ "$_rc" -ne 0 ] && [ "$_created" = true ]; then rm -f "$_snapshot"; fi
    return $_rc
}

mtdd_web_target_unwrite() {
    local _snapshot _tmp
    _snapshot=$(mtdd_web_target_snapshot_path)
    [ -s "$_snapshot" ] || { log_error "Нет сохранённых настроек цели до WEB"; return 1; }
    _tmp=$(mktemp "${DETECTED_CONFIG_PATH}.web.XXXXXX") || return 1
    jq --slurpfile before "$_snapshot" 'reduce ($before[0] | to_entries[]) as $p (.;
        if $p.value == null then del(.[$p.key]) else .[$p.key]=$p.value end)' \
        "$DETECTED_CONFIG_PATH" > "$_tmp" && mtdd_config_write_file "$_tmp"
    local _rc=$?
    rm -f "$_tmp"
    return $_rc
}

mtdd_web_target_status() {
    jq --argjson supported "$(mtdd_supports carriers && echo true || echo false)" --arg version "$(web_engine_version)" '{enabled:(if has("modes") then (.modes|index("web")!=null) else (.web.enabled//false) end),
        engine_kind:"mtdd",engine_version:$version,proxy_mode:"target",mtproto_enabled:((.modes//["ee"])|any(.!="web")),
        frontend:"target",owner:"target",reanimator:true,hosts:(.web.hosts//[.tls_domain]),
        domain:(.web.hosts[0]//.tls_domain//""),carrier:(.web.carrier//.web.carriers[0]//"websocket"),carriers:((.web.carriers//[])|join(",")),carriers_supported:$supported,
        secret_mode:"dd",base_path:(.web.base_path//""),base_path_saved:(.web.base_path//""),path_supported:true,
        hosts_supported:true,public_port:(.public_port//.proxy_port),proxy_port:.proxy_port,
        listen_port:0,tls_port:0,mtproxy_port:0,layout:"target",decoy_mode:"http_upstream",decoy_dir:"",
        debug:false,sideband:false,problems:"",haproxy_ready:false,haproxy_cert:"",public_addr:(.public_host//"")}' "$DETECTED_CONFIG_PATH"
}

mtdd_web_direct_requested() {
    [ "${MTDD_WEB_DIRECT:-false}" = true ] && mtdd_mgr_active
}

mtdd_web_direct_active() {
    mtdd_web_direct_requested && web_is_enabled
}

mtdd_web_direct_decoy_port() { echo 15082; }

mtdd_web_direct_decoy_origin() { mtdd_web_defaults_json | jq -er '.decoy'; }

mtdd_web_direct_validate() {
    mtdd_mgr_active || { log_error "Прямой WEB доступен только в Manager с движком mtdd"; return 1; }
    [ "${NGINX_CUSTOM_ENABLED:-false}" != true ] || {
        log_error "Отключите собственный конфиг nginx в меню WEB Proxy перед переключением"; return 1; }
    [ "${WEB_FRONTEND:-nginx}" = nginx ] || {
        log_error "Внешний HAProxy управляет входом. В меню Frontend выберите nginx, Caddy или HAProxy под управлением MTProxyL"; return 1; }
    if ! web_is_only_mode && web_layout_is_split; then
        log_error "Порты разделены (split). Выберите общий порт 443 в меню «Раскладка портов»"; return 1
    fi
    if ! web_port_is_443; then
        log_error "Сейчас WEB использует порт $(web_public_port). Для прямого WEB нужен порт 443"; return 1
    fi
    if [ "${MASKING_ENABLED:-true}" != true ] && ! web_is_only_mode; then
        log_error 'Для прямого WEB включите «Настройки → Маскировка»'; return 1
    fi
    local _port="${WEB_TLS_PORT:-15444}" _decoy _used
    _decoy=$(mtdd_web_direct_decoy_port)
    local -a _ports=(80 443 "${WEB_LISTEN_PORT:-15080}" 15081 "${SELFMASK_NGINX_BACKEND_PORT:-8444}"
        "${PROXY_API_PORT:-9091}" "${PROXY_METRICS_PORT:-9090}")
    if front_is haproxy; then _ports+=("$FRONT_STATIC_PORT"); fi
    for _used in "${_ports[@]}"; do
        if [ "$_port" -eq "$_used" ] || [ "$_decoy" -eq "$_used" ]; then
            log_error "Порты заглушки :$_port или :$_decoy пересекаются со слушателем :$_used"
            return 1
        fi
    done
    if [ "$_port" -eq "$_decoy" ]; then
        log_error "TLS и HTTP заглушки требуют разных портов"
        return 1
    fi
    return 0
}

mtdd_web_direct_tls_dir() {
    printf '%s\n' "$MTDD_MGR_DIR/web-tls/current"
}

mtdd_web_direct_sync_cert() (
    local _lineage="${1:-}" _from _dest _parent _stage _old _link
    mtdd_mgr_names
    if [ "${2:-}" = own ]; then
        if [ "${SELFMASK_CERT_MODE:-}" = external ]; then
            _selfmask_external_validate "${SELFMASK_CERT_DIR:-}" "$SELFMASK_DOMAIN" || return 1
        fi
        _from=$(_selfmask_cert_dir) || return 1
        _dest="$MTDD_MGR_DIR/own-tls/current"
    else
        mtdd_web_direct_active || return 0
        _from=$(web_cert_dir) || return 1
        _dest=$(mtdd_web_direct_tls_dir)
    fi
    if [ -n "$_lineage" ] && [ "$(readlink -f -- "$_lineage")" != "$(readlink -f -- "$_from")" ]; then
        return 0
    fi
    if [ ! -r "$_from/fullchain.pem" ] || [ ! -r "$_from/privkey.pem" ]; then
        log_error "Не удалось прочитать fullchain.pem и privkey.pem из $_from. Проверьте выпуск сертификата и права доступа"
        return 1
    fi
    _parent="${_dest%/*}"
    if cmp -s "$_from/fullchain.pem" "$_dest/fullchain.pem" &&
       cmp -s "$_from/privkey.pem" "$_dest/privkey.pem"; then
        mtdd_web_tls_validate "$_dest/fullchain.pem" "$_dest/privkey.pem"
        return
    fi
    install -d -m 0750 -o root -g "$MTDD_MGR_USER" "$_parent" || return 1
    _stage=$(mktemp -d "$_parent/pair.XXXXXXXX") || return 1
    _link="$_stage.link"
    trap 'rm -f -- "$_link"; if [ "$(readlink -- "$_dest" 2>/dev/null)" != "${_stage##*/}" ]; then rm -rf -- "$_stage"; fi' EXIT
    chown root:"$MTDD_MGR_USER" "$_stage" && chmod 0750 "$_stage" &&
        install -m 0640 -o root -g "$MTDD_MGR_USER" "$_from/fullchain.pem" "$_stage/fullchain.pem" &&
        install -m 0640 -o root -g "$MTDD_MGR_USER" "$_from/privkey.pem" "$_stage/privkey.pem" &&
        mtdd_web_tls_validate "$_stage/fullchain.pem" "$_stage/privkey.pem" || return 1
    _old=$(readlink -- "$_dest" 2>/dev/null) || _old=""
    ln -s "${_stage##*/}" "$_link" && mv -fT "$_link" "$_dest" || return 1
    if [[ "$_old" =~ ^pair\.[A-Za-z0-9]{8}$ ]]; then rm -rf -- "$_parent/$_old"; fi
    if [ -n "$_lineage" ] && front_is_active; then systemctl reload "$(front_service)"; fi
)

mtdd_web_direct_command() {
    local _next _old="${MTDD_WEB_DIRECT:-false}"
    case "${1:-status}" in
        status)
            if mtdd_web_direct_active; then
                echo "mtdd принимает WEB напрямую, заглушку держит $(front_title)"
            elif mtdd_web_direct_requested; then
                echo 'Прямой режим выбран и заработает после включения WEB'
            else
                echo 'Прямой WEB mtdd выключен'
            fi
            return 0 ;;
        on)  _next=true; MTDD_WEB_DIRECT=true mtdd_web_direct_validate || return 1 ;;
        off) _next=false ;;
        *) log_error 'Использование: mtproxyl web direct on|off|status'; return 1 ;;
    esac
    [ "$_next" != "$_old" ] || { mtdd_web_direct_command status; return; }
    MTDD_WEB_DIRECT=$_next
    if mtdd_mgr_active && web_is_enabled; then
        if ! MTDD_WEB_DIRECT_PREVIOUS="$_old" MTPROXYL_QUIET_LINKS=true web_enable; then
            MTDD_WEB_DIRECT="$_old"
            log_error 'Не удалось переключить прямой WEB/TLS. Проверьте сообщение выше и состояние через mtproxyl web status'
            return 1
        fi
    elif ! save_settings; then
        MTDD_WEB_DIRECT="$_old"
        log_error 'Не удалось сохранить выбор прямого WEB/TLS в settings.conf'
        return 1
    fi
    mtdd_web_direct_command status
}

web_mtdd_native_tls() {
    mtdd_web_direct_active && return 0
    web_is_mtdd || return 1
    local _config="${DETECTED_CONFIG_PATH:-}"
    if mtdd_mgr_active; then _config="$MTDD_MGR_TUNE"; fi
    [ -s "$_config" ] && jq -e '(.web.tls_cert_path // "") != "" and (.web.tls_key_path // "") != ""' "$_config" >/dev/null 2>&1
}

mtdd_web_tls_validate() {
    local _cert="$1" _key="$2" _user _mask=true
    [[ "$_cert" = /* && "$_key" = /* && "$_cert" != *$'\n'* && "$_key" != *$'\n'* ]] \
        && [ -r "$_cert" ] && [ -r "$_key" ] || { log_error 'Укажите абсолютные пути читаемых PEM-файлов'; return 1; }
    if web_is_reanimator; then _mask=$(mtdd_cfg_get masking); else _mask="${MASKING_ENABLED:-true}"; fi
    if web_is_only_mode && mtdd_web_direct_active; then _mask=true; fi
    [ "$_mask" != false ] || { log_error 'Встроенный TLS mtdd требует включённой маскировки'; return 1; }
    openssl x509 -in "$_cert" -noout -checkend 0 >/dev/null 2>&1 && openssl pkey -in "$_key" -noout >/dev/null 2>&1 \
        || { log_error 'Проверьте PEM-файлы и срок действия сертификата'; return 1; }
    local _cert_pub _key_pub
    _cert_pub=$(openssl x509 -in "$_cert" -pubkey -noout | openssl pkey -pubin -outform DER 2>/dev/null | sha256sum)
    _key_pub=$(openssl pkey -in "$_key" -pubout -outform DER 2>/dev/null | sha256sum)
    [ "$_cert_pub" = "$_key_pub" ] || { log_error 'Сертификат и приватный ключ не совпадают'; return 1; }
    _user="${MTDD_MGR_USER:-root}"
    if web_is_reanimator; then _user=$(systemctl show "${MTDD_UNIT:-mtdd.service}" -p User --value 2>/dev/null); _user="${_user:-root}"; fi
    runuser -u "$_user" -- test -r "$_cert" && runuser -u "$_user" -- test -r "$_key" \
        || { log_error "Пользователь ${_user} должен читать оба PEM-файла"; return 1; }
    { [ -d /sys/module/tls ] || modprobe tls 2>/dev/null; } || { log_error 'Ядро не поддерживает TLS/kTLS'; return 1; }
}

mtdd_web_prepare_tls() {
    mtdd_web_direct_active && return 0
    web_mtdd_native_tls || return 0
    local _config="${DETECTED_CONFIG_PATH:-}" _cert _key
    mtdd_mgr_active && _config="$MTDD_MGR_TUNE"
    _cert=$(jq -r '.web.tls_cert_path' "$_config"); _key=$(jq -r '.web.tls_key_path' "$_config")
    mtdd_web_tls_validate "$_cert" "$_key" || return 1
    mtdd_web_persist_ktls
}

mtdd_web_persist_ktls() {
    mkdir -p /etc/modules-load.d && printf 'tls\n' > /etc/modules-load.d/mtproxyl-web-tls.conf
}

_mtdd_web_tls_apply() {
    local _cert="${1:-}" _key="${2:-}"
    if [ "$_cert" = off ]; then
        mtdd_config_set 'web.tls_cert_path=@unset' 'web.tls_key_path=@unset' || return 1
    else
        mtdd_config_set "web.tls_cert_path=$(jq -nc --arg v "$_cert" '$v')" \
            "web.tls_key_path=$(jq -nc --arg v "$_key" '$v')" || return 1
    fi
    if web_is_enabled; then web_enable; else log_info 'Настройки TLS сохранены; применятся при включении WEB'; fi
}

mtdd_web_tls() {
    if mtdd_web_direct_active; then
        log_error 'В прямом режиме PEM берётся из настроек WEB. Для ручной пары выключите режим командой mtproxyl web direct off'
        return 1
    fi
    if web_is_reanimator && web_target_foreign_web && ! _web_target_has_block; then
        log_error 'WEB цели настроен отдельно; управляйте TLS в конфиге цели'
        return 1
    fi
    web_is_mtdd || { log_error 'Встроенный TLS доступен у mtdd'; return 1; }
    [ "${1:-}" = off ] || mtdd_web_tls_validate "${1:-}" "${2:-}" || return 1
    local _backup _config="${DETECTED_CONFIG_PATH:-}" _rc
    mtdd_mgr_active && _config="$MTDD_MGR_CONFIG"
    _backup=$(mktemp -d) || return 1
    cp -p "$_config" "${_backup}/config" || { rm -rf "$_backup"; return 1; }
    if mtdd_mgr_active && [ -f "$MTDD_MGR_TUNE" ]; then cp -p "$MTDD_MGR_TUNE" "${_backup}/tune"; fi
    _mtdd_web_tls_apply "$@"; _rc=$?
    if [ "$_rc" -ne 0 ]; then
        cp -p "${_backup}/config" "$_config"
        if mtdd_mgr_active; then
            if [ -f "${_backup}/tune" ]; then cp -p "${_backup}/tune" "$MTDD_MGR_TUNE"; else rm -f "$MTDD_MGR_TUNE"; fi
        fi
        if web_is_enabled; then web_enable >/dev/null 2>&1 || log_error 'Не удалось восстановить WEB после ошибки TLS'; fi
    fi
    rm -rf "$_backup"
    return "$_rc"
}

mtdd_web_tls_host() {
    if web_layout_is_split && ! web_is_only_mode && [ -n "${PROXY_BIND_IP:-}" ]; then
        echo "$PROXY_BIND_IP"
    else
        echo 127.0.0.1
    fi
}

mtdd_web_tls_port() {
    if mtdd_web_direct_active; then web_public_port; return; fi
    if web_layout_is_split && ! web_is_only_mode; then
        web_is_reanimator && web_target_public_port || echo "${PROXY_PORT:-443}"
    else
        echo "${WEB_MTPROXY_PORT:-15443}"
    fi
}

mtdd_web_tls_haproxy_config() {
    local _pp=send-proxy
    web_layout_is_split && ! web_is_only_mode && [ "${PROXY_PROTOCOL:-false}" != true ] && _pp=""
    cat <<EOF
frontend mtproxyl_native_web
    bind ${PROXY_BIND_IP:-}:443
    mode tcp
    timeout client 300s
    default_backend mtproxyl_native_web

backend mtproxyl_native_web
    mode tcp
    timeout connect 5s
    timeout server 300s
    server mtdd $(mtdd_web_tls_host):$(mtdd_web_tls_port) ${_pp}
EOF
}

mtdd_web_cleanup() {
    _mtdd_own_tls_stop || true
    systemctl disable --now mtproxyl-web-decoy.service >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/mtproxyl-web-decoy.service /etc/modules-load.d/mtproxyl-web-tls.conf
    systemctl daemon-reload >/dev/null 2>&1 || true
}

mtdd_own_tls_active() {
    [ "${MTDD_OWN_TLS:-false}" = true ] && mtdd_mgr_active &&
        [ "${SELFMASK_ENABLED:-false}" = true ] && [ "${MASKING_ENABLED:-true}" = true ] &&
        [ "${SELFMASK_DOMAIN:-}" = "${PROXY_DOMAIN:-}" ] && [ "${PROXY_MODE:-mtproto}" != web ] &&
        mtdd_supports own_tls
}

_mtdd_own_tls_stop() {
    [ -f /etc/systemd/system/mtproxyl-own-tls.service ] || return 0
    systemctl disable --now mtproxyl-own-tls.service >/dev/null 2>&1 || return 1
    rm -f /etc/systemd/system/mtproxyl-own-tls.service
    systemctl daemon-reload
}

mtdd_own_tls_command() {
    local old="${MTDD_OWN_TLS:-false}" next
    mtdd_mgr_active || { log_error "Нужен Manager с mtdd"; return 1; }
    case "${1:-status}" in
        status) if mtdd_own_tls_active; then echo 'own_tls: on'; else echo 'own_tls: off'; fi; return 0 ;;
        on) next=true ;;
        off) next=false ;;
        *) log_error 'mtproxyl selfmask own-tls on|off|status'; return 1 ;;
    esac
    if [ "$next" = true ]; then
        MTDD_OWN_TLS=true mtdd_own_tls_active || {
            log_error 'Требуются поддержка own_tls, включённый Selfmask на домене прокси и режим MTProto'; return 1; }
        [ "${PANEL_SELFMASK_ENABLED:-false}" != true ] || { log_error "Сначала отключите путь панели через Selfmask"; return 1; }
        if web_is_enabled && ! mtdd_web_direct_active; then
            log_error 'Для совмещения с WEB включите mtproxyl web direct on'; return 1
        fi
        mtdd_web_direct_sync_cert "" own && mtdd_web_persist_ktls || return 1
        mtdd_web_prepare_decoy own || { [ "$old" = true ] || _mtdd_own_tls_stop; return 1; }
        sleep 1
        systemctl is-active --quiet mtproxyl-own-tls.service || { _mtdd_own_tls_stop; return 1; }
    fi
    load_secrets; load_upstreams
    MTDD_OWN_TLS=$next
    if ! mtdd_mgr_reload_config || ! save_settings; then
        MTDD_OWN_TLS=$old
        mtdd_mgr_reload_config || log_error "Проверьте службу mtdd после отката"
        [ "$old" = true ] || _mtdd_own_tls_stop
        return 1
    fi
    [ "$next" = true ] || _mtdd_own_tls_stop
    mtdd_own_tls_command status
}
