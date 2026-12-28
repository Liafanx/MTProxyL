#!/bin/bash
# WEB-конфиг, вложенные параметры и ссылки, включая установленный бинарник mtdd.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export INSTALL_DIR="$t/install"
mkdir -p "$INSTALL_DIR"
VERSION=test
for lib in colors utils settings detect mtdd mtdd_mgr mtdd_web config docker binengine selfmask front api web expert_catalog expert_mode mtdd_expert; do
    source "$repo/lib/$lib.sh" || true
done
MTPROXYL_MODE=manager; ENGINE_KIND=mtdd
PROXY_PORT=443; PROXY_API_PORT=29091; PROXY_METRICS_PORT=29090
PROXY_DOMAIN=example.org; CUSTOM_IP=203.0.113.10
PROXY_MODE=combined; WEB_ENABLED=true
WEB_DOMAIN=web.example.org; WEB_HOSTS=second.example.org
WEB_CARRIER=websocket; WEB_SECRET_MODE=dd; WEB_BASE_PATH=app/sync
WEB_LISTEN_PORT=25080; WEB_MTPROXY_PORT=25443; WEB_LAYOUT=shared
MTDD_MGR_DIR="$t/mtdd"; MTDD_MGR_CONFIG="$t/mtdd/config.json"
MTDD_MGR_TUNE="$t/mtdd/tune.json"; MTDD_MGR_ENV="$t/mtdd/credentials.env"
MTDD_MGR_STATE="$t/state"
mkdir -p "$MTDD_MGR_DIR" "$MTDD_MGR_STATE"
_mtdd_mgr_prepare_dirs() { :; }
chown() { :; }
proxy_public_host() { echo 203.0.113.10; }
get_public_ip() { echo 203.0.113.10; }
proxy_link_port() { echo 443; }
_mtdd_mgr_upstream_rows() { :; }
_mtdd_mgr_route_state() { echo '0|'; }
mtdd_mgr_names() { :; }
mtdd_mgr_ctx() { :; }
if [ -n "${MTPROXYL_TEST_MTDD_BIN:-}" ]; then
    MTDD_MGR_BIN="$MTPROXYL_TEST_MTDD_BIN"
else
    MTDD_MGR_BIN="$t/bin"
    printf '#!/bin/sh\nexit 0\n' > "$MTDD_MGR_BIN"
    chmod +x "$MTDD_MGR_BIN"
