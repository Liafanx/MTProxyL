#!/bin/bash
# Отпечаток iOS в mtproto.lua и замена скрипта прошлой версии при обновлении.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
log_info() { :; }; log_warn() { :; }; log_error() { :; }; log_success() { :; }
INSTALL_DIR=/opt/mtproxyl
set +u; source "$ROOT/lib/nft.sh"; set -u
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
refute() { if grep -qF -- "$1" "$2"; then echo "не ожидалось: $1"; exit 1; fi; }
json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
NFT_CONF="$tmp/nft-rules.conf"
ZAPRET2_ETC_DIR="$tmp/etc"
load_nft_settings
[ "$ZAPRET2_PROFILE" = v3.1 ]
[ "$ZAPRET2_IOS" = exclude ] && [ "$ZAPRET2_IOS_MSS" = 92 ] || { echo "режим iOS по умолчанию"; exit 1; }
[ "$ZAPRET2_V31_IOS" = normal ] || { echo "режим iOS v3.1 по умолчанию"; exit 1; }
(
    ZAPRET2_PROFILE=v3.1
    ZAPRET2_CONF="$tmp/fresh-v31.conf"
    ZAPRET2_LUA_DIR="$tmp"
    zapret2_write_instance_conf 0 443
    grep -qF -- ':sh=0:' "$ZAPRET2_CONF"
    grep -Eq -- ':ios=all(:|$)' "$ZAPRET2_CONF"
    grep -qF -- ':nots=badack:' "$ZAPRET2_CONF"
    grep -qF -- ':shlimit=2048:' "$ZAPRET2_CONF"
    grep -qF -- ':other_fragment=off' "$ZAPRET2_CONF"
    ZAPRET2_V31_IOS=split zapret2_write_instance_conf 0 443 "$tmp/fresh-v31-split.conf"
    grep -qF -- ':sh=92:' "$tmp/fresh-v31-split.conf"
    grep -qF -- ':ios=split:' "$tmp/fresh-v31-split.conf"
)
if command -v jq >/dev/null; then
    _fresh=$(nft_status_json)
    [ "$(printf '%s' "$_fresh" | jq -r .zapret2.profile)" = v3.1 ] || { echo "статус: профиль по умолчанию"; exit 1; }
    [ "$(printf '%s' "$_fresh" | jq -r .zapret2.ios)" = normal ] || { echo "статус: режим iOS по умолчанию"; exit 1; }
fi
printf "ZAPRET2_APPLIED='true'\n" > "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_PROFILE" = v1 ]
printf "ZAPRET2_PROFILE='v2'\n" >> "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_PROFILE" = v2 ]

# Прежние ключи v2: on — только дробление, off — общая обработка.
printf "ZAPRET2_V2_IOS='on'\nZAPRET2_V2_IOS_MSS='128'\n" >> "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_IOS" = split ] && [ "$ZAPRET2_IOS_MSS" = 128 ] || { echo "миграция iOS on"; exit 1; }
sed -i "s/^ZAPRET2_V2_IOS='on'/ZAPRET2_V2_IOS='off'/" "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_IOS" = normal ] || { echo "миграция iOS off"; exit 1; }
sed -i "/^ZAPRET2_V2_IOS/d" "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_IOS" = exclude ] && [ "$ZAPRET2_IOS_MSS" = 92 ] || { echo "сброс режима iOS"; exit 1; }

# Дальше проверяется поведение дробления ServerHello.
ZAPRET2_IOS=split
ZAPRET2_PROFILE=v1
ZAPRET2_LUA="$tmp/mtproto.lua"
restarts=0
systemctl() { [ "$1" = restart ] && restarts=$((restarts + 1)); return 0; }

zapret2_write_lua "$tmp/new.lua"
grep -qF 'if n == 8 and o[8].kind == 0 then n = 7 end' "$tmp/new.lua" || { echo "нет учёта EOL"; exit 1; }
grep -qF 'n == 7 and' "$tmp/new.lua" || { echo "нет проверки 7 опций"; exit 1; }
! grep -qF 'options[8].kind' "$tmp/new.lua" || { echo "старый шаблон"; exit 1; }

# Скрипт прошлой версии — переписываем и перезапускаем.
sed 's/n == 7 and/#desync.dis.tcp.options == 8 and/' "$tmp/new.lua" > "$ZAPRET2_LUA"
zapret2_refresh_lua
cmp -s "$tmp/new.lua" "$ZAPRET2_LUA" || { echo "Lua не обновлён"; exit 1; }
[ "$restarts" -eq 1 ] || { echo "перезапусков: $restarts"; exit 1; }

# Актуальный — не трогаем.
zapret2_refresh_lua
[ "$restarts" -eq 1 ] || { echo "лишний перезапуск"; exit 1; }

