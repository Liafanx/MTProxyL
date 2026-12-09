#!/bin/bash
# Миграция бюджетов и одинаковые NFT-правила ручного и системного запуска.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
INSTALL_DIR="$t"
for lib in colors utils detect nft expert_mode; do source "$repo/lib/$lib.sh" || true; done
_mktemp() { mktemp "${1:-$t}/test.XXXXXX"; }
NFT_CONF="$t/nft.conf"; ZAPRET2_START_SCRIPT="$t/start.sh"
printf '#!/bin/sh\nexit 42\n' > "$t/fake-nfqws2"
chmod +x "$t/fake-nfqws2"
ZAPRET2_BIN="$t/fake-nfqws2"
log_success() { :; }; log_info() { :; }; log_warn() { :; }
printf "ZAPRET2_PROFILE='v3'\nZAPRET2_QUEUE_LIMIT='64'\n" > "$NFT_CONF"
ZAPRET2_V3_IN_BYTES=1; ZAPRET2_V3_OUT_BYTES=2
load_nft_settings
[ "$ZAPRET2_V3_IN_BYTES/$ZAPRET2_V3_OUT_BYTES" = 12288/12288 ]
[ -z "$(zapret2_limit_match)" ]
ZAPRET2_V3_IN_BYTES=16384; ZAPRET2_V3_OUT_BYTES=24576
save_nft_settings
ZAPRET2_V3_IN_BYTES=0; ZAPRET2_V3_OUT_BYTES=0
load_nft_settings
[ "$ZAPRET2_V3_IN_BYTES/$ZAPRET2_V3_OUT_BYTES" = 16384/24576 ]
ZAPRET2_V3_IN_BYTES=0
[ -z "$(zapret2_v3_bytes_match original)" ]
[ "$(zapret2_v3_bytes_match reply)" = 'ct reply bytes 0-24576' ]
for value in -1 1048577 '1; false' ''; do
    ! zapret2_validate_v3_bytes "$value"
done
printf "ZAPRET2_PROFILE='v3'\nZAPRET2_V3_IN_BYTES='bad'\nZAPRET2_V3_OUT_BYTES='1048577'\n" > "$NFT_CONF"
load_nft_settings
[ "$ZAPRET2_V3_IN_BYTES/$ZAPRET2_V3_OUT_BYTES" = 12288/12288 ]
ZAPRET2_PROFILE=v1
[ "$(zapret2_limit_match)" = 'tcp flags & (fin | syn | rst) == 0 ct packets > 64' ]
ZAPRET2_PROFILE=v3
zapret2_apply_sysctl() { :; }
zapret2_conntrack_acct() { :; }
zapret2_nft_port_spec() { echo 14443; }
zapret2_ip_match() { :; }
_target_container_ips() { echo 198.51.100.2; }
DETECTED_CONTAINER=example-proxy
DETECT_BRIDGE_STRATEGY=precise
export -f _target_container_ips
docker() {
    case "$*" in *State.Running*) echo true ;; *NetworkSettings*) echo 198.51.100.2 ;; esac
}
export -f docker
for hook in host forward; do
    ZAPRET2_HOOK="$hook"
    zapret2_is_bridge_target() { [ "$ZAPRET2_HOOK" = forward ]; }
    zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"
    zapret2_nft_profile_current v3
    ZAPRET2_V3_IN_BYTES=16384
    ! zapret2_nft_profile_current v3
    ZAPRET2_V3_IN_BYTES=12288
    PROXY_PORT=14443
    recording="$t/$hook-live.sh"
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
                nft -j list table ip MTProtoL
            ' _ "$script" "$method" > "$t/$hook-$method.json"
        done
        python3 - "$t/$hook-live.json" "$t/$hook-start.json" <<'PY'
import json,sys

def rules(path):
    result=[]
    for x in json.load(open(path))['nftables']:
        if 'rule' not in x:continue
        r=x['rule'];result.append((r['chain'],r['expr']))
    return result
assert rules(sys.argv[1])==rules(sys.argv[2]),'Generated and immediate rules differ'
queue=[e for _,e in rules(sys.argv[1]) if any('queue' in x for x in e)]
assert len(queue)==4
assert sum('"key": "bytes"' in json.dumps(x) for x in queue)==2
PY
    fi
done
# Нулевой бюджет и произвольные отдельные значения остаются в стартовом файле.
ZAPRET2_V3_IN_BYTES=0; ZAPRET2_V3_OUT_BYTES=65536
zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"
grep -qxF 'V3_IN_MATCH=""' "$ZAPRET2_START_SCRIPT"
grep -qxF 'V3_OUT_MATCH="ct reply bytes 0-65536"' "$ZAPRET2_START_SCRIPT"
zapret2_nft_profile_current v3
sed -i 's/^V3_RULES_REV=.*/V3_RULES_REV=4/' "$ZAPRET2_START_SCRIPT"
! zapret2_nft_profile_current v3
if unshare -n true 2>/dev/null; then
    unshare -n python3 "$repo/tests/zapret2_queue_bytes.py"
fi
echo 'OK zapret2_queue_bytes'
