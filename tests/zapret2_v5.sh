#!/bin/bash
# Профиль Zapret2 v5: дефолты, валидация, Lua, конфиг, NFT, nfqws2 --dry-run, JSON и WEB.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
chmod 755 "$t"
trap 'rm -rf "$t"' EXIT

INSTALL_DIR="$t"
for lib in colors utils detect nft expert_mode front web; do
    source "$repo/lib/$lib.sh" || true
done
_mktemp() { mktemp "${1:-$t}/test.XXXXXX"; }
log_success() { :; }; log_info() { :; }; log_warn() { :; }; log_error() { echo "$*" >&2; }
check_root() { :; }

NFT_CONF="$t/nft.conf"
export ZAPRET2_NFT_TABLE="MTProtoL_test_$$"
ZAPRET2_START_SCRIPT="$t/start.sh"
ZAPRET2_CONF="$t/mtproto.conf"
ZAPRET2_LUA_DIR="$t"
ZAPRET2_LUA="$t/mtproto.lua"
ZAPRET2_ETC_DIR="$t"

# 1. Дефолты v5.
load_nft_settings
[ "$ZAPRET2_V5_BURST" = 3 ]
[ "$ZAPRET2_V5_BURST_WINDOW" = 7100 ]
[ "$ZAPRET2_V5_WINDOW" = 6100 ]
[ "$ZAPRET2_V5_IDLE_RESET_MID" = 32000 ]
[ "$ZAPRET2_V5_BURST_MID" = 2 ]
[ "$ZAPRET2_V5_IDLE_RESET" = 66000 ]
[ "$ZAPRET2_V5_SH_CHOP" = 92 ]
[ "$ZAPRET2_V5_SH_LIMIT" = 8192 ]
[ "$ZAPRET2_V5_OTHER_FRAGMENT" = off ]
[ "$ZAPRET2_V5_IOS" = split ]
[ "$ZAPRET2_V5_IN_BYTES" = 15360 ]
[ "$ZAPRET2_V5_OUT_BYTES" = 15360 ]

# 2. Валидация параметров v5.
zapret2_validate_v5 3 7100 6100 32000 2 66000 92 8192 off 15360 15360
zapret2_validate_v5 2 7100 6100 0 2 30000 0 8192 on 0 0
! zapret2_validate_v5 0 7100 6100 32000 1 66000 92 8192 off 15360 15360
! zapret2_validate_v5 2 7100 6100 32000 3 66000 92 8192 off 15360 15360
! zapret2_validate_v5 3 7100 6100 40000 2 30000 92 8192 off 15360 15360
! zapret2_validate_v5 3 7100 6100 32000 2 66000 31 8192 off 15360 15360
! zapret2_validate_v5 3 7100 6100 32000 2 66000 92 8192 maybe 15360 15360

# 3. Переключение на v5, конфиг, Lua и nfqws2 --dry-run.
ZAPRET2_HOOK=host
zapret2_v5_command on
load_nft_settings
[ "$ZAPRET2_PROFILE:$ZAPRET2_V5_PREV_PROFILE" = v5:v3.1 ]
(
    nproc() { echo 2; }
    ZAPRET2_INSTANCES=auto
    _ZAPRET2_JHASH_QUEUE_OK=1
    [ "$(zapret2_instance_count)" = 2 ]
    _ZAPRET2_JHASH_QUEUE_OK=0
    [ "$(zapret2_instance_count)" = 1 ]
)
[ -z "$(zapret2_limit_match)" ]
[ "$(zapret2_v5_bytes_match original)" = 'ct original bytes > 15360' ]

zapret2_write_lua "$ZAPRET2_LUA"
if command -v luajit >/dev/null; then
    luajit "$repo/tests/zapret2_v5.lua" "$ZAPRET2_LUA"
elif command -v lua >/dev/null; then
    lua "$repo/tests/zapret2_v5.lua" "$ZAPRET2_LUA"
fi

