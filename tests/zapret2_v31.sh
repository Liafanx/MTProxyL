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
export ZAPRET2_NFT_TABLE="MTProtoL_test_$$"
ZAPRET2_START_SCRIPT="$t/start.sh"
ZAPRET2_CONF="$t/mtproto.conf"
ZAPRET2_LUA_DIR="$t"
ZAPRET2_LUA="$t/mtproto.lua"
ZAPRET2_ETC_DIR="$t"
ZAPRET2_SYSCTL_FILE="$t/99-mtproxyl-zapret2.conf"
ZAPRET2_MODPROBE_CT_FILE="$t/mtproxyl-conntrack.conf"

# 1. Дефолты v3.1 и новые дефолты PAWS v3/v4 (2560 B).
echo "ZAPRET2_PROFILE='v3.1'" > "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_PROFILE" = v3.1 ]
[ "$ZAPRET2_V31_HOLD" = 500 ]
[ "$ZAPRET2_V31_TOTAL" = 3584 ]
[ "$ZAPRET2_V31_SEG" = 1280 ]
[ "$ZAPRET2_V31_CHOP" = 0 ]
[ "$ZAPRET2_V31_SH_LIMIT" = 2048 ]
[ "$ZAPRET2_V31_OTHER_FRAGMENT" = off ]
[ "$ZAPRET2_V31_NOTS" = badack ]
[ "$ZAPRET2_V31_SHORTCH" = 0 ]
[ "$ZAPRET2_V31_IN_BYTES" = 4096 ]
[ "$ZAPRET2_V31_OUT_BYTES" = 8192 ]
[ "$ZAPRET2_V31_FB" = 0 ]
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

# 2b. Мягкая миграция прежних заводских дефолтов v3.1 (v1.8.20 -> rev 2 и v1.8.21 -> rev 2).
cat > "$NFT_CONF" << 'EOF'
ZAPRET2_PROFILE='v3.1'
ZAPRET2_V31_CHOP='92'
ZAPRET2_V31_NOTS='datanoack'
ZAPRET2_V31_OTHER_FRAGMENT='on'
ZAPRET2_V31_SH_LIMIT='8192'
ZAPRET2_V31_IN_BYTES='12288'
ZAPRET2_V31_OUT_BYTES='12288'
EOF
load_nft_settings
[ "$ZAPRET2_V31_SCHEMA_REV" = 4 ]
[ "$_ZAPRET2_V31_MIGRATED" = true ]
[ "$ZAPRET2_V31_CHOP:$ZAPRET2_V31_NOTS:$ZAPRET2_V31_OTHER_FRAGMENT:$ZAPRET2_V31_SH_LIMIT:$ZAPRET2_V31_IN_BYTES:$ZAPRET2_V31_OUT_BYTES:$ZAPRET2_V31_FB" = "0:badack:off:2048:4096:8192:0" ]

# Обновление с v1.8.21 (SCHEMA_REV=1, CHOP=92, IOS=normal, OTHER_FRAGMENT=off, FB=1) -> CHOP=0, FB=0.
cat > "$NFT_CONF" << 'EOF'
ZAPRET2_PROFILE='v3.1'
ZAPRET2_V31_SCHEMA_REV='1'
ZAPRET2_V31_CHOP='92'
ZAPRET2_V31_IOS='normal'
ZAPRET2_V31_OTHER_FRAGMENT='off'
ZAPRET2_V31_FB='1'
EOF
load_nft_settings
[ "$ZAPRET2_V31_SCHEMA_REV" = 4 ]
[ "$_ZAPRET2_V31_MIGRATED" = true ]
[ "$ZAPRET2_V31_CHOP:$ZAPRET2_V31_FB" = "0:0" ]

# Ручные настройки на v1.8.21 (IOS=split или OTHER_FRAGMENT=on) сохраняют CHOP=92.
cat > "$NFT_CONF" << 'EOF'
ZAPRET2_PROFILE='v3.1'
ZAPRET2_V31_SCHEMA_REV='1'
ZAPRET2_V31_CHOP='92'
ZAPRET2_V31_IOS='split'
ZAPRET2_V31_OTHER_FRAGMENT='off'
EOF
load_nft_settings
[ "$ZAPRET2_V31_CHOP" = 92 ]

