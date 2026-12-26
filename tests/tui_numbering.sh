#!/usr/bin/env bash
# Проверка порядковой нумерации пунктов в TUI-меню (без пропусков и перестановок).
set -eo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/lib/utils.sh"

# Проверка базовых хелперов tui_menu_item / tui_menu_action
_check_helpers() {
    local -a m=(back)
    local out
    out=$(
        tui_menu_item m alpha "$CYAN" "Первый"
        tui_menu_item m beta  "$GREEN" "Второй"
        tui_menu_item m gamma "$RED" "Третий"
    )
    # Вызов внутри subshell не меняет массив m в родителе — проверим напрямую:
    tui_menu_item m alpha "" "Первый" >/dev/null
    tui_menu_item m beta  "" "Второй" >/dev/null
    tui_menu_item m gamma "" "Третий" >/dev/null
    [ "$(tui_menu_action m 0)" = "back" ]
    [ "$(tui_menu_action m "")" = "back" ]
    [ "$(tui_menu_action m q)" = "back" ]
    [ "$(tui_menu_action m Q)" = "back" ]
    [ "$(tui_menu_action m 1)" = "alpha" ]
    [ "$(tui_menu_action m 2)" = "beta" ]
    [ "$(tui_menu_action m 3)" = "gamma" ]
    ! tui_menu_action m 4 >/dev/null 2>&1
    ! tui_menu_action m -1 >/dev/null 2>&1
    ! tui_menu_action m abc >/dev/null 2>&1
}
_check_helpers

# Проверка, что на экране меню пункты [1]..[N] идут строго по порядку и завершаются [0].
assert_seq() {
    local name="$1" text="$2"
    python3 - "$name" "$text" << 'PY'
import re, sys
name, text = sys.argv[1], sys.argv[2]
clean = re.sub(r'\x1b\[[0-9;]*[A-Za-z]', '', text)
nums = []
for line in clean.splitlines():
    m = re.match(r'^\s*\[(\d+)\]\s+', line)
    if m:
        nums.append(int(m.group(1)))
assert nums and nums[-1] == 0, f"{name}: expected trailing [0], got {nums}"
body = nums[:-1]
expected = list(range(1, len(body) + 1))
assert body == expected, f"{name}: non-sequential menu numbering! got={body}, expected={expected}"
print(f"OK {name}: [1..{len(body)}, 0]")
PY
}

# Общие заглушки для рендера меню без модификации системы
clear_screen() { :; }
read_choice() { echo "0"; }
press_any_key() { :; }
log_info() { :; }; log_warn() { :; }; log_error() { :; }; log_success() { :; }

# 1) tui_settings_menu (telemt и mtdd)
for kind in telemt mtdd; do
    out=$(
        set +u
        source "$ROOT/lib/utils.sh"
        source "$ROOT/lib/tui_settings.sh"
        clear_screen() { :; }; read_choice() { echo "0"; }
        _superexpert_active() { return 1; }
        proxy_transport_mode_title() { echo "MTProto"; }
        web_is_only_mode() { return 1; }
        proxy_ipv6_label() { echo "auto"; }
        get_public_ip() { echo "192.0.2.1"; }
        selfmask_status_line() { echo "выкл"; }
        api_port_current() { echo "9091"; }
        engine_title() { echo "$kind"; }
        proxy_log_level() { echo "normal"; }
        mtdd_mgr_active() { [ "$kind" = mtdd ]; }
        PROXY_PORT=443; PROXY_DOMAIN=example.org; MASKING_ENABLED=true
        UNKNOWN_SNI_ACTION=reject_handshake; PROXY_PROTOCOL=false; PROXY_METRICS_PORT=9090
        tui_settings_menu
    )
    assert_seq "tui_settings_menu ($kind)" "$out"
done

