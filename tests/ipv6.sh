#!/bin/bash
# Автотесты поддержки IPv6: настройки, Telemt, mtdd, nginx/Caddy/HAProxy,
# install_args/builder/argsgen, Zapret2 (ip6 + Lua DSCP), NFT SYN-limiter (ip6).
set -euo pipefail

export ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass() { printf '  OK %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1" >&2; exit 1; }

# 1. Settings persistence & validation
bash -c '
    INSTALL_DIR="'"$TMP"'/s1"; mkdir -p "$INSTALL_DIR"
    SETTINGS_FILE="$INSTALL_DIR/settings.conf"
    _SETTINGS_READ_ONLY=1
    _mktemp() { mktemp "${1:-/tmp}/tmp.XXXXXX"; }
    source "'"$ROOT"'/lib/colors.sh"
    source "'"$ROOT"'/lib/utils.sh"
    source "'"$ROOT"'/lib/settings.sh"
    set -e
    PROXY_IPV6=true; save_settings
    PROXY_IPV6=auto; load_settings
    [ "$PROXY_IPV6" = true ]
    PROXY_IPV6=false; save_settings
    PROXY_IPV6=auto; load_settings
    [ "$PROXY_IPV6" = false ]
    sed -i "s/^PROXY_IPV6=.*/PROXY_IPV6='\''bogus'\''/" "$SETTINGS_FILE"
    ! load_settings 2>/dev/null
'
pass "settings_persistence_and_validation"

# 2. Telemt config generation
bash -c '
    INSTALL_DIR="'"$TMP"'/t1"; CONFIG_DIR="$INSTALL_DIR/mtproxy"; mkdir -p "$CONFIG_DIR"
    CONFIG_FILE="$CONFIG_DIR/telemt.toml"
    SETTINGS_FILE="$INSTALL_DIR/settings.conf"
    SECRETS_FILE="$INSTALL_DIR/secrets.conf"
    UPSTREAMS_FILE="$INSTALL_DIR/upstreams.conf"
    _SETTINGS_READ_ONLY=1
    _mktemp() { mktemp "${1:-/tmp}/tmp.XXXXXX"; }
    source "'"$ROOT"'/lib/colors.sh"
    source "'"$ROOT"'/lib/utils.sh"
    source "'"$ROOT"'/lib/settings.sh"
    source "'"$ROOT"'/lib/secrets.sh"
    source "'"$ROOT"'/lib/config.sh"
    source "'"$ROOT"'/lib/web.sh"
    source "'"$ROOT"'/lib/front.sh"
    source "'"$ROOT"'/lib/expert_mode.sh"
    set -e
    SECRET_NAMES=(u1); SECRET_VALUES=(0123456789abcdef0123456789abcdef); SECRET_ENABLED=(true)
    engine_config_path() { printf "%s\n" "$CONFIG_FILE"; }
    engine_current_version() { echo "3.5.17"; }
    mtdd_mgr_active() { return 1; }; _version_ge() { return 0; }
    PROXY_PORT=443; PROXY_DOMAIN=example.org; MASKING_ENABLED=true; WEB_ENABLED=false; PROXY_MODE=mtproto

    PROXY_IPV6=auto; PROXY_BIND_IP=""
    generate_telemt_config
    ! grep -q "^\[network\]" "$CONFIG_FILE"

    PROXY_IPV6=true; PROXY_BIND_IP=""
    generate_telemt_config
    grep -q "^ipv6 = true$" "$CONFIG_FILE"

    PROXY_IPV6=false; PROXY_BIND_IP=""
    generate_telemt_config
    grep -q "^ipv6 = false$" "$CONFIG_FILE"

    PROXY_IPV6=true; PROXY_BIND_IP="192.0.2.10"
    generate_telemt_config
    grep -q "ip = \"192.0.2.10\"" "$CONFIG_FILE"
    grep -q "ip = \"::\"" "$CONFIG_FILE"
'
pass "telemt_config_ipv6"

# 3. mtdd config rendering
bash -c '
    INSTALL_DIR="'"$TMP"'/m1"; mkdir -p "$INSTALL_DIR/mtdd"
    SETTINGS_FILE="$INSTALL_DIR/settings.conf"
    MTDD_MGR_DIR="$INSTALL_DIR/mtdd"
    MTDD_MGR_TUNE="$MTDD_MGR_DIR/tune.json"
    MTDD_MGR_STATE="$MTDD_MGR_DIR"
    _SETTINGS_READ_ONLY=1
    _mktemp() { mktemp "${1:-/tmp}/tmp.XXXXXX"; }
    source "'"$ROOT"'/lib/colors.sh"
    source "'"$ROOT"'/lib/utils.sh"
    source "'"$ROOT"'/lib/settings.sh"
    source "'"$ROOT"'/lib/mtdd.sh"
    source "'"$ROOT"'/lib/mtdd_mgr.sh"
    source "'"$ROOT"'/lib/web.sh"
    source "'"$ROOT"'/lib/front.sh"
    set -e
    PROXY_PORT=443; PROXY_DOMAIN=example.org; MASKING_ENABLED=true; WEB_ENABLED=false; PROXY_MODE=mtproto
    CUSTOM_IP=example.org; PROXY_BIND_IP=""

    PROXY_IPV6=true
    _mtdd_mgr_render "$TMP/m1/on.json"
    jq -e ".proxy_host == \"::\"" "$TMP/m1/on.json" >/dev/null

    PROXY_IPV6=false
    _mtdd_mgr_render "$TMP/m1/off.json"
    jq -e ".proxy_host == \"0.0.0.0\" and .me_ipv6 == \"off\"" "$TMP/m1/off.json" >/dev/null

    PROXY_IPV6=true; PROXY_BIND_IP=192.0.2.10
    ! _mtdd_mgr_render "$TMP/m1/bad.json" 2>/dev/null
'
pass "mtdd_config_ipv6"

# 4. Frontend nginx / Caddy / HAProxy binds
bash -c '
    INSTALL_DIR="'"$TMP"'/f1"; mkdir -p "$INSTALL_DIR"
    _SETTINGS_READ_ONLY=1
    _mktemp() { mktemp "${1:-/tmp}/tmp.XXXXXX"; }
    source "'"$ROOT"'/lib/colors.sh"
    source "'"$ROOT"'/lib/utils.sh"
    source "'"$ROOT"'/lib/settings.sh"
    source "'"$ROOT"'/lib/web.sh"
    source "'"$ROOT"'/lib/front.sh"
    set -e
    PROXY_BIND_IP="192.0.2.10"
    PROXY_IPV6=true
    web_nginx_public_listen 443 ssl | grep -q "listen \[::\]:443 ssl;"
    _front_haproxy_binds 443 | grep -q "bind :::443 v6only"
    _front_caddy_public_bind | grep -q "bind 192.0.2.10 \[::\]"

    PROXY_IPV6=false
    ! web_nginx_public_listen 443 ssl | grep -q "\[::\]"
    ! _front_haproxy_binds 443 | grep -q ":::"
    _front_caddy_public_bind | grep -q "bind 192.0.2.10$"
    PROXY_BIND_IP=""
    _front_caddy_public_bind | grep -q "bind 0.0.0.0$"
'
pass "front_binds_ipv6"

# 5. install_args, builder, argsgen
bash -c '
    INSTALL_DIR="'"$TMP"'/b1"; mkdir -p "$INSTALL_DIR"
    _SETTINGS_READ_ONLY=1
    _mktemp() { mktemp "${1:-/tmp}/tmp.XXXXXX"; }
    source "'"$ROOT"'/lib/colors.sh"
    source "'"$ROOT"'/lib/utils.sh"
    source "'"$ROOT"'/lib/settings.sh"
    source "$ROOT/lib/nft.sh"
    source "$ROOT/lib/zapret2.sh"
    source "$ROOT/lib/mtdd_mgr.sh"
    source "$ROOT/lib/install_args.sh"
    source "'"$ROOT"'/lib/builder.sh"
    set -e
    out=$(_builder_render text --mode manager --engine binary --proxy-mode mtproto --ipv6 yes)
    grep -q -- "--ipv6 yes" <<< "$out"
    out=$(_builder_render text --mode manager --engine mtdd --proxy-mode mtproto --ipv6 no)
    grep -q -- "--ipv6 no" <<< "$out"
    out=$(_builder_render text --mode manager --engine binary --proxy-mode mtproto --ipv6 auto)
    ! grep -q -- "--ipv6" <<< "$out"
    ! _builder_render text --mode reanimator --engine mtdd --ipv6 yes 2>/dev/null
    ! _builder_expert --mode reanimator --target mtdd --ipv6 yes 2>/dev/null
    ! _builder_expert --mode manager --engine mtdd --ipv6 yes --listen-ip 192.0.2.10 2>/dev/null
    _builder_expert --mode manager --engine binary --ipv6 yes --listen-ip 192.0.2.10 >/dev/null
'
pass "builder_and_install_args_ipv6"

# 6. Zapret2 IPv6 nftables (unshare -n) + Lua DSCP 0x3f IPv6
if unshare -n true 2>/dev/null; then
    bash -c '
        INSTALL_DIR="'"$TMP"'/z1"; mkdir -p "$INSTALL_DIR"
        _SETTINGS_READ_ONLY=1
    _mktemp() { mktemp "${1:-/tmp}/tmp.XXXXXX"; }
        source "'"$ROOT"'/lib/colors.sh"
        source "'"$ROOT"'/lib/utils.sh"
        source "'"$ROOT"'/lib/settings.sh"
        source "'"$ROOT"'/lib/nft.sh"
        source "'"$ROOT"'/lib/zapret2.sh"
        set -e
        PROXY_PORT=443; PROXY_BIND_IP=""
        ZAPRET2_NFT_TABLE=MTProtoL_v6t; ZAPRET2_FWMARK=0x40000000
        ZAPRET2_QUEUE=200; ZAPRET2_INSTANCES=2; ZAPRET2_V31_FB=1
        ZAPRET2_IOS=bypass; ZAPRET2_V4_IOS=bypass; ZAPRET2_V5_IOS=bypass
        ZAPRET2_EXCLUDE_IFACES="wg0"
        s="'"$TMP"'/z2.sh"

        for prof in v3.1 v3 v4 v5 v6 v2 v1; do
            PROXY_IPV6=true; ZAPRET2_PROFILE="$prof"
            zapret2_write_nft_script "$s"
            grep -qxF "IPV6=true" "$s"
            python3 - "$s" <<'\''PY'\''
import sys
from pathlib import Path
p = Path(sys.argv[1])
out = []
for line in p.read_text().splitlines():
    if "nfqws2" in line and ("&" in line or "exec " in line):
        out.append('\''nft list table ip "$TABLE" >/dev/null && nft list table ip6 "$TABLE" >/dev/null'\'')
        continue
    if line.startswith("wait -n"):
        out.append("exit 0")
        continue
    out.append(line)
p.write_text("\n".join(out) + "\n")
PY
            unshare -n bash "$s" >/dev/null
        done

        # When PROXY_IPV6=false, table ip6 must not exist
        PROXY_IPV6=false; ZAPRET2_PROFILE=v3.1
        zapret2_write_nft_script "$s"
        grep -qxF "IPV6=false" "$s"
        python3 - "$s" <<'\''PY'\''
import sys
from pathlib import Path
p = Path(sys.argv[1])
out = []
for line in p.read_text().splitlines():
    if "nfqws2" in line and ("&" in line or "exec " in line):
        out.append('\''nft list table ip "$TABLE" >/dev/null && ! nft list table ip6 "$TABLE" >/dev/null 2>&1'\'')
        continue
    if line.startswith("wait -n"):
        out.append("exit 0")
        continue
    out.append(line)
p.write_text("\n".join(out) + "\n")
PY
        unshare -n bash "$s" >/dev/null
    '
    pass "zapret2_nft_ipv6_all_profiles"

    # 7. NFT SYN-limiter IPv6 (unshare -n)
    bash -c '
        INSTALL_DIR="'"$TMP"'/n1"; mkdir -p "$INSTALL_DIR"
        _SETTINGS_READ_ONLY=1
    _mktemp() { mktemp "${1:-/tmp}/tmp.XXXXXX"; }
        source "'"$ROOT"'/lib/colors.sh"
        source "'"$ROOT"'/lib/utils.sh"
        source "'"$ROOT"'/lib/settings.sh"
        source "'"$ROOT"'/lib/nft.sh"
        set -e
        PROXY_PORT=443; PROXY_BIND_IP=""
        NFT_SCRIPT_FILE="'"$TMP"'/nft.sh"
        for mode in smart_dec2026 smart basic; do
            for act in icmp-host-unreachable drop reject; do
                for det in fingerprint ttl; do
                    PROXY_IPV6=true; NFT_MODE="$mode"
                    NFT_DEC2026_ACTION="$act"; NFT_OTHER_ACTION="$act"
                    NFT_DEC2026_IOS_DETECT="$det"; NFT_IOS_DETECT="$det"
                    NFT_EXTRA_COUNT=1; NFT_EXTRA_PORT[1]=8443; NFT_EXTRA_IP[1]=""
                    NFT_EXTRA_RATE[1]=1/second; NFT_EXTRA_BURST[1]=1
                    IOS2_FIX_ENABLED=true
                    generate_nft_script
                    grep -q "ipv6" "$NFT_SCRIPT_FILE"
                    unshare -n sh "$NFT_SCRIPT_FILE" >/dev/null
                done
            done
        done
        PROXY_IPV6=false; NFT_MODE=smart_dec2026; NFT_EXTRA_COUNT=0; IOS2_FIX_ENABLED=false
        generate_nft_script
        ! grep -q "syn6_cool" "$NFT_SCRIPT_FILE"
        unshare -n sh "$NFT_SCRIPT_FILE" >/dev/null
    '
    pass "nft_limiter_ipv6_all_modes"
fi

# 8. Zapret2 v3.1 Lua IPv6 DSCP 0x3f check (luajit)
if command -v luajit >/dev/null 2>&1; then
    bash -c '
        INSTALL_DIR="'"$TMP"'/l1"; mkdir -p "$INSTALL_DIR"
        source "'"$ROOT"'/lib/colors.sh"
        source "'"$ROOT"'/lib/utils.sh"
        source "'"$ROOT"'/lib/settings.sh"
        source "'"$ROOT"'/lib/nft.sh"
        source "'"$ROOT"'/lib/zapret2.sh"
        source "'"$ROOT"'/lib/zapret2_lua.sh"
        set -e
        ZAPRET2_LUA="'"$TMP"'/mtproto.lua"
        ZAPRET2_PROFILE=v3.1
        ZAPRET2_V31_FB=1
        zapret2_write_lua
        luajit - "$ZAPRET2_LUA" <<'\''LUA'\''
local bit = require("bit")
bitand = bit.band; bitor = bit.bor; bitxor = bit.bxor; bitlshift = bit.lshift; bitrshift = bit.rshift
VERDICT_PASS, VERDICT_DROP, VERDICT_MODIFY = 0, 1, 2
TH_FIN, TH_SYN, TH_RST, TH_PUSH, TH_ACK = 1, 2, 4, 8, 16
local now_t = 100.0
function clock_getfloattime() return now_t end
function ntop(b) return b end
function DLOG() end
function rawsend_dissect() return true end
function instance_cutoff() end
dofile(arg[1])
local state = {
    paws_ready = true, paws_has_ts = false, paws_fake_sent = 3584,
    paws_sisn = 1000, paws_effmode = "badack", fb_ip = "2001:db8::1",
    fb_entry = { done = false }
}
local desync = {
    outgoing = false,
    arg = { fb = "1", nots_fb = "1", nots_mode = "badack" },
    track = { lua_state = state },
    dis = {
        ip6 = { ip6_src = "2001:db8::1", ip6_flow = 0x6fc00000 },
        tcp = { th_flags = TH_ACK, th_ack = 1500, th_sport = 50000, th_dport = 443, th_seq = 10 }
    },
    l7payload = ""
}
local v = paws(nil, desync)
assert(v == VERDICT_DROP, "Expected VERDICT_DROP for IPv6 DSCP 0x3f invalid ACK, got " .. tostring(v))
assert(state.paws_fake_acked == true, "Expected paws_fake_acked=true for IPv6 DSCP 0x3f")
LUA
    '
    pass "zapret2_v31_lua_ipv6_dscp"
fi

echo "ALL ipv6 tests passed."