cat > "$NFT_CONF" << 'EOF'
ZAPRET2_PROFILE='v3.1'
ZAPRET2_V31_SCHEMA_REV='1'
ZAPRET2_V31_CHOP='92'
ZAPRET2_V31_IOS='normal'
ZAPRET2_V31_OTHER_FRAGMENT='on'
EOF
load_nft_settings
[ "$ZAPRET2_V31_CHOP" = 92 ]

# Ручные значения пользователя на v1.8.20 не перезаписываются.
cat > "$NFT_CONF" << 'EOF'
ZAPRET2_PROFILE='v3.1'
ZAPRET2_V31_CHOP='120'
ZAPRET2_V31_NOTS='badseq'
ZAPRET2_V31_OTHER_FRAGMENT='off'
ZAPRET2_V31_SH_LIMIT='4096'
ZAPRET2_V31_IN_BYTES='16384'
ZAPRET2_V31_OUT_BYTES='24576'
EOF
load_nft_settings
[ "$ZAPRET2_V31_CHOP:$ZAPRET2_V31_NOTS:$ZAPRET2_V31_OTHER_FRAGMENT:$ZAPRET2_V31_SH_LIMIT:$ZAPRET2_V31_IN_BYTES:$ZAPRET2_V31_OUT_BYTES" = "120:badseq:off:4096:16384:24576" ]

# При ZAPRET2_V31_SCHEMA_REV='4' явный выбор прежних значений (включая FB=1) сохраняется без повторной миграции.
cat > "$NFT_CONF" << 'EOF'
ZAPRET2_PROFILE='v3.1'
ZAPRET2_V31_SCHEMA_REV='4'
ZAPRET2_V31_CHOP='92'
ZAPRET2_V31_IOS='normal'
ZAPRET2_V31_NOTS='datanoack'
ZAPRET2_V31_OTHER_FRAGMENT='off'
ZAPRET2_V31_SH_LIMIT='8192'
ZAPRET2_V31_IN_BYTES='12288'
ZAPRET2_V31_OUT_BYTES='12288'
ZAPRET2_V31_FB='1'
EOF
load_nft_settings
[ "$_ZAPRET2_V31_MIGRATED" = false ]
[ "$ZAPRET2_V31_CHOP:$ZAPRET2_V31_NOTS:$ZAPRET2_V31_OTHER_FRAGMENT:$ZAPRET2_V31_SH_LIMIT:$ZAPRET2_V31_IN_BYTES:$ZAPRET2_V31_OUT_BYTES:$ZAPRET2_V31_FB" = "92:datanoack:off:8192:12288:12288:1" ]

echo "ZAPRET2_PROFILE='v3.1'" > "$NFT_CONF"
load_nft_settings

(
    for rev in 2 3 4; do
        cat > "$NFT_CONF" <<EOF
ZAPRET2_V31_SCHEMA_REV='$rev'
ZAPRET2_V31_TOTAL='2560'
ZAPRET2_V31_NOTS='badsum'
ZAPRET2_V31_FB='1'
EOF
        load_nft_settings
        [ "$ZAPRET2_V31_SCHEMA_REV:$ZAPRET2_V31_RULES_REV" = 4:6 ]
        case "$rev" in
            2) [ "$ZAPRET2_V31_TOTAL:$ZAPRET2_V31_NOTS:$ZAPRET2_V31_FB" = 3584:badack:0 ] ;;
            3) [ "$ZAPRET2_V31_TOTAL:$ZAPRET2_V31_NOTS:$ZAPRET2_V31_FB" = 3584:badack:1 ] ;;
            4) [ "$ZAPRET2_V31_TOTAL:$ZAPRET2_V31_NOTS" = 2560:badsum ] ;;
        esac
    done
    sed -i "s/REV='4'/REV='3'/;s/2560/4096/;s/badsum/badseq/" "$NFT_CONF"
    load_nft_settings
    [ "$ZAPRET2_V31_TOTAL:$ZAPRET2_V31_NOTS" = 4096:badseq ]
    rm -f "$NFT_CONF"
)

# 3. Валидация v3.1 и сниженный порог PAWS 512 байт.
zapret2_validate_v31 500 2560 1280 92 2048 off badsum 0 4096 8192 1 3 5000 2000 120000 1800 3 7100 6100 32000 2 66000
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