# Проверка конфигурации реальным nfqws2 --dry-run (если установлен на стенде).
if [ -x /opt/mtproxyl-zapret2/bin/nfqws2 ] && [ -f /opt/mtproxyl-zapret2/lua/zapret-lib.lua ]; then
    cp /opt/mtproxyl-zapret2/lua/zapret-lib.lua "$ZAPRET2_LUA_DIR/zapret-lib.lua"
    zapret2_write_instance_conf 0 443 "$ZAPRET2_CONF" v5
    grep -q 'syn_limit:burst=3:burst_window=7100:window=6100:idle_reset_mid=32000:burst_mid=2:idle_reset=66000:sh_chop=92:sh_limit=8192:ios=split:other_fragment=off' "$ZAPRET2_CONF"
    { printf '%s\n' --dry-run; cat "$ZAPRET2_CONF"; } > "$t/dry.conf"
    /opt/mtproxyl-zapret2/bin/nfqws2 "@$t/dry.conf" >/dev/null
fi

# 4. Сохранение настроек v5 и режимов iOS.
zapret2_v5_command set 2 8000 6500 0 2 35000 120 4096 on 20000 24000
load_nft_settings
[ "$ZAPRET2_V5_BURST:$ZAPRET2_V5_BURST_WINDOW:$ZAPRET2_V5_WINDOW:$ZAPRET2_V5_IDLE_RESET_MID:$ZAPRET2_V5_BURST_MID:$ZAPRET2_V5_IDLE_RESET:$ZAPRET2_V5_SH_CHOP:$ZAPRET2_V5_SH_LIMIT:$ZAPRET2_V5_OTHER_FRAGMENT:$ZAPRET2_V5_IN_BYTES:$ZAPRET2_V5_OUT_BYTES" = "2:8000:6500:0:2:35000:120:4096:on:20000:24000" ]

for ios in bypass exclude split normal; do
    zapret2_ios_command set "$ios" 92
    load_nft_settings
    [ "$ZAPRET2_V5_IOS" = "$ios" ]
done

# 5. JSON статус содержит все поля v5.
status_json=$(nft_status_json)
jq -e '.zapret2.profile == "v5" and .zapret2.v5_burst == "2" and .zapret2.v5_other_fragment == "on" and .zapret2.v5_sh_chop == "120" and .zapret2.ios == "normal"' <<< "$status_json" >/dev/null

# 6. WEB Proxy не предупреждает о зажиме окна в профиле v5.
WEB_CARRIER=https; WEB_LAYOUT=shared; PROXY_MODE=combined
zapret2_in_effect() { return 0; }
! web_zapret2_hurts

# 7. Генерация стартового скрипта и проверка nftables в unshare -n для host и forward.
zapret2_apply_sysctl() { :; }; zapret2_conntrack_acct() { :; }
printf '#!/bin/sh\nexit 42\n' > "$t/fake-nfqws2"
chmod +x "$t/fake-nfqws2"
ZAPRET2_BIN="$t/fake-nfqws2"; PROXY_PORT=14443
DETECTED_CONTAINER=example-proxy; DETECT_BRIDGE_STRATEGY=precise
docker() { printf '203.0.113.2\n'; }
export -f docker
for hook in host forward; do
    ZAPRET2_HOOK="$hook"
    for ios in split bypass exclude normal; do
        ZAPRET2_V5_IOS="$ios"
        zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"
        bash -n "$ZAPRET2_START_SCRIPT"
        zapret2_nft_profile_current v5
        if unshare -n true 2>/dev/null; then
            unshare -n bash -c '
                set -euo pipefail
                rc=0; bash "$1" >/dev/null || rc=$?
                [ "$rc" -eq 42 ]
                rules=$(nft list table ip "$ZAPRET2_NFT_TABLE")
                grep -q "ct original bytes > 20000" <<< "$rules"
                grep -q "ct reply bytes > 24000" <<< "$rules"
                if [ "$3" -gt 1 ]; then
                    grep -q "jhash ip saddr mod $3 seed 0x5a7e1234" <<< "$rules"
                    grep -q "jhash ip daddr mod $3 seed 0x5a7e1234" <<< "$rules"
                fi
                if [ "$2" = bypass ] || [ "$2" = exclude ]; then
                    grep -q "mtproxyl v4 ios original" <<< "$rules"
                else
                    ! grep -q "mtproxyl v4 ios original" <<< "$rules"
                fi
            ' _ "$ZAPRET2_START_SCRIPT" "$ios" "$(zapret2_instance_count)"
        fi
    done
done

# 8. Выключение v5 возвращает прошлый профиль.
zapret2_v5_command off
load_nft_settings
[ "$ZAPRET2_PROFILE" = v3.1 ]

echo "zapret2 v5: ok"
