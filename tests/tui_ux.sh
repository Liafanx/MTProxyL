#!/usr/bin/env bash
# Регрессионные тесты UX для TUI (Блоки 3 и 4): пагинация, отмена, подтверждения, кэш WEB, поиск.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# 1) Пагинация и фильтрация secret_list + компактная ширина <= 80 столбцов
(
    set +u
    source "$ROOT/lib/colors.sh"
    source "$ROOT/lib/utils.sh"
    source "$ROOT/lib/secrets.sh"
    SECRETS_LABELS=(); SECRETS_KEYS=(); SECRETS_CREATED=(); SECRETS_ENABLED=()
    SECRETS_MAX_CONNS=(); SECRETS_MAX_IPS=(); SECRETS_QUOTA=(); SECRETS_EXPIRES=()
    SECRETS_NOTES=(); SECRETS_ADTAG=(); SECRETS_RATE=()
    for i in $(seq 1 40); do
        SECRETS_LABELS+=("user_${i}")
        SECRETS_KEYS+=("0123456789abcdef0123456789abcdef")
        SECRETS_CREATED+=(1700000000)
        SECRETS_ENABLED+=(true)
        SECRETS_MAX_CONNS+=(0); SECRETS_MAX_IPS+=(0); SECRETS_QUOTA+=(0); SECRETS_EXPIRES+=(0)
        if [ "$i" -eq 25 ]; then SECRETS_NOTES+=("vip клиент с очень длинной заметкой для проверки обрезки на узком экране терминала 80 символов"); else SECRETS_NOTES+=(""); fi
        SECRETS_ADTAG+=(""); SECRETS_RATE+=("")
    done
    load_secrets() { :; }
    _user_stats_bulk() { declare -gA _US_TOT_IN=() _US_TOT_OUT=(); return 0; }
    refresh_term_width() { TERM_COLS=80; TERM_WIDTH=80; }

    # Страница 1 из 3 (по 15)
    out=$(secret_list --page 1 --per-page 15)
    grep -q "user_1 " <<< "$out"
    grep -q "user_15 " <<< "$out"
    ! grep -q "user_16 " <<< "$out"
    grep -q "Стр. 1/3 (1–15 из 40)" <<< "$out"

    # Проверка ширины <= 80 на узком экране (после снятия ANSI)
    python3 - "$out" << 'PY'
import re, sys
clean = re.sub(r'\x1b\[[0-9;]*[A-Za-z]', '', sys.argv[1])
bad = [(len(l), l) for l in clean.splitlines() if len(l) > 80]
assert not bad, f"Lines > 80 cols in compact secret_list: {bad}"
PY

    # Фильтр по заметке находит user_25 с исходным номером #25
    out_f=$(secret_list --page 1 --per-page 15 --filter "vip")
    grep -Eq '^  25 +user_25 ' <<< "$out_f"
    ! grep -q "user_1 " <<< "$out_f"
    echo "OK secret_list pagination, filter & 80-col width"
)

# 2) Отмена в SNI-политике (lib/tui_settings.sh) не перезаписывает UNKNOWN_SNI_ACTION
(
    set +u
    source "$ROOT/lib/colors.sh"
    source "$ROOT/lib/utils.sh"
    source "$ROOT/lib/tui_settings.sh"
    clear_screen() { :; }; press_any_key() { :; }
    _superexpert_active() { return 1; }; proxy_transport_mode_title() { echo "MTProto"; }
    web_is_only_mode() { return 1; }; proxy_ipv6_label() { echo "auto"; }
    get_public_ip() { echo "192.0.2.1"; }; selfmask_status_line() { echo "выкл"; }
    api_port_current() { echo "9091"; }; engine_title() { echo "telemt"; }
    proxy_log_level() { echo "normal"; }; mtdd_mgr_active() { return 1; }
    PROXY_PORT=443; PROXY_DOMAIN=example.org; MASKING_ENABLED=true
    UNKNOWN_SNI_ACTION=mask; PROXY_PROTOCOL=false; PROXY_METRICS_PORT=9090
    applied=0
    _change_menu_apply() { applied=1; }
    _qfile=$(mktemp); trap 'rm -f "$_qfile"' EXIT
    printf '10
0
0
' > "$_qfile"
    read_choice() {
        local _line
        IFS= read -r _line < "$_qfile" || _line="0"
        sed -i '1d' "$_qfile"
        echo "$_line"
    }
    tui_settings_menu >/dev/null
    [ "$UNKNOWN_SNI_ACTION" = "mask" ] || { echo "FAIL: UNKNOWN_SNI_ACTION overwritten to $UNKNOWN_SNI_ACTION"; exit 1; }
    [ "$applied" -eq 0 ] || { echo "FAIL: _change_menu_apply called on cancel"; exit 1; }
    echo "OK sni_policy cancel safety"
)

# 3) Отмена в добавлении upstream и подтверждение удаления upstream / geoblock clear
(
    set +u
    source "$ROOT/lib/colors.sh"
    source "$ROOT/lib/utils.sh"
    source "$ROOT/lib/tui_security.sh"
    clear_screen() { :; }; press_any_key() { :; }; upstream_list() { :; }
    added=0; removed=0
    upstream_add() { added=1; }
    upstream_remove() { removed=1; }
    _cfile=$(mktemp); _lfile=$(mktemp); trap 'rm -f "$_cfile" "$_lfile"' EXIT
    printf '1
0
2
q
' > "$_cfile"
    printf 'test
test
n
' > "$_lfile"
    read_choice() {
        local _line
        IFS= read -r _line < "$_cfile" || _line="0"
        sed -i '1d' "$_cfile"
        echo "$_line"
    }
    read_line() {
        local _line
        IFS= read -r _line < "$_lfile" || _line=""
        sed -i '1d' "$_lfile"
        printf -v "$1" '%s' "$_line"
    }
    tui_upstream_menu >/dev/null
    [ "$added" -eq 0 ] || { echo "FAIL: upstream_add called after type cancel"; exit 1; }
    [ "$removed" -eq 0 ] || { echo "FAIL: upstream_remove called after N confirm"; exit 1; }
    echo "OK upstream add cancel & remove confirm"
)

