#!/bin/bash
# Профиль Zapret2 v3.1: дефолты, миграция PAWS v3/v4, валидация, Lua, конфиг, NFT, nfqws2 --dry-run, JSON и аргументы установки.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
chmod 755 "$t"
trap 'rm -rf "$t"' EXIT

INSTALL_DIR="$t"
for lib in colors utils detect nft expert_mode web install_args argsgen; do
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

# 1. Дефолты v3.1 (профиль по умолчанию на чистой установке) и новые дефолты PAWS v3/v4 (2560 B).
load_nft_settings
[ "$ZAPRET2_PROFILE" = v3.1 ]
[ "$ZAPRET2_V31_HOLD" = 500 ]
[ "$ZAPRET2_V31_TOTAL" = 2560 ]
[ "$ZAPRET2_V31_SEG" = 1280 ]
[ "$ZAPRET2_V31_CHOP" = 92 ]
[ "$ZAPRET2_V31_SH_LIMIT" = 8192 ]
[ "$ZAPRET2_V31_OTHER_FRAGMENT" = on ]
[ "$ZAPRET2_V31_NOTS" = datanoack ]
[ "$ZAPRET2_V31_SHORTCH" = 0 ]
[ "$ZAPRET2_V31_IN_BYTES" = 12288 ]
[ "$ZAPRET2_V31_OUT_BYTES" = 12288 ]
[ "$ZAPRET2_V31_FB" = 1 ]
[ "$ZAPRET2_V31_FB_FAIL" = 3 ]
[ "$ZAPRET2_V31_FB_STALL" = 5000 ]
[ "$ZAPRET2_V31_FB_GRACE" = 2000 ]
[ "$ZAPRET2_V31_FB_FWIN" = 120000 ]
[ "$ZAPRET2_V31_FB_TTL" = 1800 ]
[ "$ZAPRET2_V31_FB_BURST" = 3 ]
[ "$ZAPRET2_V31_FB_BWIN" = 7100 ]
[ "$ZAPRET2_V31_FB_WIN" = 6100 ]
[ "$ZAPRET2_V31_FB_MID" = 32000 ]
[ "$ZAPRET2_V31_FB_BMID" = 2 ]
[ "$ZAPRET2_V31_FB_RESET" = 66000 ]
[ "$ZAPRET2_V31_IOS" = normal ]
[ "$ZAPRET2_V3_TOTAL" = 2560 ]
[ "$ZAPRET2_V4_TOTAL_MIN" = 2560 ]
[ "$ZAPRET2_V4_TOTAL_MAX" = 2560 ]

# 2. Мягкая миграция прежних заводских PAWS-дефолтов v3 (55296->2560) и v4 (52224/57344->2560/2560)
#    без перезаписи пользовательских значений.
cat > "$NFT_CONF" << 'EOF'
ZAPRET2_PROFILE='v3'
ZAPRET2_V3_TOTAL='55296'
ZAPRET2_V4_TOTAL_MIN='52224'
ZAPRET2_V4_TOTAL_MAX='57344'
EOF
load_nft_settings
[ "$ZAPRET2_PROFILE" = v3 ]
[ "$ZAPRET2_V3_TOTAL" = 2560 ]
[ "$ZAPRET2_V4_TOTAL_MIN:$ZAPRET2_V4_TOTAL_MAX" = 2560:2560 ]

cat > "$NFT_CONF" << 'EOF'
ZAPRET2_PROFILE='v3'
ZAPRET2_V3_TOTAL='10000'
ZAPRET2_V4_TOTAL_MIN='12000'
ZAPRET2_V4_TOTAL_MAX='16000'
EOF
load_nft_settings
[ "$ZAPRET2_V3_TOTAL" = 10000 ]
[ "$ZAPRET2_V4_TOTAL_MIN:$ZAPRET2_V4_TOTAL_MAX" = 12000:16000 ]

# Если схема уже новая, явное значение 55296 сохраняется.
cat > "$NFT_CONF" << 'EOF'
ZAPRET2_V3_SCHEMA_REV='2'
ZAPRET2_V3_TOTAL='55296'
ZAPRET2_V4_SCHEMA_REV='3'
ZAPRET2_V4_TOTAL_MIN='52224'
ZAPRET2_V4_TOTAL_MAX='57344'
EOF
load_nft_settings
[ "$ZAPRET2_V3_TOTAL" = 55296 ]
[ "$ZAPRET2_V4_TOTAL_MIN:$ZAPRET2_V4_TOTAL_MAX" = 52224:57344 ]

