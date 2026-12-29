#!/bin/bash
# Параметры telemt, таблицы и привязка настроек к маршрутам и пользователям.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
INSTALL_DIR=$d
for lib in utils expert_catalog expert_mode; do source "$repo/lib/$lib.sh"; done
log_error() { echo "$*" >&2; }
log_warn() { echo "$*" >&2; }
_mktemp() { mktemp "$1/override.XXXXXX"; }
engine=3.5.17
web_engine_version() { echo "$engine"; }
ENGINE_BIN_PATH=''
fails() { if "$@" >"$d/error" 2>&1; then echo "Принято: $*" >&2; exit 1; fi; }
put() {
    _expert_parse "$(_expert_find "$1" "$2")"
    _expert_validate "$EXPERT_P_VALIDATOR" "$3"
    save_expert_override "$1" "$2" "$3"
}
UPSTREAM_NAMES=(proxy disabled wan)
UPSTREAM_ENABLED=(true false true)
cat > "$d/base" <<'TOML'
[general]
config_strict = true
[server]
port = 9443
[server.api]
enabled = false
[[upstreams]]
type = "socks5"
address = "127.0.0.1:1080"
[[upstreams]]
type = "direct"
TOML
printf '[access.users]\nalice = "%s"\n' "$(openssl rand -hex 16)" >> "$d/base"
put root default_dc 3
put root dc_overrides '203@192.0.2.1:443,203@192.0.2.2:443'
put network dns_overrides 'dc.example.org:443:2001:db8::1'
put general.links show alice
put general max_client_frame 32768
put general me_writer_byte_budget_bytes 81920
put general me_d2c_ack_flush_immediate false
put general direct_relay_buffer_budget_max_bytes 16777216
put server.conntrack_control hybrid_listener_ips '192.0.2.1,2001:db8::1'
put censorship exclusive_mask 'example.org@127.0.0.1:8443'
put access user_source_deny 'alice@192.0.2.0/24,alice@2001:db8::/32'
put access cidr_rate_limits '192.0.2.0/24@123:456,auto6/64@100:0'
put upstreams ipv6 'wan@true,proxy@false'
put upstreams bind_addresses 'wan@192.0.2.1,wan@192.0.2.2'
put web.timeouts carrier_negotiation_deadlines_secs 3,5,8,12
put server client_mss_prefix server-hello
put web.vhosts.profiles max_sessions 'alice@4,bob@8'
for item in 'writer 16385' 'relay 4096' 'deadlines 1,3,3,8' 'deadlines 3,5,8' \
    'prefix 65536' 'dns example.org:443:bad' 'rates 192.0.2.0/24@0:0' \
    'mask site.example.org@localhost:0' 'deny alice@192.0.2.0/99' \
    'profile_limit bob@0' 'dc 2@example.org:443' 'path ../file' 'hosts a|b'; do
    fails _expert_validate "typed:${item%% *}" "${item#* }"
done
cp "$d/base" "$d/config"
_apply_expert_overrides "$d/config" 2>"$d/messages"
grep -q client_mss_prefix "$d/messages"
! grep -q '^client_mss_prefix' "$d/config" || exit 1
! grep -q '^\[web.vhosts' "$d/config" || exit 1
if [ -n "${TELEMT_3517_BIN:-}" ]; then
    (cd "$d"; "$TELEMT_3517_BIN" healthcheck config)
fi
cat >>"$d/base" <<'TOML'
[[web.vhosts]]
host = "example.org"
[[web.vhosts.profiles]]
user = "bob"
[[web.vhosts.profiles]]
user = "alice"
TOML
put upstreams prefer 'wan@6'
fails _apply_expert_overrides "$d/base"
grep -q upstreams.prefer "$d/error"
sed 's/config_strict = true/config_strict = false/' "$d/base" > "$d/normal"
_apply_expert_overrides "$d/normal" 2>/dev/null
python3 - "$d/normal" <<'PY'
import sys,tomllib
with open(sys.argv[1],'rb') as f:
    c=tomllib.load(f)
assert 'root' not in c and c['default_dc']==3 and len(c['dc_overrides']['203'])==2
assert c['network']['dns_overrides']==['dc.example.org:443:[2001:db8::1]']
assert c['general']['me_d2c_ack_flush_immediate'] is False
assert c['access']['cidr_rate_limits']['*6/64']['up_bps']==100
assert len(c['access']['user_source_deny']['alice'])==2
assert c['web']['timeouts']['carrier_negotiation_deadlines_secs']==[3,5,8,12]
assert [p['max_sessions'] for p in c['web']['vhosts'][0]['profiles']]==[8,4]
proxy,wan=c['upstreams']
assert 'prefer' not in proxy and proxy['ipv6'] is False
assert wan['prefer']==6 and len(wan['bind_addresses'])==2
PY
delete_expert_override upstreams prefer
engine=3.5.16
fails _apply_expert_overrides "$d/base"
grep -q user_source_deny "$d/error"
engine=3.5.18
fails _apply_expert_overrides "$d/base"
grep -q client_mss_bulk "$d/error"
put server client_mss 512
put server client_mss_bulk 1400
put server client_mss_prefix 256
cp "$d/base" "$d/new"
_apply_expert_overrides "$d/new"
grep -qx 'client_mss_prefix = "256"' "$d/new"
cp "$d/base" "$d/original"
put general max_client_frame 16777216
fails _apply_expert_overrides "$d/base"
grep -q me_writer_byte_budget_bytes "$d/error"
cmp "$d/original" "$d/base"
_expert_user_move alice carol
[ "$(get_expert_override_value web.vhosts.profiles max_sessions)" = 'carol@4,bob@8' ]
[ "$(get_expert_override_value access user_source_deny)" = 'carol@192.0.2.0/24,carol@2001:db8::/32' ]
_expert_user_move carol
[ "$(get_expert_override_value general.links show)" = '@none' ]
[ -z "$(get_expert_override_value access user_source_deny)" ]
echo "OK telemt expert"