fi
printf 'MTDD_API_TOKEN=%064d\n' 1 > "$MTDD_MGR_ENV"
generate_mtdd_config
jq -e '.modes == ["ee","web"] and .proxy_host == "127.0.0.1" and .proxy_port == 25443 and .public_port == 443 and .proxy_protocol == true and .web.hosts == ["web.example.org","second.example.org"] and .web.base_path == "app/sync" and .web.decoy == "127.0.0.1:15081"' "$MTDD_MGR_CONFIG" >/dev/null
(
    echo '{"web":{"carriers":["https","websocket"]}}' > "$MTDD_MGR_TUNE"
    generate_mtdd_config
    if mtdd_supports carriers; then
        jq -e '.web.carriers==["https","websocket"] and (.web|has("carrier")|not)' "$MTDD_MGR_CONFIG" >/dev/null
    else
        jq -e '.web.carrier=="https" and (.web|has("carriers")|not)' "$MTDD_MGR_CONFIG" >/dev/null
    fi
    # Старые значения WEB-only из settings и tune не должны включать UDP.
    (
        PROXY_MODE=web WEB_CARRIERS=webrtc,websocket,https WEB_MTDD_RTC=""
        echo '{"me_connections_per_dc":1,"web":{"http2":false,"rtc_listen":["0.0.0.0:3478"],"rtc_public_ip":"192.0.2.1"}}' > "$MTDD_MGR_TUNE"
        cp "$MTDD_MGR_TUNE" "$t/before-rtc"
        generate_mtdd_config
        jq -e '.modes==["web"] and .me_connections_per_dc==1 and .web.rtc_listen==null and .web.rtc_public_ip==null and ((.web.carriers//[.web.carrier])|index("webrtc")==null)' "$MTDD_MGR_CONFIG" >/dev/null
        cmp "$MTDD_MGR_TUNE" "$t/before-rtc"
        save_settings(){ :; }
        mtdd_transport_command webrtc off
        [ "$WEB_MTDD_RTC:$WEB_CARRIERS" = off:websocket,https ]
        WEB_MTDD_RTC=""
        WEB_CARRIERS=""
        generate_mtdd_config
        jq -e '.web.rtc_listen==null' "$MTDD_MGR_CONFIG" >/dev/null
        if mtdd_supports webrtc; then
            mtdd_transport_command webrtc on 192.0.2.1@0.0.0.0:3478
            generate_mtdd_config
            jq -e '.web.carriers==["websocket","https","webrtc"] and .web.rtc_listen==["0.0.0.0:3478"]' "$MTDD_MGR_CONFIG" >/dev/null
        fi
    )
    rm -f "$MTDD_MGR_TUNE"
    if mtdd_supports webrtc; then
        WEB_CARRIERS=websocket,webrtc,https
        WEB_MTDD_RTC=192.0.2.1@0.0.0.0:443,0.0.0.0:3478
        generate_mtdd_config
        jq -e '.web.rtc_listen==["0.0.0.0:443","0.0.0.0:3478"] and .web.carriers[1]=="webrtc"' "$MTDD_MGR_CONFIG" >/dev/null
        WEB_MTDD_RTC=off
        generate_mtdd_config
        jq -e '.web.rtc_listen==null and .web.carriers==["websocket","https"]' "$MTDD_MGR_CONFIG" >/dev/null
    fi
    ! _mtdd_carriers_valid websocket,websocket
    ! _mtdd_carriers_valid https,webrtc
    ! _mtdd_rtc_json 192.0.2.1@0.0.0.0:443,127.0.0.1:443 2>/dev/null
    [ "$(_mtdd_carriers_filter websocket-lanes,https)" = https ]
    rm -f "$MTDD_MGR_TUNE"
)
mtdd_config_set 'web.long_poll_seconds=30' 'shaping.media_upload.user_kbps=2000'
jq -e '.web.long_poll_seconds == 30 and ((.web.carrier == "websocket" and .web.carriers == null) or (.web.carrier == null and .web.carriers == ["websocket","https"])) and .shaping.media_upload.user_kbps == 2000' "$MTDD_MGR_CONFIG" >/dev/null
mtdd_config_set 'shaping.media_download.total_kbps=16000'
mtdd_config_set 'shaping.media_upload.user_kbps=@unset'
jq -e '.shaping.media_download.total_kbps == 16000 and (.shaping.media_upload|has("user_kbps")|not)' "$MTDD_MGR_CONFIG" >/dev/null
PROXY_MODE=web
generate_mtdd_config
jq -e '.modes == ["web"] and .proxy_protocol == false and .web.enabled == true' "$MTDD_MGR_CONFIG" >/dev/null
PROXY_MODE=combined; WEB_LAYOUT=split; PROXY_PORT=8443
generate_mtdd_config
jq -e '.proxy_port == 8443 and .modes == ["ee","web"] and (.proxy_protocol//false) == false' "$MTDD_MGR_CONFIG" >/dev/null
# Корень WEB и подпуть должны приниматься до переключения движка.
for WEB_BASE_PATH in '' app/sync; do
    for PROXY_MODE in combined web; do
        for WEB_LAYOUT in shared split; do
            generate_mtdd_config
            jq -e --arg path "$WEB_BASE_PATH" 'if $path == "" then (.web|has("base_path")|not) else .web.base_path == $path end' "$MTDD_MGR_CONFIG" >/dev/null
        done
    done
done
WEB_LAYOUT=split
WEB_ENABLED=false; PROXY_MODE=mtproto
generate_mtdd_config
jq -e '(.web.enabled//false) == false and (.modes//["ee"]) == ["ee"]' "$MTDD_MGR_CONFIG" >/dev/null
if [ -n "${MTPROXYL_TEST_MTDD_BIN:-}" ]; then
    if mtdd_config_set 'web.long_poll_seconds=61' >/dev/null 2>&1; then echo 'FAIL invalid WEB limit accepted'; exit 1; fi
    jq -e '.web.long_poll_seconds == 30' "$MTDD_MGR_CONFIG" >/dev/null
fi
_MTDD_SECTIONS=web
catalog=$(mtdd_expert_catalog_json)
jq -e 'any(.[]; .key == "web.long_poll_seconds") and any(.[]; .key == "web.hosts" and .managed == true)' <<< "$catalog" >/dev/null
# Прямой вход mtdd и отдельный Caddy для TLS-заглушки.
WEB_ENABLED=true PROXY_MODE=combined WEB_LAYOUT=shared PROXY_PORT=443
MTDD_WEB_DIRECT=true FRONT_SERVER=caddy WEB_TLS_PORT=25444
SELFMASK_ENABLED=true SELFMASK_DOMAIN="$PROXY_DOMAIN"
PROXY_PROTOCOL=true PROXY_PROTOCOL_TRUSTED_CIDRS=127.0.0.1/32
native_dir=$(mtdd_web_direct_tls_dir)
mkdir -p "$native_dir"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    -keyout "$native_dir/privkey.pem" -out "$native_dir/fullchain.pem" \
    -subj /CN=web.example.org -days 1 >/dev/null 2>&1