# 4. Конфиг, Lua, unit-тест Lua, nfqws2 --dry-run и многопоточность по ядрам.
ZAPRET2_HOOK=host
[ -z "$(zapret2_limit_match)" ]
[ "$(zapret2_v31_bytes_match original)" = 'ct original bytes 0-2560 ct original packets 1-8' ]
[ "$(zapret2_v31_bytes_match reply)" = 'ct reply bytes 0-512 ct reply packets 1-4' ]

[ "$(ZAPRET2_V31_CHOP=92 zapret2_v31_bytes_match original)" = 'ct original bytes 0-4096 ct original packets 1-16' ]
[ "$(ZAPRET2_V31_CHOP=92 zapret2_v31_bytes_match reply)" = 'ct reply bytes 0-8192 ct reply packets 1-16' ]
[ "$(ZAPRET2_V31_IOS=split zapret2_v31_bytes_match reply)" = 'ct reply bytes 0-8192 ct reply packets 1-16' ]
[ "$(ZAPRET2_V31_OUT_BYTES=32768 zapret2_v31_bytes_match reply)" = 'ct reply bytes 0-32768 ct reply packets 1-16' ]
[ -z "$(ZAPRET2_V31_IN_BYTES=0 zapret2_v31_bytes_match original)" ]
[ -z "$(ZAPRET2_V31_OUT_BYTES=0 zapret2_v31_bytes_match reply)" ]

# Многопоточность v3.1 при поддержке jhash + откат на 1 без поддержки.
(
    nproc() { echo 2; }
    ZAPRET2_INSTANCES=auto ZAPRET2_QNUM=200
    _ZAPRET2_JHASH_QUEUE_OK=1
    [ "$(zapret2_instance_count)" = 2 ]
    [ "$(zapret2_queue_spec)" = 200-201 ]
    _ZAPRET2_JHASH_QUEUE_OK=0
    [ "$(zapret2_instance_count)" = 1 ]
    [ "$(zapret2_queue_spec)" = 200 ]
)

zapret2_write_lua "$ZAPRET2_LUA"
if runner=$(command -v luajit || command -v lua); then
    for debug in false true; do
        "$runner" "$repo/tests/zapret2_v31.lua" "$ZAPRET2_LUA" "$debug"
    done
fi

_nfq=${TEST_NFQWS2:-/opt/mtproxyl-zapret2/bin/nfqws2}
_zlib=${TEST_ZAPRET_LIB:-/opt/mtproxyl-zapret2/lua/zapret-lib.lua}
if [ -x "$_nfq" ] && [ -f "$_zlib" ]; then
    cp "$_zlib" "$ZAPRET2_LUA_DIR/zapret-lib.lua"
    zapret2_write_instance_conf 0 443 "$ZAPRET2_CONF" v3.1
    grep -q 'paws:mode=ts:iosmode=ts:nots=badack:fake=ssh:hold=500:shortch=0:holdwin=500:total=3584:seg=1280:' "$ZAPRET2_CONF"
    grep -q ':sh=0:' "$ZAPRET2_CONF"
    grep -q ':shlimit=2048:' "$ZAPRET2_CONF"
    grep -q ':other_fragment=off' "$ZAPRET2_CONF"
    grep -q ':ios=all:fb=0:' "$ZAPRET2_CONF"
    { printf '%s\n' --dry-run; cat "$ZAPRET2_CONF"; } > "$t/dry.conf"
    "$_nfq" "@$t/dry.conf" >/dev/null
    # Предохранитель ios=split + sh=0 -> sh=92.
    ZAPRET2_V31_IOS=split zapret2_write_instance_conf 0 443 "$t/split.conf" v3.1
    grep -q ':sh=92:' "$t/split.conf"
    grep -q ':ios=split:' "$t/split.conf"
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

