#!/bin/bash
# Проверка Smart Limiter December 2026 (чистый nftables, 6-set state machine) в netns.
set -euo pipefail
if [ "${1:-}" != --netns ]; then
    exec unshare -n bash "$0" --netns
fi

repo=$(cd "$(dirname "$0")/.." && pwd)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

INSTALL_DIR="$test_dir"
SETTINGS_FILE="$test_dir/settings.conf"
source "$repo/lib/colors.sh" || true
for lib in utils settings expert_catalog front nft web install_args install; do source "$repo/lib/$lib.sh"; done

_mktemp() { mktemp "${1:-$test_dir}/.test.XXXXXX"; }
log_info() { :; }; log_success() { :; }; log_warn() { :; }
log_error() { echo "$*" >&2; }
systemctl() { printf '%s\n' "$*" >> "$test_dir/systemctl"; return 1; }
sleep() { :; }
fail() { echo "FAIL: $*" >&2; exit 1; }

PROXY_MODE=web WEB_ENABLED=true PROXY_PORT=9443 WEB_PUBLIC_PORT=8443
NFT_CONF="$test_dir/nft-rules.conf"
NFT_SCRIPT_FILE="$test_dir/limiter.sh"
NFT_SERVER_IP=""
ZAPRET2_APPLIED=false ZAPRET2_SERVICE_ENABLED=false

# 1. Дефолты + применение в реальном nftables (Случай 3: burst=3, burst_mid=2, mid=32000, idle=66000)
apply_nft_preset smart_dec2026
[ "$NFT_MODE" = "smart_dec2026" ] || fail "mode != smart_dec2026"
[ "$NFT_DEC2026_ACTION" = "icmp-host-unreachable" ] || fail "default action"
[ "$NFT_DEC2026_BURST" = "3" ] || fail "default burst"
[ "$NFT_DEC2026_BURST_WINDOW_MS" = "7100" ] || fail "default burst_window_ms"
[ "$NFT_DEC2026_WINDOW_MS" = "6100" ] || fail "default window_ms"
[ "$NFT_DEC2026_IDLE_RESET_MID_MS" = "32000" ] || fail "default idle_reset_mid_ms"
[ "$NFT_DEC2026_BURST_MID" = "2" ] || fail "default burst_mid"
[ "$NFT_DEC2026_IDLE_RESET_MS" = "66000" ] || fail "default idle_reset_ms"
[ "$NFT_DEC2026_IOS_MODE" = "bypass_mss" ] || fail "default ios_mode"
[ "$NFT_DEC2026_IOS_MSS" = "92" ] || fail "default ios_mss"
[ "$NFT_DEC2026_IOS_DETECT" = "fingerprint" ] || fail "default ios_detect"

apply_nft_rules
rules=$(nft list table inet "$NFT_TABLE")
for s in syn_cool syn_b1 syn_b2 syn_b3 syn_mid syn_mw; do
    grep -q "set $s {" <<< "$rules" || fail "missing set $s"
done
grep -Eq 'hook prerouting priority (mangle|-150)' <<< "$rules" || fail "missing prerouting hook"
grep -Eq 'hook input priority (filter|0)' <<< "$rules" || fail "missing input hook"
grep -Eq 'hook forward priority (filter|0)' <<< "$rules" || fail "missing forward hook"
grep -q 'tcp dport 8443' <<< "$rules" || fail "missing WEB port 8443"
grep -q 'maxseg size set 92' <<< "$rules" || fail "missing iOS MSS 92"
grep -q '0x20000000' <<< "$rules" || fail "missing mark bitmask 0x20000000"
grep -q 'host-unreachable' <<< "$rules" || fail "missing icmp host-unreachable"
grep -q 'delete @syn_b3' <<< "$rules" || fail "missing delete @syn_b3 in mid-reset"
grep -q 'delete @syn_mw' <<< "$rules" || fail "missing delete @syn_mw"

