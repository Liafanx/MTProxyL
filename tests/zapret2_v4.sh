#!/bin/bash
# Профиль v4: сохранение, миграция, Lua и идентичность правил systemd/CLI.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
INSTALL_DIR="$t"
for lib in colors utils detect nft expert_mode; do source "$repo/lib/$lib.sh" || true; done
_mktemp() { mktemp "${1:-$t}/test.XXXXXX"; }
log_success() { :; }; log_info() { :; }; log_warn() { :; }; log_error() { echo "$*" >&2; }
check_root() { :; }
NFT_CONF="$t/nft.conf"; ZAPRET2_START_SCRIPT="$t/start.sh"; ZAPRET2_CONF="$t/mtproto.conf"
ZAPRET2_LUA_DIR="$t"; ZAPRET2_LUA="$t/mtproto.lua"; ZAPRET2_ETC_DIR="$t"
load_nft_settings
[ "$ZAPRET2_PROFILE" = v3 ]
[ "$ZAPRET2_V4_ACK_WIN" = 1280 ]
# Миграция старого raw-значения выполняется один раз, байты сохраняются точно.
printf "ZAPRET2_V4_ACK_WIN='10'\n" > "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_V4_ACK_WIN" = 1280 ]
save_nft_settings
load_nft_settings
[ "$ZAPRET2_V4_ACK_WIN" = 1280 ]
printf "ZAPRET2_V4_ACK_WIN='6'\n" > "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_V4_ACK_WIN" = 768 ]
printf "ZAPRET2_V4_ACK_BYTES='600'\nZAPRET2_V4_ACK_WIN='6'\n" > "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_V4_ACK_WIN" = 600 ]
save_nft_settings
grep -qx "ZAPRET2_V4_ACK_WIN='4'" "$NFT_CONF"
grep -qx "ZAPRET2_V4_ACK_BYTES='600'" "$NFT_CONF"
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
    [[ "$result" == *'1 → окно 512 байт'* ]]
    [ "$ZAPRET2_WIN_ACK" = 17 ]
)
rm "$NFT_CONF"
load_nft_settings
ZAPRET2_HOOK=host
zapret2_v4_command on
load_nft_settings
[ "$ZAPRET2_PROFILE:$ZAPRET2_V4_PREV_PROFILE" = v4:v3 ]
[ "$(zapret2_instance_count)" = 1 ]
[ -z "$(zapret2_limit_match)" ]
[ "$(zapret2_v4_bytes_match original)" = 'ct original bytes 0-15360' ]
for ios in normal exclude split; do
    ZAPRET2_V4_IOS="$ios" zapret2_write_lua "$t/$ios.lua"
    if command -v luac >/dev/null; then luac -p "$t/$ios.lua"; fi
done
ZAPRET2_V4_ACK_WIN=600 zapret2_write_lua "$t/small.lua"
if command -v lua >/dev/null; then lua "$repo/tests/zapret2_v4.lua" "$t"; fi
zapret2_v4_command set 1600 600 300 1500 20000 25000 50000 60000
load_nft_settings
[ "$ZAPRET2_V4_WIN:$ZAPRET2_V4_ACK_WIN:$ZAPRET2_V4_IN_BYTES:$ZAPRET2_V4_TOTAL_MAX" = 1600:600:20000:60000 ]
before=$(sha256sum "$NFT_CONF")
! zapret2_v4_command set 300 10 400 1400 15360 15360
! zapret2_v4_command set 1400 0 400 1400 15360 15360
! zapret2_v4_command set 1400 10 400 1400 15360 15360 60000 50000
! zapret2_v4_command set 1400 10 400 1400 1048577 15360
[ "$(sha256sum "$NFT_CONF")" = "$before" ]
zapret2_v4_command off
load_nft_settings
[ "$ZAPRET2_PROFILE" = v3 ]
zapret2_v3_command off
load_nft_settings
[ "$ZAPRET2_PROFILE" = v4 ]
zapret2_apply_sysctl() { :; }; zapret2_conntrack_acct() { :; }
ZAPRET2_BIN=/bin/true; PROXY_PORT=14443; ZAPRET2_IOS=exclude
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
                unshare -n bash -e -c 'bash -e "$1" >/dev/null; nft -j list table ip MTProtoL' _ "$script" > "$t/$hook-$method.json"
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
q=[r for r in a if any('queue' in e for e in r[1])]
assert len(q) in (4,8)
assert all(r[0] in ('prerouting','forward','postrouting') for r in q)
assert any('"key": "bytes"' in json.dumps(r) for r in q)
assert not any('"key": "packets"' in json.dumps(r) for r in q)
PY
        fi
    done
done
# Ошибка запуска восстанавливает Lua, конфиги нескольких очередей и профиль.
ZAPRET2_HOOK=host; ZAPRET2_PROFILE=v2; ZAPRET2_INSTANCES=2; ZAPRET2_APPLIED=true
ZAPRET2_BIN=check_config
check_config() { grep -qxF -- --dry-run "${1#@}"; }
sleep() { :; }
systemctl() {
    if [ "$1" = restart ] && grep -qF 'fix v4' "$ZAPRET2_LUA"; then return 1; fi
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
[ "$ZAPRET2_V4_IOS" = bypass ]
previous_ios="$ZAPRET2_IOS"
zapret2_ios_command set normal 128
load_nft_settings
[ "$ZAPRET2_V4_IOS:$ZAPRET2_V4_IOS_MSS" = normal:128 ]
[ "$ZAPRET2_IOS" = "$previous_ios" ]
zapret2_nft_ios_current normal
[ ! -e "$t/mtproto-1.conf" ]
zapret2_v4_command set 1400 10 400 1400 0 65536
load_nft_settings
zapret2_nft_profile_current v4
grep -qxF 'V4_IN_MATCH=""' "$ZAPRET2_START_SCRIPT"
zapret2_v4_command off
load_nft_settings
[ "$ZAPRET2_PROFILE" = v2 ]
[ -s "$t/mtproto-1.conf" ]
echo 'OK zapret2_v4'