# Повторное применение не затирает исходные значения и более высокие лимиты.
(
    ZAPRET2_HASH_FILE="$t/hash"
    echo 32768 > "$ZAPRET2_HASH_FILE"
    echo 900000 > "$t/nf_conntrack_max"
    echo 432000 > "$t/nf_conntrack_tcp_timeout_established"
    echo 30 > "$t/nf_conntrack_tcp_timeout_time_wait"
    echo 2 > "$t/tcp_tw_reuse"
    modprobe() { :; }
    _zapret2_conntrack_targets() { echo 524288 131072; }
    sysctl() {
        local key=${2##*.}
        case "$1:$key" in
            -n:nf_conntrack_buckets) cat "$ZAPRET2_HASH_FILE" ;;
            -n:*) cat "$t/$key" ;;
            -w:*) echo "${key#*=}" > "$t/${key%%=*}" ;;
        esac
    }
    zapret2_apply_sysctl
    zapret2_apply_sysctl
    grep -qx "ZAPRET2_ORIG_CT_BKT='32768'" "$NFT_CONF"
    grep -qx "ZAPRET2_ORIG_CT_ESTAB='432000'" "$NFT_CONF"
    grep -qx 'options nf_conntrack hashsize=131072' "$ZAPRET2_MODPROBE_CT_FILE"
    [ "$(cat "$t/nf_conntrack_max")" = 900000 ]
    [ "$(cat "$t/nf_conntrack_tcp_timeout_established")" = 3600 ]
    [ "$(cat "$t/nf_conntrack_tcp_timeout_time_wait")" = 30 ]
    ZAPRET2_ORIG_CT_ESTAB="" ZAPRET2_ORIG_CT_BKT=""
    load_nft_settings
    zapret2_remove_sysctl
    [ "$(cat "$ZAPRET2_HASH_FILE")" = 32768 ]
    [ "$(cat "$t/nf_conntrack_tcp_timeout_established")" = 432000 ]
    [ ! -e "$ZAPRET2_SYSCTL_FILE" ] && [ ! -e "$ZAPRET2_MODPROBE_CT_FILE" ]
)