generate_mtdd_config
jq -e --arg pem "$native_dir" '
    .modes == ["ee","web"] and .proxy_host == "0.0.0.0" and .proxy_port == 443
    and .proxy_protocol == false and (has("proxy_protocol_allow")|not)
    and .fallback_host == "127.0.0.1" and .fallback_port == 25444 and .fallback_proxy_protocol == true
    and .web.tls_cert_path == ($pem + "/fullchain.pem") and .web.tls_key_path == ($pem + "/privkey.pem")
    and .web.decoy == "127.0.0.1:15082" and .web.long_poll_seconds == 30
' "$MTDD_MGR_CONFIG" >/dev/null
(
    MTDD_OWN_TLS=true
    MASKING_ENABLED=true
    mkdir -p "$MTDD_MGR_DIR/own-tls"
    ln -s "$native_dir" "$MTDD_MGR_DIR/own-tls/current"
    WEB_MTDD_HTTP2=true
    generate_mtdd_config
    if mtdd_supports own_tls; then
        jq -e '.own_tls.site=="127.0.0.1:15083" and .fallback_port==null and .web.http2' "$MTDD_MGR_CONFIG" >/dev/null
        WEB_ENABLED=false PROXY_MODE=mtproto PROXY_PROTOCOL=false generate_mtdd_config
        jq -e '.own_tls.site=="127.0.0.1:15083" and .fallback_host==null and .proxy_port==443' "$MTDD_MGR_CONFIG" >/dev/null
    else
        jq -e '.own_tls==null and .fallback_port==25444 and .web.http2==null' "$MTDD_MGR_CONFIG" >/dev/null
    fi
)
generate_mtdd_config
web_cert_dir() { printf '%s\n' "$native_dir"; }
_selfmask_cert_dir() { printf '%s\n' "$native_dir"; }
_front_context
_front_caddy_conf > "$t/Caddyfile"
grep -q 'servers 127.0.0.1:25444' "$t/Caddyfile"
grep -q 'https://web.example.org:25444' "$t/Caddyfile"
grep -q 'allow 127.0.0.1/32' "$t/Caddyfile"
grep -q 'http://:15082' "$t/Caddyfile"
if grep -Eq 'layer4|:25443|:25080|:443[[:space:]]' "$t/Caddyfile"; then
    echo 'FAIL Caddy слушает публичный порт или пересылает данные в mtdd'
    exit 1
