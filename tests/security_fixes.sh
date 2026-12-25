#!/usr/bin/env bash
# Регрессионные проверки исправлений безопасности и ошибок CLI.
set -eo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

PASS=0; FAIL=0
run_case() {
    local name="$1" rc=0; shift
    set +e
    "$@"
    rc=$?
    set -e
    if [ "$rc" -eq 0 ]; then
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name (rc=$rc)" >&2
        FAIL=$((FAIL + 1))
    fi
}

# Общие заглушки, чтобы можно было грузить lib/*.sh без побочных эффектов
RED=''; GREEN=''; YELLOW=''; CYAN=''; BOLD=''; DIM=''; NC=''
ok_msg() { :; }; warn_msg() { :; }; err_msg() { echo "ERR: $*" >&2; }; info_msg() { :; }
log_error() { echo "ERR: $*" >&2; }; log_warn() { :; }; log_info() { :; }; log_ok() { :; }; log_success() { :; }
log_change() { :; }
check_root() { :; }
_mktemp() { mktemp "${1:-$TMP}/mt.XXXXXX"; }
INSTALL_DIR="$TMP/install"
CONF_DIR="$TMP/conf"
IPBLOCK_FILE="$TMP/conf/ipblock.conf"
mkdir -p "$INSTALL_DIR/cache" "$CONF_DIR"

t_settings() (
    set -e
    # shellcheck disable=SC1091
    source "$ROOT/lib/settings.sh"
    SETTINGS_FILE="$TMP/conf/settings.conf"
    PANEL_SELFMASK_STATE_FILE="$TMP/conf/panel-selfmask.conf"
    PROXY_DOMAIN="example.org'; touch $TMP/pwn_settings; #"
    SELFMASK_DOMAIN=$'example.org\nINJECTED=1'
    save_settings >/dev/null 2>&1
    [ -f "$SETTINGS_FILE" ]
    # shellcheck disable=SC1090
    source "$SETTINGS_FILE"
    [ ! -e "$TMP/pwn_settings" ]
    [ -z "${INJECTED:-}" ]
    [[ "$PROXY_DOMAIN" != *"'"* ]]

    PANEL_SELFMASK_PATH=$'/nepanel\nINJECTED2=1'
    PANEL_SELFMASK_PREV_BASE_PATH="/old'; touch $TMP/pwn_panel; #"
    save_panel_selfmask_settings >/dev/null 2>&1
    [ -f "$PANEL_SELFMASK_STATE_FILE" ]
    # shellcheck disable=SC1090
    source "$PANEL_SELFMASK_STATE_FILE"
    [ ! -e "$TMP/pwn_panel" ]
    [ -z "${INJECTED2:-}" ]
)

t_binengine_tag() (
    set -e
    # shellcheck disable=SC1091
    source "$ROOT/lib/binengine.sh"
    _binengine_valid_tag "v1.0.4"
    _binengine_valid_tag "3.5.13-r1"
    ! _binengine_valid_tag "../../evil"
    ! _binengine_valid_tag "v1/evil"
    ! _binengine_valid_tag "v1 evil"
)

t_front_directives() (
    set -e
    # shellcheck disable=SC1091
    source "$ROOT/lib/selfmask.sh"
    front_server() { echo "$MOCK_FRONT"; }

    MOCK_FRONT=nginx
    printf 'server { listen 443 ssl; server_name example.org; include /opt/mtproxyl-nginx/conf/mime.types; }\n' > "$TMP/ok.nginx"
    _front_custom_check_directives "$TMP/ok.nginx" >/dev/null 2>&1

    printf 'load_module /tmp/evil.so;\nserver {}\n' > "$TMP/bad1.nginx"
    ! _front_custom_check_directives "$TMP/bad1.nginx" >/dev/null 2>&1

    printf 'ssl_engine pkcs11;\n' > "$TMP/bad2.nginx"
    ! _front_custom_check_directives "$TMP/bad2.nginx" >/dev/null 2>&1

    printf 'user root;\n' > "$TMP/bad3.nginx"
    ! _front_custom_check_directives "$TMP/bad3.nginx" >/dev/null 2>&1

    printf 'include /etc/shadow;\n' > "$TMP/bad4.nginx"
    ! _front_custom_check_directives "$TMP/bad4.nginx" >/dev/null 2>&1

    MOCK_FRONT=haproxy
    printf 'global\n  lua-load /tmp/evil.lua\n' > "$TMP/bad.hap"
    ! _front_custom_check_directives "$TMP/bad.hap" >/dev/null 2>&1

    MOCK_FRONT=caddy
    printf '{\n  exec /bin/sh\n}\n' > "$TMP/bad.caddy"
    ! _front_custom_check_directives "$TMP/bad.caddy" >/dev/null 2>&1
    printf 'import /etc/shadow\n' > "$TMP/bad2.caddy"
    ! _front_custom_check_directives "$TMP/bad2.caddy" >/dev/null 2>&1
)

t_mtdd_web_restore() (
    set -e
    # shellcheck disable=SC1091
    source "$ROOT/lib/mtdd_web.sh"
    cat > "$INSTALL_DIR/cache/engine-web-mtdd.conf" << SNAP
WEB_ENABLED="true"
WEB_DOMAIN="\$(touch $TMP/pwn_web)"
EVIL_VAR="ignored"
SNAP
    engine_web_restore "mtdd"
    [ ! -e "$TMP/pwn_web" ]
    [ "${WEB_ENABLED:-}" = "true" ]
    [ -z "${EVIL_VAR:-}" ]
)

