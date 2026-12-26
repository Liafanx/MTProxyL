#!/bin/bash
# MTProxyL — подменю: NFT лимитер + iOS фиксы + Smart режим

tui_nft_menu() {
    while true; do
        clear_screen
        draw_header "NFT ЛИМИТЕР И iOS ФИКСЫ"
        echo ""
        load_nft_settings 2>/dev/null

        # Статус
        echo -e "  ${BOLD}Zapret2 fix:${NC} $(zapret2_status)"

        local _zapret_active="false"
        nft list table ip "${ZAPRET2_NFT_TABLE:-MTProtoL}" &>/dev/null 2>&1 && _zapret_active="true"

        echo -e "  ${BOLD}NFT лимитер :$(nft_default_port):${NC} $(nft_status_line)"

        if [ "${IOS_FIX_ENABLED:-false}" = "true" ]; then
            echo -e "  ${BOLD}iOS фикс v1:${NC} $(ios_fix_status_line)"
        fi
        if [ "${IOS2_FIX_ENABLED:-false}" = "true" ]; then
            echo -e "  ${BOLD}iOS фикс v2:${NC} $(ios2_fix_status_line)"
        fi
        echo -e "  ${BOLD}Сет. оптим.:${NC} $(meko_opt_status)"
        echo ""

        # Текущие параметры (скрываем limiter если только zapret2 активен)
        if [ "$_zapret_active" != "true" ] || nft list table inet "${NFT_TABLE:-mtproxyl_limit}" &>/dev/null 2>&1; then
            local _mode_label="$NFT_MODE"
            case "$NFT_MODE" in
                smart_dec2026) _mode_label="Smart Limiter December 2026" ;;
                smart)         _mode_label="Smart By-MEKO (устаревший)" ;;
                classic)       _mode_label="Classic" ;;
            esac
            echo -e "  ${DIM}Режим:   ${BOLD}${_mode_label}${NC}"
            if [ "$NFT_MODE" = "smart_dec2026" ]; then
                echo -e "  ${DIM}Burst:   ${NFT_DEC2026_BURST} SYN → пауза ${NFT_DEC2026_BURST_WINDOW_MS}ms, далее 1 SYN / ${NFT_DEC2026_WINDOW_MS}ms${NC}"
                if [ "${NFT_DEC2026_IDLE_RESET_MID_MS:-0}" -gt 0 ] 2>/dev/null; then
                    echo -e "  ${DIM}Reset:   мягкий ${NFT_DEC2026_BURST_MID} SYN через ${NFT_DEC2026_IDLE_RESET_MID_MS}ms, полный через ${NFT_DEC2026_IDLE_RESET_MS}ms${NC}"
                else
                    echo -e "  ${DIM}Reset:   полный через ${NFT_DEC2026_IDLE_RESET_MS}ms (мягкий выкл)${NC}"
                fi
                local _action_display
                case "${NFT_DEC2026_ACTION:-icmp-host-unreachable}" in
                    icmp-host-unreachable) _action_display="${GREEN}icmp-host-unreachable${NC}" ;;
                    drop)                  _action_display="${YELLOW}drop${NC}" ;;
                    *)                     _action_display="${DIM}reject (tcp reset)${NC}" ;;
                esac
                echo -e "  ${DIM}Action:  ${NC}${_action_display}"
                local _ios_display="${NFT_DEC2026_IOS_MODE:-bypass_mss}"
                [ "$_ios_display" = "bypass_mss" ] && _ios_display="bypass + MSS ${NFT_DEC2026_IOS_MSS:-92}"
                echo -e "  ${DIM}iOS:     ${_ios_display} (detect: ${NFT_DEC2026_IOS_DETECT:-fingerprint})${NC}"
            elif [ "$NFT_MODE" = "smart" ]; then
                if [ "${NFT_IOS_LIMIT_ENABLED:-true}" = "true" ]; then
                    echo -e "  ${DIM}iOS:     ${NFT_IOS_RATE} burst ${NFT_IOS_BURST}${NC}"
                else
                    echo -e "  ${DIM}iOS:     unlimited${NC}"
                fi

                if [ "${NFT_OTHER_LIMIT_ENABLED:-true}" = "true" ]; then
                    echo -e "  ${DIM}Other:   ${NFT_OTHER_RATE} burst ${NFT_OTHER_BURST}${NC}"
                    local _action_display
                    case "${NFT_OTHER_ACTION:-icmp-host-unreachable}" in
                        icmp-host-unreachable) _action_display="${GREEN}icmp-host-unreachable${NC} ${DIM}(рекомендуется)${NC}" ;;
                        drop)                  _action_display="${YELLOW}drop${NC}" ;;
                        *)                     _action_display="${DIM}reject (tcp reset)${NC}" ;;
                    esac
                    echo -e "  ${DIM}Action:  ${NC}${_action_display}"
                else
                    echo -e "  ${DIM}Other:   unlimited${NC}"
                fi

                if [ "${NFT_IOS_DETECT:-fingerprint}" = "ttl" ]; then
                    echo -e "  ${DIM}Detect:  TTL+Length${NC}"
                else
                    echo -e "  ${DIM}Detect:  TCP fingerprint${NC}"
                fi
                echo -e "  ${DIM}Timeout: ${NFT_METER_TIMEOUT}${NC}"
            else
                echo -e "  ${DIM}Rate:    ${NFT_RATE}${NC}"
                echo -e "  ${DIM}Burst:   ${NFT_BURST}${NC}"
                echo -e "  ${DIM}Timeout: ${NFT_METER_TIMEOUT}${NC}"
            fi
            if [ -n "${NFT_SERVER_IP:-}" ]; then
                echo -e "  ${DIM}IP:      ${NFT_SERVER_IP}${NC}"
            else
                echo -e "  ${DIM}IP:      ${DIM}все IP сервера${NC}"
            fi
            if [ "$NFT_EXTRA_COUNT" -gt 0 ]; then
                echo -e "  ${DIM}Доп. правила: ${NFT_EXTRA_COUNT}${NC}"
            fi
        fi
        echo ""

        local -a _m=(back)
        tui_section "Быстрые режимы"
        tui_menu_item _m dec2026 "$GREEN"       "${BOLD}★ Smart Limiter Dec 2026${NC} ${DIM}(nftables — лучше с WEB)${NC}"
        tui_menu_item _m zapret2 "$BRIGHT_CYAN" "${BOLD}Zapret2 MTProto fix${NC}      ${DIM}(v3.1 / v6 / v5 для WEB)${NC}"
        echo ""
        tui_section "NFT лимитер"
        tui_menu_item _m apply    "$GREEN" "Применить NFT правила"
        tui_menu_item _m remove   "$RED"   "Удалить NFT правила"
        tui_menu_item _m presets  "$CYAN"  "Режим лимитера       ${DIM}(Dec 2026 / Classic / Smart By-MEKO)${NC}"
        tui_menu_item _m settings "$CYAN"  "Настройки NFT        ${DIM}(параметры режима / IP)${NC}"
        local _counter_label="Счётчик правил"
        if nft list table ip "${ZAPRET2_NFT_TABLE:-MTProtoL}" &>/dev/null 2>&1; then
            if nft list table inet "${NFT_TABLE:-mtproxyl_limit}" &>/dev/null 2>&1; then
                _counter_label="Счётчики правил: Zapret2 + SYN limiter"
            else
                _counter_label="Счётчик правил Zapret2"
            fi
        elif nft list table inet "${NFT_TABLE:-mtproxyl_limit}" &>/dev/null 2>&1; then
            _counter_label="Счётчик правил SYN limiter"
        fi
        tui_menu_item _m counter    "$CYAN"  "${_counter_label}"
        tui_menu_item _m svc_add    "$GREEN" "Установить службу автозапуска"
        tui_menu_item _m svc_del    "$RED"   "Удалить службу"
        tui_menu_item _m extra_port "$CYAN"  "Добавить порт для текущих правил"
        tui_menu_item _m syn_port   "$CYAN"  "Порт SYN-лимитера    [:$(nft_default_port)]"
        echo ""
        tui_section "Система и совместимость"
        tui_menu_item _m net_opt "$CYAN" "Базовая сетевая оптимизация ${DIM}(BBR, очереди, keepalive)${NC}"
        tui_menu_item _m legacy  "$DIM"  "${DIM}Устаревшие настройки     (Smart By-MEKO, iOS фиксы)${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        declare -F tui_show_notice >/dev/null && tui_show_notice
        local choice _act; choice=$(read_choice "выбор" "0")
        if ! _act=$(tui_menu_action _m "$choice"); then
            declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${choice}"
            continue
        fi

        case "$_act" in
            zapret2) tui_zapret2_menu ;;
            syn_port)
                local _port
                read_line _port "  TCP-порт SYN-лимитера (пусто = авто): "
                if nft_set_param NFT_PORT "$_port" && nft_limiter_in_effect; then
                    if [ "$NFT_ENABLED" = true ]; then install_nft_service; else apply_nft_rules; fi
                fi
                press_any_key ;;
            dec2026)
                enable_smart_dec2026_mode; press_any_key ;;
            apply)
                if ! nft_check_limiter_ports; then press_any_key; continue; fi
                if [ -z "${PROXY_PORT:-}" ]; then
                    log_error "Порт прокси не задан — запустите прокси"
                    press_any_key; continue
                fi
                apply_nft_rules || true
                press_any_key ;;
            remove)
                remove_nft_rules || true; press_any_key ;;
            presets)
                tui_nft_presets ;;
            settings)
                tui_nft_settings ;;
            counter) show_nft_drop_counter || true ;;
            svc_add)
                if ! nft_check_limiter_ports; then press_any_key; continue; fi
                if [ -z "${PROXY_PORT:-}" ]; then
                    log_error "Порт прокси не задан — запустите прокси"
                    press_any_key; continue
                fi
                install_nft_service || true
                press_any_key ;;
            svc_del)
                remove_nft_service || true; press_any_key ;;
            extra_port)
                if ! nft_check_limiter_ports; then press_any_key; continue; fi
                tui_nft_extra_menu ;;
            net_opt) tui_meko_opt_menu ;;
            legacy)  tui_nft_legacy_menu ;;
            back)    return ;;
        esac
    done
}

# ── Пресеты ───────────────────────────────────────────────────
tui_nft_presets() {
    clear_screen
    draw_header "РЕЖИМ ЛИМИТЕРА"
    echo ""
    echo -e "  ${BOLD}Выберите режим ограничения:${NC}"; echo ""
    echo -e "  ${BRIGHT_GREEN}[1]${NC} ${BOLD}★ Smart Limiter December 2026${NC}"
    echo -e "      ${DIM}Чистый nftables (6-set state machine): burst 3 → 7.1с → 1 SYN / 6.1с,${NC}"
    echo -e "      ${DIM}ступенчатый сброс 32с/66с, iOS bypass+MSS 92. Нормально работает только с WEB.${NC}"
    echo ""
    echo -e "  ${RED}[2]${NC} Classic — 1/second burst 1"
    echo -e "      ${DIM}Каждый IP — не более 1 SYN/сек. DROP при превышении.${NC}"
    echo ""
    echo -e "  ${DIM}[3]${NC} Smart By-MEKO ${DIM}(устаревший — iOS/Android + REJECT)${NC}"
    echo -e "      ${DIM}Простой rate/burst лимитер для обратной совместимости.${NC}"
    echo ""
    echo -e "  ${DIM}[4]${NC} Свой вариант (Classic)"
    echo -e "  ${DIM}[0]${NC} Назад"
    echo ""
    local choice; choice=$(read_choice "выбор" "0")

    case "$choice" in
        1) enable_smart_dec2026_mode; press_any_key; return ;;
        2) apply_nft_preset classic ;;
        3) enable_smart_mode; press_any_key; return ;;
        4)
            echo -en "  ${BOLD}Rate (напр. 1/second, 2/second) [${NFT_RATE}]:${NC} "
            local r; read_line r; [ -n "$r" ] && NFT_RATE="$r"
            echo -en "  ${BOLD}Burst [${NFT_BURST}]:${NC} "
            local b; read_line b; [[ "$b" =~ ^[0-9]+$ ]] && NFT_BURST="$b"
            NFT_MODE="classic"
            save_nft_settings
            log_success "Свой вариант: rate=$NFT_RATE burst=$NFT_BURST"
            ;;
        0|"") return ;;
    esac

    if [ "$choice" != "0" ] && [ -n "$choice" ] && [ "$choice" != "s" ] && [ "$choice" != "S" ]; then
        echo ""
        local yn; read_line yn "  ${BOLD}Применить NFT правила сейчас? [Y/n]:${NC} "
        if [[ ! "$yn" =~ ^[nN] ]]; then
            apply_nft_rules || true
            [ "${NFT_ENABLED:-false}" = "true" ] && install_nft_service || true
        fi
    fi
    press_any_key
}

# ── Настройки NFT ─────────────────────────────────────────────
tui_nft_settings() {
    if [ "$NFT_MODE" = "smart_dec2026" ]; then
        tui_nft_dec2026_settings_menu
        return
    fi
    if [ "$NFT_MODE" = "smart" ]; then
        tui_nft_smart_settings_menu
        return
    fi

    clear_screen
    draw_header "НАСТРОЙКИ NFT"
    echo ""

    echo -e "  ${BOLD}Режим:${NC}   Classic"
    echo -e "  ${BOLD}Rate:${NC}    ${NFT_RATE}"
    echo -e "  ${BOLD}Burst:${NC}   ${NFT_BURST}"
    echo -e "  ${BOLD}Timeout:${NC} ${NFT_METER_TIMEOUT}"
    echo -e "  ${BOLD}IP:${NC}      ${NFT_SERVER_IP:-${DIM}все IP сервера${NC}}"
    echo ""
    tui_section "Параметры"
    echo -e "  ${CYAN}[1]${NC}  Изменить Rate            ${DIM}(${NFT_RATE})${NC}"
    echo -e "  ${CYAN}[2]${NC}  Изменить Burst           ${DIM}(${NFT_BURST})${NC}"
    echo -e "  ${CYAN}[3]${NC}  Изменить Timeout         ${DIM}(${NFT_METER_TIMEOUT})${NC}"
    echo -e "  ${CYAN}[4]${NC}  IP привязка              ${DIM}(изменить / убрать)${NC}"
    echo -e "  ${GREEN}[5]${NC}  Переключить на Smart Limiter December 2026"
    echo ""
    echo -e "  ${DIM}[0]${NC}  Назад"
    echo ""

    local choice; choice=$(read_choice "выбор" "0")
    case "$choice" in
        1)
            local r; read_line r "  ${BOLD}Новый Rate (напр. 1/second, 2/second) [${NFT_RATE}]:${NC} "
            if [ -n "$r" ]; then
                NFT_RATE="$r"
                save_nft_settings
                log_success "Rate: ${NFT_RATE}"
                prompt_apply_nft_rules
            fi
            ;;
        2)
            local b; read_line b "  ${BOLD}Новый Burst [${NFT_BURST}]:${NC} "
            if [[ "$b" =~ ^[0-9]+$ ]]; then
                NFT_BURST="$b"
                save_nft_settings
                log_success "Burst: ${NFT_BURST}"
                prompt_apply_nft_rules
            elif [ -n "$b" ]; then
                log_error "Burst должен быть числом"
            fi
            ;;
        3)
            local t; read_line t "  ${BOLD}Новый Timeout (напр. 30s, 60s, 120s) [${NFT_METER_TIMEOUT}]:${NC} "
            if [ -n "$t" ]; then
                NFT_METER_TIMEOUT="$t"
                save_nft_settings
                log_success "Timeout: ${NFT_METER_TIMEOUT}"
                prompt_apply_nft_rules
            fi
            ;;
        4)
            tui_nft_ip_settings
            ;;
        5)
            enable_smart_dec2026_mode
            ;;
        0|"")
            return
            ;;
    esac

    press_any_key
}