fi
(
    FRONT_SERVER=nginx
    _selfmask_nginx_mtdd_fallback > "$t/nginx-direct.conf"
    grep -q 'listen 127.0.0.1:25444 ssl proxy_protocol;' "$t/nginx-direct.conf"
    grep -q 'listen 127.0.0.1:15082;' "$t/nginx-direct.conf"
    grep -q 'real_ip_header proxy_protocol;' "$t/nginx-direct.conf"
)
(
    FRONT_SERVER=haproxy
    _front_context
    _front_haproxy_conf > "$t/haproxy-direct.cfg"
    grep -q 'bind 127.0.0.1:25444 accept-proxy ssl' "$t/haproxy-direct.cfg"
    grep -q 'bind 127.0.0.1:15082' "$t/haproxy-direct.cfg"
    if grep -Eq '^frontend mtproxyl_public|^    bind .*:443([[:space:]]|$)' "$t/haproxy-direct.cfg"; then
        echo 'FAIL публичный порт занят HAProxy'
        exit 1
    fi
    if WEB_TLS_PORT="$FRONT_STATIC_PORT" mtdd_web_direct_validate >/dev/null 2>&1; then
        echo 'FAIL принят конфликт порта TLS-заглушки и раздатчика HAProxy'
        exit 1
    fi
)
(
    SELFMASK_CERT_MODE=selfsigned
    _selfmask_obtain_cert() { [ "$SELFMASK_CERT_MODE" = letsencrypt ] && [ "$SELFMASK_DOMAIN" = web.example.org ]; }
    front_needs_http80
    _web_obtain_cert
    [ "$SELFMASK_CERT_MODE" = selfsigned ] && [ "$SELFMASK_DOMAIN" = example.org ]
    if WEB_ENABLED=false front_needs_http80; then
        echo 'FAIL самоподписанный Selfmask без WEB занимает порт 80'
        exit 1
    fi
)
(
    front_install() { :; }
    _selfmask_configure_nginx() { [ "$FRONT_SERVER" != caddy ]; }
    save_settings() { :; }
    front_switch nginx
    front_switch haproxy
    if front_switch caddy; then exit 1; fi
    [ "$FRONT_SERVER" = haproxy ] && mtdd_web_direct_requested
)
(
    MTDD_WEB_DIRECT=false
    _superexpert_active() { return 1; }
    is_proxy_running() { return 0; }
    _web_prepare_frontend() { :; }
    load_secrets() { users_loaded=true; }
    web_preflight_problems() {
        if [ "${users_loaded:-false}" = true ] && [ "${MTPROXYL_QUIET_LINKS:-false}" = true ]; then
            touch "$t/preflight-users-loaded"
        fi
    }
    web_dns_check_disabled() { return 1; }
    web_warn_zapret2() { :; }
    save_settings() { return 1; }
    if mtdd_web_direct_command on >"$t/save-error" 2>&1; then exit 1; fi
    grep -q settings.conf "$t/save-error"
    [ "$MTDD_WEB_DIRECT" = false ]
    test -f "$t/preflight-users-loaded"
    for reason in split custom external port masking; do
        (
            case "$reason" in
                split) WEB_LAYOUT=split; message=split ;;
                custom) NGINX_CUSTOM_ENABLED=true; message="собственный конфиг" ;;
                external) WEB_FRONTEND=haproxy; message="Внешний HAProxy" ;;
                port) PROXY_PORT=9443; message=9443 ;;
                masking) MASKING_ENABLED=false; message="Маскировка" ;;
            esac
            if mtdd_web_direct_command on >"$t/reason" 2>&1; then exit 1; fi
            grep -q "$message" "$t/reason"
            [ "$MTDD_WEB_DIRECT" = false ]
        )
    done
)
(
    PROXY_MODE=web MASKING_ENABLED=false WEB_LAYOUT=split WEB_PUBLIC_PORT=443
    generate_mtdd_config
    jq -e '.modes==["web"] and .masking==true and .proxy_port==443 and .web.tls_key_path!=null' "$MTDD_MGR_CONFIG" >/dev/null
    [ "$MASKING_ENABLED" = false ]
)
if WEB_LAYOUT=split _mtdd_mgr_render "$t/invalid.json" >/dev/null 2>&1; then
    echo 'FAIL прямой WEB принят в split'
    exit 1
fi
SELFMASK_ENABLED=false generate_mtdd_config
jq -e '.proxy_port == 443 and (has("fallback_port")|not) and (has("fallback_proxy_protocol")|not)' "$MTDD_MGR_CONFIG" >/dev/null
MTDD_WEB_DIRECT=false SELFMASK_ENABLED=false
generate_mtdd_config
jq -e '.proxy_port == 25443 and .proxy_protocol == true and (.web.tls_cert_path // "") == ""' "$MTDD_MGR_CONFIG" >/dev/null
WEB_ENABLED=false PROXY_MODE=mtproto PROXY_PROTOCOL=false WEB_LAYOUT=split PROXY_PORT=8443
generate_mtdd_config
jq -e '(.web.tls_cert_path // "") == "" and (has("fallback_proxy_protocol")|not)' "$MTDD_MGR_CONFIG" >/dev/null

# Родной WEB цели: возврат прежних полей сохраняет независимые изменения.
MTPROXYL_MODE=reanimator; DETECTED_MODE=mtdd
DETECTED_CONFIG_PATH="$t/target.json"; BACKUP_DIR="$t/backups"
MTDD_BIN_DEFAULT="$MTDD_MGR_BIN"; MTDD_ENV_DEFAULT="$MTDD_MGR_ENV"
systemctl() { return 1; }
cp "$MTDD_MGR_CONFIG" "$DETECTED_CONFIG_PATH"
web_target_public_port() { echo 443; }
WEB_LAYOUT=shared
if mtdd_supports carriers; then
    jq '.web.carriers=["https","websocket"]' "$DETECTED_CONFIG_PATH" > "$t/order"
    mv "$t/order" "$DETECTED_CONFIG_PATH"
fi
before=$(jq -Sc '{web,modes,proxy_host,proxy_port,proxy_protocol,proxy_protocol_allow,public_port}' "$DETECTED_CONFIG_PATH")
mtdd_web_target_write >/dev/null
if mtdd_supports carriers; then
    jq -e '.web.carriers==["https","websocket"] and .web.carrier==null' "$DETECTED_CONFIG_PATH" >/dev/null