t_ipblock_safe() (
    set -e
    # shellcheck disable=SC1091
    source "$ROOT/lib/ipblock.sh"
    SSH_CONNECTION="203.0.113.55 54321 198.51.100.10 22"
    export SSH_CONNECTION
    ! _ipblock_check_safe "0.0.0.0/0" >/dev/null 2>&1
    ! _ipblock_check_safe "::/0" >/dev/null 2>&1
    ! _ipblock_check_safe "127.0.0.1" >/dev/null 2>&1
    ! _ipblock_check_safe "::1/128" >/dev/null 2>&1
    ! _ipblock_check_safe "203.0.113.55" >/dev/null 2>&1
    ! _ipblock_check_safe "203.0.113.0/24" >/dev/null 2>&1
    _ipblock_check_safe "192.0.2.10" >/dev/null 2>&1
    _ipblock_check_safe "2001:db8::/32" >/dev/null 2>&1
)

t_rate_bps() (
    set -e
    # shellcheck disable=SC1091
    source "$ROOT/lib/secrets.sh"
    [ "$(_parse_rate_bps "08k")" = "8000" ]
    [ "$(_parse_rate_bps "09m")" = "9000000" ]
    ! _parse_rate_bps "9999999999999999999999999g" >/dev/null 2>&1
)

t_toml_safe_set() (
    set -e
    # shellcheck disable=SC1091
    source "$ROOT/lib/detect.sh"
    _target_toml_guard() { return 0; }
    printf '[access.user_max_tcp_conns]\nalice = 5\n' > "$TMP/t.toml"
    _toml_safe_set "bob" '"a&b"' "access.user_max_tcp_conns" "$TMP/t.toml"
    grep -q '^bob = "a&b"$' "$TMP/t.toml"
    ! _toml_safe_set "eve" $'1\nevil = 2' "access.user_max_tcp_conns" "$TMP/t.toml" >/dev/null 2>&1
)

t_warp_validation() (
    set -e
    # shellcheck disable=SC1091
    source "$ROOT/lib/warp.sh"
    grep -qF 'IN("wg","awg","awg31","masque","masque-h2")' "$ROOT/lib/warp.sh"
    ! warp_set_location "nl;id" >/dev/null 2>&1
    ! warp_set_location "../etc" >/dev/null 2>&1
)

t_egress_vless() (
    set -e
    # shellcheck disable=SC1091
    source "$ROOT/lib/egress.sh"
    _egress_donor_on() { return 1; }
    awg_is_enabled() { return 1; }
    WARP_ENABLED=true
    VLESS_ENABLED=true
    out=$(egress_others warp)
    echo "$out" | grep -qx "vless"
    out2=$(egress_others vless)
    ! echo "$out2" | grep -qx "vless"
    echo "$out2" | grep -qx "warp"
)

t_tune_lookup() (
    set -e
    # shellcheck disable=SC1091
    source "$ROOT/lib/config.sh"
    _TUNE_WHITELIST=("web.http2:bool:true" "webXhttp2:bool:false")
    [ "$(_tune_lookup "web.http2")" = "web.http2:bool:true" ]
    _TUNE_WHITELIST=("webXhttp2:bool:false")
    ! _tune_lookup "web.http2" >/dev/null 2>&1
)

t_selfmask_ssrf() (
    set -e
    # shellcheck disable=SC1091
    source "$ROOT/lib/selfmask.sh"
    ! _selfmask_download_template "http://127.0.0.1/index.html" "$TMP/s1" >/dev/null 2>&1
    ! _selfmask_download_template "http://169.254.169.254/latest/meta-data/" "$TMP/s2" >/dev/null 2>&1
    ! _selfmask_download_template "http://[::1]/index.html" "$TMP/s3" >/dev/null 2>&1
)

t_selfmask_web_paths() (
    set -e
    # shellcheck disable=SC1091
    source "$ROOT/lib/selfmask.sh"
    # shellcheck disable=SC1091
    source "$ROOT/lib/web.sh"
    ! _validate_selfmask_template "https://example.org/a b" >/dev/null 2>&1
    ! _validate_selfmask_template "https://example.org/a'b" >/dev/null 2>&1
    ! _validate_web_decoy_dir "/etc" >/dev/null 2>&1
    ! _validate_web_decoy_dir "/root" >/dev/null 2>&1
    ! _validate_web_decoy_dir "/opt/mtproxyl" >/dev/null 2>&1
)

t_vless_inputs() (
    set -e
    # shellcheck disable=SC1091
    source "$ROOT/lib/vless.sh"
    ! vless_sub_set_ua "ok'bad" >/dev/null 2>&1
    ! vless_sub_set "https://example.org/sub|bad" >/dev/null 2>&1
    ! vless_sub_set "https://example.org/sub with space" >/dev/null 2>&1
)

run_case "settings.conf injection" t_settings
run_case "_binengine_valid_tag" t_binengine_tag
run_case "_front_custom_check_directives" t_front_directives
run_case "engine_web_restore safe parser" t_mtdd_web_restore
run_case "_ipblock_check_safe" t_ipblock_safe
run_case "_parse_rate_bps" t_rate_bps
run_case "_toml_safe_set" t_toml_safe_set
run_case "warp validation" t_warp_validation
run_case "egress_others vless" t_egress_vless
run_case "_tune_lookup exact prefix" t_tune_lookup
run_case "_selfmask_download_template SSRF" t_selfmask_ssrf
run_case "selfmask/web path validation" t_selfmask_web_paths
run_case "vless input validation" t_vless_inputs

echo "security_fixes: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