# ── Настройки Smart Limiter December 2026 ────────────────────
tui_nft_dec2026_settings_menu() {
    while true; do
        clear_screen
        draw_header "НАСТРОЙКИ SMART LIMITER DECEMBER 2026"
        echo ""
        load_nft_settings 2>/dev/null

        echo -e "  ${BOLD}Текущие параметры:${NC}"
        echo -e "    Action:           ${NFT_DEC2026_ACTION}"
        echo -e "    Burst:            ${NFT_DEC2026_BURST} SYN (пауза ${NFT_DEC2026_BURST_WINDOW_MS}ms)"
        echo -e "    Window (paced):   ${NFT_DEC2026_WINDOW_MS}ms"
        echo -e "    Mid-reset:        ${NFT_DEC2026_IDLE_RESET_MID_MS}ms → burst_mid=${NFT_DEC2026_BURST_MID}"
        echo -e "    Full idle reset:  ${NFT_DEC2026_IDLE_RESET_MS}ms"
        echo -e "    iOS:              ${NFT_DEC2026_IOS_MODE} (MSS=${NFT_DEC2026_IOS_MSS}, detect=${NFT_DEC2026_IOS_DETECT})"
        echo -e "    IP:               ${NFT_SERVER_IP:-${DIM}все IP сервера${NC}}"
        echo ""

        tui_section "Лимитер (6-set state machine)"
        echo -e "  ${CYAN}[1]${NC}  Действие при превышении  ${DIM}(${NFT_DEC2026_ACTION})${NC}"
        echo -e "  ${CYAN}[2]${NC}  Первичный burst          ${DIM}(${NFT_DEC2026_BURST}, 1..5)${NC}"
        echo -e "  ${CYAN}[3]${NC}  Окно после burst         ${DIM}(${NFT_DEC2026_BURST_WINDOW_MS} мс)${NC}"
        echo -e "  ${CYAN}[4]${NC}  Установившееся окно      ${DIM}(${NFT_DEC2026_WINDOW_MS} мс)${NC}"
        echo -e "  ${CYAN}[5]${NC}  Пауза мягкого сброса     ${DIM}(${NFT_DEC2026_IDLE_RESET_MID_MS} мс, 0 — выкл)${NC}"
        echo -e "  ${CYAN}[6]${NC}  Всплеск после сброса     ${DIM}(${NFT_DEC2026_BURST_MID}, 1..4)${NC}"
        echo -e "  ${CYAN}[7]${NC}  Полный сброс состояния   ${DIM}(${NFT_DEC2026_IDLE_RESET_MS} мс)${NC}"
        echo ""
        tui_section "iOS и общие параметры"
        echo -e "  ${CYAN}[8]${NC}  Режим iOS                ${DIM}(${NFT_DEC2026_IOS_MODE})${NC}"
        echo -e "  ${CYAN}[9]${NC}  MSS для iOS              ${DIM}(${NFT_DEC2026_IOS_MSS} байт)${NC}"
        echo -e "  ${CYAN}[10]${NC} Метод определения iOS    ${DIM}(${NFT_DEC2026_IOS_DETECT})${NC}"
        echo -e "  ${CYAN}[11]${NC} IP привязка              ${DIM}(изменить / убрать)${NC}"
        echo -e "  ${YELLOW}[12]${NC} Сбросить параметры к дефолтным"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""

        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1)
                echo ""
                echo -e "  ${BOLD}Действие при превышении:${NC}"
                echo -e "  ${GREEN}[1]${NC} icmp-host-unreachable ${DIM}(рекомендуется)${NC}"
                echo -e "  ${CYAN}[2]${NC} reject ${DIM}(tcp reset)${NC}"
                echo -e "  ${YELLOW}[3]${NC} drop"
                echo ""
                local _ac; _ac=$(read_choice "выбор" "1")
                case "$_ac" in
                    2) NFT_DEC2026_ACTION="reject" ;;
                    3) NFT_DEC2026_ACTION="drop" ;;
                    *) NFT_DEC2026_ACTION="icmp-host-unreachable" ;;
                esac
                save_nft_settings
                log_success "Action: ${NFT_DEC2026_ACTION}"
                prompt_apply_nft_rules
                press_any_key ;;
            2)
                local _v _old="$NFT_DEC2026_BURST"
                read_line _v "  ${BOLD}Первичный burst (1..5) [${NFT_DEC2026_BURST}]:${NC} "
                if [ -n "$_v" ]; then
                    NFT_DEC2026_BURST="$_v"
                    if nft_dec2026_validate; then
                        save_nft_settings; log_success "Burst: ${_v}"; prompt_apply_nft_rules
                    else
                        NFT_DEC2026_BURST="$_old"
                        log_error "Недопустимо (нужно 1..5, и при mid-reset > 0 и burst > 1: burst_mid < burst)"
                    fi
                fi
                press_any_key ;;
            3)
                local _v _old="$NFT_DEC2026_BURST_WINDOW_MS"
                read_line _v "  ${BOLD}Окно после burst, мс (1000..60000) [${NFT_DEC2026_BURST_WINDOW_MS}]:${NC} "
                if [ -n "$_v" ]; then
                    NFT_DEC2026_BURST_WINDOW_MS="$_v"
                    if nft_dec2026_validate; then
                        save_nft_settings; log_success "Burst window: ${_v}ms"; prompt_apply_nft_rules
                    else
                        NFT_DEC2026_BURST_WINDOW_MS="$_old"
                        log_error "Недопустимое значение (1000..60000)"
                    fi
                fi
                press_any_key ;;
            4)
                local _v _old="$NFT_DEC2026_WINDOW_MS"
                read_line _v "  ${BOLD}Установившееся окно, мс (1000..60000) [${NFT_DEC2026_WINDOW_MS}]:${NC} "
                if [ -n "$_v" ]; then
                    NFT_DEC2026_WINDOW_MS="$_v"
                    if nft_dec2026_validate; then
                        save_nft_settings; log_success "Window: ${_v}ms"; prompt_apply_nft_rules
                    else
                        NFT_DEC2026_WINDOW_MS="$_old"
                        log_error "Недопустимое значение (1000..60000)"
                    fi
                fi
                press_any_key ;;
            5)
                local _v _old="$NFT_DEC2026_IDLE_RESET_MID_MS"
                read_line _v "  ${BOLD}Пауза мягкого сброса, мс (0 — выкл, до ${NFT_DEC2026_IDLE_RESET_MS}) [${NFT_DEC2026_IDLE_RESET_MID_MS}]:${NC} "
                if [ -n "$_v" ]; then
                    NFT_DEC2026_IDLE_RESET_MID_MS="$_v"
                    if nft_dec2026_validate; then
                        save_nft_settings; log_success "Idle reset mid: ${_v}ms"; prompt_apply_nft_rules
                    else
                        NFT_DEC2026_IDLE_RESET_MID_MS="$_old"
                        log_error "Недопустимо (0..300000 и строго меньше idle_reset=${NFT_DEC2026_IDLE_RESET_MS})"
                    fi
                fi
                press_any_key ;;
            6)
                local _v _old="$NFT_DEC2026_BURST_MID"
                read_line _v "  ${BOLD}Всплеск после мягкого сброса (1..4, < burst=${NFT_DEC2026_BURST}) [${NFT_DEC2026_BURST_MID}]:${NC} "
                if [ -n "$_v" ]; then
                    NFT_DEC2026_BURST_MID="$_v"
                    if nft_dec2026_validate; then
                        save_nft_settings; log_success "Burst mid: ${_v}"; prompt_apply_nft_rules
                    else
                        NFT_DEC2026_BURST_MID="$_old"
                        log_error "Недопустимо (1..4 и строго меньше burst=${NFT_DEC2026_BURST} при активном mid-reset)"
                    fi
                fi
                press_any_key ;;
            7)
                local _v _old="$NFT_DEC2026_IDLE_RESET_MS"
                read_line _v "  ${BOLD}Полный сброс, мс (5000..600000, > mid=${NFT_DEC2026_IDLE_RESET_MID_MS}) [${NFT_DEC2026_IDLE_RESET_MS}]:${NC} "
                if [ -n "$_v" ]; then
                    NFT_DEC2026_IDLE_RESET_MS="$_v"
                    if nft_dec2026_validate; then
                        save_nft_settings; log_success "Idle reset: ${_v}ms"; prompt_apply_nft_rules
                    else
                        NFT_DEC2026_IDLE_RESET_MS="$_old"
                        log_error "Недопустимо (5000..600000 и строго больше idle_reset_mid=${NFT_DEC2026_IDLE_RESET_MID_MS})"
                    fi
                fi
                press_any_key ;;
            8)
                echo ""
                echo -e "  ${BOLD}Режим обработки iOS:${NC}"
                echo -e "  ${GREEN}[1]${NC} bypass_mss ${DIM}(мимо лимитера + MSS=${NFT_DEC2026_IOS_MSS}, рекомендуется)${NC}"
                echo -e "  ${CYAN}[2]${NC} bypass     ${DIM}(мимо лимитера без MSS)${NC}"
                echo -e "  ${YELLOW}[3]${NC} limit      ${DIM}(лимитировать iOS наравне со всеми)${NC}"
                echo ""
                local _im; _im=$(read_choice "выбор" "1")
                case "$_im" in
                    2) NFT_DEC2026_IOS_MODE="bypass" ;;
                    3) NFT_DEC2026_IOS_MODE="limit" ;;
                    *) NFT_DEC2026_IOS_MODE="bypass_mss" ;;
                esac
                save_nft_settings
                log_success "iOS mode: ${NFT_DEC2026_IOS_MODE}"
                prompt_apply_nft_rules
                press_any_key ;;
            9)
                local _v _old="$NFT_DEC2026_IOS_MSS"
                read_line _v "  ${BOLD}MSS для iOS, байт (64..1460) [${NFT_DEC2026_IOS_MSS}]:${NC} "
                if [ -n "$_v" ]; then
                    NFT_DEC2026_IOS_MSS="$_v"
                    if nft_dec2026_validate; then
                        save_nft_settings; log_success "iOS MSS: ${_v}"; prompt_apply_nft_rules
                    else
                        NFT_DEC2026_IOS_MSS="$_old"
                        log_error "Недопустимое значение (64..1460)"
                    fi
                fi
                press_any_key ;;
            10)
                echo ""
                echo -e "  ${BOLD}Метод определения iOS:${NC}"
                echo -e "  ${GREEN}[1]${NC} TCP fingerprint ${DIM}(рекомендуется)${NC}"
                echo -e "  ${YELLOW}[2]${NC} TTL + Length"
                echo ""
                local _dm; _dm=$(read_choice "выбор" "1")
                case "$_dm" in
                    2) NFT_DEC2026_IOS_DETECT="ttl" ;;
                    *) NFT_DEC2026_IOS_DETECT="fingerprint" ;;
                esac
                save_nft_settings
                log_success "iOS detect: ${NFT_DEC2026_IOS_DETECT}"
                prompt_apply_nft_rules
                press_any_key ;;
            11) tui_nft_ip_settings ;;
            12)
                local _yn; read_line _yn "  ${BOLD}Сбросить все параметры Smart Limiter December 2026 к дефолтным? [Y/n]:${NC} "
                if [[ ! "$_yn" =~ ^[nN] ]]; then
                    apply_nft_preset smart_dec2026
                    prompt_apply_nft_rules
                fi
                press_any_key ;;
            0|"") return ;;
        esac
    done
}

# ── Настройки Smart By-MEKO ───────────────────────────────────
tui_nft_smart_settings_menu() {
    while true; do
        clear_screen
        draw_header "НАСТРОЙКИ SMART BY-MEKO"
        echo ""

        local _detect_display
        if [ "${NFT_IOS_DETECT:-fingerprint}" = "ttl" ]; then
            _detect_display="${YELLOW}TTL+Length${NC} ${DIM}(устаревший режим)${NC}"
        else
            _detect_display="${GREEN}TCP fingerprint${NC} ${DIM}(рекомендуется)${NC}"
        fi

        echo -e "  ${BOLD}Текущие параметры:${NC}"
        if [ "${NFT_IOS_LIMIT_ENABLED:-true}" = "true" ]; then
            echo -e "    iOS лимит:    ${GREEN}включён${NC} — ${NFT_IOS_RATE} burst ${NFT_IOS_BURST}"
        else
            echo -e "    iOS лимит:    ${YELLOW}отключён${NC} ${DIM}(безусловный ACCEPT)${NC}"
        fi

        if [ "${NFT_OTHER_LIMIT_ENABLED:-true}" = "true" ]; then
            echo -e "    Other лимит:  ${GREEN}включён${NC} — ${NFT_OTHER_RATE} burst ${NFT_OTHER_BURST}"
            echo -e "    Other Action: ${NFT_OTHER_ACTION:-icmp-host-unreachable}"
        else
            echo -e "    Other лимит:  ${YELLOW}отключён${NC} ${DIM}(безусловный ACCEPT)${NC}"
        fi

        echo -e "    Timeout:      ${NFT_METER_TIMEOUT}"
        echo -e "    iOS detect:   ${_detect_display}"
        echo -e "    IP:           ${NFT_SERVER_IP:-${DIM}все IP сервера${NC}}"
        echo ""

        tui_section "iOS"
        echo -e "  ${CYAN}[1]${NC}  iOS Rate                 ${DIM}(${NFT_IOS_RATE})${NC}"
        echo -e "  ${CYAN}[2]${NC}  iOS Burst                ${DIM}(${NFT_IOS_BURST})${NC}"
        echo -e "  ${CYAN}[3]${NC}  Вкл / выкл лимит iOS"
        echo ""
        tui_section "Other (Android / Desktop)"
        echo -e "  ${CYAN}[4]${NC}  Other Rate               ${DIM}(${NFT_OTHER_RATE})${NC}"
        echo -e "  ${CYAN}[5]${NC}  Other Burst              ${DIM}(${NFT_OTHER_BURST})${NC}"
        echo -e "  ${CYAN}[6]${NC}  Other Action             ${DIM}(${NFT_OTHER_ACTION:-icmp-host-unreachable})${NC}"
        echo -e "  ${CYAN}[7]${NC}  Вкл / выкл лимит Other"
        echo ""
        tui_section "Общие параметры"
        echo -e "  ${CYAN}[8]${NC}  Timeout                  ${DIM}(${NFT_METER_TIMEOUT})${NC}"
        echo -e "  ${CYAN}[9]${NC}  Метод идентификации iOS"
        echo -e "  ${CYAN}[10]${NC} IP привязка              ${DIM}(изменить / убрать)${NC}"
        echo -e "  ${YELLOW}[11]${NC} Переключить на Classic режим"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""

        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1)
                if [ "${NFT_IOS_LIMIT_ENABLED:-true}" != "true" ]; then
                    log_warn "Лимит iOS отключён — сначала включите его"
                else
                    local v; read_line v "  ${BOLD}iOS Rate [${NFT_IOS_RATE}]:${NC} "
                    [ -n "$v" ] && { NFT_IOS_RATE="$v"; save_nft_settings; log_success "iOS Rate: ${v}"; prompt_apply_nft_rules; }
                fi
                press_any_key ;;
            2)
                if [ "${NFT_IOS_LIMIT_ENABLED:-true}" != "true" ]; then
                    log_warn "Лимит iOS отключён — сначала включите его"
                else
                    local v; read_line v "  ${BOLD}iOS Burst [${NFT_IOS_BURST}]:${NC} "
                    [[ "$v" =~ ^[0-9]+$ ]] && { NFT_IOS_BURST="$v"; save_nft_settings; log_success "iOS Burst: ${v}"; prompt_apply_nft_rules; }
                fi
                press_any_key ;;
            3)
                if [ "${NFT_IOS_LIMIT_ENABLED:-true}" = "true" ]; then
                    local yn; read_line yn "  ${BOLD}Отключить лимит iOS? [y/N]:${NC} "
                    if [[ "$yn" =~ ^[yY] ]]; then
                        NFT_IOS_LIMIT_ENABLED="false"
                        save_nft_settings
                        log_success "Лимит iOS отключён"
                        prompt_apply_nft_rules
                    fi
                else
                    NFT_IOS_LIMIT_ENABLED="true"
                    save_nft_settings
                    log_success "Лимит iOS включён"
                    prompt_apply_nft_rules
                fi
                press_any_key ;;
            4)
                if [ "${NFT_OTHER_LIMIT_ENABLED:-true}" != "true" ]; then
                    log_warn "Лимит Other отключён — сначала включите его"
                else
                    local v; read_line v "  ${BOLD}Other Rate [${NFT_OTHER_RATE}]:${NC} "
                    [ -n "$v" ] && { NFT_OTHER_RATE="$v"; save_nft_settings; log_success "Other Rate: ${v}"; prompt_apply_nft_rules; }
                fi
                press_any_key ;;
            5)
                if [ "${NFT_OTHER_LIMIT_ENABLED:-true}" != "true" ]; then
                    log_warn "Лимит Other отключён — сначала включите его"
                else
                    local v; read_line v "  ${BOLD}Other Burst [${NFT_OTHER_BURST}]:${NC} "
                    [[ "$v" =~ ^[0-9]+$ ]] && { NFT_OTHER_BURST="$v"; save_nft_settings; log_success "Other Burst: ${v}"; prompt_apply_nft_rules; }
                fi
                press_any_key ;;
            6) tui_nft_other_action_menu ;;
            7)
                if [ "${NFT_OTHER_LIMIT_ENABLED:-true}" = "true" ]; then
                    local yn; read_line yn "  ${BOLD}Отключить лимит Other? [y/N]:${NC} "
                    if [[ "$yn" =~ ^[yY] ]]; then
                        NFT_OTHER_LIMIT_ENABLED="false"
                        save_nft_settings
                        log_success "Лимит Other отключён"
                        prompt_apply_nft_rules
                    fi
                else
                    NFT_OTHER_LIMIT_ENABLED="true"
                    save_nft_settings
                    log_success "Лимит Other включён"
                    prompt_apply_nft_rules
                fi
                press_any_key ;;
            8)
                local v; read_line v "  ${BOLD}Timeout [${NFT_METER_TIMEOUT}]:${NC} "
                [ -n "$v" ] && { NFT_METER_TIMEOUT="$v"; save_nft_settings; log_success "Timeout: ${v}"; prompt_apply_nft_rules; }
                press_any_key ;;
            9)
                echo ""
                echo -e "  ${BOLD}Метод идентификации iOS:${NC}"
                echo -e "  ${GREEN}[1]${NC} TCP fingerprint ${DIM}(рекомендуется)${NC}"
                echo -e "  ${YELLOW}[2]${NC} TTL + Length ${DIM}(старое поведение MTProxyL)${NC}"
                echo ""
                local dm; dm=$(read_choice "выбор" "1")
                case "$dm" in
                    2) NFT_IOS_DETECT="ttl"; save_nft_settings; log_success "iOS detect: TTL+Length"; prompt_apply_nft_rules ;;
                    *) NFT_IOS_DETECT="fingerprint"; save_nft_settings; log_success "iOS detect: TCP fingerprint"; prompt_apply_nft_rules ;;
                esac
                press_any_key ;;
            10) tui_nft_ip_settings ;;
            11)
                NFT_MODE="classic"
                save_nft_settings
                log_success "Переключено на Classic"
                prompt_apply_nft_rules
                press_any_key ;;
            0|"") return ;;
        esac
    done
}

# ── Настройки IP привязки ─────────────────────────────────────
tui_nft_ip_settings() {
    clear_screen
    draw_header "IP ПРИВЯЗКА NFT"
    echo ""
    echo -e "  ${BOLD}Текущий IP:${NC} ${NFT_SERVER_IP:-${DIM}отключена (все IP сервера)${NC}}"
    echo ""
    echo -e "  ${DIM}Если указан IP — правило будет работать только для трафика${NC}"
    echo -e "  ${DIM}на этот адрес и порт. Если не указывать — для всех IP сервера.${NC}"
    echo -e "  ${DIM}Счётчик по адресу клиента общий: два IP не удваивают квоту.${NC}"
    echo ""
    echo -e "  ${DIM}Enter  — оставить текущее значение${NC}"
    echo -e "  ${DIM}none   — убрать привязку к IP${NC}"
    echo -e "  ${DIM}auto   — автоопределить публичный IPv4${NC}"
    echo -e "  ${DIM}server — адреса прокси из SERVER_IPS (сейчас: $(server_ips | paste -sd, - | sed 's/^$/не заданы/'))${NC}"
    echo -e "  ${DIM}или введите IPv4 вручную, несколько — через запятую${NC}"
    echo ""

    while true; do
        local _val; read_line _val "  ${BOLD}IPv4 [${NFT_SERVER_IP:-none}]:${NC} "

        [ -z "$_val" ] && break

        case "$_val" in
            none|NONE|clear|CLEAR|-)
                NFT_SERVER_IP=""
                save_nft_settings
                log_success "IP привязка отключена"
                prompt_apply_nft_rules
                break ;;
            auto|AUTO)
                log_info "Определение публичного IP..."
                # Спрашиваем сеть, а не настройки: в CUSTOM_IP бывает домен.
                local _detected_ip; _detected_ip=$(CUSTOM_IP="" get_public_ip)
                if [ -n "$_detected_ip" ] && validate_ip_literal "$_detected_ip"; then
                    NFT_SERVER_IP="$_detected_ip"
                    save_nft_settings
                    log_success "IP определён: ${NFT_SERVER_IP}"
                    prompt_apply_nft_rules
                    break
                else
                    log_error "Не удалось определить корректный IPv4"
                fi ;;
            *)
                if _validate_nft_addr_list "$_val" >/dev/null; then
                    NFT_SERVER_IP="${_val//[\{\} ]/}"
                    save_nft_settings
                    log_success "IP установлен: ${NFT_SERVER_IP}"
                    prompt_apply_nft_rules
                    break
                else
                    log_error "Некорректный адрес. Введите IPv4 или список через запятую, server, Enter, none, clear, - или auto"
                fi ;;
        esac
    done
    press_any_key
}