# 2. Проверка reject (tcp reset) + bypass без MSS + ttl detect + доп. порт + IP-привязка
NFT_DEC2026_ACTION="reject"
NFT_DEC2026_IOS_MODE="bypass"
NFT_DEC2026_IOS_DETECT="ttl"
NFT_SERVER_IP="192.0.2.10"
NFT_EXTRA_COUNT=1
NFT_EXTRA_PORT[1]="2443"
NFT_EXTRA_IP[1]="198.51.100.20"
save_nft_settings
load_nft_settings
[ "$NFT_DEC2026_ACTION" = "reject" ] || fail "reload action"
[ "$NFT_DEC2026_IOS_MODE" = "bypass" ] || fail "reload ios_mode"
[ "$NFT_DEC2026_IOS_DETECT" = "ttl" ] || fail "reload ios_detect"
apply_nft_rules
rules=$(nft list table inet "$NFT_TABLE")
grep -q 'reject with tcp reset' <<< "$rules" || fail "missing tcp reset"
grep -q 'ip daddr 192.0.2.10' <<< "$rules" || fail "missing main IP match"
grep -q 'ip daddr 198.51.100.20 tcp dport 2443' <<< "$rules" || fail "missing extra port in prerouting"
grep -q 'ip ttl < 65 meta length 64' <<< "$rules" || fail "missing ttl detect"
! grep -q 'maxseg size set' <<< "$rules" || fail "bypass mode must not set maxseg"

# 3. Случай 2: BURST >= 2, mid-reset выключен (IDLE_RESET_MID_MS=0), IOS_MODE=limit, ACTION=drop
NFT_EXTRA_COUNT=0
NFT_SERVER_IP=""
NFT_DEC2026_ACTION="drop"
NFT_DEC2026_BURST="4"
NFT_DEC2026_IDLE_RESET_MID_MS="0"
NFT_DEC2026_IOS_MODE="limit"
apply_nft_rules
rules=$(nft list table inet "$NFT_TABLE")
grep -q 'set syn_b4 {' <<< "$rules" || fail "missing syn_b4"
! grep -q 'set syn_mid {' <<< "$rules" || fail "syn_mid should not exist when mid=0"
! grep -q 'mtproxyl_dec2026_ios' <<< "$rules" || fail "ios rule should not exist in limit mode"
grep -q 'drop comment "mtproxyl_dec2026_reject"' <<< "$rules" || fail "missing drop action"

# 4. Случай 3 с M=1 (burst=2, burst_mid=1) — без syn_mw
NFT_DEC2026_BURST="2"
NFT_DEC2026_BURST_MID="1"
NFT_DEC2026_IDLE_RESET_MID_MS="25000"
NFT_DEC2026_IDLE_RESET_MS="60000"
apply_nft_rules
rules=$(nft list table inet "$NFT_TABLE")
grep -q 'set syn_mid {' <<< "$rules" || fail "missing syn_mid for M=1"
! grep -q 'set syn_mw {' <<< "$rules" || fail "syn_mw should not exist for M=1"

# 5. Случай 1: BURST=1 — только syn_cool
NFT_DEC2026_BURST="1"
NFT_DEC2026_IDLE_RESET_MID_MS="0"
apply_nft_rules
rules=$(nft list table inet "$NFT_TABLE")
grep -q 'set syn_cool {' <<< "$rules" || fail "missing syn_cool for B=1"
! grep -q 'set syn_b1 {' <<< "$rules" || fail "syn_b1 should not exist for B=1"

# 6. Валидация nft_set_param (включая кросс-инварианты) и сброс к дефолтам
apply_nft_preset smart_dec2026
nft_set_param NFT_DEC2026_BURST_WINDOW_MS 8000 >/dev/null
[ "$NFT_DEC2026_BURST_WINDOW_MS" = "8000" ] || fail "nft_set_param did not update"
if nft_set_param NFT_DEC2026_IDLE_RESET_MID_MS 70000 >/dev/null 2>&1; then
    fail "mid >= idle_reset must be rejected"
fi
if nft_set_param NFT_DEC2026_BURST_MID 3 >/dev/null 2>&1; then
    fail "burst_mid >= burst must be rejected when mid > 0"
fi