rm -f "$NFT_CONF"
load_nft_settings

# 3. Валидация v3.1 и сниженный порог PAWS 512 байт.
zapret2_validate_v31 500 2560 1280 92 8192 on datanoack 0 12288 12288 1 3 5000 2000 120000 1800 3 7100 6100 32000 2 66000
zapret2_validate_v31 500 0 1280 0 8192 off badseq 517 0 0 0 1 1000 500 10000 60 2 4000 4000 0 2 20000
zapret2_validate_v31 500 512 512 32 512 on badack 100 1048576 1048576 1 20 60000 30000 600000 86400 4 15000 12000 60000 4 120000
! zapret2_validate_v31 99 2560 1280 92 8192 on datanoack 0 12288 12288 1 3 5000 2000 120000 1800 3 7100 6100 32000 2 66000
! zapret2_validate_v31 500 511 1280 92 8192 on datanoack 0 12288 12288 1 3 5000 2000 120000 1800 3 7100 6100 32000 2 66000
! zapret2_validate_v31 500 2560 511 92 8192 on datanoack 0 12288 12288 1 3 5000 2000 120000 1800 3 7100 6100 32000 2 66000
! zapret2_validate_v31 500 2560 1280 31 8192 on datanoack 0 12288 12288 1 3 5000 2000 120000 1800 3 7100 6100 32000 2 66000
! zapret2_validate_v31 500 2560 1280 92 8192 on invalid 0 12288 12288 1 3 5000 2000 120000 1800 3 7100 6100 32000 2 66000
! zapret2_validate_v31 500 2560 1280 92 8192 on datanoack 99 12288 12288 1 3 5000 2000 120000 1800 3 7100 6100 32000 2 66000
! zapret2_validate_v31 500 2560 1280 92 8192 on datanoack 0 12288 12288 2 3 5000 2000 120000 1800 3 7100 6100 32000 2 66000
! zapret2_validate_v31 500 2560 1280 92 8192 on datanoack 0 12288 12288 1 3 5000 2000 120000 1800 2 7100 6100 32000 3 66000
! zapret2_validate_v31 500 2560 1280 92 8192 on datanoack 0 12288 12288 1 3 5000 2000 120000 1800 3 7100 6100 40000 2 30000

zapret2_validate_v3 500 512 92
! zapret2_validate_v3 500 511 92
zapret2_validate_v4 500 512 92 8192 15360 15360 512 2560
! zapret2_validate_v4 500 512 92 8192 15360 15360 511 2560

# 4. Конфиг, Lua, unit-тест Lua и nfqws2 --dry-run.
ZAPRET2_HOOK=host
[ "$(zapret2_instance_count)" = 1 ]
[ -z "$(zapret2_limit_match)" ]
[ "$(zapret2_v31_bytes_match original)" = 'ct original bytes 0-12288' ]

zapret2_write_lua "$ZAPRET2_LUA"
if command -v luajit >/dev/null; then
    luajit "$repo/tests/zapret2_v31.lua" "$ZAPRET2_LUA"
elif command -v lua >/dev/null; then
    lua "$repo/tests/zapret2_v31.lua" "$ZAPRET2_LUA"
fi

if [ -x /opt/mtproxyl-zapret2/bin/nfqws2 ] && [ -f /opt/mtproxyl-zapret2/lua/zapret-lib.lua ]; then
    cp /opt/mtproxyl-zapret2/lua/zapret-lib.lua "$ZAPRET2_LUA_DIR/zapret-lib.lua"
    zapret2_write_instance_conf 0 443 "$ZAPRET2_CONF" v3.1
    grep -q 'paws:mode=ts:iosmode=ts:nots=datanoack:fake=ssh:hold=500:shortch=0:holdwin=500:total=2560:seg=1280:' "$ZAPRET2_CONF"
    grep -q ':ios=all:fb=1:' "$ZAPRET2_CONF"
    { printf '%s\n' --dry-run; cat "$ZAPRET2_CONF"; } > "$t/dry.conf"
    /opt/mtproxyl-zapret2/bin/nfqws2 "@$t/dry.conf" >/dev/null
fi