# ── Дополнительные правила ────────────────────────────────────
tui_nft_extra_menu() {
    while true; do
        clear_screen
        draw_header "ДОПОЛНИТЕЛЬНЫЕ ПРАВИЛА"
        echo ""

        if [ "$NFT_EXTRA_COUNT" -eq 0 ]; then
            echo -e "  ${DIM}Нет дополнительных правил${NC}"
        else
            printf "  ${BOLD}%-4s %-8s %-18s %-12s %-8s${NC}\n" "#" "ПОРТ" "IP" "RATE" "BURST"
            echo -e "  ${DIM}$(_repeat '─' 56)${NC}"
            local _i
            for _i in $(seq 1 "$NFT_EXTRA_COUNT"); do
                printf "  %-4s %-8s %-18s %-12s %-8s\n" \
                    "$_i" \
                    "${NFT_EXTRA_PORT[$_i]:-?}" \
                    "${NFT_EXTRA_IP[$_i]:-все}" \
                    "${NFT_EXTRA_RATE[$_i]:-?}" \
                    "${NFT_EXTRA_BURST[$_i]:-?}"
            done
        fi

        echo ""
        tui_section "Управление"
        echo -e "  ${GREEN}[1]${NC}  Добавить правило"
        echo -e "  ${RED}[2]${NC}  Удалить правило"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")

        case "$choice" in
            1)
                echo ""
                if [ "$NFT_MODE" = "smart" ]; then
                    echo -e "  ${YELLOW}Smart режим активен.${NC}"
                    echo -e "  ${DIM}Доп. правило унаследует Other Action: ${NFT_OTHER_ACTION:-icmp-host-unreachable}${NC}"
                    echo ""
                fi
                local _p=""
                read_line _p "  ${BOLD}Порт:${NC} "
                if ! [[ "$_p" =~ ^[0-9]+$ ]] || [ "$_p" -lt 1 ] || [ "$_p" -gt 65535 ]; then
                    log_error "Некорректный порт"
                    press_any_key; continue
                fi
                local _eip=""
                read_line _eip "  ${BOLD}IP (пусто = все):${NC} "
                if [ -n "$_eip" ] && ! validate_ip_literal "$_eip"; then
                    log_error "Некорректный IPv4"
                    press_any_key; continue
                fi
                local _r=""
                read_line _r "  ${BOLD}Rate [1/second]:${NC} "
                [ -z "$_r" ] && _r="1/second"
                local _b=""
                read_line _b "  ${BOLD}Burst [1]:${NC} "
                [ -z "$_b" ] && _b="1"
                nft_extra_add "$_p" "$_eip" "$_r" "$_b"
                local _add_rc=$?
                if [ "$_add_rc" -eq 0 ]; then
                    echo ""
                    echo -en "  ${BOLD}Применить правила сейчас? [Y/n]:${NC} "
                    local _yn=""
                    read_line _yn
                    if [[ ! "$_yn" =~ ^[nN] ]]; then
                        apply_nft_rules || true
                        [ "${NFT_ENABLED:-false}" = "true" ] && install_nft_service || true
                    fi
                fi
                press_any_key ;;
            2)
                [ "$NFT_EXTRA_COUNT" -eq 0 ] && { log_info "Нет правил для удаления"; press_any_key; continue; }
                local _idx; read_line _idx "  ${BOLD}Номер правила для удаления:${NC} "
                nft_extra_remove "$_idx" || true
                echo ""
                local _yn; read_line _yn "  ${BOLD}Применить правила заново? [Y/n]:${NC} "
                if [[ ! "$_yn" =~ ^[nN] ]]; then
                    apply_nft_rules || true
                    [ "${NFT_ENABLED:-false}" = "true" ] && install_nft_service || true
                fi
                press_any_key ;;
            0|"") return ;;
        esac
    done
}

# ── Other Action меню (Smart режим) ──────────────────────────
tui_nft_other_action_menu() {
    clear_screen
    draw_header "OTHER ACTION — SMART РЕЖИМ"
    echo ""
    echo -e "  ${BOLD}Действие для non-iOS устройств (Android / Desktop / macOS):${NC}"
    echo ""
    echo -e "  ${GREEN}[1]${NC} ${BOLD}icmp-host-unreachable${NC} ${DIM}(рекомендуется)${NC}"
    echo -e "      ${DIM}Сервер притворяется недоступным узлом сети.${NC}"
    echo -e "      ${DIM}Telegram мгновенно понимает: «этот путь закрыт» —${NC}"
    echo -e "      ${DIM}и сразу переключается на основное соединение.${NC}"
    echo -e "      ${DIM}Медиа начинает отправляться без задержек.${NC}"
    echo ""
    echo -e "  ${CYAN}[2]${NC} reject (tcp reset) ${DIM}(оригинал By-MEKO)${NC}"
    echo -e "      ${DIM}Жёсткий TCP сброс. Быстрый reconnect,${NC}"
    echo -e "      ${DIM}но небольшая задержка при старте отправки медиа.${NC}"
    echo ""
    echo -e "  ${YELLOW}[3]${NC} drop ${DIM}(не рекомендуется)${NC}"
    echo -e "      ${DIM}Тихое уничтожение пакета. Telegram ждёт таймаута —${NC}"
    echo -e "      ${DIM}отправка медиа может полностью зависать.${NC}"
    echo ""
    echo -e "  ${BOLD}Текущее:${NC} ${NFT_OTHER_ACTION:-icmp-host-unreachable}"
    echo ""
    echo -e "  ${DIM}[0]${NC}  Назад без изменений"
    echo ""
    local choice; choice=$(read_choice "выбор" "0")
    case "$choice" in
        1) NFT_OTHER_ACTION="icmp-host-unreachable" ;;
        2) NFT_OTHER_ACTION="reject" ;;
        3) NFT_OTHER_ACTION="drop" ;;
        0|"") return ;;
        *) log_error "Некорректный выбор"; press_any_key; return ;;
    esac
    save_nft_settings
    log_success "Other Action: ${NFT_OTHER_ACTION}"
    prompt_apply_nft_rules
    press_any_key
}

# ── Базовая сетевая оптимизация — меню ────────────────────────
tui_meko_opt_menu() {
    while true; do
        clear_screen
        draw_header "БАЗОВАЯ СЕТЕВАЯ ОПТИМИЗАЦИЯ"
        echo ""
        echo -e "  Статус: $(meko_opt_status)"
        echo ""

        if [ -n "$MEKO_ORIG_KEEPALIVE_TIME" ]; then
            echo -e "  ${DIM}Значения до применения:${NC}"
            echo -e "    keepalive: ${MEKO_ORIG_KEEPALIVE_TIME}s / ${MEKO_ORIG_KEEPALIVE_INTVL}s × ${MEKO_ORIG_KEEPALIVE_PROBES}"
            echo -e "    congestion: ${MEKO_ORIG_TCP_CONGESTION:-cubic}  qdisc: ${MEKO_ORIG_DEFAULT_QDISC:-pfifo_fast}"
            echo ""
        fi

        tui_section "Управление"
        echo -e "  ${GREEN}[1]${NC}  Применить / обновить"
        echo -e "  ${YELLOW}[2]${NC}  Откатить"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) meko_opt_apply; press_any_key ;;
            2) meko_opt_remove; press_any_key ;;
            0|"") return ;;
        esac
    done
}

# ── iOS Fix v1 меню ───────────────────────────────────────────
tui_ios1_menu() {
    while true; do
        clear_screen
        draw_header "iOS FIX v1 — TCP KEEPALIVE"
        echo ""
        echo -e "  Статус: $(ios_fix_status_line)"; echo ""

        local _t _i _p
        _t=$(sysctl -n net.ipv4.tcp_keepalive_time 2>/dev/null)
        _i=$(sysctl -n net.ipv4.tcp_keepalive_intvl 2>/dev/null)
        _p=$(sysctl -n net.ipv4.tcp_keepalive_probes 2>/dev/null)
        local _detect=$(( ${_t:-7200} + ${_i:-75} * ${_p:-9} ))

        echo -e "  ${BOLD}Значения ядра:${NC}"
        echo -e "    tcp_keepalive_time   = ${_t:-?}  ${DIM}(дефолт: 7200, фикс: ${IOS_KA_TIME})${NC}"
        echo -e "    tcp_keepalive_intvl  = ${_i:-?}  ${DIM}(дефолт: 75,   фикс: ${IOS_KA_INTVL})${NC}"
        echo -e "    tcp_keepalive_probes = ${_p:-?}  ${DIM}(дефолт: 9,    фикс: ${IOS_KA_PROBES})${NC}"
        echo -e "    ${DIM}Время обнаружения мёртвого коннекта: ~${_detect} сек${NC}"

        if [ -n "$IOS_ORIG_TIME" ]; then
            echo ""
            echo -e "  ${DIM}Значения до установки фикса: time=${IOS_ORIG_TIME} intvl=${IOS_ORIG_INTVL} probes=${IOS_ORIG_PROBES}${NC}"
        fi

        echo ""
        tui_section "Управление и параметры"
        echo -e "  ${GREEN}[1]${NC}  Применить / обновить фикс"
        echo -e "  ${YELLOW}[2]${NC}  Откатить фикс"
        echo -e "  ${CYAN}[3]${NC}  Изменить keepalive_time   ${DIM}(${IOS_KA_TIME})${NC}"
        echo -e "  ${CYAN}[4]${NC}  Изменить keepalive_intvl  ${DIM}(${IOS_KA_INTVL})${NC}"
        echo -e "  ${CYAN}[5]${NC}  Изменить keepalive_probes ${DIM}(${IOS_KA_PROBES})${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")

        case "$choice" in
            1) ios_fix_apply; press_any_key ;;
            2) ios_fix_remove; press_any_key ;;
            3)
                local _v; read_line _v "  ${BOLD}tcp_keepalive_time [${IOS_KA_TIME}]:${NC} "
                if [[ "$_v" =~ ^[0-9]+$ ]]; then
                    IOS_KA_TIME="$_v"; save_nft_settings; log_success "keepalive_time = $_v"
                elif [ -n "$_v" ]; then log_error "Должно быть числом"; fi
                press_any_key ;;
            4)
                local _v; read_line _v "  ${BOLD}tcp_keepalive_intvl [${IOS_KA_INTVL}]:${NC} "
                if [[ "$_v" =~ ^[0-9]+$ ]]; then
                    IOS_KA_INTVL="$_v"; save_nft_settings; log_success "keepalive_intvl = $_v"
                elif [ -n "$_v" ]; then log_error "Должно быть числом"; fi
                press_any_key ;;
            5)
                local _v; read_line _v "  ${BOLD}tcp_keepalive_probes [${IOS_KA_PROBES}]:${NC} "
                if [[ "$_v" =~ ^[0-9]+$ ]]; then
                    IOS_KA_PROBES="$_v"; save_nft_settings; log_success "keepalive_probes = $_v"
                elif [ -n "$_v" ]; then log_error "Должно быть числом"; fi
                press_any_key ;;
            0|"") return ;;
        esac
    done
}

# ── iOS Fix v2 меню ───────────────────────────────────────────
tui_ios2_menu() {
    while true; do
        clear_screen
        draw_header "iOS FIX v2 — MSS + REDIRECT"
        echo ""

        # Предупреждение если Smart режим
        if [ "$NFT_MODE" = "smart" ]; then
            echo -e "  ${YELLOW}⚠ Smart By-MEKO активен — iOS Fix v2 не нужен.${NC}"
            echo -e "  ${DIM}  Smart автоматически разделяет iOS/Android на одном порту.${NC}"
            echo ""
        fi

        echo -e "  Статус: $(ios2_fix_status_line)"; echo ""

        local _target="${IOS2_TARGET_PORT:-${PROXY_PORT:-443}}"
        echo -e "  ${BOLD}Текущие параметры:${NC}"
        echo -e "    Внешний порт iOS: ${IOS2_EXTERNAL_PORT}"
        echo -e "    Основной порт:    ${_target}"
        echo -e "    MSS:              ${IOS2_MSS}"
        echo ""
        tui_section "Управление и параметры"
        echo -e "  ${GREEN}[1]${NC}  Применить / обновить"
        echo -e "  ${YELLOW}[2]${NC}  Откатить"
        echo -e "  ${CYAN}[3]${NC}  Изменить внешний порт iOS ${DIM}(${IOS2_EXTERNAL_PORT})${NC}"
        echo -e "  ${CYAN}[4]${NC}  Изменить целевой порт     ${DIM}(${_target})${NC}"
        echo -e "  ${CYAN}[5]${NC}  Изменить MSS              ${DIM}(${IOS2_MSS})${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")

        case "$choice" in
            1) ios2_fix_apply; press_any_key ;;
            2) ios2_fix_remove; press_any_key ;;
            3)
                local _p; read_line _p "  ${BOLD}Новый внешний порт iOS [${IOS2_EXTERNAL_PORT}]:${NC} "
                if [[ "$_p" =~ ^[0-9]+$ ]] && [ "$_p" -ge 1 ] && [ "$_p" -le 65535 ]; then
                    IOS2_EXTERNAL_PORT="$_p"; save_nft_settings; log_success "Внешний порт: $_p"
                    prompt_apply_nft_rules
                elif [ -n "$_p" ]; then log_error "Некорректный порт (1..65535)"; fi
                press_any_key ;;
            4)
                local _p; read_line _p "  ${BOLD}Новый целевой порт [${_target}]:${NC} "
                if [[ "$_p" =~ ^[0-9]+$ ]] && [ "$_p" -ge 1 ] && [ "$_p" -le 65535 ]; then
                    IOS2_TARGET_PORT="$_p"; save_nft_settings; log_success "Целевой порт: $_p"
                    prompt_apply_nft_rules
                elif [ -n "$_p" ]; then log_error "Некорректный порт (1..65535)"; fi
                press_any_key ;;
            5)
                local _m; read_line _m "  ${BOLD}Новый MSS [${IOS2_MSS}] (88..4096):${NC} "
                if [[ "$_m" =~ ^[0-9]+$ ]] && [ "$_m" -ge 88 ] && [ "$_m" -le 4096 ]; then
                    IOS2_MSS="$_m"; save_nft_settings; log_success "MSS: $_m"
                    prompt_apply_nft_rules
                elif [ -n "$_m" ]; then log_error "MSS должен быть в диапазоне 88..4096"; fi
                press_any_key ;;
            0|"") return ;;
        esac
    done
}

# ── Устаревшие настройки (Smart By-MEKO, iOS фиксы) ──────────
tui_nft_legacy_menu() {
    while true; do
        clear_screen
        draw_header "УСТАРЕВШИЕ НАСТРОЙКИ"
        echo ""
        echo -e "  ${DIM}Эти настройки сохранены для обратной совместимости.${NC}"
        echo -e "  ${DIM}Рекомендуемые режимы: Smart Limiter December 2026 или Zapret2 fix.${NC}"
        echo ""
        echo -e "  ${CYAN}[1]${NC}  Smart By-MEKO            ${DIM}(включить старый SYN limiter)${NC}"
        echo -e "  ${CYAN}[2]${NC}  Настройки Smart By-MEKO"
        echo -e "  ${CYAN}[3]${NC}  iOS Fix v1 — TCP keepalive"
        echo -e "  ${CYAN}[4]${NC}  iOS Fix v2 — MSS + redirect"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1)
                enable_smart_mode; press_any_key ;;
            2) tui_nft_smart_settings_menu ;;
            3) tui_ios1_menu ;;
            4) tui_ios2_menu ;;
            0|"") return ;;
        esac
    done
}

# ══════════════════════════════════════════════════════════════
#  Zapret2 TUI меню
# ══════════════════════════════════════════════════════════════

_tui_zapret2_profile_label() {
    case "${1:-$ZAPRET2_PROFILE}" in
        v3.1) echo "v3.1 (по умолчанию)" ;;
        v6)   echo "v6" ;;
        v5)   echo "v5 (для WEB)" ;;
        v4)   echo "v4 (экспериментальный)" ;;
        v3)   echo "v3 (ios+all)" ;;
        v2)   echo "v2" ;;
        *)    echo "v1" ;;
    esac
}

tui_zapret2_profile_menu() {
    while true; do
        clear_screen
        draw_header "ВЫБОР ПРОФИЛЯ ZAPRET2"
        echo ""
        echo -e "  Текущий профиль: ${BOLD}$(_tui_zapret2_profile_label)${NC}"
        echo ""
        local _m1="" _m2="" _m3="" _m4="" _m5="" _m6="" _m7=""
        case "$ZAPRET2_PROFILE" in
            v3.1) _m1=" ${GREEN}[активен]${NC}" ;;
            v6)   _m2=" ${GREEN}[активен]${NC}" ;;
            v5)   _m3=" ${GREEN}[активен]${NC}" ;;
            v4)   _m4=" ${GREEN}[активен]${NC}" ;;
            v3)   _m5=" ${GREEN}[активен]${NC}" ;;
            v2)   _m6=" ${GREEN}[активен]${NC}" ;;
            v1)   _m7=" ${GREEN}[активен]${NC}" ;;
        esac
        local _fb_tag="выкл"
        [ "$ZAPRET2_V31_FB" = 1 ] && _fb_tag="вкл"
        echo -e "  ${BRIGHT_GREEN}[1]${NC} ${BOLD}★ Zapret2 v3.1 (по умолчанию)${NC}${_m1}"
        echo -e "      ${DIM}Компактный PAWS + без-TS (${ZAPRET2_V31_NOTS}) + fallback (${_fb_tag}) (hold=${ZAPRET2_V31_HOLD}, total=${ZAPRET2_V31_TOTAL}/${ZAPRET2_V31_SEG}, sh=${ZAPRET2_V31_CHOP})${NC}"
        echo -e "  ${CYAN}[2]${NC} Zapret2 v6${_m2}"
        echo -e "  ${CYAN}[3]${NC} Zapret2 v5 (безопасный лимитер — нормально работает только с WEB)${_m3}"
        echo -e "      ${DIM}Без зажима окна: per-IP SYN-лимитер + нарезка ServerHello (burst=${ZAPRET2_V5_BURST}, win=${ZAPRET2_V5_WINDOW}мс, sh=${ZAPRET2_V5_SH_CHOP})${NC}"
        echo -e "  ${CYAN}[4]${NC} Zapret2 v4 (экспериментальный)${_m4}"
        echo -e "      ${DIM}Гибрид v1+v3: 5-частный disorder+badsum + PAWS + ServerHello chop (hold=${ZAPRET2_V4_WIN}, PAWS=${ZAPRET2_V4_TOTAL_MIN}-${ZAPRET2_V4_TOTAL_MAX}, sh=${ZAPRET2_V4_SPLIT})${NC}"
        echo -e "  ${CYAN}[5]${NC} Zapret2 v3 (ios+all)${_m5}"
        echo -e "      ${DIM}PAWS + фрагментация ответа (окно=${ZAPRET2_V3_HOLD}, поток=${ZAPRET2_V3_TOTAL}, sh=${ZAPRET2_V3_CHOP})${NC}"
        echo -e "  ${CYAN}[6]${NC} Zapret2 v2${_m6}"
        echo -e "      ${DIM}Адаптивное окно + дробление ClientHello (win=${ZAPRET2_V2_WIN}, len=${ZAPRET2_V2_LEN})${NC}"
        echo -e "  ${CYAN}[7]${NC} Zapret2 v1${_m7}"
        echo -e "      ${DIM}Классический split + ручной win ACK (split=${ZAPRET2_SPLIT_LEN}, win=${ZAPRET2_WIN_SYNACK}/${ZAPRET2_WIN_ACK})${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC} Назад"
        echo ""
        local _choice; _choice=$(read_choice "выбор" "0")
        case "$_choice" in
            1) zapret2_v31_command on; load_nft_settings; press_any_key ;;
            2) zapret2_v6_command on; load_nft_settings; press_any_key ;;
            3) zapret2_v5_command on; load_nft_settings; press_any_key ;;
            4) zapret2_v4_command on; load_nft_settings; press_any_key ;;
            5) zapret2_v3_command on; load_nft_settings; press_any_key ;;
            6) zapret2_v2_command on; load_nft_settings; press_any_key ;;
            7) zapret2_v2_command off; load_nft_settings; press_any_key ;;
            0|"") return ;;
        esac
    done
}