# 2) tui_selfmask_menu (telemt — 10 пунктов, mtdd — 11 пунктов)
for kind in telemt mtdd; do
    out=$(
        set +u
        source "$ROOT/lib/utils.sh"
        source "$ROOT/lib/tui_selfmask.sh"
        clear_screen() { :; }; read_choice() { echo "0"; }
        load_nft_settings() { :; }; selfmask_status_line() { echo "выкл"; }
        _selfmask_get_tls_info() { echo "TLS 1.3"; }; front_title() { echo "nginx"; }
        front_source() { echo "pq"; }; nginx_custom_status_line() { echo "выкл"; }
        _selfmask_cert_dir() { echo "/nonexistent"; }; front_service() { echo "none"; }
        front_is() { [ "$1" = nginx ]; }; systemctl() { return 1; }
        mtdd_mgr_active() { [ "$kind" = mtdd ]; }
        mtdd_supports() { return 0; }
        mtdd_own_tls_command() { echo "выкл"; }
        tui_selfmask_menu
    )
    assert_seq "tui_selfmask_menu ($kind)" "$out"
done

# 3) tui_awg_menu (выкл + 0 конфигов, вкл + 2 конфига)
for state in "false:0" "true:2"; do
    en="${state%:*}"; nc="${state#*:}"
    out=$(
        set +u
        source "$ROOT/lib/utils.sh"
        source "$ROOT/lib/tui_awg.sh"
        clear_screen() { :; }; read_choice() { echo "0"; }
        awg_status() { :; }; awg_load() { AWG_ENABLED="$en"; }
        _awg_list_names() { seq 1 "$nc" 2>/dev/null || true; }
        _awg_failover_after() { echo 30; }; _awg_failback_every() { echo 300; }
        _awg_human_sec() { echo "${1}s"; }
        tui_awg_menu
    )
    assert_seq "tui_awg_menu (enabled=$en, confs=$nc)" "$out"
done

# 4) tui_donor_menu (none, pending, ready)
for st in none pending ready; do
    out=$(
        set +u
        source "$ROOT/lib/utils.sh"
        source "$ROOT/lib/tui_donor.sh"
        clear_screen() { :; }; read_choice() { echo "0"; }
        donor_status() { :; }
        donor_load() { DONOR_STAGE="$st"; DONOR_ENABLED=false; }
        donor_configured() { [ "$st" = ready ]; }
        _awg_i1_human() { echo "default"; }
        tui_donor_menu
    )
    assert_seq "tui_donor_menu ($st)" "$out"
done

# 5) tui_nft_menu, tui_zapret2_menu (off/on), tui_zapret2_settings (v6 host / v3.1 bridge)
out=$(
    set +u
    source "$ROOT/lib/utils.sh"
    source "$ROOT/lib/tui_nft.sh"
    clear_screen() { :; }; read_choice() { echo "0"; }
    load_nft_settings() { :; }; nft_status_summary() { :; }
    zapret2_status() { echo "выкл"; }; nft_status_line() { echo "выкл"; }; meko_opt_status() { echo "выкл"; }
    nft() { return 1; }; nft_default_port() { echo 443; }
    NFT_EXTRA_COUNT=0
    tui_nft_menu
)
assert_seq "tui_nft_menu" "$out"

for z_app in false true; do
    out=$(
        set +u
        source "$ROOT/lib/utils.sh"
        source "$ROOT/lib/tui_nft.sh"
        clear_screen() { :; }; read_choice() { echo "0"; }
        load_nft_settings() { :; }; _tui_zapret2_profile_label() { echo "v3.1"; }
        zapret2_status() { echo "выкл"; }; zapret2_wscale_opt_applied() { return 1; }
        zapret2_has_residue() { return 1; }; systemctl() { return 1; }
        zapret2_status_line() { echo "выкл"; }; zapret2_main_port() { echo 443; }
        zapret2_queue_spec() { echo 200; }; zapret2_instance_count() { echo 1; }
        zapret2_is_bridge_target() { [ "$z_app" = true ]; }
        ZAPRET2_APPLIED="$z_app"; ZAPRET2_PROFILE="$( [ "$z_app" = true ] && echo v3.1 || echo v6 )"
        ZAPRET2_V31_IOS=normal; ZAPRET2_V31_IOS_MSS=0
        tui_zapret2_menu
    )
    assert_seq "tui_zapret2_menu (applied=$z_app)" "$out"

    out_s=$(
        set +u
        source "$ROOT/lib/utils.sh"
        source "$ROOT/lib/tui_nft.sh"
        clear_screen() { :; }; read_choice() { echo "0"; }
        load_nft_settings() { :; }; zapret2_main_port() { echo 443; }
        zapret2_queue_spec() { echo 200; }; zapret2_instance_count() { echo 1; }
        zapret2_is_bridge_target() { [ "$z_app" = true ]; }
        ZAPRET2_PROFILE="$( [ "$z_app" = true ] && echo v3.1 || echo v6 )"
        ZAPRET2_QNUM=200; ZAPRET2_FWMARK=0x40000000; ZAPRET2_UID=0; ZAPRET2_GID=0
        tui_zapret2_settings
    )
    assert_seq "tui_zapret2_settings (v31+bridge=$z_app)" "$out_s"
