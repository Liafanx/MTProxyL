#!/bin/bash
# Установка, выбор и запуск профиля Zapret2 v6.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
chmod 755 "$t"
trap 'rm -rf "$t"' EXIT

INSTALL_DIR="$t"
for lib in colors utils detect nft expert_mode front web install install_args argsgen; do
    source "$repo/lib/$lib.sh" || true
done
_mktemp() { mktemp "${1:-$t}/test.XXXXXX"; }
log_success() { :; }; log_info() { :; }; log_warn() { :; }; log_error() { echo "$*" >&2; }
check_root() { :; }

NFT_CONF="$t/nft.conf"
ZAPRET2_START_SCRIPT="$t/start.sh"
ZAPRET2_CONF="$t/mtproto.conf"
ZAPRET2_LUA_DIR="$t"
ZAPRET2_LUA="$t/mtproto.lua"
ZAPRET2_ETC_DIR="$t"
ZAPRET2_SYSCTL_FILE="$t/99-mtproxyl-zapret2.conf"
ZAPRET2_MODPROBE_CT_FILE="$t/mtproxyl-conntrack.conf"

load_nft_settings
[ "$ZAPRET2_PROFILE" = v3.1 ]
PROXY_PORT=443
if command -v jq >/dev/null; then
    nft_status_json | jq -e '.zapret2 | .profile == "v3.1" and .v31_fb == "0" and .v6_supported' >/dev/null
fi
printf "ZAPRET2_APPLIED='true'\n" > "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_PROFILE" = v1 ]
nft() { return 1; }
systemctl() { return 1; }
for profile in v1 v2 v3 v3.1 v4 v5; do
    printf "ZAPRET2_PROFILE='%s'\nZAPRET2_APPLIED='true'\n" "$profile" > "$NFT_CONF"
    load_nft_settings
    [ "$ZAPRET2_PROFILE" = "$profile" ]
    ZAPRET2_APPLIED=false
    save_nft_settings
    load_nft_settings
    [ "$ZAPRET2_PROFILE" = "$profile" ]
    zapret2_v6_command on
    load_nft_settings
    [ "$ZAPRET2_PROFILE:$ZAPRET2_V6_PREV_PROFILE" = "v6:$profile" ]
    zapret2_v6_command status | grep -q v6
    zapret2_v6_command off
    load_nft_settings
    [ "$ZAPRET2_PROFILE" = "$profile" ]
done
if zapret2_v6_command set 1 2>/dev/null; then exit 1; fi

_wizard_install_zapret2() { echo "$ZAPRET2_PROFILE" > "$t/chosen"; }
run_meko_optimization_wizard() { :; }
_wizard_finalize_nft_limiter() { echo "$NFT_MODE" > "$t/chosen"; }
read_line() { printf -v "$1" '%s' "$choice"; }
for pair in :v3.1 1:v3.1 2:v6 3:v5 4:smart_dec2026 5:v4 6:v3 7:v2 8:v1 0:none; do
    choice=${pair%:*}
    rm -f "$NFT_CONF"
    echo none > "$t/chosen"
    run_fix_arsenal_wizard > "$t/menu"
    grep -qF '[1]' "$t/menu"
    [ "$(cat "$t/chosen")" = "${pair#*:}" ]
done
for opt in --zapret2 --zapret2-profile; do
    for profile in v6 v3.1 v5 v4 v3 v2 v1; do
        (
            rm -f "$NFT_CONF" "$t/chosen"
            _install_args_parse "$opt" "$profile"
            _install_args_validate_zapret2
            _install_args_apply_zapret2_settings
            run_fix_arsenal_wizard >/dev/null
            [ "$(cat "$t/chosen")" = "$profile" ]
        )
    done
done
(
    _install_args_parse --zapret2 v6 --zapret2-win 512
    if _install_args_validate_zapret2 2>/dev/null; then exit 1; fi
)
rm -f "$NFT_CONF"
_install_args_parse --zapret2 yes
_install_args_validate_zapret2
run_fix_arsenal_wizard >/dev/null
load_nft_settings
[ "$ZAPRET2_PROFILE:$ZAPRET2_V31_FB" = v3.1:0 ]
ZAPRET2_PROFILE=v6
save_nft_settings
run_fix_arsenal_wizard >/dev/null
load_nft_settings
[ "$ZAPRET2_PROFILE" = v6 ]
(
    set +u
    mtdd_mgr_active() { return 1; }
    zapret2_in_effect() { return 0; }
    _AG_ON[fixes]=yes
    _argsgen_build > "$t/args"
    grep -qF -- '--zapret2 v6' "$t/args"
    if grep -qF -- '--zapret2-' "$t/args"; then exit 1; fi
)
(
    WEB_CARRIER=https
    web_public_port() { echo 443; }
    zapret2_public_ports() { echo 443; }
    zapret2_instances_dir() { echo "$t/extra"; }
    zapret2_in_effect() { return 0; }
    zapret2_instance_active_or_enabled() { return 0; }
    if web_zapret2_hurts; then exit 1; fi
    ZAPRET2_PROFILE=v3.1
    web_zapret2_hurts
    zapret2_public_ports() { echo 8443; }
    mkdir -p "$t/extra/443"
    echo v6 > "$t/extra/443/profile"
    if web_zapret2_hurts; then exit 1; fi
    echo v3 > "$t/extra/443/profile"
    web_zapret2_hurts
)
[ -z "$(zapret2_limit_match)" ]
(
    sysctl() { touch "$t/sysctl"; }
    zapret2_conntrack_acct
    [ ! -e "$t/sysctl" ]
)