_tui_z2_changed_mark() {
    [ "$1" != "$2" ] && printf ' %b• изменено%b' "$YELLOW" "$NC"
}

_tui_z2_read_int() {
    local _var="$1" _prompt="$2" _min="$3" _max="$4" _allow_zero="${5:-false}"
    local _cur="${!_var}" _val=""
    echo ""
    read_line _val "  ${_prompt} [${_cur}]: "
    [ -n "$_val" ] || return 0
    if ! [[ "$_val" =~ ^[0-9]+$ ]]; then
        log_error "Ожидается целое число"
        return 1
    fi
    if [ "$_allow_zero" = true ] && [ "$_val" -eq 0 ]; then
        printf -v "$_var" '%s' "0"
        return 0
    fi
    if [ "$_val" -lt "$_min" ] || [ "$_val" -gt "$_max" ]; then
        if [ "$_allow_zero" = true ]; then
            log_error "Допустимо: 0 или ${_min}–${_max}"
        else
            log_error "Допустимо: ${_min}–${_max}"
        fi
        return 1
    fi
    printf -v "$_var" '%s' "$_val"
}

_tui_zapret2_v31_params_menu() {
    local _hold="$ZAPRET2_V31_HOLD" _total="$ZAPRET2_V31_TOTAL" _seg="$ZAPRET2_V31_SEG"
    local _chop="$ZAPRET2_V31_CHOP" _shlim="$ZAPRET2_V31_SH_LIMIT" _other="$ZAPRET2_V31_OTHER_FRAGMENT"
    local _nots="$ZAPRET2_V31_NOTS" _shortch="$ZAPRET2_V31_SHORTCH"
    local _in="$ZAPRET2_V31_IN_BYTES" _out="$ZAPRET2_V31_OUT_BYTES"
    local _fb="$ZAPRET2_V31_FB" _fail="$ZAPRET2_V31_FB_FAIL" _stall="$ZAPRET2_V31_FB_STALL"
    local _grace="$ZAPRET2_V31_FB_GRACE" _fwin="$ZAPRET2_V31_FB_FWIN" _ttl="$ZAPRET2_V31_FB_TTL"
    local _b="$ZAPRET2_V31_FB_BURST" _bw="$ZAPRET2_V31_FB_BWIN" _w="$ZAPRET2_V31_FB_WIN"
    local _mid="$ZAPRET2_V31_FB_MID" _bmid="$ZAPRET2_V31_FB_BMID" _reset="$ZAPRET2_V31_FB_RESET"
    local _dirty _choice _yn _apply_now

    while true; do
        _dirty=false
        if [ "$_hold" != "$ZAPRET2_V31_HOLD" ] || [ "$_total" != "$ZAPRET2_V31_TOTAL" ] ||
           [ "$_seg" != "$ZAPRET2_V31_SEG" ] || [ "$_chop" != "$ZAPRET2_V31_CHOP" ] ||
           [ "$_shlim" != "$ZAPRET2_V31_SH_LIMIT" ] || [ "$_other" != "$ZAPRET2_V31_OTHER_FRAGMENT" ] ||
           [ "$_nots" != "$ZAPRET2_V31_NOTS" ] || [ "$_shortch" != "$ZAPRET2_V31_SHORTCH" ] ||
           [ "$_in" != "$ZAPRET2_V31_IN_BYTES" ] || [ "$_out" != "$ZAPRET2_V31_OUT_BYTES" ] ||
           [ "$_fb" != "$ZAPRET2_V31_FB" ] || [ "$_fail" != "$ZAPRET2_V31_FB_FAIL" ] ||
           [ "$_stall" != "$ZAPRET2_V31_FB_STALL" ] || [ "$_grace" != "$ZAPRET2_V31_FB_GRACE" ] ||
           [ "$_fwin" != "$ZAPRET2_V31_FB_FWIN" ] || [ "$_ttl" != "$ZAPRET2_V31_FB_TTL" ] ||
           [ "$_b" != "$ZAPRET2_V31_FB_BURST" ] || [ "$_bw" != "$ZAPRET2_V31_FB_BWIN" ] ||
           [ "$_w" != "$ZAPRET2_V31_FB_WIN" ] || [ "$_mid" != "$ZAPRET2_V31_FB_MID" ] ||
           [ "$_bmid" != "$ZAPRET2_V31_FB_BMID" ] || [ "$_reset" != "$ZAPRET2_V31_FB_RESET" ]; then
            _dirty=true
        fi

        clear_screen
        draw_header "ПАРАМЕТРЫ ZAPRET2 V3.1"
        echo ""
        if [ "$_dirty" = true ]; then
            echo -e "  ${YELLOW}● Есть неприменённые изменения — выберите [23] чтобы применить.${NC}"
        else
            echo -e "  ${DIM}Выберите параметр для изменения. После правок нажмите [23] для применения.${NC}"
        fi
        if [ "$_bmid" -gt "$_b" ]; then
            echo -e "  ${YELLOW}⚠ Промежуточный burst (${_bmid}) не может быть больше стартового (${_b}).${NC}"
        fi
        if [ "$_reset" -lt "$_mid" ]; then
            echo -e "  ${YELLOW}⚠ Полный сброс (${_reset} мс) должен быть не меньше промежуточного (${_mid} мс).${NC}"
        fi
        echo ""
        tui_section "Основные параметры"
        echo -e "  ${CYAN}[1]${NC}  Окно SYN+ACK (hold)           [${_hold}]${DIM}  100–4000 байт${NC}$(_tui_z2_changed_mark "$_hold" "$ZAPRET2_V31_HOLD")"
        echo -e "  ${CYAN}[2]${NC}  Объём PAWS (total)            [${_total}]${DIM}  0 или 512–200000 байт${NC}$(_tui_z2_changed_mark "$_total" "$ZAPRET2_V31_TOTAL")"
        echo -e "  ${CYAN}[3]${NC}  Размер сегмента PAWS (seg)    [${_seg}]${DIM}  512–1400 байт${NC}$(_tui_z2_changed_mark "$_seg" "$ZAPRET2_V31_SEG")"
        echo -e "  ${CYAN}[4]${NC}  Фрагмент ответа (sh)          [${_chop}]${DIM}  0 — выкл (по умолчанию), или 32–1460 байт${NC}$(_tui_z2_changed_mark "$_chop" "$ZAPRET2_V31_CHOP")"
        echo -e "  ${CYAN}[5]${NC}  Предел нарезки (sh_limit)     [${_shlim}]${DIM}  512–65535 байт${NC}$(_tui_z2_changed_mark "$_shlim" "$ZAPRET2_V31_SH_LIMIT")"
        echo -e "  ${CYAN}[6]${NC}  Нарезка ответа остальным      [${_other}]${DIM}  on / off${NC}$(_tui_z2_changed_mark "$_other" "$ZAPRET2_V31_OTHER_FRAGMENT")"
        echo -e "  ${CYAN}[7]${NC}  Метод без TCP Timestamps      [${_nots}]${DIM}  badsum / badack / badseq / datanoack / chop${NC}$(_tui_z2_changed_mark "$_nots" "$ZAPRET2_V31_NOTS")"
        echo -e "  ${CYAN}[8]${NC}  Порог короткого CH (shortch)  [${_shortch}]${DIM}  0 или 100–1000 байт${NC}$(_tui_z2_changed_mark "$_shortch" "$ZAPRET2_V31_SHORTCH")"
        echo -e "  ${CYAN}[9]${NC}  Бюджет клиент → сервер        [${_in}]${DIM}  0–1048576 байт (0 — без потолка)${NC}$(_tui_z2_changed_mark "$_in" "$ZAPRET2_V31_IN_BYTES")"
        echo -e "  ${CYAN}[10]${NC} Бюджет сервер → клиент        [${_out}]${DIM}  0–1048576 байт (0 — без потолка)${NC}$(_tui_z2_changed_mark "$_out" "$ZAPRET2_V31_OUT_BYTES")"
        echo ""
        echo -e "  ${DIM}При стандартных бюджетах без нарезки — до 2560/512 байт (8/4 пакета).${NC}"
        tui_section "Адаптивный fallback SYN-лимитер"
        local _fb_lbl="выкл"; [ "$_fb" = 1 ] && _fb_lbl="вкл"
        echo -e "  ${CYAN}[11]${NC} Fallback-лимитер (fb)         [${_fb_lbl}]${DIM}  1 — вкл, 0 — выкл${NC}$(_tui_z2_changed_mark "$_fb" "$ZAPRET2_V31_FB")"
        echo -e "  ${CYAN}[12]${NC} Порог сбоев (fb_fail)         [${_fail}]${DIM}  1–20 потоков${NC}$(_tui_z2_changed_mark "$_fail" "$ZAPRET2_V31_FB_FAIL")"
        echo -e "  ${CYAN}[13]${NC} Таймаут зависания (fb_stall)  [${_stall}]${DIM}  1000–60000 мс${NC}$(_tui_z2_changed_mark "$_stall" "$ZAPRET2_V31_FB_STALL")"
        echo -e "  ${CYAN}[14]${NC} Выдержка FIN/RST (fb_grace)   [${_grace}]${DIM}  500–30000 мс${NC}$(_tui_z2_changed_mark "$_grace" "$ZAPRET2_V31_FB_GRACE")"
        echo -e "  ${CYAN}[15]${NC} Окно связности (fb_fwin)      [${_fwin}]${DIM}  10000–600000 мс${NC}$(_tui_z2_changed_mark "$_fwin" "$ZAPRET2_V31_FB_FWIN")"
        echo -e "  ${CYAN}[16]${NC} Длительность (fb_ttl)         [${_ttl}]${DIM}  60–86400 с${NC}$(_tui_z2_changed_mark "$_ttl" "$ZAPRET2_V31_FB_TTL")"
        echo -e "  ${CYAN}[17]${NC} Стартовый burst (fb_burst)    [${_b}]${DIM}  1–4 SYN${NC}$(_tui_z2_changed_mark "$_b" "$ZAPRET2_V31_FB_BURST")"
        echo -e "  ${CYAN}[18]${NC} Пауза после burst (fb_bwin)   [${_bw}]${DIM}  4000–15000 мс${NC}$(_tui_z2_changed_mark "$_bw" "$ZAPRET2_V31_FB_BWIN")"
        echo -e "  ${CYAN}[19]${NC} Интервал 1 SYN (fb_win)       [${_w}]${DIM}  4000–12000 мс${NC}$(_tui_z2_changed_mark "$_w" "$ZAPRET2_V31_FB_WIN")"
        echo -e "  ${CYAN}[20]${NC} Промежуточный сброс (fb_mid)  [${_mid}]${DIM}  0 или 15000–60000 мс${NC}$(_tui_z2_changed_mark "$_mid" "$ZAPRET2_V31_FB_MID")"
        echo -e "  ${CYAN}[21]${NC} Всплеск после mid (fb_bmid)   [${_bmid}]${DIM}  1–${_b} SYN${NC}$(_tui_z2_changed_mark "$_bmid" "$ZAPRET2_V31_FB_BMID")"
        echo -e "  ${CYAN}[22]${NC} Полный сброс (fb_reset)       [${_reset}]${DIM}  20000–120000 мс${NC}$(_tui_z2_changed_mark "$_reset" "$ZAPRET2_V31_FB_RESET")"
        echo ""
        if [ "$_dirty" = true ]; then
            echo -e "  ${GREEN}[23]${NC} ${BOLD}Применить изменения${NC}           ${DIM}(сохранить и перезапустить службу)${NC}"
        else
            echo -e "  ${DIM}[23] Применить изменения           (нет изменений)${NC}"
        fi
        echo -e "  ${DIM}[0]  Назад${NC}"
        echo ""

        _choice=$(read_choice "выбор" "0")
        _apply_now=false
        case "$_choice" in
            1) _tui_z2_read_int _hold "Окно SYN+ACK (hold), байт" 100 4000 || press_any_key ;;
            2) _tui_z2_read_int _total "Объём PAWS (total), байт (0 или 512–200000)" 512 200000 true || press_any_key ;;
            3) _tui_z2_read_int _seg "Размер сегмента PAWS (seg), байт" 512 1400 || press_any_key ;;
            4) _tui_z2_read_int _chop "Фрагмент ответа (sh), байт (0 — выкл)" 32 1460 true || press_any_key ;;
            5) _tui_z2_read_int _shlim "Предел нарезки (sh_limit), байт" 512 65535 || press_any_key ;;
            6) if [ "$_other" = on ]; then _other=off; else _other=on; fi ;;
            7)
                echo ""
                echo -e "  ${CYAN}[1]${NC} badsum    ${DIM}(резервный)${NC}"
                echo -e "  ${GREEN}[2]${NC} badack    ${DIM}(по умолчанию)${NC}"
                echo -e "  ${CYAN}[3]${NC} badseq    ${DIM}(сдвиг sequence)${NC}"
                echo -e "  ${CYAN}[4]${NC} datanoack ${DIM}(PSH без ACK, устаревший)${NC}"
                echo -e "  ${CYAN}[5]${NC} chop      ${DIM}(только нарезка ответа)${NC}"
                local _nm; _nm=$(read_choice "метод" "2")
                case "$_nm" in
                    1) _nots=badsum ;;
                    2) _nots=badack ;;
                    3) _nots=badseq ;;
                    4) _nots=datanoack ;;
                    5) _nots=chop ;;
                esac ;;
            8) _tui_z2_read_int _shortch "Порог короткого CH (shortch), байт (0 — выкл)" 100 1000 true || press_any_key ;;
            9) _tui_z2_read_int _in "Бюджет клиент → сервер, байт (0 — без потолка)" 0 1048576 || press_any_key ;;
            10) _tui_z2_read_int _out "Бюджет сервер → клиент, байт (0 — без потолка)" 0 1048576 || press_any_key ;;
            11) if [ "$_fb" = 1 ]; then _fb=0; else _fb=1; fi ;;
            12) _tui_z2_read_int _fail "Порог сбоев (fb_fail), потоков" 1 20 || press_any_key ;;
            13) _tui_z2_read_int _stall "Таймаут зависания (fb_stall), мс" 1000 60000 || press_any_key ;;
            14) _tui_z2_read_int _grace "Выдержка FIN/RST (fb_grace), мс" 500 30000 || press_any_key ;;
            15) _tui_z2_read_int _fwin "Окно связности сбоев (fb_fwin), мс" 10000 600000 || press_any_key ;;
            16) _tui_z2_read_int _ttl "Длительность fallback (fb_ttl), с" 60 86400 || press_any_key ;;
            17)
                if _tui_z2_read_int _b "Стартовый burst (fb_burst), SYN" 1 4; then
                    [ "$_bmid" -le "$_b" ] || _bmid="$_b"
                else
                    press_any_key
                fi ;;
            18) _tui_z2_read_int _bw "Пауза после burst (fb_bwin), мс" 4000 15000 || press_any_key ;;
            19) _tui_z2_read_int _w "Интервал одиночных SYN (fb_win), мс" 4000 12000 || press_any_key ;;
            20) _tui_z2_read_int _mid "Промежуточный сброс (fb_mid), мс (0 — выкл)" 15000 60000 true || press_any_key ;;
            21) _tui_z2_read_int _bmid "Всплеск после mid (fb_bmid), SYN" 1 "$_b" || press_any_key ;;
            22) _tui_z2_read_int _reset "Полный сброс (fb_reset), мс" 20000 120000 || press_any_key ;;
            23|a|A)
                if [ "$_dirty" != true ]; then
                    log_info "Изменений нет"
                    press_any_key
                    continue
                fi
                _apply_now=true
                ;;
            0|"")
                if [ "$_dirty" != true ]; then return 0; fi
                read_line _yn "  ${BOLD}Есть неприменённые изменения. Применить перед выходом? [y/N]:${NC} "
                if [[ "$_yn" =~ ^[yY] ]]; then
                    _apply_now=true
                else
                    return 0
                fi
                ;;
            *) continue ;;
        esac

        if [ "$_apply_now" = true ]; then
            if zapret2_v31_command set "$_hold" "$_total" "$_seg" "$_chop" "$_shlim" "$_other" "$_nots" "$_shortch" \
                "$_in" "$_out" "$_fb" "$_fail" "$_stall" "$_grace" "$_fwin" "$_ttl" "$_b" "$_bw" "$_w" "$_mid" "$_bmid" "$_reset"; then
                load_nft_settings
                _hold="$ZAPRET2_V31_HOLD" _total="$ZAPRET2_V31_TOTAL" _seg="$ZAPRET2_V31_SEG"
                _chop="$ZAPRET2_V31_CHOP" _shlim="$ZAPRET2_V31_SH_LIMIT" _other="$ZAPRET2_V31_OTHER_FRAGMENT"
                _nots="$ZAPRET2_V31_NOTS" _shortch="$ZAPRET2_V31_SHORTCH"
                _in="$ZAPRET2_V31_IN_BYTES" _out="$ZAPRET2_V31_OUT_BYTES"
                _fb="$ZAPRET2_V31_FB" _fail="$ZAPRET2_V31_FB_FAIL" _stall="$ZAPRET2_V31_FB_STALL"
                _grace="$ZAPRET2_V31_FB_GRACE" _fwin="$ZAPRET2_V31_FB_FWIN" _ttl="$ZAPRET2_V31_FB_TTL"
                _b="$ZAPRET2_V31_FB_BURST" _bw="$ZAPRET2_V31_FB_BWIN" _w="$ZAPRET2_V31_FB_WIN"
                _mid="$ZAPRET2_V31_FB_MID" _bmid="$ZAPRET2_V31_FB_BMID" _reset="$ZAPRET2_V31_FB_RESET"
                press_any_key
                { [ "$_choice" = "0" ] || [ -z "$_choice" ]; } && return 0
            else
                load_nft_settings
                press_any_key
            fi
        fi
    done
}