# 7. Стартовый скрипт NFT и проверка nftables в unshare -n для host и forward (1q и 2q IP-sticky jhash).
zapret2_apply_sysctl() { :; }; zapret2_conntrack_acct() { :; }
printf '#!/bin/sh\nexit 42\n' > "$t/fake-nfqws2"
chmod +x "$t/fake-nfqws2"
ZAPRET2_BIN="$t/fake-nfqws2"; PROXY_PORT=14443
DETECTED_CONTAINER=example-proxy; DETECT_BRIDGE_STRATEGY=precise
docker() { if [[ "$*" == *State.Running* ]]; then echo true; else echo 203.0.113.2; fi; }
export -f docker
for hook in host forward; do
    ZAPRET2_HOOK="$hook"
    # 1 очередь (без jhash)
    (
        _ZAPRET2_JHASH_QUEUE_OK=0 ZAPRET2_V31_FB=1
        zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"
        bash -n "$ZAPRET2_START_SCRIPT"
        zapret2_nft_profile_current v3.1
        grep -qx 'V31_RULES_REV=6' "$ZAPRET2_START_SCRIPT"
        grep -q 'nf_conntrack_tcp_be_liberal=0' "$ZAPRET2_START_SCRIPT"
        grep -q '_zapret2_apply_conntrack_tuning' "$ZAPRET2_START_SCRIPT"
        if unshare -n true 2>/dev/null; then
            unshare -n bash -c '
                set -euo pipefail
                rc=0; bash "$1" >/dev/null || rc=$?
                [ "$rc" -eq 42 ]
                rules=$(nft list table ip "$ZAPRET2_NFT_TABLE")
                grep -q "ct original bytes 0-20000 ct original packets 1-16" <<< "$rules"
                grep -q "ct reply bytes 0-24000 ct reply packets 1-16" <<< "$rules"
                grep -q "queue flags bypass to 200" <<< "$rules"
                grep -q "ip dscp 0x3f ct state != invalid ip dscp set cs0" <<< "$rules"
                grep -Eq "ct state invalid tcp flags (ack / fin,syn,rst,ack|& \(fin \| syn \| rst \| ack\) == ack) limit rate 200/second.*ip dscp set 0x3f" <<< "$rules"
                grep -q "chain prerouting_invalid {" <<< "$rules"
                grep -q "priority mangle + 1;" <<< "$rules"
                grep -q "ct state invalid counter packets 0 bytes 0 drop" <<< "$rules"
            ' _ "$ZAPRET2_START_SCRIPT"
        fi
    )
    (
        _ZAPRET2_JHASH_QUEUE_OK=0 ZAPRET2_V31_FB=0 ZAPRET2_V31_CHOP=0
        ZAPRET2_V31_IN_BYTES=4096 ZAPRET2_V31_OUT_BYTES=8192
        zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"
        zapret2_nft_profile_current v3.1
        if ZAPRET2_V31_FB=1 zapret2_nft_profile_current v3.1; then exit 1; fi
        if unshare -n true 2>/dev/null; then
            unshare -n bash -c '
                set -euo pipefail
                rc=0; bash "$1" >/dev/null || rc=$?
                [ "$rc" -eq 42 ]
                rules=$(nft list table ip "$ZAPRET2_NFT_TABLE")
                grep -q "ct original bytes 0-2560 ct original packets 1-8" <<< "$rules"
                grep -q "ct reply bytes 0-512 ct reply packets 1-4" <<< "$rules"
                if grep -q "dscp set" <<< "$rules"; then exit 1; fi
                grep -q "ct state invalid counter packets 0 bytes 0 drop" <<< "$rules"
            ' _ "$ZAPRET2_START_SCRIPT"
        fi
    )
    # 2 очереди (IP-sticky jhash с общим seed 0x5a7e1234)
    if unshare -n true 2>/dev/null && zapret2_jhash_queue_supported; then
        (
            nproc() { echo 2; }
            ZAPRET2_INSTANCES=auto ZAPRET2_QNUM=200 ZAPRET2_V31_CHOP=0 ZAPRET2_V31_FB=1
            ZAPRET2_V31_IN_BYTES=4096 ZAPRET2_V31_OUT_BYTES=8192
            zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"
            bash -n "$ZAPRET2_START_SCRIPT"
            zapret2_nft_profile_current v3.1
            unshare -n bash -c '
                set -euo pipefail
                rc=0; bash "$1" >/dev/null || rc=$?
                [ "$rc" -eq 42 ]
                rules=$(nft list table ip "$ZAPRET2_NFT_TABLE")
                grep -q "ct original bytes 0-2560 ct original packets 1-8" <<< "$rules"
                grep -q "ct reply bytes 0-512 ct reply packets 1-4" <<< "$rules"
                grep -q "jhash ip saddr mod 2 seed 0x5a7e1234 map { 0 : 200, 1 : 201 }" <<< "$rules"
                grep -q "jhash ip daddr mod 2 seed 0x5a7e1234 map { 0 : 200, 1 : 201 }" <<< "$rules"
                grep -q "ip dscp 0x3f ct state != invalid ip dscp set cs0" <<< "$rules"
                grep -Eq "ct state invalid tcp flags (ack / fin,syn,rst,ack|& \(fin \| syn \| rst \| ack\) == ack) limit rate 200/second.*ip dscp set 0x3f.*jhash ip saddr mod 2 seed 0x5a7e1234" <<< "$rules"
                grep -q "chain prerouting_invalid {" <<< "$rules"
            ' _ "$ZAPRET2_START_SCRIPT"
        )
    fi
done