if zapret2_validate_v2 300 300 || zapret2_validate_v2 300 0 || zapret2_validate_v2 1401 100; then
    echo "неверные параметры v2 приняты"
    exit 1
fi
zapret2_validate_v2 "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN"

ZAPRET2_PROFILE=v2
zapret2_write_lua "$tmp/v2.lua"
grep -qFx 'local win, len, release_at = 768, 256, 1400' "$tmp/v2.lua"
grep -qxF 'local ios_mss, ios_limit = 92, 8192' "$tmp/v2.lua"
ZAPRET2_IOS=normal ZAPRET2_V2_RELEASE=1750 zapret2_write_lua "$tmp/v2-general.lua"
ZAPRET2_IOS=split ZAPRET2_IOS_MSS=128 zapret2_write_lua "$tmp/v2-ios128.lua"

if command -v lua >/dev/null; then
    lua - "$tmp/v2.lua" "$tmp/v2-general.lua" "$tmp/v2-ios128.lua" <<'LUA'
TH_FIN, TH_SYN, TH_RST, TH_ACK = 1, 2, 4, 16
TCP_KIND_SCALE = 3
VERDICT_PASS, VERDICT_MODIFY, VERDICT_DROP = 0, 1, 2
function bitand(n, mask)
    local result, bit = 0, 1
    while mask > 0 do
        if n % 2 == 1 and mask % 2 == 1 then result = result + bit end
        n, mask, bit = math.floor(n / 2), math.floor(mask / 2), bit * 2
    end
    return result
end
local window, cutoff, sent, fail = {}, false, {}, false
function find_tcp_option(options, kind)
    for i, option in ipairs(options or {}) do
        if option.kind == kind then return i end
    end
