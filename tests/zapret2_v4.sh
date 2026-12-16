#!/bin/bash
# Профиль v4: сохранение, миграция, Lua, переключения и идентичность правил systemd/CLI.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
INSTALL_DIR="$t"
for lib in colors utils detect nft expert_mode; do source "$repo/lib/$lib.sh" || true; done
_mktemp() { mktemp "${1:-$t}/test.XXXXXX"; }
log_success() { :; }; log_info() { :; }; log_warn() { :; }; log_error() { echo "$*" >&2; }
check_root() { :; }
NFT_CONF="$t/nft.conf"
export ZAPRET2_NFT_TABLE="MTProtoL_test_$$"; ZAPRET2_START_SCRIPT="$t/start.sh"; ZAPRET2_CONF="$t/mtproto.conf"
ZAPRET2_LUA_DIR="$t"; ZAPRET2_LUA="$t/mtproto.lua"; ZAPRET2_ETC_DIR="$t"
load_nft_settings
[ "$ZAPRET2_PROFILE" = v3.1 ]
[ "$ZAPRET2_V4_WIN" = 500 ]
[ "$ZAPRET2_V4_ACK_WIN" = 512 ]
[ "$ZAPRET2_V4_SPLIT" = 92 ]
[ "$ZAPRET2_V4_RELEASE" = 8192 ]
[ "$ZAPRET2_V4_IOS" = split ]
# Миграция прежних дефолтов v4 (1.8.15/1.8.16) и raw-значений ACK.
cat > "$NFT_CONF" << 'EOF'
ZAPRET2_V4_WIN='1400'
ZAPRET2_V4_ACK_WIN='10'
ZAPRET2_V4_SPLIT='400'
ZAPRET2_V4_RELEASE='1400'
ZAPRET2_V4_IOS='bypass'
EOF
load_nft_settings
[ "$ZAPRET2_V4_WIN:$ZAPRET2_V4_ACK_WIN:$ZAPRET2_V4_SPLIT:$ZAPRET2_V4_RELEASE:$ZAPRET2_V4_IOS" = 500:512:92:8192:split ]
printf "ZAPRET2_V4_ACK_WIN='6'\n" > "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_V4_ACK_WIN" = 768 ]
printf "ZAPRET2_V4_ACK_BYTES='600'\nZAPRET2_V4_ACK_WIN='6'\n" > "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_V4_ACK_WIN" = 600 ]
save_nft_settings
grep -qx "ZAPRET2_V4_ACK_WIN='4'" "$NFT_CONF"
grep -qx "ZAPRET2_V4_ACK_BYTES='600'" "$NFT_CONF"
grep -qx "ZAPRET2_V4_SCHEMA_REV='3'" "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_V4_ACK_WIN" = 600 ]
(
    ZAPRET2_PROFILE=v4 ZAPRET2_WIN_ACK=17
    sysctl() {
        case "$*" in
            *tcp_rmem*) printf '4096 131072 16777216\n' ;;
            *) printf '16777216\n' ;;
        esac
    }
    result=$(zapret2_check_wscale true)
    [[ "$result" == *'2 → окно 1024 байт'* ]]
    [ "$ZAPRET2_WIN_ACK" = 17 ]
)
rm "$NFT_CONF"
load_nft_settings
# Проверка порога PAWS 512 байт для v3 и v4.
zapret2_validate_v3 500 512 92
! zapret2_validate_v3 500 511 92
zapret2_validate_v4 500 512 92 8192 15360 15360 512 2560
zapret2_validate_v4 500 512 0 8192 15360 15360 0 0
! zapret2_validate_v4 500 512 92 8192 15360 15360 511 2560
! zapret2_validate_v4 500 512 31 8192 15360 15360 512 2560

ZAPRET2_HOOK=host
zapret2_v4_command on
load_nft_settings
[ "$ZAPRET2_PROFILE:$ZAPRET2_V4_PREV_PROFILE" = v4:v3.1 ]
(
    nproc() { echo 2; }
    ZAPRET2_INSTANCES=auto
    _ZAPRET2_JHASH_QUEUE_OK=1
    [ "$(zapret2_instance_count)" = 2 ]
    _ZAPRET2_JHASH_QUEUE_OK=0
    [ "$(zapret2_instance_count)" = 1 ]
)
[ -z "$(zapret2_limit_match)" ]
[ "$(zapret2_v4_bytes_match original)" = 'ct original bytes > 15360' ]
for ios in normal exclude split; do
    ZAPRET2_V4_IOS="$ios" zapret2_write_lua "$t/$ios.lua"
    if command -v luac >/dev/null; then luac -p "$t/$ios.lua"; fi