_tui_zapret2_v5_params_menu() {
    local _b="$ZAPRET2_V5_BURST" _bw="$ZAPRET2_V5_BURST_WINDOW" _w="$ZAPRET2_V5_WINDOW"
    local _irm="$ZAPRET2_V5_IDLE_RESET_MID" _bm="$ZAPRET2_V5_BURST_MID" _ir="$ZAPRET2_V5_IDLE_RESET"
    local _chop="$ZAPRET2_V5_SH_CHOP" _limit="$ZAPRET2_V5_SH_LIMIT" _other="$ZAPRET2_V5_OTHER_FRAGMENT"
    local _in="$ZAPRET2_V5_IN_BYTES" _out="$ZAPRET2_V5_OUT_BYTES"
    local _dirty _choice _yn _apply_now

    while true; do
        _dirty=false
        if [ "$_b" != "$ZAPRET2_V5_BURST" ] || [ "$_bw" != "$ZAPRET2_V5_BURST_WINDOW" ] ||
           [ "$_w" != "$ZAPRET2_V5_WINDOW" ] || [ "$_irm" != "$ZAPRET2_V5_IDLE_RESET_MID" ] ||
           [ "$_bm" != "$ZAPRET2_V5_BURST_MID" ] || [ "$_ir" != "$ZAPRET2_V5_IDLE_RESET" ] ||
           [ "$_chop" != "$ZAPRET2_V5_SH_CHOP" ] || [ "$_limit" != "$ZAPRET2_V5_SH_LIMIT" ] ||
           [ "$_other" != "$ZAPRET2_V5_OTHER_FRAGMENT" ] ||
           [ "$_in" != "$ZAPRET2_V5_IN_BYTES" ] || [ "$_out" != "$ZAPRET2_V5_OUT_BYTES" ]; then
            _dirty=true
        fi

        clear_screen
        draw_header "ПАРАМЕТРЫ ZAPRET2 V5 (ДЛЯ WEB)"
        echo ""
        if [ "$_dirty" = true ]; then
            echo -e "  ${YELLOW}● Есть неприменённые изменения — выберите [12] чтобы применить.${NC}"
        else
            echo -e "  ${DIM}Нормально работает только с WEB Proxy (мало коннектов, без зажима TCP-окна). Выберите параметр или [12].${NC}"
        fi
        if [ "$_bm" -gt "$_b" ]; then
            echo -e "  ${YELLOW}⚠ Промежуточный burst (${_bm}) не может быть больше стартового (${_b}).${NC}"
        fi
        if [ "$_ir" -lt "$_irm" ]; then
            echo -e "  ${YELLOW}⚠ Полный сброс (${_ir} мс) должен быть не меньше промежуточного (${_irm} мс).${NC}"
        fi
        echo ""
        echo -e "  ${CYAN}[1]${NC}  Стартовый всплеск (burst)     [${_b}]${DIM}  1–4 SYN${NC}$(_tui_z2_changed_mark "$_b" "$ZAPRET2_V5_BURST")"
        echo -e "  ${CYAN}[2]${NC}  Пауза после burst             [${_bw}]${DIM}  4000–15000 мс${NC}$(_tui_z2_changed_mark "$_bw" "$ZAPRET2_V5_BURST_WINDOW")"
        echo -e "  ${CYAN}[3]${NC}  Интервал 1 SYN (window)       [${_w}]${DIM}  4000–12000 мс${NC}$(_tui_z2_changed_mark "$_w" "$ZAPRET2_V5_WINDOW")"
        echo -e "  ${CYAN}[4]${NC}  Промежуточный сброс (mid)     [${_irm}]${DIM}  0 или 15000–60000 мс${NC}$(_tui_z2_changed_mark "$_irm" "$ZAPRET2_V5_IDLE_RESET_MID")"
        echo -e "  ${CYAN}[5]${NC}  Всплеск после mid (burst_mid) [${_bm}]${DIM}  1–${_b} SYN${NC}$(_tui_z2_changed_mark "$_bm" "$ZAPRET2_V5_BURST_MID")"
        echo -e "  ${CYAN}[6]${NC}  Полный сброс (idle_reset)     [${_ir}]${DIM}  20000–120000 мс${NC}$(_tui_z2_changed_mark "$_ir" "$ZAPRET2_V5_IDLE_RESET")"
        echo -e "  ${CYAN}[7]${NC}  Фрагмент ServerHello (sh_chop)[${_chop}]${DIM}  0 или 32–1460 байт${NC}$(_tui_z2_changed_mark "$_chop" "$ZAPRET2_V5_SH_CHOP")"
        echo -e "  ${CYAN}[8]${NC}  Предел нарезки (sh_limit)     [${_limit}]${DIM}  512–65535 байт${NC}$(_tui_z2_changed_mark "$_limit" "$ZAPRET2_V5_SH_LIMIT")"
        echo -e "  ${CYAN}[9]${NC}  Нарезка ServerHello остальным [${_other}]${DIM}  off — только iOS, on — всем${NC}$(_tui_z2_changed_mark "$_other" "$ZAPRET2_V5_OTHER_FRAGMENT")"
        echo -e "  ${CYAN}[10]${NC} Бюджет клиент → сервер        [${_in}]${DIM}  0–1048576 байт (0 — без потолка)${NC}$(_tui_z2_changed_mark "$_in" "$ZAPRET2_V5_IN_BYTES")"
        echo -e "  ${CYAN}[11]${NC} Бюджет сервер → клиент        [${_out}]${DIM}  0–1048576 байт (0 — без потолка)${NC}$(_tui_z2_changed_mark "$_out" "$ZAPRET2_V5_OUT_BYTES")"
        echo ""
        if [ "$_dirty" = true ]; then
            echo -e "  ${GREEN}[12]${NC} ${BOLD}Применить изменения${NC}           ${DIM}(сохранить и перезапустить службу)${NC}"
        else
            echo -e "  ${DIM}[12] Применить изменения           (нет изменений)${NC}"
        fi
        echo -e "  ${DIM}[0]  Назад${NC}"
        echo ""

        _choice=$(read_choice "выбор" "0")
        _apply_now=false
        case "$_choice" in
            1)
                if _tui_z2_read_int _b "Стартовый всплеск (burst), SYN" 1 4; then
                    [ "$_bm" -le "$_b" ] || _bm="$_b"
                else
                    press_any_key
                fi ;;
            2) _tui_z2_read_int _bw "Пауза после burst, мс" 4000 15000 || press_any_key ;;
            3) _tui_z2_read_int _w "Интервал одиночных SYN (window), мс" 4000 12000 || press_any_key ;;
            4) _tui_z2_read_int _irm "Промежуточный сброс (idle_reset_mid), мс (0 — выкл)" 15000 60000 true || press_any_key ;;
            5) _tui_z2_read_int _bm "Всплеск после промежуточного сброса (burst_mid), SYN" 1 "$_b" || press_any_key ;;
            6) _tui_z2_read_int _ir "Полный сброс (idle_reset), мс" 20000 120000 || press_any_key ;;
            7) _tui_z2_read_int _chop "Фрагмент ServerHello (sh_chop), байт (0 — выкл)" 32 1460 true || press_any_key ;;
            8) _tui_z2_read_int _limit "Предел нарезки (sh_limit), байт" 512 65535 || press_any_key ;;
            9) if [ "$_other" = on ]; then _other=off; else _other=on; fi ;;
            10) _tui_z2_read_int _in "Бюджет клиент → сервер, байт (0 — без потолка)" 0 1048576 || press_any_key ;;
            11) _tui_z2_read_int _out "Бюджет сервер → клиент, байт (0 — без потолка)" 0 1048576 || press_any_key ;;
            12|a|A)
                if [ "$_dirty" != true ]; then
                    log_info "Изменений нет"
                    press_any_key
                    continue
                fi
                _apply_now=true
                ;;
            0|"")
                if [ "$_dirty" != true ]; then return 0; fi
                read_line _yn "  ${BOLD}Есть неприменённые изменения. Применить перед выходом? [y/N]:${NC} "
                if [[ "$_yn" =~ ^[yY] ]]; then
                    _apply_now=true
                else
                    return 0
                fi
                ;;
            *) continue ;;
        esac

        if [ "$_apply_now" = true ]; then
            if zapret2_v5_command set "$_b" "$_bw" "$_w" "$_irm" "$_bm" "$_ir" "$_chop" "$_limit" "$_other" "$_in" "$_out"; then
                load_nft_settings
                _b="$ZAPRET2_V5_BURST" _bw="$ZAPRET2_V5_BURST_WINDOW" _w="$ZAPRET2_V5_WINDOW"
                _irm="$ZAPRET2_V5_IDLE_RESET_MID" _bm="$ZAPRET2_V5_BURST_MID" _ir="$ZAPRET2_V5_IDLE_RESET"
                _chop="$ZAPRET2_V5_SH_CHOP" _limit="$ZAPRET2_V5_SH_LIMIT" _other="$ZAPRET2_V5_OTHER_FRAGMENT"
                _in="$ZAPRET2_V5_IN_BYTES" _out="$ZAPRET2_V5_OUT_BYTES"
                press_any_key
                { [ "$_choice" = "0" ] || [ -z "$_choice" ]; } && return 0
            else
                load_nft_settings
                press_any_key
            fi
        fi
    done
}

_tui_zapret2_v4_params_menu() {
    local _win="$ZAPRET2_V4_WIN" _ack="$ZAPRET2_V4_ACK_WIN" _chop="$ZAPRET2_V4_SPLIT"
    local _limit="$ZAPRET2_V4_RELEASE" _in="$ZAPRET2_V4_IN_BYTES" _out="$ZAPRET2_V4_OUT_BYTES"
    local _tmin="$ZAPRET2_V4_TOTAL_MIN" _tmax="$ZAPRET2_V4_TOTAL_MAX"
    local _dirty _choice _yn _apply_now

    while true; do
        _dirty=false
        if [ "$_win" != "$ZAPRET2_V4_WIN" ] || [ "$_ack" != "$ZAPRET2_V4_ACK_WIN" ] ||
           [ "$_chop" != "$ZAPRET2_V4_SPLIT" ] || [ "$_limit" != "$ZAPRET2_V4_RELEASE" ] ||
           [ "$_in" != "$ZAPRET2_V4_IN_BYTES" ] || [ "$_out" != "$ZAPRET2_V4_OUT_BYTES" ] ||
           [ "$_tmin" != "$ZAPRET2_V4_TOTAL_MIN" ] || [ "$_tmax" != "$ZAPRET2_V4_TOTAL_MAX" ]; then
            _dirty=true
        fi

        clear_screen
        draw_header "ПАРАМЕТРЫ ZAPRET2 V4 (ЭКСПЕРИМЕНТАЛЬНЫЙ)"
        echo ""
        if [ "$_dirty" = true ]; then
            echo -e "  ${YELLOW}● Есть неприменённые изменения — выберите [9] чтобы применить.${NC}"
        else
            echo -e "  ${DIM}Выберите параметр для изменения. После правок нажмите [9] для применения.${NC}"
        fi
        if ! { [ "$_tmin" -eq 0 ] && [ "$_tmax" -eq 0 ]; } &&
           ! { [ "$_tmin" -ge 512 ] && [ "$_tmax" -le 200000 ] && [ "$_tmin" -le "$_tmax" ]; }; then
            echo -e "  ${YELLOW}⚠ Объём PAWS: оба значения 0 или 512–200000 (min ≤ max).${NC}"
        fi
        echo ""
        echo -e "  ${CYAN}[1]${NC} Окно SYN+ACK (HOLD_WIN)       [${_win}]${DIM}  2–65535 байт${NC}$(_tui_z2_changed_mark "$_win" "$ZAPRET2_V4_WIN")"
        echo -e "  ${CYAN}[2]${NC} Целевое окно ACK (ACK_WIN)    [${_ack}]${DIM}  1–65535 байт${NC}$(_tui_z2_changed_mark "$_ack" "$ZAPRET2_V4_ACK_WIN")"
        echo -e "  ${CYAN}[3]${NC} Фрагмент ответа (SH_CHOP)     [${_chop}]${DIM}  0 или 32–1460 байт${NC}$(_tui_z2_changed_mark "$_chop" "$ZAPRET2_V4_SPLIT")"
        echo -e "  ${CYAN}[4]${NC} Предел нарезки (SH_LIMIT)     [${_limit}]${DIM}  1–65535 байт${NC}$(_tui_z2_changed_mark "$_limit" "$ZAPRET2_V4_RELEASE")"
        echo -e "  ${CYAN}[5]${NC} Бюджет клиент → сервер        [${_in}]${DIM}  0–1048576 байт (0 — без потолка)${NC}$(_tui_z2_changed_mark "$_in" "$ZAPRET2_V4_IN_BYTES")"
        echo -e "  ${CYAN}[6]${NC} Бюджет сервер → клиент        [${_out}]${DIM}  0–1048576 байт (0 — без потолка)${NC}$(_tui_z2_changed_mark "$_out" "$ZAPRET2_V4_OUT_BYTES")"
        echo -e "  ${CYAN}[7]${NC} Мин. объём PAWS               [${_tmin}]${DIM}  0 или 512–200000 байт${NC}$(_tui_z2_changed_mark "$_tmin" "$ZAPRET2_V4_TOTAL_MIN")"
        echo -e "  ${CYAN}[8]${NC} Макс. объём PAWS              [${_tmax}]${DIM}  0 или 512–200000 байт${NC}$(_tui_z2_changed_mark "$_tmax" "$ZAPRET2_V4_TOTAL_MAX")"
        echo ""
        if [ "$_dirty" = true ]; then
            echo -e "  ${GREEN}[9]${NC} ${BOLD}Применить изменения${NC}           ${DIM}(сохранить и перезапустить службу)${NC}"
        else
            echo -e "  ${DIM}[9] Применить изменения           (нет изменений)${NC}"
        fi
        echo -e "  ${DIM}[0] Назад${NC}"
        echo ""

        _choice=$(read_choice "выбор" "0")
        _apply_now=false
        case "$_choice" in
            1) _tui_z2_read_int _win "Окно SYN+ACK (HOLD_WIN), байт" 2 65535 || press_any_key ;;
            2) _tui_z2_read_int _ack "Целевое окно ACK (ACK_WIN), байт" 1 65535 || press_any_key ;;
            3) _tui_z2_read_int _chop "Фрагмент ответа (SH_CHOP), байт (0 — выкл)" 32 1460 true || press_any_key ;;
            4) _tui_z2_read_int _limit "Предел нарезки (SH_LIMIT), байт" 1 65535 || press_any_key ;;
            5) _tui_z2_read_int _in "Бюджет клиент → сервер, байт (0 — без потолка)" 0 1048576 || press_any_key ;;
            6) _tui_z2_read_int _out "Бюджет сервер → клиент, байт (0 — без потолка)" 0 1048576 || press_any_key ;;
            7) _tui_z2_read_int _tmin "Мин. объём PAWS, байт (0 или 512–200000)" 512 200000 true || press_any_key ;;
            8) _tui_z2_read_int _tmax "Макс. объём PAWS, байт (0 или 512–200000)" 512 200000 true || press_any_key ;;
            9|a|A)
                if [ "$_dirty" != true ]; then
                    log_info "Изменений нет"
                    press_any_key
                    continue
                fi
                _apply_now=true
                ;;
            0|"")
                if [ "$_dirty" != true ]; then return 0; fi
                read_line _yn "  ${BOLD}Есть неприменённые изменения. Применить перед выходом? [y/N]:${NC} "
                if [[ "$_yn" =~ ^[yY] ]]; then
                    _apply_now=true
                else
                    return 0
                fi
                ;;
            *) continue ;;
        esac

        if [ "$_apply_now" = true ]; then
            if zapret2_v4_command set "$_win" "$_ack" "$_chop" "$_limit" "$_in" "$_out" "$_tmin" "$_tmax"; then
                load_nft_settings
                _win="$ZAPRET2_V4_WIN" _ack="$ZAPRET2_V4_ACK_WIN" _chop="$ZAPRET2_V4_SPLIT"
                _limit="$ZAPRET2_V4_RELEASE" _in="$ZAPRET2_V4_IN_BYTES" _out="$ZAPRET2_V4_OUT_BYTES"
                _tmin="$ZAPRET2_V4_TOTAL_MIN" _tmax="$ZAPRET2_V4_TOTAL_MAX"
                press_any_key
                { [ "$_choice" = "0" ] || [ -z "$_choice" ]; } && return 0
            else
                load_nft_settings
                press_any_key
            fi
        fi
    done
}