end
function wsize_rewrite(_, options) window = options end
function instance_cutoff(_, direction) assert(direction == nil); cutoff = true end
function rawsend_payload_segmented(desync, bytes, offset)
    sent[#sent + 1] = {bytes, offset or 0, desync.arg.badsum}
    return not (fail and desync.arg.badsum)
end
dofile(arg[1])
local state = {}
local initial = 4294967200
local function packet(outgoing, flags, offset, data, options, original_window)
    local seq = (initial + offset) % 4294967296
    local p = {
        outgoing = outgoing, track = {lua_state = state}, arg = {},
        dis = {payload = data or "", tcp = {
            th_seq = seq, th_ack = seq, th_flags = flags, options = options, th_win = original_window or 65535
        }}
    }
    local verdict = lets_resend({}, p)
    assert(p.arg.badsum == nil)
    return verdict
end
local scale = {{kind = TCP_KIND_SCALE, data = string.char(7)}}
assert(packet(true, TH_SYN + TH_ACK, 0, "", scale) == VERDICT_MODIFY)
assert(window.wsize == 768 and window.scale == nil)
local a, b, c = ("a"):rep(256), ("b"):rep(256), ("c"):rep(256)
assert(packet(false, TH_ACK, 0, a .. b .. c) == VERDICT_DROP)
assert(sent[1][1] == a and sent[1][2] == 0 and not sent[1][3])
assert(sent[2][1] == c and sent[2][2] == 512 and not sent[2][3])
assert(sent[3][1] == b and sent[3][2] == 256 and sent[3][3])
assert(packet(false, TH_ACK, 256, b) == VERDICT_PASS and #sent == 3)
assert(packet(true, TH_ACK, 768) == VERDICT_MODIFY)
assert(window.wsize == 6 and window.scale == nil)
fail = true
assert(packet(false, TH_ACK, 768, a .. b) == VERDICT_PASS)
assert(state.broken_upto == 768)
fail = false
assert(packet(false, TH_ACK, 768, a .. b) == VERDICT_DROP and #sent == 7)
window = nil
assert(packet(true, TH_ACK, 1400) == VERDICT_PASS and cutoff)
assert(window == nil)
assert(packet(false, TH_ACK, 1400, a .. b) == VERDICT_PASS)

state = {}
assert(packet(true, TH_SYN + TH_ACK, 0) == VERDICT_MODIFY)
assert(packet(true, TH_ACK, 256) == VERDICT_MODIFY and window.wsize == 768)

local expected = {768, 384, 192, 96, 48, 24, 12, 6, 3, 2, 1, 1, 1, 1, 1}
for shift = 0, 14 do
    state = {}
    local options = {{kind = TCP_KIND_SCALE, data = string.char(shift)}}
    assert(packet(true, TH_SYN + TH_ACK, 0, "", options) == VERDICT_MODIFY and window.wsize == 768)
    assert(packet(true, TH_ACK, 256) == VERDICT_MODIFY and window.wsize == expected[shift + 1])
    assert(packet(true, TH_ACK, 256, "", nil, 0) == VERDICT_MODIFY and window.wsize == 0)
end

local ios_options = {}
for _, kind in ipairs({2, 1, 3, 1, 1, 8, 4, 0}) do
    ios_options[#ios_options + 1] = {kind = kind}
end
local hello = string.char(22, 3, 1, 0, 6, 1) .. "12345"
state, sent, cutoff = {}, {}, false
assert(packet(false, TH_SYN, 0, "", ios_options) == VERDICT_PASS)
assert(packet(true, TH_SYN + TH_ACK, 0, "", scale) == VERDICT_PASS)
assert(packet(false, TH_ACK, 2, hello:sub(3)) == VERDICT_PASS)
assert(packet(false, TH_ACK, 0, hello:sub(1, 2)) == VERDICT_PASS)
assert(packet(false, TH_ACK, #hello, "next") == VERDICT_PASS and not cutoff)
local reply = ("r"):rep(200)
assert(packet(true, TH_ACK, 1, reply) == VERDICT_DROP)
assert(#sent == 3 and #sent[1][1] == 92 and sent[2][2] == 92 and #sent[3][1] == 16)
assert(not sent[1][3] and not sent[2][3] and not sent[3][3])
assert(sent[1][1] .. sent[2][1] .. sent[3][1] == reply)
assert(packet(false, TH_ACK, #hello - 1, hello:sub(-1)) == VERDICT_PASS and not cutoff)
assert(packet(false, TH_ACK, #hello, "next") == VERDICT_PASS and cutoff)

state, sent, cutoff = {}, {}, false
assert(packet(false, TH_SYN, 0, "", ios_options) == VERDICT_PASS)
assert(packet(true, TH_SYN + TH_ACK, 0, "", scale) == VERDICT_PASS)
assert(packet(false, TH_ACK, 0, hello) == VERDICT_PASS)
assert(packet(true, TH_ACK, 8001, ("r"):rep(300)) == VERDICT_DROP)
assert(#sent == 4 and #sent[3][1] == 8 and sent[4][2] == 192 and #sent[4][1] == 108)
assert(packet(true, TH_ACK, 8193, reply) == VERDICT_PASS and cutoff)

state, sent, cutoff = {}, {}, false
assert(packet(false, TH_SYN, 0, "", ios_options) == VERDICT_PASS)
assert(packet(true, TH_SYN + TH_ACK, 0, "", scale) == VERDICT_PASS)
assert(packet(false, TH_ACK, 0, "GET / HTTP/1.0") == VERDICT_PASS and cutoff)
assert(packet(true, TH_ACK, 1, reply) == VERDICT_PASS and #sent == 0)

dofile(arg[2])
state, cutoff = {}, false
assert(packet(false, TH_SYN, 0, "", ios_options) == VERDICT_PASS)
assert(packet(true, TH_SYN + TH_ACK, 0, "", scale) == VERDICT_MODIFY)
assert(packet(true, TH_ACK, 1400) == VERDICT_MODIFY and not cutoff)
assert(packet(true, TH_ACK, 1750) == VERDICT_PASS and cutoff)

dofile(arg[3])
state, sent = {}, {}
assert(packet(false, TH_SYN, 0, "", ios_options) == VERDICT_PASS)
assert(packet(true, TH_SYN + TH_ACK, 0, "", scale) == VERDICT_PASS)
assert(packet(false, TH_ACK, 0, hello) == VERDICT_PASS)
assert(packet(true, TH_ACK, 1, reply) == VERDICT_DROP)
assert(#sent == 2 and #sent[1][1] == 128 and sent[2][2] == 128)
LUA
fi

ZAPRET2_PROFILE=v1
ZAPRET2_APPLIED=true
ZAPRET2_LUA_DIR="$tmp"
ZAPRET2_CONF="$tmp/mtproto.conf"
ZAPRET2_START_SCRIPT="$tmp/zapret2-start.sh"
DETECTED_CONTAINER="" PROXY_PORT=443
zapret2_nft_port_spec() { echo 443; }
ZAPRET2_OUT_RANGE=p4 ZAPRET2_IN_RANGE=p5
zapret2_write_instance_conf 0 443
zapret2_write_instance_conf 1 443
cp "$ZAPRET2_LUA" "$tmp/original.lua"
cp "$ZAPRET2_CONF" "$tmp/original.conf"
zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"
cp "$ZAPRET2_START_SCRIPT" "$tmp/original-start.sh"
ZAPRET2_BIN=check_conf
check_conf() {
    grep -qxF -- '--dry-run' "${1#@}" || return 1
    local out=$ZAPRET2_OUT_RANGE
    [ "$ZAPRET2_PROFILE" = v1 ] || out=a
    grep -qxF -- "--out-range=$out" "${1#@}"
}
save_nft_settings() {
    printf '%s\n' "$ZAPRET2_PROFILE" > "$tmp/profile"
    printf 'profile=%s\nwin=%s\nlen=%s\nrelease=%s\nios=%s\nmss=%s\nhold=%s\ntotal=%s\nchop=%s\nprev=%s\n' \
        "$ZAPRET2_PROFILE" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" "$ZAPRET2_V2_RELEASE" \
        "$ZAPRET2_IOS" "$ZAPRET2_IOS_MSS" "$ZAPRET2_V3_HOLD" "$ZAPRET2_V3_TOTAL" \
        "$ZAPRET2_V3_CHOP" "$ZAPRET2_PREV_PROFILE" > "$tmp/settings"
}
systemctl() {
    if [ "$1" = restart ] && grep -qF -- 'fix v2' "$ZAPRET2_LUA"; then return 1; fi
    return 0
}
sleep() { :; }
if zapret2_set_profile v2 768 256; then echo "перезапуск должен завершиться ошибкой"; exit 1; fi
[ ! -e "$tmp/profile" ]
cmp -s "$tmp/original.lua" "$ZAPRET2_LUA"
cmp -s "$tmp/original.conf" "$ZAPRET2_CONF"
cmp -s "$tmp/original-start.sh" "$ZAPRET2_START_SCRIPT"
grep -qxF -- '--in-range=p5' "$tmp/mtproto-1.conf"

systemctl() { return 0; }
zapret2_set_profile v2 768 256
grep -qxF v2 "$tmp/profile"
cmp -s "$tmp/v2.lua" "$ZAPRET2_LUA"
grep -qxF -- '--in-range=a' "$tmp/mtproto-1.conf"
grep -qxF 'PROFILE=v2' "$ZAPRET2_START_SCRIPT"

ZAPRET2_PROFILE=v2
printf '%s\n' '-- standalone version' >> "$ZAPRET2_LUA"
zapret2_set_profile v2 768 256
cmp -s "$tmp/v2.lua" "$ZAPRET2_LUA"
zapret2_set_profile v2 420 140
grep -qxF 'local win, len, release_at = 420, 140, 1400' "$ZAPRET2_LUA"
check_root() { :; }
zapret2_v2_command set 420 140 1750
grep -qxF 'local win, len, release_at = 420, 140, 1750' "$ZAPRET2_LUA"
zapret2_v2_command ios off 128
grep -qxF 'local ios_mss, ios_limit = 0, 8192' "$ZAPRET2_LUA"
if zapret2_v2_command ios on 63 || zapret2_v2_command set 420 140 65536; then exit 1; fi
zapret2_set_profile v1 420 140
cmp -s "$tmp/original.lua" "$ZAPRET2_LUA"
cmp -s "$tmp/original.conf" "$ZAPRET2_CONF"
grep -qxF 'PROFILE=v1' "$ZAPRET2_START_SCRIPT"
grep -qxF -- '--in-range=p5' "$tmp/mtproto-1.conf"
ZAPRET2_PROFILE=v1
for conf in "$tmp/mtproto.conf" "$tmp/mtproto-1.conf"; do
    sed -i '/^--lua-desync=/i --ipset-exclude-ip=198.51.100.7' "$conf"
done
zapret2_exclude_command add 192.0.2.11/24
zapret2_exclude_command add 192.0.2.0/24
zapret2_exclude_command add 203.0.113.2/32
[ "$(zapret2_exclude_command list)" = $'192.0.2.0/24\n203.0.113.2' ]
for conf in "$tmp/mtproto.conf" "$tmp/mtproto-1.conf"; do
    grep -qxF -- "--ipset-exclude=$(zapret2_exclude_file)" "$conf"
    grep -qxF -- '--ipset-exclude-ip=198.51.100.7' "$conf"
done
zapret2_write_instance_conf 0 443
grep -qxF -- '--ipset-exclude-ip=198.51.100.7' "$ZAPRET2_CONF"
zapret2_exclude_command remove 192.0.2.99/24
[ "$(zapret2_exclude_command list)" = 203.0.113.2 ]
if zapret2_exclude_command add 192.0.2.0/33 || zapret2_exclude_command add example.org; then exit 1; fi

# v3: профиль ios+all, конфиг без uid и с paws.
ZAPRET2_PROFILE=v3
ZAPRET2_V3_HOLD=500
ZAPRET2_V3_TOTAL=55296
ZAPRET2_V3_CHOP=92
ZAPRET2_IOS=exclude
zapret2_write_lua "$tmp/v3.lua"
grep -qF -- '-- Zapret2 MTProto fix v3' "$tmp/v3.lua"
grep -qxF 'local DEF_HOLD = 500' "$tmp/v3.lua"
grep -qxF 'local DEF_TOTAL = 55296' "$tmp/v3.lua"
grep -qxF 'local DEF_SH = 92' "$tmp/v3.lua"
grep -qF 'function paws(ctx, desync)' "$tmp/v3.lua"
grep -qF 'local function is_ios_syn(tcp)' "$tmp/v3.lua"
(
    nproc() { echo 2; }
    ZAPRET2_INSTANCES=auto
    _ZAPRET2_JHASH_QUEUE_OK=1
    [ "$(zapret2_instance_count)" = 2 ]
    _ZAPRET2_JHASH_QUEUE_OK=0
    [ "$(zapret2_instance_count)" = 1 ]
)
zapret2_write_instance_conf 0 443
grep -qxF -- '--lua-desync=paws:mode=ts:hold=500:total=55296:seg=1300:tsback=120000:seqoff=1073741824:sh=92:shlimit=8192:ios=split' "$ZAPRET2_CONF"
grep -qxF -- '--lua-init=@'"$tmp"'/zapret-lib.lua' "$ZAPRET2_CONF"
grep -qxF -- '--lua-init=@'"$tmp"'/mtproto.lua' "$ZAPRET2_CONF"
refute '--uid=' "$ZAPRET2_CONF"
refute 'zapret-antidpi.lua' "$ZAPRET2_CONF"
refute 'lets_resend' "$ZAPRET2_CONF"
ZAPRET2_IOS=normal
zapret2_write_instance_conf 0 443
grep -qF -- ':ios=all' "$ZAPRET2_CONF"
ZAPRET2_IOS=bypass
zapret2_write_instance_conf 0 443
grep -qF -- ':ios=bypass' "$ZAPRET2_CONF"
ZAPRET2_V3_OTHER_FRAGMENT=off
zapret2_write_instance_conf 0 443
grep -qF -- ':other_fragment=off' "$ZAPRET2_CONF"
ZAPRET2_V3_OTHER_FRAGMENT=on
ZAPRET2_IOS=exclude
zapret2_write_nft_script "$tmp/v3-start.sh"
grep -qxF 'PROFILE=v3' "$tmp/v3-start.sh"
grep -qxF 'V3_IN_MATCH="ct original bytes 0-12288"' "$tmp/v3-start.sh"
grep -qxF 'V3_OUT_MATCH="ct reply bytes 0-12288"' "$tmp/v3-start.sh"
grep -qF 'sysctl -w net.netfilter.nf_conntrack_acct=1' "$tmp/v3-start.sh"
(
    export boot_trace="$tmp/boot.trace" conntrack_loaded="$tmp/conntrack.loaded" modules_available=yes
    modprobe() {
        printf 'modprobe %s\n' "$1" >> "$boot_trace"
        [ "$modules_available" = yes ] || return 1
        [ "$1" != nf_conntrack ] || touch "$conntrack_loaded"
    }
    sysctl() {
        [ "$*" = '-w net.netfilter.nf_conntrack_acct=1' ] || return 0
        echo 'conntrack accounting' >> "$boot_trace"
        [ -f "$conntrack_loaded" ]
    }
    nft() { echo nft >> "$boot_trace"; }
    export -f modprobe sysctl nft
    cat > "$tmp/fake-nfqws2" <<'EOF'
#!/bin/sh
exit 42
EOF
    chmod +x "$tmp/fake-nfqws2"
    ZAPRET2_BIN="$tmp/fake-nfqws2"
    ZAPRET2_START_SCRIPT="$tmp/v3-boot.sh"
    zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"
    zapret2_nft_profile_current v3
    rc=0
    "$ZAPRET2_START_SCRIPT" >/dev/null || rc=$?
    [ "$rc" -eq 42 ]
    printf 'modprobe nf_conntrack\nmodprobe nfnetlink_queue\nconntrack accounting\nnft\n' |
        cmp -s - <(head -n 4 "$boot_trace")
    rm -f "$conntrack_loaded"
    zapret2_conntrack_acct
    [ -f "$conntrack_loaded" ]
    modules_available=no
    zapret2_conntrack_acct
    rm -f "$conntrack_loaded"
    : > "$boot_trace"
    if "$ZAPRET2_START_SCRIPT" >"$tmp/boot-error" 2>&1; then exit 1; fi
    grep -qF 'не удалось включить учёт пакетов conntrack' "$tmp/boot-error"
    refute nft "$boot_trace"
    sed -i 's/^V3_RULES_REV=.*/V3_RULES_REV=3/' "$ZAPRET2_START_SCRIPT"
    if zapret2_nft_profile_current v3; then exit 1; fi
)
refute 'ct mark set $IOS_MARK' "$tmp/v3-start.sh"
refute '$SYN_MATCH $IOS_FP' "$tmp/v3-start.sh"
(
    ZAPRET2_HOOK=forward DETECTED_CONTAINER=review-proxy
    docker() { printf '%s\n' '443/tcp 18443' '443/tcp 18443' '53/udp 53' '8080/tcp 18080'; }
    zapret2_write_instance_conf 0 "$(zapret2_worker_ports)" "$tmp/v3-bridge.conf"
    grep -qxF -- '--filter-tcp=443,18443' "$tmp/v3-bridge.conf"
    grep -qF -- ':bridge=1' "$tmp/v3-bridge.conf"
    zapret2_write_nft_script "$tmp/v3-bridge-start.sh"
    grep -qF 'postrouting "meta iif != 0' "$tmp/v3-bridge-start.sh"
)

# iOS: исключение из обработчика, только дробление или обычная обработка.
ZAPRET2_PROFILE=v2
ZAPRET2_IOS=exclude
zapret2_write_nft_script "$tmp/ios-exclude.sh"
grep -qxF 'IOS_MODE="exclude"' "$tmp/ios-exclude.sh"
grep -qF 'ct mark set $IOS_MARK' "$tmp/ios-exclude.sh"
grep -qF 'prerouting ct mark $IOS_MARK counter accept' "$tmp/ios-exclude.sh"
grep -qF '@th,108,20 0x2ffff' "$tmp/ios-exclude.sh"
ZAPRET2_IOS=bypass
zapret2_write_nft_script "$tmp/ios-bypass.sh"
grep -qxF 'IOS_MODE="bypass"' "$tmp/ios-bypass.sh"
grep -qF 'prerouting ct mark $IOS_MARK counter accept' "$tmp/ios-bypass.sh"
ZAPRET2_IOS=split
zapret2_write_nft_script "$tmp/ios-split.sh"
grep -qxF 'IOS_MODE="split"' "$tmp/ios-split.sh"
refute 'ct mark set $IOS_MARK' "$tmp/ios-split.sh"
refute 'ct mark $IOS_MARK counter accept' "$tmp/ios-split.sh"
ZAPRET2_IOS=normal
zapret2_write_nft_script "$tmp/ios-normal.sh"
grep -qxF 'IOS_MODE="normal"' "$tmp/ios-normal.sh"
refute 'ct mark set $IOS_MARK' "$tmp/ios-normal.sh"
refute 'ct mark $IOS_MARK counter accept' "$tmp/ios-normal.sh"

if runner=$(command -v luajit || command -v lua); then
    for debug in false true; do
        "$runner" - "$tmp/v3.lua" "$debug" <<'LUA'
TH_FIN, TH_SYN, TH_RST, TH_ACK = 1, 2, 4, 16
TCP_KIND_TS = 8
VERDICT_PASS, VERDICT_MODIFY, VERDICT_DROP = 0, 1, 2
function bitand(n, mask)
    local result, bit = 0, 1
    while mask > 0 do
        if n % 2 == 1 and mask % 2 == 1 then result = result + bit end
        n, mask, bit = math.floor(n / 2), math.floor(mask / 2), bit * 2
    end
    return result
end
local sent, fail = {}, false
function rawsend_payload_segmented(desync, payload, off)
    if fail then return false end
    sent[#sent + 1] = { payload, off }
    return true
end
function find_tcp_option(options, kind)
    for i, opt in ipairs(options or {}) do
        if opt.kind == kind then return i end
    end
    return nil
end
function deepcopy(value)
    if type(value) ~= 'table' then return value end
    local copy = {}
    for key, item in pairs(value) do copy[key] = deepcopy(item) end
    return copy
end
b_debug = arg[2] == "true"
local dynamic_logs = 0
function DLOG(msg)
    if msg ~= "paws: ios client" and msg ~= "paws: ios chop only" then
        dynamic_logs = dynamic_logs + 1
    end
end
dofile(arg[1])

local ios_options = {
    { kind = 2 }, { kind = 1 }, { kind = 3 }, { kind = 1 }, { kind = 1 },
    { kind = 8, data = string.rep('\0', 8) }, { kind = 4 },
}
local plain_options = {
    { kind = 2 }, { kind = 3 }, { kind = 1 }, { kind = 1 },
    { kind = 8, data = string.rep('\0', 8) }, { kind = 4 },
}

local function connection(options, ios_arg, other_fragment)
    local state = {}
    local function send(outgoing, flags, win, payload, seq)
        local dis = { tcp = { th_flags = flags, th_win = win, th_seq = seq or 1000,
            th_ack = 200, options = options }, payload = payload or '', ip = {} }
        local desync = { dis = dis, arg = { hold = '500', sh = '92', shlimit = '8192', ios = ios_arg,
            other_fragment = other_fragment },
            track = { lua_state = state }, outgoing = outgoing }
        return paws(nil, desync), dis
    end
    return send, state
end

-- bypass: распознанный iOS проходит без изменения пакетов и дробления ответа.
local bypass = connection(ios_options, 'bypass')
sent = {}
assert(bypass(false, TH_SYN, 65535, '') == VERDICT_PASS)
local bypass_verdict, bypass_packet = bypass(true, TH_SYN + TH_ACK, 65535, '')
assert(bypass_verdict == VERDICT_PASS and bypass_packet.tcp.th_win == 65535)
assert(bypass(false, TH_ACK, 65535, string.rep('a', 1000), 200) == VERDICT_PASS)
assert(bypass(true, TH_ACK, 65535, string.rep('r', 300), 1001) == VERDICT_PASS)
assert(#sent == 0)

-- Отключение фрагментации остальных не влияет на iOS в split.
local send = connection(ios_options, 'split', 'off')
sent = {}
assert(send(false, TH_SYN, 65535, '') == VERDICT_PASS)
local verdict, dis = send(true, TH_SYN + TH_ACK, 65535, '')
assert(verdict == VERDICT_PASS and dis.tcp.th_win == 65535)
assert(send(false, TH_ACK, 65535, 'hello') == VERDICT_PASS)
verdict = send(true, TH_ACK, 65535, string.rep('r', 300), 1001)
assert(verdict == VERDICT_DROP and #sent == 4)
assert(#sent[1][1] == 92 and #sent[4][1] == 24 and sent[1][2] == 0)
fail = true
assert(send(true, TH_ACK, 65535, string.rep('r', 300), 1001) == VERDICT_PASS)
fail = false
-- Остальным устройствам ответ проходит без дробления.
local other, other_state = connection(plain_options, 'split', 'off')
sent = {}
other_state.paws_sisn = 1000
other_state.paws_ok = true
other_state.paws_ready = true
assert(other(true, TH_ACK, 64240, string.rep('r', 300), 1001) == VERDICT_PASS)
assert(#sent == 0)
local regular_ios, regular_ios_state = connection(ios_options, 'all', 'off')
assert(regular_ios(false, TH_SYN, 65535, '') == VERDICT_PASS)
regular_ios_state.paws_sisn = 1000
regular_ios_state.paws_ok = true
regular_ios_state.paws_ready = true
assert(regular_ios(true, TH_ACK, 65535, string.rep('r', 300), 1001) == VERDICT_DROP)
assert(#sent == 4)

-- split: остальные клиенты обрабатываются окном.
send = connection(plain_options, 'split')
assert(send(false, TH_SYN, 64240, '') == VERDICT_PASS)
verdict, dis = send(true, TH_SYN + TH_ACK, 64240, '')
assert(verdict == VERDICT_MODIFY and dis.tcp.th_win == 500)
assert(send(false, TH_ACK, 64240, string.rep('a', 1000), 200) == VERDICT_DROP)
assert(send(false, TH_ACK, 64240, string.rep('b', 8192), 1200) == VERDICT_PASS)

-- all: iOS обрабатывается как обычный клиент.
send = connection(ios_options, 'all')
assert(send(false, TH_SYN, 65535, '') == VERDICT_PASS)
verdict, dis = send(true, TH_SYN + TH_ACK, 65535, '')
assert(verdict == VERDICT_MODIFY and dis.tcp.th_win == 500)
assert((dynamic_logs > 0) == b_debug, "unexpected dynamic DLOG count: " .. dynamic_logs)
print("zapret2 v3 lua: ok, b_debug=" .. tostring(b_debug))
LUA
    done
fi

# Переключение v3 -> v2 -> v3 сохраняет настройки и число экземпляров.
ZAPRET2_APPLIED=true
ZAPRET2_PROFILE=v3
ZAPRET2_V3_HOLD=500
ZAPRET2_V3_TOTAL=55296
ZAPRET2_V3_CHOP=92
ZAPRET2_IOS=split
zapret2_set_profile v2 768 256
grep -qxF v2 "$tmp/profile"
grep -qF -- '--uid=65534:65534' "$ZAPRET2_CONF"
grep -qxF -- '--lua-desync=lets_resend' "$ZAPRET2_CONF"
grep -qxF 'PROFILE=v2' "$ZAPRET2_START_SCRIPT"
[ -f "$tmp/mtproto-1.conf" ]
ZAPRET2_PROFILE=v2
_ZAPRET2_JHASH_QUEUE_OK=0
(
    cp "$ZAPRET2_CONF" "$tmp/restore.conf"
    cp "$tmp/mtproto-1.conf" "$tmp/restore-1.conf"
    systemctl() {
        if [ "$1" = restart ] && grep -qxF 'PROFILE=v3' "$ZAPRET2_START_SCRIPT"; then return 1; fi
        return 0
    }
    if zapret2_set_profile v3 768 256 1400 split 92 600 55296 96; then exit 1; fi
    grep -qxF v2 "$tmp/profile"
    grep -qxF 'PROFILE=v2' "$ZAPRET2_START_SCRIPT"
    cmp -s "$ZAPRET2_CONF" "$tmp/restore.conf"
    cmp -s "$tmp/mtproto-1.conf" "$tmp/restore-1.conf"
)
zapret2_set_profile v3 768 256 1400 split 92 600 55296 96
grep -qxF v3 "$tmp/profile"
refute '--uid=' "$ZAPRET2_CONF"
grep -qxF -- '--lua-desync=paws:mode=ts:hold=600:total=55296:seg=1300:tsback=120000:seqoff=1073741824:sh=96:shlimit=8192:ios=split' "$ZAPRET2_CONF"
grep -qxF 'local DEF_HOLD = 600' "$ZAPRET2_LUA"
grep -qxF 'local DEF_SH = 96' "$ZAPRET2_LUA"
grep -qxF 'PROFILE=v3' "$ZAPRET2_START_SCRIPT"
[ ! -e "$tmp/mtproto-1.conf" ]
_ZAPRET2_JHASH_QUEUE_OK=""

# Матрица переключений: параметры каждого профиля сохраняются.
check_root() { :; }
ZAPRET2_PROFILE=v1 ZAPRET2_IOS=normal ZAPRET2_IOS_MSS=120
ZAPRET2_V2_WIN=700 ZAPRET2_V2_LEN=200 ZAPRET2_V2_RELEASE=1800
ZAPRET2_V3_HOLD=640 ZAPRET2_V3_TOTAL=60000 ZAPRET2_V3_CHOP=100
ZAPRET2_PREV_PROFILE=v1
zapret2_set_profile v2 900 300 1800 normal 120 640 60000 100 >/dev/null
grep -qxF 'PROFILE=v2' "$ZAPRET2_START_SCRIPT"
grep -qF -- '--uid=65534:65534' "$ZAPRET2_CONF"
grep -qxF 'win=900' "$tmp/settings"
grep -qxF 'hold=640' "$tmp/settings"
grep -qxF 'prev=v2' "$tmp/settings"
ZAPRET2_PROFILE=v2
zapret2_set_profile v3 900 300 1800 normal 120 640 60000 100 >/dev/null
grep -qxF 'PROFILE=v3' "$ZAPRET2_START_SCRIPT"
grep -qF -- '--lua-desync=paws:mode=ts:hold=640:total=60000:seg=1300:tsback=120000:seqoff=1073741824:sh=100:shlimit=8192:ios=all' "$ZAPRET2_CONF"
grep -qxF 'win=900' "$tmp/settings"
grep -qxF 'prev=v2' "$tmp/settings"
ZAPRET2_PROFILE=v3
zapret2_set_profile v1 900 300 1800 normal 120 640 60000 100 >/dev/null
grep -qxF 'PROFILE=v1' "$ZAPRET2_START_SCRIPT"
grep -qF -- '--uid=65534:65534' "$ZAPRET2_CONF"
grep -qF -- '--lua-desync=lets_resend' "$ZAPRET2_CONF"
refute 'paws' "$ZAPRET2_CONF"
grep -qxF 'win=900' "$tmp/settings"
grep -qxF 'hold=640' "$tmp/settings"
grep -qxF 'prev=v1' "$tmp/settings"

# Параметры v3 вне профиля только сохраняются, профиль не меняется.
ZAPRET2_PROFILE=v1
zapret2_v3_command set 700 61000 110 >/dev/null
[ "$ZAPRET2_PROFILE" = v1 ] && [ "$ZAPRET2_V3_HOLD" = 700 ]
grep -qxF 'hold=700' "$tmp/settings"
grep -qxF 'PROFILE=v1' "$ZAPRET2_START_SCRIPT"

# on/off: возврат к профилю, действовавшему до v3, и его параметрам.
zapret2_v3_command on >/dev/null
grep -qxF 'PROFILE=v3' "$ZAPRET2_START_SCRIPT"
grep -qF -- ':hold=700:' "$ZAPRET2_CONF"
grep -qxF 'prev=v1' "$tmp/settings"
ZAPRET2_PROFILE=v3
zapret2_v3_command off >/dev/null
grep -qxF 'PROFILE=v1' "$ZAPRET2_START_SCRIPT"
grep -qxF 'prev=v1' "$tmp/settings"
grep -qxF 'hold=700' "$tmp/settings"

# Подпись статуса различает действующий профиль и сохранённые параметры v3.
ZAPRET2_PROFILE=v3
[ "$(zapret2_v3_command status)" = "Zapret2 v3 (ios+all) · окно=700 · поток=61000 · фрагмент=110 · возврат=v1" ]
ZAPRET2_PROFILE=v1
case "$(zapret2_v3_command status)" in
    "Zapret2 v1 · параметры v3: окно=700 · поток=61000 · фрагмент=110") ;;
    *) echo "подпись статуса v3"; exit 1 ;;
esac
zapret2_v3_command set 700 61000 110 off >/dev/null
zapret2_v3_command on >/dev/null
grep -qF ':other_fragment=off' "$ZAPRET2_CONF"
echo OK