zapret2_write_lua "$ZAPRET2_LUA"
if command -v luajit >/dev/null; then luajit "$repo/tests/zapret2_v6.lua" "$ZAPRET2_LUA"; fi
echo 192.0.2.7 > "$(zapret2_exclude_file)"
ZAPRET2_INSTANCES=1
ZAPRET2_PORT=443
ZAPRET2_HOOK=host
ZAPRET2_FILTER_IP_ENABLED=true
ZAPRET2_FILTER_IP=192.0.2.1
zapret2_write_conf
for flag in --lua-desync=seq0 --out-range=a --in-range=a --payload-disable=all "--ipset-exclude=$(zapret2_exclude_file)" --filter-tcp=443; do
    grep -Fxq -- "$flag" "$ZAPRET2_CONF"
done
if grep -q zapret-antidpi "$ZAPRET2_CONF"; then exit 1; fi
nfq=${TEST_NFQWS2:-/opt/mtproxyl-zapret2/bin/nfqws2}
zlib=${TEST_ZAPRET_LIB:-/opt/mtproxyl-zapret2/lua/zapret-lib.lua}
if [ -x "$nfq" ] && [ -f "$zlib" ]; then
    cp "$zlib" "$t/zapret-lib.lua"
    { echo --dry-run; cat "$ZAPRET2_CONF"; } > "$t/dry.conf"
    "$nfq" "@$t/dry.conf" >/dev/null
fi
ZAPRET2_BIN="$t/mock"
printf '#!/bin/sh\nexit 42\n' > "$ZAPRET2_BIN"
chmod +x "$ZAPRET2_BIN"
docker() { case "$3" in *NetworkSettings.Ports*) echo '8443/tcp 443' ;; *) echo 203.0.113.2 ;; esac; }
sysctl() { :; }; modprobe() { :; }
export -f docker sysctl modprobe
zapret2_apply_sysctl() { :; }
for mode in host simple precise; do
    if [ "$mode" != host ]; then
        ZAPRET2_HOOK=forward
        DETECTED_CONTAINER=example-proxy
        DETECT_BRIDGE_STRATEGY="$mode"
        PROXY_PORT=8443
        zapret2_write_conf
        grep -Fxq -- '--filter-tcp=443,8443' "$ZAPRET2_CONF"
    fi
    zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"
    bash -n "$ZAPRET2_START_SCRIPT"
    zapret2_nft_profile_current v6
    if unshare -n nft list tables >/dev/null 2>&1; then
        unshare -n bash -c '
            rc=0; bash "$1" || rc=$?
            [ "$rc" = 42 ] || exit 1
            nft -nn list table ip "$2"
        ' _ "$ZAPRET2_START_SCRIPT" "$ZAPRET2_NFT_TABLE" > "$t/rules"
        [ "$(awk "/chain /{print \$2}" "$t/rules" | paste -sd ,)" = predefrag,postrouting ]
        grep -q 'queue' "$t/rules"
        if [ "$mode" = host ]; then
            grep -q 'tcp sport 443 tcp flags' "$t/rules"
        else
            grep -Eq 'ct direction (reply|1) ct reply proto-src .*8443.*ct original proto-dst 443' "$t/rules"
            if [ "$mode" = precise ]; then grep -q 'ct reply ip saddr .*203.0.113.2' "$t/rules"; fi
        fi
    fi
done
(
    ZAPRET2_PROFILE=v2
    ZAPRET2_BIN=/bin/true
    ZAPRET2_INSTANCES=2
    _ZAPRET2_JHASH_QUEUE_OK=0
    ZAPRET2_INSTANCE_DIR="$t/instances"
    dir="$ZAPRET2_INSTANCE_DIR/9443"
    mkdir -p "$dir"
    echo 320 > "$dir/queue"
    for profile in v3 v3.1 v4 v5 v6; do
        echo "$profile" > "$dir/profile"
        echo 'QNUM="320-321"' > "$dir/start.sh"
        _zapret2_refresh_instances
        grep -qxF 'QNUM="320"' "$dir/start.sh"
        grep -qxF "PROFILE=$profile" "$dir/start.sh"
        [ "$ZAPRET2_PROFILE" = v2 ]
    done
)
echo "OK Zapret2 v6"