_tui_zapret2_v3_params_menu() {
    local _hold="$ZAPRET2_V3_HOLD" _total="$ZAPRET2_V3_TOTAL" _chop="$ZAPRET2_V3_CHOP"
    local _other="$ZAPRET2_V3_OTHER_FRAGMENT" _in="$ZAPRET2_V3_IN_BYTES" _out="$ZAPRET2_V3_OUT_BYTES"
    local _dirty _choice _yn _apply_now

    while true; do
        _dirty=false
        if [ "$_hold" != "$ZAPRET2_V3_HOLD" ] || [ "$_total" != "$ZAPRET2_V3_TOTAL" ] ||
           [ "$_chop" != "$ZAPRET2_V3_CHOP" ] || [ "$_other" != "$ZAPRET2_V3_OTHER_FRAGMENT" ] ||
           [ "$_in" != "$ZAPRET2_V3_IN_BYTES" ] || [ "$_out" != "$ZAPRET2_V3_OUT_BYTES" ]; then
            _dirty=true
        fi

        clear_screen
        draw_header "ПАРАМЕТРЫ ZAPRET2 V3 (IOS+ALL)"
        echo ""
        if [ "$_dirty" = true ]; then
            echo -e "  ${YELLOW}● Есть неприменённые изменения — выберите [7] чтобы применить.${NC}"
        else
            echo -e "  ${DIM}Выберите параметр для изменения. После правок нажмите [7] для применения.${NC}"
        fi
        echo ""
        echo -e "  ${CYAN}[1]${NC} Окно SYN+ACK                  [${_hold}]${DIM}  100–4000 байт${NC}$(_tui_z2_changed_mark "$_hold" "$ZAPRET2_V3_HOLD")"
        echo -e "  ${CYAN}[2]${NC} Объём служебного потока PAWS  [${_total}]${DIM}  0 или 512–200000 байт${NC}$(_tui_z2_changed_mark "$_total" "$ZAPRET2_V3_TOTAL")"
        echo -e "  ${CYAN}[3]${NC} Фрагмент ответа               [${_chop}]${DIM}  0 или 32–1460 байт${NC}$(_tui_z2_changed_mark "$_chop" "$ZAPRET2_V3_CHOP")"
        echo -e "  ${CYAN}[4]${NC} Фрагментация остальных устр.  [${_other}]${DIM}  on / off${NC}$(_tui_z2_changed_mark "$_other" "$ZAPRET2_V3_OTHER_FRAGMENT")"
        echo -e "  ${CYAN}[5]${NC} Бюджет клиент → сервер        [${_in}]${DIM}  0–1048576 байт (0 — без потолка)${NC}$(_tui_z2_changed_mark "$_in" "$ZAPRET2_V3_IN_BYTES")"
        echo -e "  ${CYAN}[6]${NC} Бюджет сервер → клиент        [${_out}]${DIM}  0–1048576 байт (0 — без потолка)${NC}$(_tui_z2_changed_mark "$_out" "$ZAPRET2_V3_OUT_BYTES")"
        echo ""
        if [ "$_dirty" = true ]; then
            echo -e "  ${GREEN}[7]${NC} ${BOLD}Применить изменения${NC}           ${DIM}(сохранить и перезапустить службу)${NC}"
        else
            echo -e "  ${DIM}[7] Применить изменения           (нет изменений)${NC}"
        fi
        echo -e "  ${DIM}[0] Назад${NC}"
        echo ""

        _choice=$(read_choice "выбор" "0")
        _apply_now=false
        case "$_choice" in
            1) _tui_z2_read_int _hold "Окно SYN+ACK, байт" 100 4000 || press_any_key ;;
            2) _tui_z2_read_int _total "Объём служебного потока PAWS, байт (0 или 512–200000)" 512 200000 true || press_any_key ;;
            3) _tui_z2_read_int _chop "Размер фрагмента ответа, байт (0 — выкл)" 32 1460 true || press_any_key ;;
            4)
                if [ "$_other" = on ]; then _other=off; else _other=on; fi
                ;;
            5) _tui_z2_read_int _in "Бюджет клиент → сервер, байт (0 — без потолка)" 0 1048576 || press_any_key ;;
            6) _tui_z2_read_int _out "Бюджет сервер → клиент, байт (0 — без потолка)" 0 1048576 || press_any_key ;;
            7|a|A)
                if [ "$_dirty" != true ]; then
                    log_info "Изменений нет"
                    press_any_key
                    continue
                fi
                _apply_now=true
                ;;
            0|"")
                if [ "$_dirty" != true ]; then return 0; fi
                read_line _yn "  ${BOLD}Есть неприменённые изменения. Применить перед выходом? [y/N]:${NC} "
                if [[ "$_yn" =~ ^[yY] ]]; then
                    _apply_now=true
                else
                    return 0
                fi
                ;;
            *) continue ;;
        esac

        if [ "$_apply_now" = true ]; then
            local _old_in="$ZAPRET2_V3_IN_BYTES" _old_out="$ZAPRET2_V3_OUT_BYTES"
            ZAPRET2_V3_IN_BYTES="$_in"
            ZAPRET2_V3_OUT_BYTES="$_out"
            if zapret2_v3_command set "$_hold" "$_total" "$_chop" "$_other"; then
                load_nft_settings
                _hold="$ZAPRET2_V3_HOLD" _total="$ZAPRET2_V3_TOTAL" _chop="$ZAPRET2_V3_CHOP"
                _other="$ZAPRET2_V3_OTHER_FRAGMENT" _in="$ZAPRET2_V3_IN_BYTES" _out="$ZAPRET2_V3_OUT_BYTES"
                press_any_key
                { [ "$_choice" = "0" ] || [ -z "$_choice" ]; } && return 0
            else
                ZAPRET2_V3_IN_BYTES="$_old_in"
                ZAPRET2_V3_OUT_BYTES="$_old_out"
                load_nft_settings
                press_any_key
            fi
        fi
    done
}

_tui_zapret2_v2_params_menu() {
    local _win="$ZAPRET2_V2_WIN" _len="$ZAPRET2_V2_LEN" _rel="$ZAPRET2_V2_RELEASE"
    local _dirty _choice _yn _apply_now

    while true; do
        _dirty=false
        if [ "$_win" != "$ZAPRET2_V2_WIN" ] || [ "$_len" != "$ZAPRET2_V2_LEN" ] || [ "$_rel" != "$ZAPRET2_V2_RELEASE" ]; then
            _dirty=true
        fi

        clear_screen
        draw_header "ПАРАМЕТРЫ ZAPRET2 V2"
        echo ""
        if [ "$_dirty" = true ]; then
            echo -e "  ${YELLOW}● Есть неприменённые изменения — выберите [4] чтобы применить.${NC}"
        else
            echo -e "  ${DIM}Выберите параметр для изменения. После правок нажмите [4] для применения.${NC}"
        fi
        if [ "$_len" -ge "$_win" ]; then
            echo -e "  ${YELLOW}⚠ Длина сегмента (len) должна быть меньше окна (win).${NC}"
        fi
        echo ""
        echo -e "  ${CYAN}[1]${NC} Окно (win)                    [${_win}]${DIM}  2–1400 байт${NC}$(_tui_z2_changed_mark "$_win" "$ZAPRET2_V2_WIN")"
        echo -e "  ${CYAN}[2]${NC} Длина сегмента (len)          [${_len}]${DIM}  1–1399 байт (< win)${NC}$(_tui_z2_changed_mark "$_len" "$ZAPRET2_V2_LEN")"
        echo -e "  ${CYAN}[3]${NC} Порог освобождения окна       [${_rel}]${DIM}  1–65535 байт${NC}$(_tui_z2_changed_mark "$_rel" "$ZAPRET2_V2_RELEASE")"
        echo ""
        if [ "$_dirty" = true ]; then
            echo -e "  ${GREEN}[4]${NC} ${BOLD}Применить изменения${NC}           ${DIM}(сохранить и перезапустить службу)${NC}"
        else
            echo -e "  ${DIM}[4] Применить изменения           (нет изменений)${NC}"
        fi
        echo -e "  ${DIM}[0] Назад${NC}"
        echo ""

        _choice=$(read_choice "выбор" "0")
        _apply_now=false
        case "$_choice" in
            1) _tui_z2_read_int _win "Окно (win), байт" 2 1400 || press_any_key ;;
            2) _tui_z2_read_int _len "Длина сегмента (len), байт" 1 1399 || press_any_key ;;
            3) _tui_z2_read_int _rel "Порог освобождения окна, байт" 1 65535 || press_any_key ;;
            4|a|A)
                if [ "$_dirty" != true ]; then
                    log_info "Изменений нет"
                    press_any_key
                    continue
                fi
                _apply_now=true
                ;;
            0|"")
                if [ "$_dirty" != true ]; then return 0; fi
                read_line _yn "  ${BOLD}Есть неприменённые изменения. Применить перед выходом? [y/N]:${NC} "
                if [[ "$_yn" =~ ^[yY] ]]; then
                    _apply_now=true
                else
                    return 0
                fi
                ;;
            *) continue ;;
        esac

        if [ "$_apply_now" = true ]; then
            if zapret2_v2_command set "$_win" "$_len" "$_rel"; then
                load_nft_settings
                _win="$ZAPRET2_V2_WIN" _len="$ZAPRET2_V2_LEN" _rel="$ZAPRET2_V2_RELEASE"
                press_any_key
                { [ "$_choice" = "0" ] || [ -z "$_choice" ]; } && return 0
            else
                load_nft_settings
                press_any_key
            fi
        fi
    done
}

_tui_zapret2_v1_params_menu() {
    local _out="$ZAPRET2_OUT_RANGE" _in="$ZAPRET2_IN_RANGE" _split="$ZAPRET2_SPLIT_LEN"
    local _ws="$ZAPRET2_WIN_SYNACK" _wa="$ZAPRET2_WIN_ACK"
    local _dirty _choice _yn _apply_now

    while true; do
        _dirty=false
        if [ "$_out" != "$ZAPRET2_OUT_RANGE" ] || [ "$_in" != "$ZAPRET2_IN_RANGE" ] ||
           [ "$_split" != "$ZAPRET2_SPLIT_LEN" ] || [ "$_ws" != "$ZAPRET2_WIN_SYNACK" ] ||
           [ "$_wa" != "$ZAPRET2_WIN_ACK" ]; then
            _dirty=true
        fi

        clear_screen
        draw_header "ПАРАМЕТРЫ ZAPRET2 V1"
        echo ""
        if [ "$_dirty" = true ]; then
            echo -e "  ${YELLOW}● Есть неприменённые изменения — выберите [6] чтобы применить.${NC}"
        else
            echo -e "  ${DIM}Выберите параметр для изменения. После правок нажмите [6] для применения.${NC}"
        fi
        echo ""
        echo -e "  ${CYAN}[1]${NC} out-range                     [${_out}]$(_tui_z2_changed_mark "$_out" "$ZAPRET2_OUT_RANGE")"
        echo -e "  ${CYAN}[2]${NC} in-range                      [${_in}]$(_tui_z2_changed_mark "$_in" "$ZAPRET2_IN_RANGE")"
        echo -e "  ${CYAN}[3]${NC} Длина фрагмента (split len)   [${_split}]${DIM}  50–1000 байт${NC}$(_tui_z2_changed_mark "$_split" "$ZAPRET2_SPLIT_LEN")"
        echo -e "  ${CYAN}[4]${NC} Окно SYN+ACK                  [${_ws}]${DIM}  10–65535 байт${NC}$(_tui_z2_changed_mark "$_ws" "$ZAPRET2_WIN_SYNACK")"
        echo -e "  ${CYAN}[5]${NC} Окно ACK                      [${_wa}]${DIM}  1–65535${NC}$(_tui_z2_changed_mark "$_wa" "$ZAPRET2_WIN_ACK")"
        echo ""
        if [ "$_dirty" = true ]; then
            echo -e "  ${GREEN}[6]${NC} ${BOLD}Применить изменения${NC}           ${DIM}(сохранить и перезапустить службу)${NC}"
        else
            echo -e "  ${DIM}[6] Применить изменения           (нет изменений)${NC}"
        fi
        echo -e "  ${DIM}[0] Назад${NC}"
        echo ""

        _choice=$(read_choice "выбор" "0")
        _apply_now=false
        case "$_choice" in
            1) local _v=""; echo ""; read_line _v "  out-range [${_out}]: "; [ -n "$_v" ] && _out="$_v" ;;
            2) local _v=""; echo ""; read_line _v "  in-range [${_in}]: "; [ -n "$_v" ] && _in="$_v" ;;
            3) _tui_z2_read_int _split "Длина фрагмента (split len), байт" 50 1000 || press_any_key ;;
            4) _tui_z2_read_int _ws "Окно SYN+ACK, байт" 10 65535 || press_any_key ;;
            5) _tui_z2_read_int _wa "Окно ACK" 1 65535 || press_any_key ;;
            6|a|A)
                if [ "$_dirty" != true ]; then
                    log_info "Изменений нет"
                    press_any_key
                    continue
                fi
                _apply_now=true
                ;;
            0|"")
                if [ "$_dirty" != true ]; then return 0; fi
                read_line _yn "  ${BOLD}Есть неприменённые изменения. Применить перед выходом? [y/N]:${NC} "
                if [[ "$_yn" =~ ^[yY] ]]; then
                    _apply_now=true
                else
                    return 0
                fi
                ;;
            *) continue ;;
        esac

        if [ "$_apply_now" = true ]; then
            ZAPRET2_OUT_RANGE="$_out" ZAPRET2_IN_RANGE="$_in" ZAPRET2_SPLIT_LEN="$_split"
            ZAPRET2_WIN_SYNACK="$_ws" ZAPRET2_WIN_ACK="$_wa"
            save_nft_settings
            if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
                zapret2_update_config || true
            else
                log_success "Параметры Zapret2 v1 сохранены"
            fi
            load_nft_settings
            _out="$ZAPRET2_OUT_RANGE" _in="$ZAPRET2_IN_RANGE" _split="$ZAPRET2_SPLIT_LEN"
            _ws="$ZAPRET2_WIN_SYNACK" _wa="$ZAPRET2_WIN_ACK"
            press_any_key
            [ "$_choice" = "0" ] || [ -z "$_choice" ] && return 0
        fi
    done
}

tui_zapret2_profile_params() {
    case "$ZAPRET2_PROFILE" in
        v3.1) _tui_zapret2_v31_params_menu ;;
        v6)   log_info "Профиль v6 работает без дополнительных параметров"; press_any_key ;;
        v5)   _tui_zapret2_v5_params_menu ;;
        v4)   _tui_zapret2_v4_params_menu ;;
        v3)   _tui_zapret2_v3_params_menu ;;
        v2)   _tui_zapret2_v2_params_menu ;;
        *)    _tui_zapret2_v1_params_menu ;;
    esac
}