done

# 6) tui_security_menu (manager+telemt, reanimator+mtdd)
for mode in "manager:false" "reanimator:true"; do
    m="${mode%:*}"; mt="${mode#*:}"
    out=$(
        set +u
        source "$ROOT/lib/utils.sh"
        source "$ROOT/lib/tui_security.sh"
        clear_screen() { :; }; read_choice() { echo "0"; }
        engine_is_mtdd() { [ "$mt" = true ]; }
        mtdd_mgr_active() { [ "$mt" = true ] && [ "$m" = manager ]; }
        _superexpert_active() { return 1; }
        _tui_ipblock_state_label() { echo ""; }; _tui_warp_state_label() { echo ""; }
        _tui_donor_state_label() { echo ""; }; _tui_awg_state_label() { echo ""; }
        _tui_vless_state_label() { echo ""; }; mtdd_cfg_get() { echo "false"; }
        MTPROXYL_MODE="$m"; UNKNOWN_SNI_ACTION=reject_handshake
        tui_security_menu
    )
    assert_seq "tui_security_menu ($m, mtdd=$mt)" "$out"
done

# 7) tui_panel_menu (без Selfmask/WEB и с Selfmask)
for sm in false true; do
    out=$(
        set +u
        source "$ROOT/lib/utils.sh"
        source "$ROOT/lib/panel.sh"
        clear_screen() { :; }; read_choice() { echo "0"; }
        panel_installed() { return 0; }; panel_status_line() { echo "активна"; }
        panel_autostart_on() { return 0; }; _panel_config_value() { echo "127.0.0.1:8080"; }
        _panel_auth_value() { echo "admin"; }; web_is_enabled() { return 1; }
        api_port_current() { echo "9091"; }; api_auth_current() { echo ""; }
        SELFMASK_ENABLED="$sm"; PANEL_SELFMASK_ENABLED=false
        tui_panel_menu
    )
    assert_seq "tui_panel_menu (selfmask=$sm)" "$out"
done

# 8) tui_engine_menu (без docker и с docker)
for has_docker in false true; do
    out=$(
        set +u
        source "$ROOT/lib/utils.sh"
        source "$ROOT/lib/tui_engine.sh"
        clear_screen() { :; }; read_choice() { echo "0"; }
        engine_is_binary() { return 0; }; engine_title() { echo "telemt"; }
        binengine_version() { echo "3.5.16"; }; mtdd_mgr_unsupported_reason() { echo ""; }
        command() {
            if [ "${1:-}" = "-v" ] && [ "${2:-}" = "docker" ]; then
                [ "$has_docker" = true ] && return 0 || return 1
            fi
            builtin command "$@"
        }
        tui_engine_menu
    )
    assert_seq "tui_engine_menu (docker=$has_docker)" "$out"
done

# 9) tui_proxy_menu (manager и reanimator — без пропуска [5]->[7])
for mode in manager reanimator; do
    out=$(
        set +u
        source "$ROOT/lib/utils.sh"
        source "$ROOT/lib/tui_proxy.sh"
        clear_screen() { :; }; read_choice() { echo "0"; }
        is_proxy_running() { return 0; }; draw_status() { echo "РАБОТАЕТ"; }
        own_container_state() { echo "running"; }; engine_is_binary() { return 0; }
        ENGINE_SERVICE=mtproxyl-telemt; MTPROXYL_MODE="$mode"
        tui_proxy_menu
    )
    assert_seq "tui_proxy_menu ($mode)" "$out"
done

echo "tui_numbering: ALL OK"