# 4) Кэш DNS/IP в web_status_print: web_domain_ips вызывается ровно 1 раз вместо 3
(
    set +u
    source "$ROOT/lib/colors.sh"
    source "$ROOT/lib/utils.sh"
    source "$ROOT/lib/web.sh"
    _dlog=$(mktemp); _slog=$(mktemp); trap 'rm -f "$_dlog" "$_slog"' EXIT
    web_domain_ips() { echo 1 >> "$_dlog"; echo "198.51.100.10"; }
    web_server_ip() { echo 1 >> "$_slog"; echo "198.51.100.10"; }
    server_ips() { echo "198.51.100.10"; }
    web_domain() { echo "web.example.org"; }
    web_dns_check_disabled() { return 1; }
    _web_cache_prime
    ip1=$(web_public_ip)
    ip2=$(web_public_ip)
    [ "$ip1" = "198.51.100.10" ] && [ "$ip2" = "198.51.100.10" ]
    _dc=$(wc -l < "$_dlog"); _sc=$(wc -l < "$_slog")
    [ "$_dc" -eq 1 ] && [ "$_sc" -eq 1 ] || { echo "FAIL: cache missed (d=$_dc s=$_sc)"; exit 1; }
    _web_cache_clear
    echo "OK web DNS/IP cache memoization"
)

# 5) Главное меню: пустой Enter обновляет (не выходит), неверный ввод показывает notice без пересборки, / поиск, q выход
(
    set +u
    source "$ROOT/lib/colors.sh"
    source "$ROOT/lib/utils.sh"
    source "$ROOT/lib/tui_main.sh"
    clear() { :; }; clear_screen() { :; }; show_banner() { :; }; refresh_term_width() { :; }; press_any_key() { :; }
    parameter_search() { echo "[settings] PROXY_PORT Порт прокси"; }
    MTPROXYL_MODE=reanimator; TOOLS_ONLY=true
    _builds=0
    _tui_main_build_status() { _builds=$((_builds + 1)); _MAIN_STATUS_BUF="  STATUS #${_builds}"; }
    _cfile=$(mktemp); trap 'rm -f "$_cfile"' EXIT
    printf '
99
/doctor
q
' > "$_cfile"
    read_choice() {
        local _line
        IFS= read -r _line < "$_cfile" || _line="q"
        sed -i '1d' "$_cfile"
        echo "$_line"
    }
    out=$(show_main_menu)
    grep -q "STATUS #2" <<< "$out" || { echo "FAIL: Enter did not refresh status"; exit 1; }
    ! grep -q "STATUS #3" <<< "$out" || { echo "FAIL: invalid choice or search rebuilt status unnecessarily"; exit 1; }
    grep -q "Неверный выбор: 99" <<< "$out" || { echo "FAIL: invalid choice notice missing"; exit 1; }
    grep -q "MTProxyL Doctor" <<< "$out" || { echo "FAIL: quick search did not find Doctor"; exit 1; }
    echo "OK main menu Enter refresh, cached redraw, / search, q exit"
)

# 6) Отсутствие дубля версии OpenSSL в tui_addons_menu и длина строк tui_nft_menu <= 80
(
    set +u
    source "$ROOT/lib/colors.sh"
    source "$ROOT/lib/utils.sh"
    source "$ROOT/lib/tui_addons.sh"
    source "$ROOT/lib/tui_nft.sh"
    _fake_ssl=$(mktemp); trap 'rm -f "$_fake_ssl"' EXIT
    printf '#!/bin/sh
echo "OpenSSL 3.5.9 1 Jan 2026"
' > "$_fake_ssl"
    chmod +x "$_fake_ssl"
    clear_screen() { :; }; read_choice() { echo "q"; }
    _pq_openssl_bin() { echo "$_fake_ssl"; }
    _pq_openssl_source() { echo "системный OpenSSL 3.5.9"; }
    geoip_installed() { return 0; }
    out=$(tui_addons_menu)
    grep -q "системный OpenSSL 3.5.9" <<< "$out" || { echo "FAIL: missing OpenSSL line"; exit 1; }
    ! grep -q "3.5.9 (3.5.9)" <<< "$out" || { echo "FAIL: duplicate OpenSSL version in tui_addons_menu"; exit 1; }

    load_nft_settings() { :; }; nft_status_summary() { :; }
    zapret2_status() { echo "выкл"; }; nft_status_line() { echo "выкл"; }; meko_opt_status() { echo "выкл"; }
    nft() { return 1; }; nft_default_port() { echo 443; }
    NFT_EXTRA_COUNT=0
    out_nft=$(tui_nft_menu)
    python3 - "$out_nft" << 'PY'
import re, sys
clean = re.sub(r'\x1b\[[0-9;]*[A-Za-z]', '', sys.argv[1])
bad = [(len(l), l) for l in clean.splitlines() if len(l) > 80]
assert not bad, f"Lines > 80 cols in tui_nft_menu: {bad}"
PY
    echo "OK addons OpenSSL single version & tui_nft_menu <= 80 cols"
)

echo "tui_ux: ALL OK"