tui_zapret2_reset_defaults() {
    echo ""
    echo -e "  ${BOLD}Сброс параметров Zapret2 к значениям по умолчанию:${NC}"
    echo -e "    v3.1: hold ${ZAPRET2_DEFAULT_V31_HOLD}  total ${ZAPRET2_DEFAULT_V31_TOTAL}/${ZAPRET2_DEFAULT_V31_SEG}  sh ${ZAPRET2_DEFAULT_V31_CHOP}/${ZAPRET2_DEFAULT_V31_SH_LIMIT}  nots ${ZAPRET2_DEFAULT_V31_NOTS}  fb ${ZAPRET2_DEFAULT_V31_FB}"
    echo -e "    v5:   burst ${ZAPRET2_DEFAULT_V5_BURST}  пауза ${ZAPRET2_DEFAULT_V5_BURST_WINDOW}/${ZAPRET2_DEFAULT_V5_WINDOW}мс  сброс ${ZAPRET2_DEFAULT_V5_IDLE_RESET_MID}/${ZAPRET2_DEFAULT_V5_IDLE_RESET}мс  sh ${ZAPRET2_DEFAULT_V5_SH_CHOP}/${ZAPRET2_DEFAULT_V5_SH_LIMIT}"
    echo -e "    v4:   hold ${ZAPRET2_DEFAULT_V4_WIN}  ACK ${ZAPRET2_DEFAULT_V4_ACK_WIN}  sh ${ZAPRET2_DEFAULT_V4_SPLIT}/${ZAPRET2_DEFAULT_V4_RELEASE}  PAWS ${ZAPRET2_DEFAULT_V4_TOTAL_MIN}–${ZAPRET2_DEFAULT_V4_TOTAL_MAX}"
    echo -e "    v3:   окно ${ZAPRET2_DEFAULT_V3_HOLD}  поток ${ZAPRET2_DEFAULT_V3_TOTAL}  фрагмент ${ZAPRET2_DEFAULT_V3_CHOP}"
    echo -e "    v2:   win ${ZAPRET2_DEFAULT_V2_WIN}  len ${ZAPRET2_DEFAULT_V2_LEN}  порог ${ZAPRET2_DEFAULT_V2_RELEASE}"
    echo -e "    v1:   split ${ZAPRET2_DEFAULT_SPLIT_LEN}  win ${ZAPRET2_DEFAULT_WIN_SYNACK}/${ZAPRET2_DEFAULT_WIN_ACK}  NFQUEUE ${ZAPRET2_DEFAULT_QNUM}"
    echo ""
    local _yn; read_line _yn "  ${BOLD}Сбросить и применить? [y/N]:${NC} "
    if [[ ! "$_yn" =~ ^[yY] ]]; then
        log_info "Отменено"
        return 0
    fi
    ZAPRET2_OUT_RANGE="$ZAPRET2_DEFAULT_OUT_RANGE"
    ZAPRET2_IN_RANGE="$ZAPRET2_DEFAULT_IN_RANGE"
    ZAPRET2_SPLIT_LEN="$ZAPRET2_DEFAULT_SPLIT_LEN"
    ZAPRET2_WIN_SYNACK="$ZAPRET2_DEFAULT_WIN_SYNACK"
    ZAPRET2_WIN_ACK="$ZAPRET2_DEFAULT_WIN_ACK"
    ZAPRET2_V2_WIN="$ZAPRET2_DEFAULT_V2_WIN"
    ZAPRET2_V2_LEN="$ZAPRET2_DEFAULT_V2_LEN"
    ZAPRET2_V2_RELEASE="$ZAPRET2_DEFAULT_V2_RELEASE"
    ZAPRET2_IOS="$ZAPRET2_DEFAULT_IOS"
    ZAPRET2_IOS_MSS="$ZAPRET2_DEFAULT_IOS_MSS"
    ZAPRET2_V3_HOLD="$ZAPRET2_DEFAULT_V3_HOLD"
    ZAPRET2_V3_TOTAL="$ZAPRET2_DEFAULT_V3_TOTAL"
    ZAPRET2_V3_CHOP="$ZAPRET2_DEFAULT_V3_CHOP"
    ZAPRET2_V3_OTHER_FRAGMENT=on
    ZAPRET2_V3_IN_BYTES="$ZAPRET2_DEFAULT_V3_QUEUE_BYTES"
    ZAPRET2_V3_OUT_BYTES="$ZAPRET2_DEFAULT_V3_QUEUE_BYTES"
    ZAPRET2_V31_SCHEMA_REV=2
    ZAPRET2_V31_HOLD="$ZAPRET2_DEFAULT_V31_HOLD"
    ZAPRET2_V31_TOTAL="$ZAPRET2_DEFAULT_V31_TOTAL"
    ZAPRET2_V31_SEG="$ZAPRET2_DEFAULT_V31_SEG"
    ZAPRET2_V31_CHOP="$ZAPRET2_DEFAULT_V31_CHOP"
    ZAPRET2_V31_SH_LIMIT="$ZAPRET2_DEFAULT_V31_SH_LIMIT"
    ZAPRET2_V31_OTHER_FRAGMENT="$ZAPRET2_DEFAULT_V31_OTHER_FRAGMENT"
    ZAPRET2_V31_NOTS="$ZAPRET2_DEFAULT_V31_NOTS"
    ZAPRET2_V31_SHORTCH="$ZAPRET2_DEFAULT_V31_SHORTCH"
    ZAPRET2_V31_IN_BYTES="$ZAPRET2_DEFAULT_V31_IN_BYTES"
    ZAPRET2_V31_OUT_BYTES="$ZAPRET2_DEFAULT_V31_OUT_BYTES"
    ZAPRET2_V31_FB="$ZAPRET2_DEFAULT_V31_FB"
    ZAPRET2_V31_FB_FAIL="$ZAPRET2_DEFAULT_V31_FB_FAIL"
    ZAPRET2_V31_FB_STALL="$ZAPRET2_DEFAULT_V31_FB_STALL"
    ZAPRET2_V31_FB_GRACE="$ZAPRET2_DEFAULT_V31_FB_GRACE"
    ZAPRET2_V31_FB_FWIN="$ZAPRET2_DEFAULT_V31_FB_FWIN"
    ZAPRET2_V31_FB_TTL="$ZAPRET2_DEFAULT_V31_FB_TTL"
    ZAPRET2_V31_FB_BURST="$ZAPRET2_DEFAULT_V31_FB_BURST"
    ZAPRET2_V31_FB_BWIN="$ZAPRET2_DEFAULT_V31_FB_BWIN"
    ZAPRET2_V31_FB_WIN="$ZAPRET2_DEFAULT_V31_FB_WIN"
    ZAPRET2_V31_FB_MID="$ZAPRET2_DEFAULT_V31_FB_MID"
    ZAPRET2_V31_FB_BMID="$ZAPRET2_DEFAULT_V31_FB_BMID"
    ZAPRET2_V31_FB_RESET="$ZAPRET2_DEFAULT_V31_FB_RESET"
    ZAPRET2_V31_PREV_PROFILE=v3
    ZAPRET2_V31_IOS=normal
    ZAPRET2_V31_IOS_MSS=92
    ZAPRET2_V4_WIN="$ZAPRET2_DEFAULT_V4_WIN" ZAPRET2_V4_ACK_WIN="$ZAPRET2_DEFAULT_V4_ACK_WIN"
    ZAPRET2_V4_SPLIT="$ZAPRET2_DEFAULT_V4_SPLIT" ZAPRET2_V4_RELEASE="$ZAPRET2_DEFAULT_V4_RELEASE"
    ZAPRET2_V4_IN_BYTES="$ZAPRET2_DEFAULT_V4_IN_BYTES" ZAPRET2_V4_OUT_BYTES="$ZAPRET2_DEFAULT_V4_OUT_BYTES"
    ZAPRET2_V4_TOTAL_MIN="$ZAPRET2_DEFAULT_V4_TOTAL_MIN" ZAPRET2_V4_TOTAL_MAX="$ZAPRET2_DEFAULT_V4_TOTAL_MAX"
    ZAPRET2_V4_PREV_PROFILE=v3.1
    ZAPRET2_V4_IOS=split ZAPRET2_V4_IOS_MSS=92
    ZAPRET2_V5_BURST="$ZAPRET2_DEFAULT_V5_BURST" ZAPRET2_V5_BURST_WINDOW="$ZAPRET2_DEFAULT_V5_BURST_WINDOW"
    ZAPRET2_V5_WINDOW="$ZAPRET2_DEFAULT_V5_WINDOW" ZAPRET2_V5_IDLE_RESET_MID="$ZAPRET2_DEFAULT_V5_IDLE_RESET_MID"
    ZAPRET2_V5_BURST_MID="$ZAPRET2_DEFAULT_V5_BURST_MID" ZAPRET2_V5_IDLE_RESET="$ZAPRET2_DEFAULT_V5_IDLE_RESET"
    ZAPRET2_V5_SH_CHOP="$ZAPRET2_DEFAULT_V5_SH_CHOP" ZAPRET2_V5_SH_LIMIT="$ZAPRET2_DEFAULT_V5_SH_LIMIT"
    ZAPRET2_V5_OTHER_FRAGMENT="$ZAPRET2_DEFAULT_V5_OTHER_FRAGMENT"
    ZAPRET2_V5_IN_BYTES="$ZAPRET2_DEFAULT_V5_IN_BYTES" ZAPRET2_V5_OUT_BYTES="$ZAPRET2_DEFAULT_V5_OUT_BYTES"
    ZAPRET2_V6_PREV_PROFILE=v3.1
    ZAPRET2_V5_PREV_PROFILE=v3.1
    ZAPRET2_V5_IOS=split ZAPRET2_V5_IOS_MSS=92
    ZAPRET2_PREV_PROFILE="$ZAPRET2_DEFAULT_PREV_PROFILE"
    ZAPRET2_QNUM="$ZAPRET2_DEFAULT_QNUM"
    ZAPRET2_FWMARK="$ZAPRET2_DEFAULT_FWMARK"
    ZAPRET2_UID="$ZAPRET2_DEFAULT_UID"
    ZAPRET2_GID="$ZAPRET2_DEFAULT_GID"
    save_nft_settings
    [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config
    log_success "Настройки сброшены к дефолту"
    if [ "$ZAPRET2_PROFILE" = v1 ] || [ "$ZAPRET2_PROFILE" = v2 ] || [ "$ZAPRET2_PROFILE" = v4 ]; then
        echo ""
        zapret2_check_wscale "false"
    fi
}

tui_zapret2_instances() {
    local _choice _port _profile _answer
    while true; do
        clear_screen
        draw_header "ЭКЗЕМПЛЯРЫ ZAPRET2"
        zapret2_instance_status
        echo "  [1] Добавить   [2] Запустить   [3] Остановить   [4] Удалить   [0] Назад"
        _choice=$(read_choice "выбор" "0")
        case "$_choice" in
            0) return ;;
            1|2|3|4) read_line _port "  Публичный TCP-порт: " ;;
            *) continue ;;
        esac
        case "$_choice" in
            1)
                read_line _profile "  Профиль v3.1/v6/v5/v4/v3/v2/v1 [v3.1]: "
                zapret2_instance_command add "$_port" "${_profile:-v3.1}" ;;
            2) zapret2_instance_command start "$_port" ;;
            3) zapret2_instance_command stop "$_port" ;;
            4)
                read_line _answer "  Удалить экземпляр :${_port}? [y/N]: "
                [[ "$_answer" != [yY] ]] || zapret2_instance_command remove "$_port" ;;
        esac
        press_any_key
    done
}

tui_zapret2_menu() {
    while true; do
        local _current_ios="$ZAPRET2_IOS" _current_mss="$ZAPRET2_IOS_MSS"
        [ "$ZAPRET2_PROFILE" != v3.1 ] || { _current_ios="$ZAPRET2_V31_IOS"; _current_mss="$ZAPRET2_V31_CHOP"; }
        [ "$ZAPRET2_PROFILE" != v4 ] || { _current_ios="$ZAPRET2_V4_IOS"; _current_mss="$ZAPRET2_V4_IOS_MSS"; }
        [ "$ZAPRET2_PROFILE" != v5 ] || { _current_ios="$ZAPRET2_V5_IOS"; _current_mss="$ZAPRET2_V5_SH_CHOP"; }
        clear_screen
        draw_header "ZAPRET2 MTPROTO FIX"
        echo ""
        echo -e "  Статус:   $(zapret2_status)"
        echo -e "  Профиль:  ${BOLD}$(_tui_zapret2_profile_label)${NC}"

        if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
            local _svc_status="${DIM}не установлена${NC}"
            if systemctl is-enabled "$ZAPRET2_SERVICE" &>/dev/null 2>&1 || systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null 2>&1; then
                if systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null 2>&1; then
                    _svc_status="${GREEN}работает${NC}"
                else
                    _svc_status="${YELLOW}остановлена${NC}"
                fi
            fi
            local _nft_status="${RED}таблица не найдена${NC}"
            nft list table ip "${ZAPRET2_NFT_TABLE}" &>/dev/null 2>&1 && _nft_status="${GREEN}ip ${ZAPRET2_NFT_TABLE}${NC}"
            echo -e "  Служба:   ${_svc_status} · NFT: ${_nft_status}"
        fi

        local _params_line=""
        case "$ZAPRET2_PROFILE" in
            v3.1)
                local _fb_s="выкл"; [ "$ZAPRET2_V31_FB" = 1 ] && _fb_s="вкл (fails=${ZAPRET2_V31_FB_FAIL}, ttl=${ZAPRET2_V31_FB_TTL}с)"
                _params_line="hold=${ZAPRET2_V31_HOLD}, PAWS=${ZAPRET2_V31_TOTAL}/${ZAPRET2_V31_SEG}, sh=${ZAPRET2_V31_CHOP}/${ZAPRET2_V31_SH_LIMIT}, nots=${ZAPRET2_V31_NOTS}, fb=${_fb_s}, бюджет=${ZAPRET2_V31_IN_BYTES}/${ZAPRET2_V31_OUT_BYTES}" ;;
            v6) _params_line="единый режим для всех устройств" ;;
            v5) _params_line="burst=${ZAPRET2_V5_BURST}, пауза=${ZAPRET2_V5_BURST_WINDOW}/${ZAPRET2_V5_WINDOW}мс, сброс=${ZAPRET2_V5_IDLE_RESET_MID}/${ZAPRET2_V5_IDLE_RESET}мс (mid=${ZAPRET2_V5_BURST_MID}), sh=${ZAPRET2_V5_SH_CHOP}/${ZAPRET2_V5_SH_LIMIT} (ост.=${ZAPRET2_V5_OTHER_FRAGMENT}), бюджет=${ZAPRET2_V5_IN_BYTES}/${ZAPRET2_V5_OUT_BYTES}" ;;
            v4) _params_line="hold=${ZAPRET2_V4_WIN}, ACK=${ZAPRET2_V4_ACK_WIN}, sh=${ZAPRET2_V4_SPLIT}/${ZAPRET2_V4_RELEASE}, PAWS=${ZAPRET2_V4_TOTAL_MIN}-${ZAPRET2_V4_TOTAL_MAX}, бюджет=${ZAPRET2_V4_IN_BYTES}/${ZAPRET2_V4_OUT_BYTES}" ;;
            v3) _params_line="окно=${ZAPRET2_V3_HOLD}, поток=${ZAPRET2_V3_TOTAL}, фрагмент=${ZAPRET2_V3_CHOP}, бюджет=${ZAPRET2_V3_IN_BYTES}/${ZAPRET2_V3_OUT_BYTES}" ;;
            v2) _params_line="win=${ZAPRET2_V2_WIN}, len=${ZAPRET2_V2_LEN}, порог=${ZAPRET2_V2_RELEASE}" ;;
            *)  _params_line="split=${ZAPRET2_SPLIT_LEN}, win=${ZAPRET2_WIN_SYNACK}/${ZAPRET2_WIN_ACK}, out=${ZAPRET2_OUT_RANGE}" ;;
        esac
        echo -e "  Параметры: ${DIM}${_params_line}${NC}"
        if [ "$ZAPRET2_PROFILE" = v6 ]; then
            echo -e "  Сеть:      ${DIM}порт=$(zapret2_main_port) · NFQUEUE=$(zapret2_queue_spec) (×$(zapret2_instance_count)) · iOS=общий${NC}"
        else
            echo -e "  Сеть:      ${DIM}порт=$(zapret2_main_port) · NFQUEUE=$(zapret2_queue_spec) (×$(zapret2_instance_count)) · iOS=${_current_ios}$([ "$ZAPRET2_PROFILE" != v3 ] && [ "$ZAPRET2_PROFILE" != v3.1 ] && [ "$ZAPRET2_PROFILE" != v5 ] && echo " (MSS ${_current_mss})")${NC}"
        fi
        if [ "${ZAPRET2_DEBUG:-false}" = "true" ]; then
            echo -e "  Debug:     ${YELLOW}включён${NC} ${DIM}(${ZAPRET2_DEBUG_LOG})${NC}"
        fi
        if zapret2_wscale_opt_applied; then
            echo -e "  Буфер TCP: ${GREEN}оптимизирован${NC} ${DIM}(wscale 9)${NC}"
        fi
        echo ""

        local -a _m=(back)
        echo -e "  ${DIM}── Профиль и настройки ──────────────────────────${NC}"
        tui_menu_item _m profile "$CYAN" "Выбрать профиль          ${DIM}(сейчас: $(_tui_zapret2_profile_label))${NC}"
        if [ "$ZAPRET2_PROFILE" = v6 ]; then
            tui_menu_item _m params "$DIM" "${DIM}Параметры профиля v6     (не требуются)${NC}"
            tui_menu_item _m ios    "$DIM" "${DIM}Режим iOS                (общий для всех устройств)${NC}"
        else
            tui_menu_item _m params "$CYAN" "Параметры профиля ${ZAPRET2_PROFILE}     ${DIM}(окно, фрагмент, PAWS и др.)${NC}"
            if [ "$ZAPRET2_PROFILE" = v3 ] || [ "$ZAPRET2_PROFILE" = v3.1 ] || [ "$ZAPRET2_PROFILE" = v5 ]; then
                tui_menu_item _m ios "$CYAN" "Режим iOS                ${DIM}(${_current_ios})${NC}"
            else
                tui_menu_item _m ios "$CYAN" "Режим iOS                ${DIM}(${_current_ios}, MSS=${_current_mss})${NC}"
            fi
        fi
        tui_menu_item _m exclude  "$CYAN" "IP-исключения"
        tui_menu_item _m settings "$CYAN" "Сетевые и общие настройки ${DIM}(NFQUEUE, порты, IP, интерфейсы, Debug, сброс)${NC}"
        echo ""

        echo -e "  ${DIM}── Служба ───────────────────────────────────────${NC}"
        tui_menu_item _m install   "$GREEN" "Установить / переустановить"
        tui_menu_item _m instances "$CYAN"  "Дополнительные экземпляры по портам"
        if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
            tui_menu_item _m restart "$CYAN" "Перезапустить"
            if systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null 2>&1; then
                tui_menu_item _m toggle "$CYAN"  "Остановить"
            else
                tui_menu_item _m toggle "$GREEN" "Запустить"
            fi
            tui_menu_item _m remove "$RED" "Удалить"
        elif zapret2_has_residue; then
            tui_menu_item _m remove "$YELLOW" "Очистить следы неудачной установки"
        fi
        echo ""

        echo -e "  ${DIM}── Диагностика ──────────────────────────────────${NC}"
        tui_menu_item _m diag   "$CYAN" "Диагностика (wscale + NFT + queue)"
        tui_menu_item _m show   "$CYAN" "Показать конфиг, Lua и NFT"
        tui_menu_item _m logs   "$CYAN" "Логи службы$([ "${ZAPRET2_DEBUG:-false}" = "true" ] && echo " + Debug лог")"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        declare -F tui_show_notice >/dev/null && tui_show_notice
        local choice _act; choice=$(read_choice "выбор" "0")
        if ! _act=$(tui_menu_action _m "$choice"); then
            declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${choice}"
            continue
        fi
        case "$_act" in
            profile) tui_zapret2_profile_menu ;;
            params)  tui_zapret2_profile_params ;;
            ios)
                if [ "$ZAPRET2_PROFILE" = v6 ]; then
                    log_info "В профиле v6 отдельный режим iOS не требуется"
                    press_any_key
                    continue
                fi
                local _ios _mss
                if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
                    echo -e "  ${DIM}bypass/exclude — полный пропуск iOS; split — только нарезка ServerHello (92 B при sh=0); normal — PAWS без нарезки ServerHello (по умолчанию).${NC}"
                elif [ "$ZAPRET2_PROFILE" = v3 ]; then
                    echo -e "  ${DIM}bypass — полный пропуск iOS; exclude/split — только фрагментация ответа; normal — обычная обработка.${NC}"
                elif [ "$ZAPRET2_PROFILE" = v5 ]; then
                    echo -e "  ${DIM}bypass/exclude — полный пропуск iOS; split — мимо лимитера, только нарезка ServerHello; normal — через общий лимитер.${NC}"
                else
                    echo -e "  ${DIM}bypass/exclude — полный пропуск iOS; split — только дробление ServerHello; normal — обычная обработка.${NC}"
                fi
                read_line _ios "  Режим iOS (bypass/exclude/split/normal) [${_current_ios}]: "
                if [ "$ZAPRET2_PROFILE" != v3 ] && [ "$ZAPRET2_PROFILE" != v3.1 ] && [ "$ZAPRET2_PROFILE" != v5 ]; then
                    read_line _mss "  MSS для iOS, байт [${_current_mss}]: "
                fi
                local _send_mss="${_mss:-$_current_mss}"
                [ "$ZAPRET2_PROFILE" != v3.1 ] || _send_mss="$ZAPRET2_V31_IOS_MSS"
                [ "$ZAPRET2_PROFILE" != v5 ] || _send_mss="$ZAPRET2_V5_IOS_MSS"
                zapret2_ios_command set "${_ios:-$_current_ios}" "$_send_mss"
                load_nft_settings
                press_any_key ;;
            exclude)   tui_zapret2_exclude_menu ;;
            settings)  tui_zapret2_settings ;;
            install)   zapret2_install; press_any_key ;;
            instances) tui_zapret2_instances ;;
            restart)
                if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
                    zapret2_start_existing
                    systemctl status "$ZAPRET2_SERVICE" --no-pager -l 2>/dev/null || true
                fi
                press_any_key ;;
            toggle)
                if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
                    if systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null 2>&1; then
                        zapret2_stop
                    else
                        zapret2_start_existing
                    fi
                fi
                press_any_key ;;
            remove)
                if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
                    zapret2_remove
                elif zapret2_has_residue; then
                    echo ""
                    local _yn; read_line _yn "  ${BOLD}Очистить следы неудачной установки zapret2? [Y/n]:${NC} "
                    if [[ ! "$_yn" =~ ^[nN] ]]; then
                        zapret2_cleanup_failed_install
                    else
                        log_info "Отменено"
                    fi
                fi
                press_any_key ;;
            diag)
                if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
                    echo ""
                    echo -e "  ${BOLD}=== systemd ===${NC}"
                    systemctl status "$ZAPRET2_SERVICE" --no-pager -l 2>/dev/null || true
                    echo ""
                    echo -e "  ${BOLD}=== journal ===${NC}"
                    journalctl -u "$ZAPRET2_SERVICE" -n 20 --no-pager 2>/dev/null || true
                    echo ""
                    echo -e "  ${BOLD}=== NFQUEUE ===${NC}"
                    modprobe nfnetlink_queue 2>/dev/null || true
                    echo -e "  ${DIM}Используемые очереди: $(zapret2_queue_spec)${NC}"
                    local _zq _zn; _zn=$(zapret2_instance_count)
                    for ((_zq = ZAPRET2_QNUM; _zq < ZAPRET2_QNUM + _zn; _zq++)); do
                        if grep -q "^ *${_zq} " /proc/net/netfilter/nfnetlink_queue 2>/dev/null; then
                            echo -e "  ${GREEN}Очередь ${_zq} активна${NC}"
                        else
                            echo -e "  ${YELLOW}Очередь ${_zq} не найдена в системе${NC}"
                        fi
                    done
                    echo -e "  ${DIM}Все очереди:${NC}"
                    cat /proc/net/netfilter/nfnetlink_queue 2>/dev/null || echo "  unavailable"
                    echo ""
                    echo -e "  ${BOLD}=== NFT table ===${NC}"
                    nft list table ip "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
                    echo ""
                    echo -e "  ${BOLD}=== old limiter ===${NC}"
                    nft list table inet "${NFT_TABLE:-mtproxyl_limit}" 2>/dev/null || echo "  отсутствует"
                    zapret2_check_wscale "false"
                else
                    log_info "Zapret2 не установлен"
                fi
                press_any_key ;;
            show)
                if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
                    echo ""
                    echo -e "  ${BOLD}=== ${ZAPRET2_CONF} ===${NC}"
                    cat "$ZAPRET2_CONF" 2>/dev/null || echo "  (не найден)"
                    echo ""
                    echo -e "  ${BOLD}=== ${ZAPRET2_LUA} ===${NC}"
                    cat "$ZAPRET2_LUA" 2>/dev/null || echo "  (не найден)"
                    echo ""
                    echo -e "  ${BOLD}=== NFT table ip ${ZAPRET2_NFT_TABLE} ===${NC}"
                    nft list table ip "${ZAPRET2_NFT_TABLE}" 2>/dev/null || echo "  (таблица не найдена)"
                else
                    log_info "Zapret2 не установлен"
                fi
                press_any_key ;;
            logs)
                if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
                    echo ""
                    journalctl -u "$ZAPRET2_SERVICE" -n 30 --no-pager 2>/dev/null || log_warn "Логов нет"
                    if [ "${ZAPRET2_DEBUG:-false}" = "true" ] && [ -f "${ZAPRET2_DEBUG_LOG}" ]; then
                        echo ""
                        echo -e "  ${BOLD}=== ${ZAPRET2_DEBUG_LOG} (tail -100) ===${NC}"
                        tail -100 "${ZAPRET2_DEBUG_LOG}"
                    fi
                else
                    log_info "Zapret2 не установлен"
                fi
                press_any_key ;;
            back) return ;;
        esac
    done
}