done
ZAPRET2_V4_ACK_WIN=600 zapret2_write_lua "$t/small.lua"
if command -v lua >/dev/null; then lua "$repo/tests/zapret2_v4.lua" "$t"; fi
zapret2_v4_command set 600 600 92 8192 20000 25000 2600 60000
load_nft_settings
[ "$ZAPRET2_V4_WIN:$ZAPRET2_V4_ACK_WIN:$ZAPRET2_V4_IN_BYTES:$ZAPRET2_V4_TOTAL_MIN:$ZAPRET2_V4_TOTAL_MAX" = 600:600:20000:2600:60000 ]
before=$(sha256sum "$NFT_CONF")
! zapret2_v4_command set 500 512 31 8192 15360 15360
! zapret2_v4_command set 500 0 92 8192 15360 15360
! zapret2_v4_command set 500 512 92 8192 15360 15360 60000 50000
! zapret2_v4_command set 500 512 92 8192 1048577 15360
! zapret2_v4_command set 500 512 92 8192 15360 15360 511 4096
[ "$(sha256sum "$NFT_CONF")" = "$before" ]
zapret2_v4_command off
load_nft_settings
[ "$ZAPRET2_PROFILE" = v3.1 ]
zapret2_v31_command off
load_nft_settings
[ "$ZAPRET2_PROFILE" = v4 ]
zapret2_apply_sysctl() { :; }; zapret2_conntrack_acct() { :; }
printf '#!/bin/sh\nexit 42\n' > "$t/fake-nfqws2"
chmod +x "$t/fake-nfqws2"
ZAPRET2_BIN="$t/fake-nfqws2"; PROXY_PORT=14443; ZAPRET2_IOS=exclude
DETECTED_CONTAINER=example-proxy; DETECT_BRIDGE_STRATEGY=precise
docker() { printf '203.0.113.2\n'; }
export -f docker
for hook in host forward; do
    ZAPRET2_HOOK="$hook"
    for ios in exclude split normal bypass; do
        ZAPRET2_V4_IOS="$ios"
        zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"
        bash -n "$ZAPRET2_START_SCRIPT"
        zapret2_nft_profile_current v4
        ZAPRET2_V4_IN_BYTES=1
        ! zapret2_nft_profile_current v4
        ZAPRET2_V4_IN_BYTES=20000
        recording="$t/$hook-live.sh"
        : > "$recording"
        (
            nft() {
                [ "$1" != delete ] || return 0
                printf '%q ' nft "$@" >> "$recording"
                printf '\n' >> "$recording"
            }
            _zapret2_apply_nft_now
        )
        if unshare -n true 2>/dev/null; then
            for method in live start; do
                script="$ZAPRET2_START_SCRIPT"
                [ "$method" != live ] || script="$recording"
                unshare -n bash -c '
                    set -euo pipefail
                    rc=0; bash -e "$1" >/dev/null || rc=$?
                    if [ "$2" = live ]; then [ "$rc" -eq 0 ]; else [ "$rc" -eq 42 ]; fi
                    nft -j list table ip "$ZAPRET2_NFT_TABLE"
                ' _ "$script" "$method" > "$t/$hook-$method.json"
            done
            python3 - "$t/$hook-live.json" "$t/$hook-start.json" <<'PY'
import json,sys
def rules(path):
    result=[]
    for x in json.load(open(path))['nftables']:
        if 'rule' not in x:continue
        r=x['rule'];result.append((r['chain'],r['expr'],r.get('comment')))
    return result
a,b=map(rules,sys.argv[1:]);assert a==b,'systemd and CLI rules differ'
assert any('notrack' in json.dumps(r) for r in a)
# postrouting не должен содержать ct state invalid drop
post=[r for r in a if r[0]=='postrouting']
assert not any('"invalid"' in json.dumps(r) for r in post), 'postrouting has ct state invalid drop'
q=[r for r in a if any('queue' in e for e in r[1])]
assert len(q)==2, f'expected 2 queue rules, got {len(q)}'
assert all(r[0] in ('prerouting','forward','postrouting') for r in q)
assert any('"key": "bytes"' in json.dumps(r) for r in a)
assert not any('"key": "packets"' in json.dumps(r) for r in a)
PY
        fi
    done
done
# Ошибка запуска восстанавливает Lua, конфиги нескольких очередей и профиль.
ZAPRET2_HOOK=host; ZAPRET2_PROFILE=v2; ZAPRET2_INSTANCES=2; ZAPRET2_APPLIED=true
_ZAPRET2_JHASH_QUEUE_OK=0
ZAPRET2_V4_IOS=split
ZAPRET2_BIN=check_config
check_config() { grep -qxF -- --dry-run "${1#@}"; }
sleep() { :; }
systemctl() {
    if [ "$1" = restart ] && grep -qF 'hybrid v4' "$ZAPRET2_LUA"; then return 1; fi
    return 0
}
zapret2_write_lua
zapret2_write_instance_conf 0 "$PROXY_PORT"
zapret2_write_instance_conf 1 "$PROXY_PORT"
zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"
save_nft_settings
snapshot() { sha256sum "$NFT_CONF" "$ZAPRET2_LUA" "$ZAPRET2_START_SCRIPT" "$t"/mtproto*.conf; }
before=$(snapshot)
! zapret2_v4_command on
[ "$(snapshot)" = "$before" ]
systemctl() { return 0; }
zapret2_v4_command on
load_nft_settings
[ "$ZAPRET2_PROFILE" = v4 ]
[ "$ZAPRET2_V4_IOS" = split ]
previous_ios="$ZAPRET2_IOS"
zapret2_ios_command set normal 128
load_nft_settings
[ "$ZAPRET2_V4_IOS:$ZAPRET2_V4_IOS_MSS" = normal:128 ]
[ "$ZAPRET2_IOS" = "$previous_ios" ]
zapret2_nft_ios_current normal
[ ! -e "$t/mtproto-1.conf" ]
zapret2_v4_command set 500 512 92 8192 0 65536
load_nft_settings
zapret2_nft_profile_current v4
grep -qxF 'V4_IN_MATCH=""' "$ZAPRET2_START_SCRIPT"
# Смена порта при переключении профиля пересобирает стартовый скрипт.
PROXY_PORT=24443
zapret2_v4_command off
load_nft_settings
[ "$ZAPRET2_PROFILE" = v2 ]
grep -qxF 'PORT="24443"' "$ZAPRET2_START_SCRIPT"
[ -s "$t/mtproto-1.conf" ]
# zapret2_stop сбрасывает ZAPRET2_SERVICE_ENABLED.
ZAPRET2_SERVICE_ENABLED=true
save_nft_settings
nft() { return 0; }
zapret2_stop
load_nft_settings
[ "$ZAPRET2_SERVICE_ENABLED" = false ]
echo 'OK zapret2_v4'