# 5. Изменение всех 22 параметров через zapret2_v31_command set и режимов iOS.
zapret2_v31_command set 600 3840 1280 120 4096 off badseq 517 20000 24000 0 4 6000 2500 90000 900 2 8000 6500 0 2 35000
load_nft_settings
[ "$ZAPRET2_V31_HOLD:$ZAPRET2_V31_TOTAL:$ZAPRET2_V31_SEG:$ZAPRET2_V31_CHOP:$ZAPRET2_V31_SH_LIMIT:$ZAPRET2_V31_OTHER_FRAGMENT:$ZAPRET2_V31_NOTS:$ZAPRET2_V31_SHORTCH:$ZAPRET2_V31_IN_BYTES:$ZAPRET2_V31_OUT_BYTES" = "600:3840:1280:120:4096:off:badseq:517:20000:24000" ]
[ "$ZAPRET2_V31_FB:$ZAPRET2_V31_FB_FAIL:$ZAPRET2_V31_FB_STALL:$ZAPRET2_V31_FB_GRACE:$ZAPRET2_V31_FB_FWIN:$ZAPRET2_V31_FB_TTL:$ZAPRET2_V31_FB_BURST:$ZAPRET2_V31_FB_BWIN:$ZAPRET2_V31_FB_WIN:$ZAPRET2_V31_FB_MID:$ZAPRET2_V31_FB_BMID:$ZAPRET2_V31_FB_RESET" = "0:4:6000:2500:90000:900:2:8000:6500:0:2:35000" ]

for ios in bypass exclude split normal; do
    zapret2_ios_command set "$ios" 92
    load_nft_settings
    [ "$ZAPRET2_V31_IOS" = "$ios" ]
done

# 6. JSON статус содержит все поля v3.1.
if command -v jq >/dev/null; then
    status_json=$(nft_status_json)
    jq -e '.zapret2.profile == "v3.1"
        and .zapret2.v31_hold == "600"
        and .zapret2.v31_total == "3840"
        and .zapret2.v31_seg == "1280"
        and .zapret2.v31_chop == "120"
        and .zapret2.v31_sh_limit == "4096"
        and .zapret2.v31_other_fragment == "off"
        and .zapret2.v31_nots == "badseq"
        and .zapret2.v31_shortch == "517"
        and .zapret2.v31_in_bytes == "20000"
        and .zapret2.v31_out_bytes == "24000"
        and .zapret2.v31_fb == "0"
        and .zapret2.v31_fb_burst == "2"
        and .zapret2.ios == "normal"' <<< "$status_json" >/dev/null
fi

# 7. Стартовый скрипт NFT и проверка nftables в unshare -n для host и forward.
zapret2_apply_sysctl() { :; }; zapret2_conntrack_acct() { :; }
ZAPRET2_BIN=/bin/true; PROXY_PORT=14443
DETECTED_CONTAINER=example-proxy; DETECT_BRIDGE_STRATEGY=precise
docker() { printf '203.0.113.2\n'; }
export -f docker
for hook in host forward; do
    ZAPRET2_HOOK="$hook"
    zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"
    bash -n "$ZAPRET2_START_SCRIPT"
    zapret2_nft_profile_current v3.1
    if unshare -n true 2>/dev/null; then
        unshare -n bash -c '
            set -euo pipefail
            bash "$1" >/dev/null
            rules=$(nft list table ip MTProtoL)
            grep -q "ct original bytes 0-20000" <<< "$rules"
            grep -q "ct reply bytes 0-24000" <<< "$rules"
        ' _ "$ZAPRET2_START_SCRIPT"
    fi
done

# 8. Аргументы установки --zapret2 v3.1 / --zapret2-nots / --zapret2-fb / --zapret2-paws 2.5K.
_install_args_parse --zapret2 v3.1 --zapret2-paws 2.5K --zapret2-nots badseq --zapret2-fb off
_install_args_validate_zapret2
rm -f "$NFT_CONF"
_install_args_apply_zapret2_settings
load_nft_settings
[ "$ZAPRET2_PROFILE" = v3.1 ]
[ "$ZAPRET2_V31_TOTAL" = 2560 ]
[ "$ZAPRET2_V31_NOTS" = badseq ]
[ "$ZAPRET2_V31_FB" = 0 ]

# 9. Переключение на v3 и обратно на v3.1 и откат off.
zapret2_v3_command on
load_nft_settings
[ "$ZAPRET2_PROFILE" = v3 ]
zapret2_v31_command on
load_nft_settings
[ "$ZAPRET2_PROFILE:$ZAPRET2_V31_PREV_PROFILE" = v3.1:v3 ]
zapret2_v31_command off
load_nft_settings
[ "$ZAPRET2_PROFILE" = v3 ]

echo "zapret2 v3.1: ok"