# 7b. Миграция установленных v1.8.20 и v1.8.21 серверов через zapret2_refresh_if_needed().
(
    rm -f "$NFT_CONF" "$ZAPRET2_CONF" "${ZAPRET2_CONF%.conf}"-*.conf "$ZAPRET2_START_SCRIPT" "$ZAPRET2_LUA"
    cat > "$NFT_CONF" << 'EOF'
ZAPRET2_APPLIED='true'
ZAPRET2_SERVICE_ENABLED='true'
ZAPRET2_PROFILE='v3.1'
ZAPRET2_V31_CHOP='92'
ZAPRET2_V31_NOTS='datanoack'
ZAPRET2_V31_OTHER_FRAGMENT='on'
ZAPRET2_V31_SH_LIMIT='8192'
ZAPRET2_V31_IN_BYTES='12288'
ZAPRET2_V31_OUT_BYTES='12288'
ZAPRET2_INSTANCES='auto'
ZAPRET2_QNUM='200'
EOF
    cat > "$ZAPRET2_START_SCRIPT" << 'EOF'
#!/bin/bash
PROFILE=v3.1
QNUM="200"
V3_RULES_REV=5
V3_IN_MATCH="ct original bytes 0-12288"
V3_OUT_MATCH="ct reply bytes 0-12288"
EOF
    ZAPRET2_HOOK=host
    ZAPRET2_BIN=/bin/true
    nproc() { echo 2; }
    _ZAPRET2_JHASH_QUEUE_OK=1
    systemctl() { [ "$1" = is-active ] && return 0; return 0; }
    pkill() { :; }; sleep() { :; }
    zapret2_download_bundle() { return 0; }
    zapret2_range_in_use() { return 1; }
    zapret2_apply_nft() { return 0; }
    zapret2_write_service() { zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"; }
    load_nft_settings
    zapret2_refresh_if_needed
    grep -qx "ZAPRET2_V31_SCHEMA_REV='4'" "$NFT_CONF"
    grep -qx "ZAPRET2_V31_FB='0'" "$NFT_CONF"
    grep -qx "ZAPRET2_V31_CHOP='0'" "$NFT_CONF"
    grep -qx "ZAPRET2_V31_NOTS='badack'" "$NFT_CONF"
    grep -qx "ZAPRET2_V31_OTHER_FRAGMENT='off'" "$NFT_CONF"
    grep -qx "ZAPRET2_V31_SH_LIMIT='2048'" "$NFT_CONF"
    grep -qx "ZAPRET2_V31_IN_BYTES='4096'" "$NFT_CONF"
    grep -qx "ZAPRET2_V31_OUT_BYTES='8192'" "$NFT_CONF"
    grep -qx 'V31_RULES_REV=6' "$ZAPRET2_START_SCRIPT"
    grep -qx 'QNUM="200-201"' "$ZAPRET2_START_SCRIPT"
    grep -qx 'V3_IN_MATCH="ct original bytes 0-2560 ct original packets 1-8"' "$ZAPRET2_START_SCRIPT"
    grep -qx 'V3_OUT_MATCH="ct reply bytes 0-512 ct reply packets 1-4"' "$ZAPRET2_START_SCRIPT"
    [ -f "$ZAPRET2_CONF" ] && [ -f "${ZAPRET2_CONF%.conf}-1.conf" ]
    grep -q ':sh=0:' "$ZAPRET2_CONF"
    grep -q 'nots=badack' "$ZAPRET2_CONF"
    grep -q 'shlimit=2048' "$ZAPRET2_CONF"
    grep -q 'other_fragment=off' "$ZAPRET2_CONF"

    # Обновление с v1.8.21 (SCHEMA_REV=1, V31_RULES_REV=2, CHOP=92, QNUM уже 200-201 -> через zapret2_set_profile).
    cat > "$NFT_CONF" << 'EOF'
ZAPRET2_APPLIED='true'
ZAPRET2_SERVICE_ENABLED='true'
ZAPRET2_PROFILE='v3.1'
ZAPRET2_V31_SCHEMA_REV='1'
ZAPRET2_V31_CHOP='92'
ZAPRET2_V31_IOS='normal'
ZAPRET2_V31_NOTS='badsum'
ZAPRET2_V31_OTHER_FRAGMENT='off'
ZAPRET2_V31_SH_LIMIT='2048'
ZAPRET2_V31_IN_BYTES='4096'
ZAPRET2_V31_OUT_BYTES='8192'
ZAPRET2_INSTANCES='auto'
ZAPRET2_QNUM='200'
EOF
    sed -i 's/^V31_RULES_REV=.*/V31_RULES_REV=2/' "$ZAPRET2_START_SCRIPT"
    _zapret2_validate_profile_lua() { return 0; }
    load_nft_settings
    zapret2_refresh_if_needed
    grep -qx "ZAPRET2_V31_SCHEMA_REV='4'" "$NFT_CONF"
    grep -qx "ZAPRET2_V31_FB='0'" "$NFT_CONF"
    grep -qx "ZAPRET2_V31_CHOP='0'" "$NFT_CONF"
    grep -qx 'V31_RULES_REV=6' "$ZAPRET2_START_SCRIPT"
    grep -q ':sh=0:' "$ZAPRET2_CONF"
    grep -q ':sh=0:' "${ZAPRET2_CONF%.conf}-1.conf"

    # Обновление с v1.8.22 (SCHEMA_REV=2, FB=1, V31_RULES_REV=3 -> SCHEMA_REV=4, FB=0, V31_RULES_REV=6).
    sed -i "s/^ZAPRET2_V31_SCHEMA_REV=.*/ZAPRET2_V31_SCHEMA_REV='2'/" "$NFT_CONF"
    sed -i "s/^ZAPRET2_V31_FB=.*/ZAPRET2_V31_FB='1'/" "$NFT_CONF"
    sed -i 's/^V31_RULES_REV=.*/V31_RULES_REV=3/' "$ZAPRET2_START_SCRIPT"
    sed -i 's/^V3_IN_MATCH=.*/V3_IN_MATCH="ct original bytes 0-4096"/' "$ZAPRET2_START_SCRIPT"
    sed -i 's/^V3_OUT_MATCH=.*/V3_OUT_MATCH="ct reply bytes 0-8192"/' "$ZAPRET2_START_SCRIPT"
    ! zapret2_nft_profile_current v3.1
    load_nft_settings
    zapret2_refresh_if_needed
    grep -qx "ZAPRET2_V31_SCHEMA_REV='4'" "$NFT_CONF"
    grep -qx "ZAPRET2_V31_FB='0'" "$NFT_CONF"
    grep -q ':ios=all:fb=0:' "$ZAPRET2_CONF"
    grep -qx 'V31_RULES_REV=6' "$ZAPRET2_START_SCRIPT"
    grep -qx 'V3_IN_MATCH="ct original bytes 0-2560 ct original packets 1-8"' "$ZAPRET2_START_SCRIPT"
    grep -qx 'V3_OUT_MATCH="ct reply bytes 0-512 ct reply packets 1-4"' "$ZAPRET2_START_SCRIPT"

    # Отдельная служба сохраняет очередь и не перезаписывает настройки основной.
    extra="$t/instances/9443"
    mkdir -p "$extra"
    echo v3.1 > "$extra/profile"
    echo 320 > "$extra/queue"
    echo V31_RULES_REV=3 > "$extra/start.sh"
    cp "$NFT_CONF" "$t/before"
    ZAPRET2_PROFILE=v2
    _zapret2_refresh_instances
    cmp "$NFT_CONF" "$t/before"
    grep -qx 'QNUM="320-321"' "$extra/start.sh"
    grep -qx 'V31_RULES_REV=6' "$extra/start.sh"
    grep -q ':ios=all:fb=0:' "$extra/mtproto.conf"
    grep -q 'nots_base_fails' "$extra/mtproto.lua"

    # Для v3 меняется только Lua активной службы, повторная проверка не перезапускает её.
    echo v3 > "$extra/profile"
    cp "$extra/start.sh" "$t/start.before"
    ZAPRET2_PROFILE=v3 zapret2_write_lua "$t/v3.lua"
    systemctl() { return 1; }
    _zapret2_refresh_instances
    grep -q 'nots_base_fails' "$extra/mtproto.lua"
    systemctl() {
        [ "$1" = is-active ] && return 0
        echo "$*" >> "$t/restarts"
    }
    _zapret2_refresh_instances
    _zapret2_refresh_instances
    cmp "$extra/mtproto.lua" "$t/v3.lua"
    cmp "$extra/start.sh" "$t/start.before"
    cmp "$NFT_CONF" "$t/before"
    [ "$(cat "$t/restarts")" = "restart $(zapret2_instance_unit 9443)" ]
    [ "$ZAPRET2_PROFILE" = v2 ]
)

# 7c. Цели conntrack по RAM (_zapret2_conntrack_targets).
(
    awk() { printf '%s\n' "$MOCK_MEM_KB"; }
    MOCK_MEM_KB=524288;   [ "$(_zapret2_conntrack_targets)" = "131072 32768" ]
    MOCK_MEM_KB=1572864;  [ "$(_zapret2_conntrack_targets)" = "262144 65536" ]
    MOCK_MEM_KB=2621439;  [ "$(_zapret2_conntrack_targets)" = "262144 65536" ]
    MOCK_MEM_KB=2621440;  [ "$(_zapret2_conntrack_targets)" = "524288 131072" ]
    MOCK_MEM_KB=4000000;  [ "$(_zapret2_conntrack_targets)" = "524288 131072" ]
    MOCK_MEM_KB=8000000;  [ "$(_zapret2_conntrack_targets)" = "1048576 262144" ]
    MOCK_MEM_KB=32000000; [ "$(_zapret2_conntrack_targets)" = "2097152 524288" ]
)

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