tui_zapret2_exclude_menu() {
    local _action _entry _list
    while true; do
        clear_screen
        draw_header "IP-ИСКЛЮЧЕНИЯ ZAPRET2"
        _list=$(zapret2_exclude_command list)
        printf '\n%s\n\n' "${_list:-Список пуст}"
        echo -e "  ${GREEN}[1]${NC} Добавить IPv4 или подсеть"
        echo -e "  ${RED}[2]${NC} Удалить запись"
        echo -e "  ${DIM}[0]${NC} Назад"
        case "$(read_choice "выбор" "0")" in
            1) _action=add ;;
            2) _action=remove ;;
            0) return ;;
            *) continue ;;
        esac
        read_line _entry "  IPv4 или подсеть в формате CIDR: "
        [ -n "$_entry" ] || continue
        zapret2_exclude_command "$_action" "$_entry"
        press_any_key
    done
}

tui_zapret2_settings() {
    while true; do
        clear_screen
        draw_header "СЕТЕВЫЕ И ОБЩИЕ НАСТРОЙКИ ZAPRET2"
        echo ""
        echo -e "  ${DIM}Изменение параметров обновляет конфиг, правила NFT и перезапускает службу.${NC}"
        echo ""
        local -a _m=(back)
        local _mport_note="из конфига"
        [ -n "${ZAPRET2_PORT:-}" ] && _mport_note="задан вручную"
        tui_menu_item _m main_port   "$CYAN" "Основной порт      [$(zapret2_main_port)]  ${DIM}— ${_mport_note}${NC}"
        tui_menu_item _m extra_ports "$CYAN" "Доп. порты         [${ZAPRET2_EXTRA_PORTS:-нет}]  ${DIM}— через запятую, можно диапазоны${NC}"
        local _ipf="${DIM}выключен${NC}"
        [ "${ZAPRET2_FILTER_IP_ENABLED:-false}" = "true" ] && [ -n "${ZAPRET2_FILTER_IP:-}" ] \
            && _ipf="${ZAPRET2_FILTER_IP}"
        tui_menu_item _m filter_ip "$CYAN" "Фильтр по IP       [${_ipf}]  ${DIM}— правила только для этого адреса${NC}"
        tui_menu_item _m ifaces    "$CYAN" "Мимо очереди       [${ZAPRET2_EXCLUDE_IFACES:-нет}]  ${DIM}— интерфейсы VPN${NC}"
        local _z_hook_note="авто"
        case "${ZAPRET2_HOOK:-auto}" in
            forward) _z_hook_note="forward (вручную)" ;;
            host)    _z_hook_note="хост (вручную)" ;;
            *) zapret2_is_bridge_target && _z_hook_note="авто → forward" || _z_hook_note="авто → хост" ;;
        esac
        tui_menu_item _m hook  "$CYAN" "Цепочка NFT        [${_z_hook_note}]  ${DIM}— forward для цели в контейнере${NC}"
        tui_menu_item _m qnum  "$CYAN" "NFQUEUE            [${ZAPRET2_QNUM}]  ${DIM}— номер первой очереди${NC}"
        local _z_inst="${ZAPRET2_INSTANCES:-auto}"
        [ "$_z_inst" = "auto" ] && _z_inst="авто → $(zapret2_instance_count)"
        tui_menu_item _m inst   "$CYAN" "Экземпляры nfqws2  [${_z_inst}]  ${DIM}— очереди $(zapret2_queue_spec)${NC}"
        tui_menu_item _m fwmark "$CYAN" "fwmark             [${ZAPRET2_FWMARK}]"
        tui_menu_item _m uidgid "$CYAN" "UID:GID            [${ZAPRET2_UID}:${ZAPRET2_GID}]  ${DIM}— сброс привилегий nfqws2${NC}"
        if [ "${ZAPRET2_DEBUG:-false}" = "true" ]; then
            tui_menu_item _m debug "$CYAN" "Debug лог          ${YELLOW}[включён]${NC}"
        else
            tui_menu_item _m debug "$CYAN" "Debug лог          ${DIM}[выключен]${NC}"
        fi
        tui_menu_item _m wscale "$CYAN" "Проверка wscale / win ACK"
        if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
            tui_menu_item _m budget "$CYAN" "Бюджет очереди v3.1 [${ZAPRET2_V31_IN_BYTES}/${ZAPRET2_V31_OUT_BYTES}] ${DIM}— байт вход/выход${NC}"
        elif [ "$ZAPRET2_PROFILE" = v3 ]; then
            tui_menu_item _m budget "$CYAN" "Бюджет очереди v3  [${ZAPRET2_V3_IN_BYTES}/${ZAPRET2_V3_OUT_BYTES}] ${DIM}— байт вход/выход${NC}"
        fi
        local _z_bridge="false"
        if zapret2_is_bridge_target; then
            _z_bridge="true"
            tui_menu_item _m bridge "$CYAN" "Фильтр по IP контейнера [${DETECT_BRIDGE_STRATEGY:-simple}]"
        fi
        tui_menu_item _m reset "$YELLOW" "Сбросить настройки к дефолту"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        declare -F tui_show_notice >/dev/null && tui_show_notice
        local choice _act; choice=$(read_choice "выбор" "0")
        if ! _act=$(tui_menu_action _m "$choice"); then
            declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${choice}"
            continue
        fi
        case "$_act" in
            main_port)
                local _mp
                read_line _mp "  Основной порт [$(zapret2_main_port)] (пусто = авто): "
                if nft_set_param ZAPRET2_PORT "$_mp" && zapret2_in_effect; then zapret2_update_config; fi
                press_any_key ;;
            extra_ports)
                local _ep
                read_line _ep "  Доп. порты (8443,9000-9100 или пусто): "
                if nft_set_param ZAPRET2_EXTRA_PORTS "$_ep" && zapret2_in_effect; then zapret2_update_config; fi
                press_any_key ;;
            filter_ip)
                echo ""
                echo -e "  ${DIM}Только IPv4: список через запятую или «server» (SERVER_IPS).${NC}"
                echo -e "  ${DIM}«off» — выключить фильтр, «auto» — определить адрес заново.${NC}"
                local _fip; read_line _fip "  IP [${ZAPRET2_FILTER_IP:-не задан}]: "
                case "${_fip,,}" in
                    "") ;;
                    off|нет|выкл)
                        ZAPRET2_FILTER_IP_ENABLED="false"; save_nft_settings
                        log_success "Фильтр по IP выключен — правила ловят весь трафик на порту"
                        [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config ;;
                    auto)
                        local _det; _det=$(zapret2_detect_local_ip 2>/dev/null)
                        if zapret2_validate_ipv4 "${_det:-}"; then
                            ZAPRET2_FILTER_IP="$_det"; ZAPRET2_FILTER_IP_ENABLED="true"
                            save_nft_settings
                            log_success "Фильтр по IP = ${_det}"
                            [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config
                        else
                            log_error "Не удалось определить IPv4 сервера — задайте адрес вручную"
                        fi ;;
                    *)
                        if _validate_nft_addr_list "$_fip" >/dev/null; then
                            ZAPRET2_FILTER_IP="$_fip"; ZAPRET2_FILTER_IP_ENABLED="true"
                            save_nft_settings
                            log_success "Фильтр по IP = ${_fip}"
                            [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config
                        else
                            log_error "Нужен IPv4-адрес или список через запятую, например 192.0.2.1,192.0.2.2"
                        fi ;;
                esac
                press_any_key ;;
            ifaces)
                echo ""
                local _present; _present=$(zapret2_tunnel_ifaces_present); _present="${_present% }"
                echo -e "  ${DIM}Интерфейсы через пробел (можно с «*»). «auto»${_present:+ (${_present})}, «std» (${ZAPRET2_DEFAULT_EXCLUDE_IFACES}), «off».${NC}"
                local _ifs; read_line _ifs "  Интерфейсы [${ZAPRET2_EXCLUDE_IFACES:-нет}]: "
                case "${_ifs,,}" in
                    "") ;;
                    off|нет|выкл)
                        ZAPRET2_EXCLUDE_IFACES=""; save_nft_settings
                        log_success "Ничего не исключаем"
                        [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config ;;
                    auto|авто)
                        if [ -z "$_present" ]; then
                            log_warn "Туннелей на сервере не видно — список не меняем"
                        else
                            ZAPRET2_EXCLUDE_IFACES="$_present"; save_nft_settings
                            log_success "Мимо очереди: ${ZAPRET2_EXCLUDE_IFACES}"
                            [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config
                        fi ;;
                    std)
                        ZAPRET2_EXCLUDE_IFACES="$ZAPRET2_DEFAULT_EXCLUDE_IFACES"; save_nft_settings
                        log_success "Мимо очереди: ${ZAPRET2_EXCLUDE_IFACES}"
                        [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config ;;
                    *)
                        if [[ "$_ifs" =~ ^[A-Za-z0-9_.*@:-]+([[:space:]]+[A-Za-z0-9_.*@:-]+)*$ ]]; then
                            ZAPRET2_EXCLUDE_IFACES="$_ifs"; save_nft_settings
                            log_success "Мимо очереди: ${ZAPRET2_EXCLUDE_IFACES}"
                            [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config
                        else
                            log_error "Только имена интерфейсов через пробел, например: wg0 tun*"
                        fi ;;
                esac
                press_any_key ;;
            hook)
                echo ""
                echo -e "  ${BOLD}Куда вешать правила очереди${NC}"
                echo -e "  ${DIM}[1]${NC} Авто    — по результату определения ${DIM}(сейчас: $(zapret2_is_bridge_target && echo forward || echo хост))${NC}"
                echo -e "  ${DIM}[2]${NC} Хост    — prerouting и postrouting"
                echo -e "  ${DIM}[3]${NC} Forward — цель в контейнере"
                local _zh; _zh=$(read_choice "выбор" "0")
                case "$_zh" in
                    1) ZAPRET2_HOOK="auto"; save_nft_settings; log_success "Цепочка NFT: авто"
                       [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config ;;
                    2) ZAPRET2_HOOK="host"; save_nft_settings; log_success "Цепочка NFT: хост (prerouting/postrouting)"
                       [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config ;;
                    3) ZAPRET2_HOOK="forward"; save_nft_settings; log_success "Цепочка NFT: forward"
                       [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config ;;
                esac
                press_any_key ;;
            qnum)
                local _v; read_line _v "  NFQUEUE [${ZAPRET2_QNUM}]: "
                if [[ "$_v" =~ ^[0-9]+$ ]] && [ "$_v" -ge 0 ] && [ "$_v" -le 65535 ]; then
                    if ! ( ZAPRET2_QNUM=$((10#$_v)); zapret2_check_primary_queue ); then press_any_key; continue; fi
                    ZAPRET2_QNUM=$((10#$_v)); save_nft_settings
                    log_success "NFQUEUE = ${_v}"
                    [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config
                elif [ -n "$_v" ]; then log_error "Диапазон: 0..65535"; fi
                press_any_key ;;
            inst)
                echo ""
                echo -e "  ${DIM}auto — по числу ядер (до 8), число — вручную (1..16).${NC}"
                local _v; read_line _v "  Экземпляры [${ZAPRET2_INSTANCES:-auto}]: "
                if [ "$_v" = "auto" ] || { [[ "$_v" =~ ^[0-9]+$ ]] && [ "$_v" -ge 1 ] && [ "$_v" -le 16 ]; }; then
                    ZAPRET2_INSTANCES="$_v"; save_nft_settings
                    log_success "Экземпляров nfqws2: $(zapret2_instance_count) (очереди $(zapret2_queue_spec))"
                    [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config
                elif [ -n "$_v" ]; then log_error "auto или число 1..16"; fi
                press_any_key ;;
            fwmark)
                local _v; read_line _v "  fwmark [${ZAPRET2_FWMARK}]: "
                if [ -n "$_v" ]; then
                    ZAPRET2_FWMARK="$_v"; save_nft_settings
                    log_success "fwmark = ${_v}"
                    [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config
                fi
                press_any_key ;;
            uidgid)
                echo ""
                local _u; read_line _u "  UID [${ZAPRET2_UID}]: "; [ -n "$_u" ] || _u="$ZAPRET2_UID"
                local _g; read_line _g "  GID [${ZAPRET2_GID}]: "; [ -n "$_g" ] || _g="$ZAPRET2_GID"
                if [[ "$_u" =~ ^[0-9]+$ ]] && [[ "$_g" =~ ^[0-9]+$ ]] \
                   && [ "$_u" -le 65535 ] && [ "$_g" -le 65535 ]; then
                    ZAPRET2_UID="$_u"; ZAPRET2_GID="$_g"; save_nft_settings
                    log_success "UID:GID = ${_u}:${_g}"
                    [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config
                else
                    log_error "UID и GID — числа 0..65535"
                fi
                press_any_key ;;
            debug)
                if [ "${ZAPRET2_DEBUG:-false}" = "true" ]; then
                    local _yn; read_line _yn "  ${BOLD}Выключить debug лог? [Y/n]:${NC} "
                    if [[ ! "$_yn" =~ ^[nN] ]]; then
                        ZAPRET2_DEBUG="false"; save_nft_settings
                        log_success "Debug лог выключен"
                        [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config
                    fi
                else
                    echo -e "  ${YELLOW}⚠ Debug лог может быстро расти — выключите после отладки${NC}"
                    local _yn; read_line _yn "  ${BOLD}Включить debug лог? [Y/n]:${NC} "
                    if [[ ! "$_yn" =~ ^[nN] ]]; then
                        ZAPRET2_DEBUG="true"; save_nft_settings
                        log_success "Debug лог включён → ${ZAPRET2_DEBUG_LOG}"
                        [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config
                    fi
                fi
                press_any_key ;;
            wscale) zapret2_check_wscale "false"; press_any_key ;;
            budget)
                if [ "$ZAPRET2_PROFILE" != v3 ] && [ "$ZAPRET2_PROFILE" != v3.1 ]; then
                    log_error "Бюджет очереди доступен здесь для профилей v3 и v3.1 (для v4/v5 — в параметрах профиля)"
                    press_any_key; continue
                fi
                echo -e "  ${DIM}Учитываются заголовки, ACK и повторы. SYN/FIN/RST идут вне бюджета. 0 — без потолка.${NC}"
                local _cur_in="$ZAPRET2_V3_IN_BYTES" _cur_out="$ZAPRET2_V3_OUT_BYTES"
                if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
                    _cur_in="$ZAPRET2_V31_IN_BYTES"; _cur_out="$ZAPRET2_V31_OUT_BYTES"
                fi
                local _in_bytes _out_bytes
                read_line _in_bytes "  Клиент → сервер, байт [${_cur_in}]: "
                read_line _out_bytes "  Сервер → клиент, байт [${_cur_out}]: "
                _in_bytes="${_in_bytes:-$_cur_in}"
                _out_bytes="${_out_bytes:-$_cur_out}"
                if zapret2_validate_v3_bytes "$_in_bytes" && zapret2_validate_v3_bytes "$_out_bytes"; then
                    if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
                        ZAPRET2_V31_IN_BYTES="$_in_bytes"; ZAPRET2_V31_OUT_BYTES="$_out_bytes"
                    else
                        ZAPRET2_V3_IN_BYTES="$_in_bytes"; ZAPRET2_V3_OUT_BYTES="$_out_bytes"
                    fi
                    save_nft_settings
                    [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config
                else
                    log_error "Бюджет должен быть числом от 0 до 1048576 байт"
                fi
                press_any_key ;;
            bridge)
                if [ "$_z_bridge" != "true" ]; then
                    log_error "Пункт доступен только для цели в Docker bridge"
                    press_any_key; continue
                fi
                echo ""
                echo -e "  ${BOLD}Правила NFT для Docker bridge${NC}"
                echo -e "  ${DIM}[1]${NC} simple  — без фильтра по IP, только по портам"
                echo -e "  ${DIM}[2]${NC} precise — сузить правила до IP контейнера"
                local _bs; _bs=$(read_choice "выбор" "0")
                case "$_bs" in
                    1) DETECT_BRIDGE_STRATEGY="simple"
                       save_detect_settings 2>/dev/null || true
                       remove_bridge_watch_service
                       log_success "Docker bridge: simple (без фильтра по IP)"
                       [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config ;;
                    2) DETECT_BRIDGE_STRATEGY="precise"
                       save_detect_settings 2>/dev/null || true
                       log_success "Docker bridge: precise (фильтр по IP контейнера)"
                       [ "${ZAPRET2_APPLIED:-false}" = "true" ] && zapret2_update_config ;;
                esac
                press_any_key ;;
            reset) tui_zapret2_reset_defaults; press_any_key ;;
            back)  return ;;
        esac
    done
}