fi
jq -e '.modes == ["ee","web"] and .proxy_port == 25443 and .public_port == 443 and .web.enabled == true' "$DETECTED_CONFIG_PATH" >/dev/null
# Очистка прежнего подпути цели включает WEB в корне и сохраняет прочий tuning.
WEB_BASE_PATH=''
mtdd_web_target_write >/dev/null
jq -e '(.web|has("base_path")|not) and .web.long_poll_seconds == 30' "$DETECTED_CONFIG_PATH" >/dev/null
WEB_BASE_PATH=app/sync
mtdd_web_target_write >/dev/null
jq -e '.web.base_path == "app/sync"' "$DETECTED_CONFIG_PATH" >/dev/null
mtdd_config_set workers=2 >/dev/null
mtdd_web_target_unwrite >/dev/null
after=$(jq -Sc '{web,modes,proxy_host,proxy_port,proxy_protocol,proxy_protocol_allow,public_port}' "$DETECTED_CONFIG_PATH")
[ "$before" = "$after" ]
jq -e '.workers == 2' "$DETECTED_CONFIG_PATH" >/dev/null
# Частные WEB-профили возвращают исходные значения каждого движка.
WEB_ENABLED=true; WEB_CARRIER=stream; WEB_CARRIERS=stream,websocket; WEB_SECRET_MODE=plain
engine_web_snapshot telemt
engine_web_restore mtdd
[ "$WEB_CARRIER" = websocket ] && [ "$WEB_CARRIERS" = websocket ] && [ "$WEB_SECRET_MODE" = dd ]
engine_web_restore telemt
[ "$WEB_CARRIER" = stream ] && [ "$WEB_CARRIERS" = stream,websocket ] && [ "$WEB_SECRET_MODE" = plain ]
# mtdd_web_prepare_decoy передаёт закреплённый SHA-256 для mtproxyl-static (в релизе нет .sha256-файла).
for _a in amd64 arm64; do
    (
        _want=$(_front_static_sha256 "$_a")
        [[ "$_want" =~ ^[0-9a-f]{64}$ ]]
        _bin="$t/static-bin-$_a/mtproxyl-static"
        _got_args="$t/dl-args-$_a"
        _front_download() { printf '%s|%s|%s\n' "$1" "$2" "${4:-}" > "$_got_args"; printf '#!/bin/sh\n' > "$3"; }
        mkdir -p "${_bin%/*}"
        _ssha=$(_front_static_sha256 "$_a")
        _front_download "$FRONT_HAPROXY_RELEASE_TAG" "mtproxyl-static-linux-${_a}" "$_bin" "$_ssha"
        [ "$(cat "$_got_args")" = "${FRONT_HAPROXY_RELEASE_TAG}|mtproxyl-static-linux-${_a}|${_want}" ]
        awk '/^mtdd_web_prepare_decoy\(\)/,/^}/' lib/mtdd_web.sh | grep -Fq '"$_bin" "$_ssha"'
    ) || { echo "FAIL: mtdd_web_prepare_decoy sha256 check ($_a)" >&2; exit 1; }
done
# Резервный подбор в _front_download находит закреплённый SHA-256 без .sha256-файла и удаляет файл при несовпадении.
(
    GITHUB_REPO=Liafanx/MTProxyL
    _dst="$t/fallback-static"
    _payload="$t/payload"
    printf 'fake-static-binary' > "$_payload"
    _FRONT_STATIC_SHA256_AMD64=$(sha256sum "$_payload" | awk '{print $1}')
    curl() {
        local _u="" _o=""
        while [ $# -gt 0 ]; do
            case "$1" in -o) _o="$2"; shift 2 ;; http*) _u="$1"; shift ;; *) shift ;; esac
        done
        [[ "$_u" == *.sha256 ]] && return 22
        cp "$_payload" "$_o"
    }
    _front_download "$FRONT_HAPROXY_RELEASE_TAG" "mtproxyl-static-linux-amd64" "$_dst"
    [ -f "$_dst" ]
    _FRONT_STATIC_SHA256_AMD64="0000000000000000000000000000000000000000000000000000000000000000"
    ! _front_download "$FRONT_HAPROXY_RELEASE_TAG" "mtproxyl-static-linux-amd64" "$_dst" 2>/dev/null
    [ ! -e "$_dst" ]
) || { echo "FAIL: _front_download fallback sha256 & cleanup" >&2; exit 1; }
printf 'OK mtdd_web%s\n' "${MTPROXYL_TEST_MTDD_BIN:+ (real binary)}"