# enable_smart_dec2026_mode не сбрасывает пользовательский NFT_DEC2026_BURST_WINDOW_MS=8000
NFT_MODE="classic"
install_nft_service() { :; }
MTPROXYL_NONINTERACTIVE=true enable_smart_dec2026_mode >/dev/null
[ "$NFT_MODE" = "smart_dec2026" ] || fail "enable_smart_dec2026_mode did not switch mode"
[ "$NFT_DEC2026_BURST_WINDOW_MS" = "8000" ] || fail "enable_smart_dec2026_mode overwrote custom param"

# apply_nft_preset smart_dec2026 сбрасывает обратно на 7100
apply_nft_preset smart_dec2026 >/dev/null
[ "$NFT_DEC2026_BURST_WINDOW_MS" = "7100" ] || fail "preset did not reset defaults"

# 7. --syn-limiter dec2026 и meko в install_args
_install_args_parse --mode manager --syn-limiter dec2026
[ "$_FIX_ANS_LIMITER" = "1" ] || fail "--syn-limiter dec2026 != 1"
_install_args_parse --mode manager --syn-limiter meko
[ "$_FIX_ANS_LIMITER" = "3" ] || fail "--syn-limiter meko != 3"

# 8. remove_nft_rules гасит службу и NFT_ENABLED; install_nft_service не ставится поверх Zapret2
NFT_ENABLED=true
save_nft_settings
: > "$test_dir/systemctl"
remove_nft_rules
[ "$NFT_ENABLED" = "false" ] || fail "remove_nft_rules did not clear NFT_ENABLED"
grep -qx "disable --now $NFT_SYSTEMD_UNIT" "$test_dir/systemctl" || fail "remove_nft_rules did not disable service"
! nft list table inet "$NFT_TABLE" >/dev/null 2>&1 || fail "remove_nft_rules left nft table"
unset -f install_nft_service
unset _LIB_NFT_LOADED
source "$repo/lib/nft.sh"
ZAPRET2_APPLIED=true ZAPRET2_SERVICE_ENABLED=true
if install_nft_service >/dev/null 2>&1; then
    fail "install_nft_service must refuse when Zapret2 is in effect"
fi

# 9. Домен в NFT_SERVER_IP не ломает генерацию правил в unshare -n; apply_nft_rules выводит stderr nft.
(
    ZAPRET2_APPLIED=false ZAPRET2_SERVICE_ENABLED=false
    NFT_MODE=smart_dec2026
    PROXY_BIND_IP=""
    NFT_SERVER_IP="sastg3.invalid.test"
    warn_log="$test_dir/warn.log"
    log_warn() { echo "$*" >> "$warn_log"; }
    NFT_SCRIPT_FILE="$test_dir/domain-fallback.sh"
    generate_nft_script
    grep -q 'NFT_SERVER_IP' "$warn_log" || fail "missing warning for domain in NFT_SERVER_IP"
    ! grep -q 'sastg3.invalid.test' "$NFT_SCRIPT_FILE" || fail "domain leaked into generated nft script"
    if unshare -n true 2>/dev/null; then
        unshare -n /bin/sh "$NFT_SCRIPT_FILE" >/dev/null || fail "domain fallback script failed in unshare -n"
    fi
)
if unshare -n true 2>/dev/null; then
    (
        ZAPRET2_APPLIED=false ZAPRET2_SERVICE_ENABLED=false
        NFT_MODE=smart_dec2026
        err_log="$test_dir/err.log"
        log_error() { echo "$*" >> "$err_log"; }
        generate_nft_script() {
            printf '#!/bin/sh\nset -eu\nnft "add rule inet nonexistent_tbl bad_chain counter accept"\n' > "$NFT_SCRIPT_FILE"
        }
        NFT_SCRIPT_FILE="$test_dir/fail-target.sh"
        if apply_nft_rules >/dev/null 2>&1; then
            fail "apply_nft_rules must fail on broken nft script"
        fi
        grep -q 'Новые NFT правила не прошли проверку' "$err_log" || fail "missing main error message"
        grep -q 'nft:' "$err_log" || fail "apply_nft_rules must print real nft stderr"
    )
fi

echo "Smart Limiter December 2026: OK (all generator cases, validation, presets, install_args, switch guards)"
