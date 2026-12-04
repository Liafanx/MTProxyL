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

        if [ "$_zapret_active" != "true" ] || nft list table inet "${NFT_TABLE:-mtproxyl_limit}" &>/dev/null 2>&1; then
            echo -e "  ${BOLD}NFT лимитер:${NC} $(nft_status_line)"
        fi

        if [ "${IOS_FIX_ENABLED:-false}" = "true" ]; then
            echo -e "  ${BOLD}iOS фикс v1:${NC} $(ios_fix_status_line)"
        fi
        if [ "${IOS2_FIX_ENABLED:-false}" = "true" ]; then
            echo -e "  ${BOLD}iOS фикс v2:${NC} $(ios2_fix_status_line)"
        fi
        echo -e "  ${BOLD}MEKO оптим.:${NC} $(meko_opt_status)"
        echo ""

        # Текущие параметры (скрываем limiter если только zapret2 активен)
        if [ "$_zapret_active" != "true" ] || nft list table inet "${NFT_TABLE:-mtproxyl_limit}" &>/dev/null 2>&1; then
            echo -e "  ${DIM}Режим:   ${BOLD}${NFT_MODE}${NC}"
            if [ "$NFT_MODE" = "smart" ]; then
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
            else
                echo -e "  ${DIM}Rate:    ${NFT_RATE}${NC}"
                echo -e "  ${DIM}Burst:   ${NFT_BURST}${NC}"
            fi
            echo -e "  ${DIM}Timeout: ${NFT_METER_TIMEOUT}${NC}"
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

        echo -e "  ${BRIGHT_GREEN}[1]${NC}  ${BOLD}★ Smart By-MEKO${NC} ${DIM}(iOS/Android авторазделение + REJECT)${NC}"
        echo -e "  ${BRIGHT_CYAN}[2]${NC}  ${BOLD}Zapret2 MTProto fix${NC} ${DIM}(TCP disorder + badsum + window control)${NC}"
        echo ""
        echo -e "  ${CYAN}[3]${NC}  Применить NFT правила"
        echo -e "  ${CYAN}[4]${NC}  Удалить NFT правила"
        echo -e "  ${CYAN}[5]${NC}  Режим лимитера (Smart / Classic)"
        echo -e "  ${CYAN}[6]${NC}  Настройки NFT (rate / burst / timeout / IP)"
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
        echo -e "  ${CYAN}[7]${NC}  ${_counter_label}"
        # Флаг нужен и при разборе выбора: иначе скрытые пункты всё равно
        # срабатывают, если ввести их номер руками.
        local _limiter_items="false"
        if [ "$_zapret_active" != "true" ] || nft list table inet "${NFT_TABLE:-mtproxyl_limit}" &>/dev/null 2>&1; then
            _limiter_items="true"
            echo -e "  ${CYAN}[8]${NC}  Установить службу автозапуска"
            echo -e "  ${CYAN}[9]${NC}  Удалить службу"
            echo -e "  ${CYAN}[10]${NC} Добавить порт для текущих правил"
        fi
        echo ""
        echo -e "  ${CYAN}[11]${NC} Оптимизация By-MEKO (BBR, очереди, keepalive)"
        echo -e "  ${DIM}[12]${NC} Устаревшие настройки (iOS фиксы)"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")

         case "$choice" in
            2) tui_zapret2_menu ;;
            1)
                if ! offer_disable_zapret2 "Smart By-MEKO"; then press_any_key; continue; fi
                enable_smart_mode; press_any_key ;;
            3)
                if ! offer_disable_zapret2 "SYN limiter"; then press_any_key; continue; fi
                if [ -z "${PROXY_PORT:-}" ]; then
                    log_error "Порт прокси не задан — запустите прокси"
                    press_any_key; continue
                fi
                apply_nft_rules || true
                press_any_key ;;
            4)
                remove_nft_rules || true; press_any_key ;;
            5)
                if ! offer_disable_zapret2 "SYN limiter"; then press_any_key; continue; fi
                tui_nft_presets ;;
            6)
                if ! offer_disable_zapret2 "SYN limiter"; then press_any_key; continue; fi
                tui_nft_settings ;;
            7) show_nft_drop_counter || true ;;
            8)
                if ! offer_disable_zapret2 "SYN limiter"; then press_any_key; continue; fi
                if [ -z "${PROXY_PORT:-}" ]; then
                    log_error "Порт прокси не задан — запустите прокси"
                    press_any_key; continue
                fi
                install_nft_service || true
                press_any_key ;;
            9)
                if [ "$_limiter_items" != "true" ]; then
                    log_error "Пункт недоступен: SYN limiter не активен"
                    press_any_key; continue
                fi
                remove_nft_service || true; press_any_key ;;
            10)
                if [ "$_limiter_items" != "true" ]; then
                    log_error "Пункт недоступен: SYN limiter не активен"
                    press_any_key; continue
                fi
                if ! offer_disable_zapret2 "SYN limiter"; then press_any_key; continue; fi
                tui_nft_extra_menu ;;
            11) tui_meko_opt_menu ;;
            12) tui_nft_legacy_menu ;;
            0|"") return ;;
        esac
    done
}

# ── Пресеты ───────────────────────────────────────────────────
tui_nft_presets() {
    clear_screen
    draw_header "РЕЖИМ ЛИМИТЕРА"
    echo ""
    echo -e "  ${BOLD}Выберите режим ограничения:${NC}"; echo ""
    echo -e "  ${BRIGHT_GREEN}[1]${NC} ${BOLD}★ Smart By-MEKO${NC}"
    echo -e "      ${DIM}iOS/Android авторазделение по fingerprint + REJECT.${NC}"
    echo -e "      ${DIM}Подключение 3-8 сек. Один порт для всех клиентов.${NC}"
    echo ""
    echo -e "  ${RED}[2]${NC} Classic — 1/second burst 1"
    echo -e "      ${DIM}Каждый IP — не более 1 SYN/сек. DROP при превышении.${NC}"
    echo ""
    echo -e "  ${DIM}[3]${NC} Свой вариант (Classic)"
    echo -e "  ${DIM}[0]${NC} Назад"
    echo ""
    local choice; choice=$(read_choice "выбор" "0")

    case "$choice" in
        1) enable_smart_mode ;;
        2) apply_nft_preset classic ;;
        3)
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
    if [ "$NFT_MODE" = "smart" ]; then
        tui_nft_smart_settings_menu
        return
    fi

    clear_screen
    draw_header "НАСТРОЙКИ NFT"
    echo ""

    echo -e "  ${BOLD}Режим: Classic${NC}"
    echo ""
    echo -e "  ${BOLD}Текущие параметры:${NC}"
    echo -e "    Rate:    ${NFT_RATE}"
    echo -e "    Burst:   ${NFT_BURST}"
    echo -e "    Timeout: ${NFT_METER_TIMEOUT}"
    echo -e "    IP:      ${NFT_SERVER_IP:-${DIM}все IP сервера${NC}}"
    echo ""
    echo -e "  ${DIM}[1]${NC} Изменить Rate    [${NFT_RATE}]"
    echo -e "  ${DIM}[2]${NC} Изменить Burst   [${NFT_BURST}]"
    echo -e "  ${DIM}[3]${NC} Изменить Timeout [${NFT_METER_TIMEOUT}]"
    echo -e "  ${DIM}[4]${NC} Изменить/убрать IP привязку"
    echo -e "  ${DIM}[5]${NC} Переключить на Smart By-MEKO"
    echo -e "  ${DIM}[0]${NC} Назад"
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
            enable_smart_mode
            ;;
        0|"")
            return
            ;;
    esac

    press_any_key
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

        echo -e "  ${BOLD}iOS:${NC}"
        echo -e "  ${DIM}[1]${NC} iOS Rate    [${NFT_IOS_RATE}]"
        echo -e "  ${DIM}[2]${NC} iOS Burst   [${NFT_IOS_BURST}]"
        echo -e "  ${DIM}[3]${NC} Вкл/выкл лимит iOS"
        echo ""
        echo -e "  ${BOLD}Other:${NC}"
        echo -e "  ${DIM}[4]${NC} Other Rate  [${NFT_OTHER_RATE}]"
        echo -e "  ${DIM}[5]${NC} Other Burst [${NFT_OTHER_BURST}]"
        echo -e "  ${DIM}[6]${NC} Other Action"
        echo -e "  ${DIM}[7]${NC} Вкл/выкл лимит Other"
        echo ""
        echo -e "  ${DIM}[8]${NC} Timeout     [${NFT_METER_TIMEOUT}]"
        echo -e "  ${DIM}[9]${NC} Метод идентификации iOS"
        echo -e "  ${DIM}[10]${NC} Изменить IP привязку(или убрать)"
        echo -e "  ${DIM}[11]${NC} Переключить на Classic режим"
        echo -e "  ${DIM}[0]${NC} Назад"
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
        echo -e "  ${DIM}[1]${NC} Добавить правило"
        echo -e "  ${DIM}[2]${NC} Удалить правило"
        echo -e "  ${DIM}[0]${NC} Назад"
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

# ── Оптимизация By-MEKO меню ──────────────────────────────────
tui_meko_opt_menu() {
    while true; do
        clear_screen
        draw_header "ОПТИМИЗАЦИЯ СИСТЕМЫ BY-MEKO"
        echo ""
        echo -e "  Статус: $(meko_opt_status)"
        echo ""

        if [ -n "$MEKO_ORIG_KEEPALIVE_TIME" ]; then
            echo -e "  ${DIM}Значения до применения:${NC}"
            echo -e "    keepalive: ${MEKO_ORIG_KEEPALIVE_TIME}s / ${MEKO_ORIG_KEEPALIVE_INTVL}s × ${MEKO_ORIG_KEEPALIVE_PROBES}"
            echo -e "    congestion: ${MEKO_ORIG_TCP_CONGESTION:-cubic}  qdisc: ${MEKO_ORIG_DEFAULT_QDISC:-pfifo_fast}"
            echo ""
        fi

        echo -e "  ${DIM}[1]${NC} Применить / обновить"
        echo -e "  ${DIM}[2]${NC} Откатить"
        echo -e "  ${DIM}[0]${NC} Назад"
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
        echo -e "  ${DIM}[1]${NC} Применить / обновить фикс"
        echo -e "  ${DIM}[2]${NC} Откатить фикс"
        echo -e "  ${DIM}[3]${NC} Изменить keepalive_time   [${IOS_KA_TIME}]"
        echo -e "  ${DIM}[4]${NC} Изменить keepalive_intvl  [${IOS_KA_INTVL}]"
        echo -e "  ${DIM}[5]${NC} Изменить keepalive_probes [${IOS_KA_PROBES}]"
        echo -e "  ${DIM}[0]${NC} Назад"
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
        echo -e "  ${DIM}[1]${NC} Применить / обновить"
        echo -e "  ${DIM}[2]${NC} Откатить"
        echo -e "  ${DIM}[3]${NC} Изменить внешний порт iOS [${IOS2_EXTERNAL_PORT}]"
        echo -e "  ${DIM}[4]${NC} Изменить целевой порт     [${_target}]"
        echo -e "  ${DIM}[5]${NC} Изменить MSS              [${IOS2_MSS}]"
        echo -e "  ${DIM}[0]${NC} Назад"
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

# ── Устаревшие настройки (iOS фиксы) ─────────────────────────
tui_nft_legacy_menu() {
    while true; do
        clear_screen
        draw_header "УСТАРЕВШИЕ НАСТРОЙКИ"
        echo ""
        echo -e "  ${DIM}Эти настройки сохранены для обратной совместимости.${NC}"
        echo -e "  ${DIM}При использовании Smart By-MEKO или Zapret2 fix они не нужны.${NC}"
        echo ""
        echo -e "  ${CYAN}[1]${NC}  iOS Fix v1 — TCP keepalive"
        echo -e "  ${CYAN}[2]${NC}  iOS Fix v2 — MSS + redirect"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) tui_ios1_menu ;;
            2) tui_ios2_menu ;;
            0|"") return ;;
        esac
    done
}

# ══════════════════════════════════════════════════════════════
#  Zapret2 TUI меню
# ══════════════════════════════════════════════════════════════

tui_zapret2_menu() {
    while true; do
        local _current_ios="$ZAPRET2_IOS" _current_mss="$ZAPRET2_IOS_MSS"
        [ "$ZAPRET2_PROFILE" != v4 ] || { _current_ios="$ZAPRET2_V4_IOS"; _current_mss="$ZAPRET2_V4_IOS_MSS"; }
        clear_screen
        draw_header "ZAPRET2 MTPROTO FIX"
        echo ""
        echo -e "  Статус: $(zapret2_status)"
        echo ""

        if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
            echo -e "  ${BOLD}Параметры:${NC}"
            if [ "$ZAPRET2_PROFILE" = v4 ]; then
                echo -e "    win:         ${ZAPRET2_V4_WIN}"
                echo -e "    ACK raw:     ${ZAPRET2_V4_ACK_WIN}"
                echo -e "    len:         ${ZAPRET2_V4_SPLIT}"
                echo -e "    порог:       ${ZAPRET2_V4_RELEASE}"
                echo -e "    бюджет:      ${ZAPRET2_V4_IN_BYTES}/${ZAPRET2_V4_OUT_BYTES} байт"
            elif [ "$ZAPRET2_PROFILE" = v3 ]; then
                echo -e "    окно:        ${ZAPRET2_V3_HOLD}"
                echo -e "    поток:       ${ZAPRET2_V3_TOTAL}"
                echo -e "    фрагмент:    ${ZAPRET2_V3_CHOP}"
            elif [ "$ZAPRET2_PROFILE" = v2 ]; then
                echo -e "    win:         ${ZAPRET2_V2_WIN}"
                echo -e "    len:         ${ZAPRET2_V2_LEN}"
            else
                echo -e "    out-range:   ${ZAPRET2_OUT_RANGE}"
                echo -e "    in-range:    ${ZAPRET2_IN_RANGE}"
                echo -e "    split len:   ${ZAPRET2_SPLIT_LEN}"
                echo -e "    win SYN+ACK: ${ZAPRET2_WIN_SYNACK}"
                echo -e "    win ACK:     ${ZAPRET2_WIN_ACK}"
            fi
            echo -e "    NFQUEUE:     $(zapret2_queue_spec)  (экземпляров nfqws2: $(zapret2_instance_count))"
            echo -e "    fwmark:      ${ZAPRET2_FWMARK}"
            echo -e "    iOS:         ${_current_ios} (MSS ${_current_mss})"
            [ "$ZAPRET2_PROFILE" = v3 ] || echo -e "    UID:GID:     ${ZAPRET2_UID}:${ZAPRET2_GID}"
            echo -e "    Порт:        $(zapret2_main_port)"
            if [ "${ZAPRET2_DEBUG:-false}" = "true" ]; then
                echo -e "    Debug:       ${YELLOW}включён${NC} → ${ZAPRET2_DEBUG_LOG}"
            else
                echo -e "    Debug:       ${DIM}выключен${NC}"
            fi
            echo ""

            local _svc_status="${DIM}не установлена${NC}"
            if systemctl is-enabled "$ZAPRET2_SERVICE" &>/dev/null 2>&1; then
                if systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null 2>&1; then
                    _svc_status="${GREEN}работает${NC}"
                else
                    _svc_status="${YELLOW}остановлена${NC}"
                fi
            fi
            echo -e "  ${BOLD}Служба:${NC} ${_svc_status}"
            if nft list table ip "${ZAPRET2_NFT_TABLE}" &>/dev/null 2>&1; then
                echo -e "  ${BOLD}NFT:${NC}    ${GREEN}ip ${ZAPRET2_NFT_TABLE} активна${NC}"
            else
                echo -e "  ${BOLD}NFT:${NC}    ${RED}таблица не найдена${NC}"
            fi
            if zapret2_wscale_opt_applied; then
                echo -e "  ${BOLD}Буфер:${NC}  ${GREEN}оптимизация TCP включена${NC} ${DIM}(wscale 9)${NC}"
            fi
            echo ""
        fi

        if [ "${ZAPRET2_APPLIED:-false}" != "true" ]; then
            echo -e "  ${BOLD}Параметры для установки:${NC}"
            echo -e "    out-range:   ${ZAPRET2_OUT_RANGE}"
            echo -e "    split len:   ${ZAPRET2_SPLIT_LEN}"
            echo -e "    win SYN+ACK: ${ZAPRET2_WIN_SYNACK}"
            echo -e "    win ACK:     ${ZAPRET2_WIN_ACK}"
            echo -e "    NFQUEUE:     $(zapret2_queue_spec)  (экземпляров nfqws2: $(zapret2_instance_count))"
            echo -e "    Порт:        $(zapret2_main_port)"
            echo ""
        fi

        echo -e "  ${GREEN}[1]${NC}  Установить / переустановить"
        if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
            echo -e "  ${CYAN}[2]${NC}  Перезапустить"
            if systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null 2>&1; then
                echo -e "  ${CYAN}[3]${NC}  Остановить"
            else
                echo -e "  ${GREEN}[3]${NC}  Запустить"
            fi
        fi
            echo -e "  ${CYAN}[4]${NC}  Настройки параметров ${DIM}(NFQUEUE, win, split и др.)${NC}"
            echo -e "  ${CYAN}[5]${NC}  Показать конфиг + Lua + NFT"
            echo -e "  ${CYAN}[6]${NC}  Логи службы"
            echo -e "  ${CYAN}[7]${NC}  Диагностика (wscale + NFT + queue)"
        if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then     
            echo -e "  ${CYAN}[9]${NC}  Сбросить настройки к дефолту"
            if [ "${ZAPRET2_DEBUG:-false}" = "true" ]; then
                echo -e "  ${CYAN}[10]${NC} Debug лог (tail -100)"
            fi
            echo -e "  ${RED}[8]${NC}  Удалить"
        elif zapret2_has_residue; then
            echo -e "  ${YELLOW}[8]${NC}  Очистить следы неудачной установки"
        fi
        if [ "$ZAPRET2_PROFILE" = v4 ]; then
            echo -e "  ${CYAN}[11]${NC} Вернуться к Zapret2 ${ZAPRET2_V4_PREV_PROFILE}"
        elif [ "$ZAPRET2_PROFILE" = v3 ]; then
            echo -e "  ${CYAN}[11]${NC} Вернуться к Zapret2 ${ZAPRET2_PREV_PROFILE}"
        elif [ "$ZAPRET2_PROFILE" = v2 ]; then
            echo -e "  ${CYAN}[11]${NC} Переключить на Zapret2 v1"
        else
            echo -e "  ${CYAN}[11]${NC} Переключить на Zapret2 v2"
        fi
        echo -e "  ${CYAN}[12]${NC} Настройки v2 (win=${ZAPRET2_V2_WIN}, len=${ZAPRET2_V2_LEN}, порог=${ZAPRET2_V2_RELEASE})"
        if [ "$ZAPRET2_PROFILE" = v3 ]; then
            echo -e "  ${CYAN}[13]${NC} Режим iOS: ${_current_ios}"
        else
            echo -e "  ${CYAN}[13]${NC} Режим iOS: ${_current_ios} (MSS=${_current_mss})"
        fi
        echo -e "  ${CYAN}[14]${NC} IP-исключения Zapret2"
        if [ "$ZAPRET2_PROFILE" = v3 ]; then
            echo -e "  ${CYAN}[15]${NC} Переключить на Zapret2 ${ZAPRET2_PREV_PROFILE}"
        else
            echo -e "  ${CYAN}[15]${NC} Переключить на Zapret2 v3 (ios+all)"
        fi
        echo -e "  ${CYAN}[16]${NC} Параметры v3 (окно=${ZAPRET2_V3_HOLD}, поток=${ZAPRET2_V3_TOTAL}, фрагмент=${ZAPRET2_V3_CHOP})"
        if [ "$ZAPRET2_PROFILE" = v4 ]; then
            echo -e "  ${CYAN}[17]${NC} Вернуться к Zapret2 ${ZAPRET2_V4_PREV_PROFILE}"
        else
            echo -e "  ${CYAN}[17]${NC} Переключить на Zapret2 v4"
        fi
        echo -e "  ${CYAN}[18]${NC} Параметры v4"
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) zapret2_install; press_any_key ;;
            2)
                if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
                    zapret2_apply_nft
                    systemctl restart "$ZAPRET2_SERVICE" 2>/dev/null
                    sleep 1
                    systemctl status "$ZAPRET2_SERVICE" --no-pager -l 2>/dev/null || true
                fi
                press_any_key ;;
            3)
                if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
                    if systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null 2>&1; then
                        zapret2_stop
                    else
                        zapret2_start_existing
                    fi
                fi
                press_any_key ;;
            4) tui_zapret2_settings ;;
            5)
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
                fi
                press_any_key ;;
            6)
                if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
                    echo ""
                    journalctl -u "$ZAPRET2_SERVICE" -n 30 --no-pager 2>/dev/null || log_warn "Логов нет"
                fi
                press_any_key ;;
            7)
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
                fi
                press_any_key ;;
            9)
                if [ "${ZAPRET2_APPLIED:-false}" = "true" ]; then
                    echo ""
                    echo -e "  ${BOLD}Сброс к дефолту:${NC}"
                    echo -e "    out-range: ${ZAPRET2_DEFAULT_OUT_RANGE}  in-range: ${ZAPRET2_DEFAULT_IN_RANGE}"
                    echo -e "    split len: ${ZAPRET2_DEFAULT_SPLIT_LEN}  win SYN+ACK: ${ZAPRET2_DEFAULT_WIN_SYNACK}  win ACK: ${ZAPRET2_DEFAULT_WIN_ACK}"
                    echo -e "    v2 win: ${ZAPRET2_DEFAULT_V2_WIN}  len: ${ZAPRET2_DEFAULT_V2_LEN}"
                    echo -e "    Порог v2: ${ZAPRET2_DEFAULT_V2_RELEASE}  iOS: ${ZAPRET2_DEFAULT_IOS}  MSS: ${ZAPRET2_DEFAULT_IOS_MSS}"
                    echo -e "    NFQUEUE: ${ZAPRET2_DEFAULT_QNUM}  fwmark: ${ZAPRET2_DEFAULT_FWMARK}"
                    echo -e "    UID:GID: ${ZAPRET2_DEFAULT_UID}:${ZAPRET2_DEFAULT_GID}"
                    echo -e "    v3: окно ${ZAPRET2_DEFAULT_V3_HOLD}  поток ${ZAPRET2_DEFAULT_V3_TOTAL}  фрагмент ${ZAPRET2_DEFAULT_V3_CHOP}"
                    echo ""
                    local _yn; read_line _yn "  ${BOLD}Сбросить и перезапустить? [y/N]:${NC} "
                    if [[ "$_yn" =~ ^[yY] ]]; then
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
                        ZAPRET2_V4_WIN="$ZAPRET2_DEFAULT_V4_WIN" ZAPRET2_V4_ACK_WIN="$ZAPRET2_DEFAULT_V4_ACK_WIN"
                        ZAPRET2_V4_SPLIT="$ZAPRET2_DEFAULT_V4_SPLIT" ZAPRET2_V4_RELEASE="$ZAPRET2_DEFAULT_V4_RELEASE"
                        ZAPRET2_V4_IN_BYTES="$ZAPRET2_DEFAULT_V4_IN_BYTES" ZAPRET2_V4_OUT_BYTES="$ZAPRET2_DEFAULT_V4_OUT_BYTES"
                        ZAPRET2_V4_TOTAL_MIN="$ZAPRET2_DEFAULT_V4_TOTAL_MIN" ZAPRET2_V4_TOTAL_MAX="$ZAPRET2_DEFAULT_V4_TOTAL_MAX"
                        ZAPRET2_V4_PREV_PROFILE=v3
                        ZAPRET2_V4_IOS=bypass ZAPRET2_V4_IOS_MSS=92
                        ZAPRET2_PREV_PROFILE="$ZAPRET2_DEFAULT_PREV_PROFILE"
                        ZAPRET2_QNUM="$ZAPRET2_DEFAULT_QNUM"
                        ZAPRET2_FWMARK="$ZAPRET2_DEFAULT_FWMARK"
                        ZAPRET2_UID="$ZAPRET2_DEFAULT_UID"
                        ZAPRET2_GID="$ZAPRET2_DEFAULT_GID"
                        save_nft_settings
                        zapret2_update_config
                        log_success "Настройки сброшены к дефолту"
                        # Реальное окно — win ACK × 2^wscale и зависит от TCP-буфера:
                        # при большом rmem_max дробление ClientHello перестаёт работать.
                        echo ""
                        log_info "Проверяем win ACK под TCP-буфер этого сервера..."
                        zapret2_check_wscale "false"
                    else
                        log_info "Отменено"
                    fi
                fi
                press_any_key ;;
            10)
                if [ "${ZAPRET2_APPLIED:-false}" = "true" ] && [ "${ZAPRET2_DEBUG:-false}" = "true" ]; then
                    echo ""
                    if [ -f "${ZAPRET2_DEBUG_LOG}" ]; then
                        echo -e "  ${BOLD}=== ${ZAPRET2_DEBUG_LOG} (tail -100) ===${NC}"
                        echo ""
                        tail -100 "${ZAPRET2_DEBUG_LOG}"
                    else
                        log_info "Debug лог пуст или не существует"
                    fi
                else
                    log_info "Debug лог не включён. Включите через [4] → [9]"
                fi
                press_any_key ;;
            8)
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
            11)
                if [ "$ZAPRET2_PROFILE" = v4 ]; then
                    zapret2_v4_command off
                elif [ "$ZAPRET2_PROFILE" = v3 ]; then
                    zapret2_v3_command off
                elif [ "$ZAPRET2_PROFILE" = v2 ]; then
                    zapret2_v2_command off
                else
                    zapret2_v2_command on
                fi
                load_nft_settings
                press_any_key ;;
            12)
                local _win _len _release
                read_line _win "  Окно win, байт [${ZAPRET2_V2_WIN}]: "
                read_line _len "  Длина len, байт [${ZAPRET2_V2_LEN}]: "
                read_line _release "  Порог освобождения окна, байт [${ZAPRET2_V2_RELEASE}]: "
                zapret2_v2_command set "${_win:-$ZAPRET2_V2_WIN}" "${_len:-$ZAPRET2_V2_LEN}" "${_release:-$ZAPRET2_V2_RELEASE}"
                load_nft_settings
                press_any_key ;;
            13)
                local _ios _mss
                if [ "$ZAPRET2_PROFILE" = v3 ]; then
                    echo -e "  ${DIM}bypass — полный пропуск iOS; exclude/split — только фрагментация ответа; normal — обычная обработка.${NC}"
                else
                    echo -e "  ${DIM}bypass/exclude — полный пропуск iOS; split — только дробление ServerHello; normal — обычная обработка.${NC}"
                fi
                read_line _ios "  Режим iOS (bypass/exclude/split/normal) [${_current_ios}]: "
                if [ "$ZAPRET2_PROFILE" != v3 ]; then
                    read_line _mss "  MSS для iOS, байт [${_current_mss}]: "
                fi
                zapret2_ios_command set "${_ios:-$_current_ios}" "${_mss:-$_current_mss}"
                load_nft_settings
                press_any_key ;;
            14) tui_zapret2_exclude_menu ;;
            15)
                if [ "$ZAPRET2_PROFILE" = v3 ]; then
                    zapret2_v3_command off
                else
                    zapret2_v3_command on
                fi
                load_nft_settings
                press_any_key ;;
            16)
                local _hold _total _chop _other_fragment
                read_line _hold "  Окно SYN+ACK, байт (100-4000) [${ZAPRET2_V3_HOLD}]: "
                read_line _total "  Объём служебного потока, байт (0 или 4096-200000) [${ZAPRET2_V3_TOTAL}]: "
                read_line _chop "  Размер фрагмента ответа, байт (0 — отключить для всех) [${ZAPRET2_V3_CHOP}]: "
                read_line _other_fragment "  Фрагментация ответа для остальных устройств (on/off) [${ZAPRET2_V3_OTHER_FRAGMENT}]: "
                zapret2_v3_command set "${_hold:-$ZAPRET2_V3_HOLD}" "${_total:-$ZAPRET2_V3_TOTAL}" \
                    "${_chop:-$ZAPRET2_V3_CHOP}" "${_other_fragment:-$ZAPRET2_V3_OTHER_FRAGMENT}"
                load_nft_settings
                press_any_key ;;
            17)
                if [ "$ZAPRET2_PROFILE" = v4 ]; then zapret2_v4_command off; else zapret2_v4_command on; fi
                load_nft_settings
                press_any_key ;;
            18)
                local _v4_win _v4_ack _v4_len _v4_release _v4_in _v4_out _v4_min _v4_max
                read_line _v4_win "  Окно SYN+ACK, байт [${ZAPRET2_V4_WIN}]: "
                read_line _v4_ack "  Окно ACK, raw (без пересчёта wscale) [${ZAPRET2_V4_ACK_WIN}]: "
                read_line _v4_len "  Длина фрагмента, байт [${ZAPRET2_V4_SPLIT}]: "
                read_line _v4_release "  Порог освобождения окна, байт [${ZAPRET2_V4_RELEASE}]: "
                read_line _v4_in "  Бюджет клиент → сервер, байт [${ZAPRET2_V4_IN_BYTES}]: "
                read_line _v4_out "  Бюджет сервер → клиент, байт [${ZAPRET2_V4_OUT_BYTES}]: "
                read_line _v4_min "  Минимальный объём, байт [${ZAPRET2_V4_TOTAL_MIN}]: "
                read_line _v4_max "  Максимальный объём, байт [${ZAPRET2_V4_TOTAL_MAX}]: "
                zapret2_v4_command set "${_v4_win:-$ZAPRET2_V4_WIN}" "${_v4_ack:-$ZAPRET2_V4_ACK_WIN}" \
                    "${_v4_len:-$ZAPRET2_V4_SPLIT}" "${_v4_release:-$ZAPRET2_V4_RELEASE}" \
                    "${_v4_in:-$ZAPRET2_V4_IN_BYTES}" "${_v4_out:-$ZAPRET2_V4_OUT_BYTES}" \
                    "${_v4_min:-$ZAPRET2_V4_TOTAL_MIN}" "${_v4_max:-$ZAPRET2_V4_TOTAL_MAX}"
                load_nft_settings
                press_any_key ;;
            0|"") return ;;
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
        draw_header "НАСТРОЙКИ ZAPRET2"
        echo ""
        echo -e "  ${DIM}Изменение параметров перезаписывает конфиг, Lua и перезапускает службу.${NC}"
        echo ""
        echo -e "  ${DIM}[1]${NC} out-range   [${ZAPRET2_OUT_RANGE}]  ${DIM}— исходящие пакеты (a=always)${NC}"
        echo -e "  ${DIM}[2]${NC} split len   [${ZAPRET2_SPLIT_LEN}]  ${DIM}— размер частей ClientHello (50..1000)${NC}"
        echo -e "  ${DIM}[3]${NC} win SYN+ACK [${ZAPRET2_WIN_SYNACK}]  ${DIM}— окно в SYN+ACK${NC}"
        echo -e "  ${DIM}[4]${NC} win ACK     [${ZAPRET2_WIN_ACK}]  ${DIM}— окно в пустых ACK${NC}"
        echo -e "  ${DIM}[5]${NC} in-range    [${ZAPRET2_IN_RANGE}]  ${DIM}— входящие пакеты${NC}"
        echo -e "  ${DIM}[6]${NC} NFQUEUE     [${ZAPRET2_QNUM}]  ${DIM}— номер первой очереди${NC}"
        echo -e "  ${DIM}[7]${NC} fwmark      [${ZAPRET2_FWMARK}]"
        echo -e "  ${DIM}[8]${NC} Проверка wscale / win ACK"
        echo ""
        if [ "${ZAPRET2_DEBUG:-false}" = "true" ]; then
            echo -e "  ${DIM}[9]${NC} Debug лог ${YELLOW}[включён]${NC}"
        else
            echo -e "  ${DIM}[9]${NC} Debug лог ${DIM}[выключен]${NC}"
        fi
        echo -e "  ${DIM}[10]${NC} Доп. порты  [${ZAPRET2_EXTRA_PORTS:-нет}]  ${DIM}— через запятую, можно диапазоны${NC}"
        echo -e "  ${DIM}[12]${NC} UID:GID     [${ZAPRET2_UID}:${ZAPRET2_GID}]  ${DIM}— под кого nfqws2 сбрасывает права${NC}"
        local _mport_note="из конфига"
        [ -n "${ZAPRET2_PORT:-}" ] && _mport_note="задан вручную"
        echo -e "  ${DIM}[13]${NC} Основной порт [$(zapret2_main_port)]  ${DIM}— ${_mport_note}${NC}"
        local _ipf="${DIM}выключен${NC}"
        [ "${ZAPRET2_FILTER_IP_ENABLED:-false}" = "true" ] && [ -n "${ZAPRET2_FILTER_IP:-}" ] \
            && _ipf="${ZAPRET2_FILTER_IP}"
        echo -e "  ${DIM}[14]${NC} Фильтр по IP  [${_ipf}]  ${DIM}— правила только для этого адреса${NC}"
        echo -e "  ${DIM}[15]${NC} Мимо очереди  [${ZAPRET2_EXCLUDE_IFACES:-нет}]  ${DIM}— интерфейсы VPN${NC}"
        local _z_hook_note="авто"
        case "${ZAPRET2_HOOK:-auto}" in
            forward) _z_hook_note="forward (вручную)" ;;
            host)    _z_hook_note="хост (вручную)" ;;
            *) zapret2_is_bridge_target && _z_hook_note="авто → forward" || _z_hook_note="авто → хост" ;;
        esac
        echo -e "  ${DIM}[16]${NC} Цепочка NFT  [${_z_hook_note}]  ${DIM}— forward нужен, если цель в контейнере${NC}"
        local _z_inst="${ZAPRET2_INSTANCES:-auto}"
        [ "$_z_inst" = "auto" ] && _z_inst="авто → $(zapret2_instance_count)"
        echo -e "  ${DIM}[17]${NC} Экземпляры nfqws2 [${_z_inst}]  ${DIM}— по одному на ядро, очереди $(zapret2_queue_spec)${NC}"
        if [ "$ZAPRET2_PROFILE" = v3 ]; then
            echo -e "  ${DIM}[18]${NC} Бюджет очереди v3, байт [${ZAPRET2_V3_IN_BYTES}/${ZAPRET2_V3_OUT_BYTES}] ${DIM}— вход/выход${NC}"
        fi
        local _z_bridge="false"
        if zapret2_is_bridge_target; then
            _z_bridge="true"
            echo -e "  ${DIM}[11]${NC} Фильтр по IP контейнера [${DETECT_BRIDGE_STRATEGY:-simple}]"
        fi
        echo ""
        echo -e "  ${DIM}[0]${NC} Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1)
                local _v; read_line _v "  out-range [${ZAPRET2_OUT_RANGE}]: "
                if [ -n "$_v" ]; then
                    ZAPRET2_OUT_RANGE="$_v"; save_nft_settings
                    log_success "out-range = ${_v}"; zapret2_update_config
                fi
                press_any_key ;;
            2)
                local _v; read_line _v "  split len [${ZAPRET2_SPLIT_LEN}] (50..1000): "
                if [[ "$_v" =~ ^[0-9]+$ ]] && [ "$_v" -ge 50 ] && [ "$_v" -le 1000 ]; then
                    ZAPRET2_SPLIT_LEN="$_v"; save_nft_settings
                    log_success "split len = ${_v}"; zapret2_update_config
                elif [ -n "$_v" ]; then log_error "Диапазон: 50..1000"; fi
                press_any_key ;;
            3)
                local _v; read_line _v "  win SYN+ACK [${ZAPRET2_WIN_SYNACK}]: "
                if [[ "$_v" =~ ^[0-9]+$ ]] && [ "$_v" -ge 10 ] && [ "$_v" -le 65535 ]; then
                    ZAPRET2_WIN_SYNACK="$_v"; save_nft_settings
                    log_success "win SYN+ACK = ${_v}"; zapret2_update_config
                elif [ -n "$_v" ]; then log_error "Диапазон: 10..65535"; fi
                press_any_key ;;
            4)
                local _v; read_line _v "  win ACK [${ZAPRET2_WIN_ACK}]: "
                if [[ "$_v" =~ ^[0-9]+$ ]] && [ "$_v" -ge 1 ] && [ "$_v" -le 65535 ]; then
                    ZAPRET2_WIN_ACK="$_v"; save_nft_settings
                    echo -e "  ${YELLOW}⚠ Если перестанет подключаться — верните 10${NC}"
                    log_success "win ACK = ${_v}"; zapret2_update_config
                elif [ -n "$_v" ]; then log_error "Диапазон: 1..65535"; fi
                press_any_key ;;
            5)
                local _v; read_line _v "  in-range [${ZAPRET2_IN_RANGE}]: "
                if [ -n "$_v" ]; then
                    ZAPRET2_IN_RANGE="$_v"; save_nft_settings
                    log_success "in-range = ${_v}"; zapret2_update_config
                fi
                press_any_key ;;
            6)
                local _v; read_line _v "  NFQUEUE [${ZAPRET2_QNUM}]: "
                if [[ "$_v" =~ ^[0-9]+$ ]] && [ "$_v" -ge 0 ] && [ "$_v" -le 65535 ]; then
                    ZAPRET2_QNUM="$_v"; save_nft_settings
                    log_success "NFQUEUE = ${_v}"; zapret2_update_config
                elif [ -n "$_v" ]; then log_error "Диапазон: 0..65535"; fi
                press_any_key ;;
            7)
                local _v; read_line _v "  fwmark [${ZAPRET2_FWMARK}]: "
                if [ -n "$_v" ]; then
                    ZAPRET2_FWMARK="$_v"; save_nft_settings
                    log_success "fwmark = ${_v}"; zapret2_update_config
                fi
                press_any_key ;;
            8) zapret2_check_wscale "false"; press_any_key ;;
            9)
                if [ "${ZAPRET2_DEBUG:-false}" = "true" ]; then
                    local _yn; read_line _yn "  ${BOLD}Выключить debug лог? [Y/n]:${NC} "
                    if [[ ! "$_yn" =~ ^[nN] ]]; then
                        ZAPRET2_DEBUG="false"; save_nft_settings
                        log_success "Debug лог выключен"; zapret2_update_config
                    fi
                else
                    echo -e "  ${YELLOW}⚠ Debug лог может быстро расти — выключите после отладки${NC}"
                    local _yn; read_line _yn "  ${BOLD}Включить debug лог? [Y/n]:${NC} "
                    if [[ ! "$_yn" =~ ^[nN] ]]; then
                        ZAPRET2_DEBUG="true"; save_nft_settings
                        log_success "Debug лог включён → ${ZAPRET2_DEBUG_LOG}"; zapret2_update_config
                    fi
                fi
                press_any_key ;;
            10)
                echo ""
                echo -e "  ${DIM}Основной порт ($(zapret2_main_port)) добавляется автоматически.${NC}"
                echo -e "  ${DIM}Формат: 8443,9000-9100 — сколько угодно портов и диапазонов.${NC}"
                echo -e "  ${DIM}Пусто — убрать дополнительные порты.${NC}"
                local _ep; read_line _ep "  Доп. порты [${ZAPRET2_EXTRA_PORTS:-нет}]: "
                if [ -z "$_ep" ]; then
                    if [ -n "${ZAPRET2_EXTRA_PORTS:-}" ]; then
                        ZAPRET2_EXTRA_PORTS=""
                        save_nft_settings
                        log_success "Дополнительные порты убраны"
                        zapret2_update_config
                    fi
                elif zapret2_validate_extra_ports "$_ep"; then
                    ZAPRET2_EXTRA_PORTS="${_ep// /}"
                    save_nft_settings
                    log_success "Доп. порты = ${ZAPRET2_EXTRA_PORTS}"
                    log_info "Фильтр nfqws2: $(zapret2_filter_ports)"
                    zapret2_update_config
                else
                    log_error "Некорректный список. Пример: 8443,9000-9100"
                fi
                press_any_key ;;
            11)
                if [ "$_z_bridge" != "true" ]; then
                    log_error "Пункт доступен только для цели в Docker bridge"
                    press_any_key; continue
                fi
                echo ""
                echo -e "  ${BOLD}Правила NFT для Docker bridge${NC}"
                echo -e "  ${DIM}[1]${NC} simple  — без фильтра по IP, только по портам"
                echo -e "      ${DIM}надёжнее, watcher не нужен${NC}"
                echo -e "  ${DIM}[2]${NC} precise — сузить правила до IP контейнера"
                echo -e "      ${DIM}точнее, но нужен watcher (IP контейнера меняется)${NC}"
                local _bs; _bs=$(read_choice "выбор" "0")
                case "$_bs" in
                    1) DETECT_BRIDGE_STRATEGY="simple"
                       save_detect_settings 2>/dev/null || true
                       remove_bridge_watch_service
                       log_success "Docker bridge: simple (без фильтра по IP)"
                       zapret2_update_config ;;
                    2) DETECT_BRIDGE_STRATEGY="precise"
                       save_detect_settings 2>/dev/null || true
                       log_success "Docker bridge: precise (фильтр по IP контейнера)"
                       zapret2_update_config ;;
                esac
                press_any_key ;;
            18)
                if [ "$ZAPRET2_PROFILE" != v3 ]; then
                    log_error "Бюджет в байтах доступен для v3"
                    press_any_key; continue
                fi
                echo -e "  ${DIM}Учитываются заголовки, ACK и повторы. SYN/FIN/RST идут вне бюджета. 0 — без потолка.${NC}"
                local _in_bytes _out_bytes
                read_line _in_bytes "  Клиент → сервер, байт [${ZAPRET2_V3_IN_BYTES}]: "
                read_line _out_bytes "  Сервер → клиент, байт [${ZAPRET2_V3_OUT_BYTES}]: "
                _in_bytes="${_in_bytes:-$ZAPRET2_V3_IN_BYTES}"
                _out_bytes="${_out_bytes:-$ZAPRET2_V3_OUT_BYTES}"
                if zapret2_validate_v3_bytes "$_in_bytes" && zapret2_validate_v3_bytes "$_out_bytes"; then
                    ZAPRET2_V3_IN_BYTES="$_in_bytes"; ZAPRET2_V3_OUT_BYTES="$_out_bytes"
                    save_nft_settings
                    zapret2_update_config
                else
                    log_error "Бюджет должен быть числом от 0 до 1048576 байт"
                fi
                press_any_key ;;
            17)
                echo ""
                echo -e "  ${DIM}nfqws2 однопоточный: один экземпляр — одно ядро. Ядро делит${NC}"
                echo -e "  ${DIM}соединения между экземплярами по адресам клиента и сервера.${NC}"
                echo -e "  ${DIM}auto — по числу ядер (не больше 8), число — вручную (1..16).${NC}"
                local _v; read_line _v "  Экземпляры [${ZAPRET2_INSTANCES:-auto}]: "
                if [ "$_v" = "auto" ] || { [[ "$_v" =~ ^[0-9]+$ ]] && [ "$_v" -ge 1 ] && [ "$_v" -le 16 ]; }; then
                    ZAPRET2_INSTANCES="$_v"; save_nft_settings
                    log_success "Экземпляров nfqws2: $(zapret2_instance_count) (очереди $(zapret2_queue_spec))"
                    zapret2_update_config
                elif [ -n "$_v" ]; then log_error "auto или число 1..16"; fi
                press_any_key ;;
            16)
                echo ""
                echo -e "  ${BOLD}Куда вешать правила очереди${NC}"
                echo -e "  ${DIM}Прокси на самом хосте — правила идут в prerouting и postrouting.${NC}"
                echo -e "  ${DIM}Прокси в контейнере — трафик до него проходит forward, и в${NC}"
                echo -e "  ${DIM}цепочках хоста его нет. Свой контейнер мы определяем сами,${NC}"
                echo -e "  ${DIM}чужой клиент прокси — нет, поэтому цепочку можно задать руками.${NC}"
                echo ""
                echo -e "  ${DIM}[1]${NC} Авто    — по результату определения ${DIM}(сейчас: $(zapret2_is_bridge_target && echo forward || echo хост))${NC}"
                echo -e "  ${DIM}[2]${NC} Хост    — prerouting и postrouting"
                echo -e "  ${DIM}[3]${NC} Forward — цель в контейнере"
                local _zh; _zh=$(read_choice "выбор" "0")
                case "$_zh" in
                    1) ZAPRET2_HOOK="auto"; save_nft_settings
                       log_success "Цепочка NFT: авто"; zapret2_update_config ;;
                    2) ZAPRET2_HOOK="host"; save_nft_settings
                       log_success "Цепочка NFT: хост (prerouting/postrouting)"; zapret2_update_config ;;
                    3) ZAPRET2_HOOK="forward"; save_nft_settings
                       log_success "Цепочка NFT: forward"; zapret2_update_config ;;
                esac
                press_any_key ;;
            12)
                echo ""
                echo -e "  ${DIM}nfqws2 сбрасывает привилегии под этого пользователя.${NC}"
                echo -e "  ${DIM}65534:65534 — nobody:nogroup, подходит почти везде.${NC}"
                echo -e "  ${DIM}Менять стоит, только если служба падает на setgroups.${NC}"
                local _u; read_line _u "  UID [${ZAPRET2_UID}]: "
                [ -n "$_u" ] || _u="$ZAPRET2_UID"
                local _g; read_line _g "  GID [${ZAPRET2_GID}]: "
                [ -n "$_g" ] || _g="$ZAPRET2_GID"
                if [[ "$_u" =~ ^[0-9]+$ ]] && [[ "$_g" =~ ^[0-9]+$ ]] \
                   && [ "$_u" -le 65535 ] && [ "$_g" -le 65535 ]; then
                    ZAPRET2_UID="$_u"; ZAPRET2_GID="$_g"; save_nft_settings
                    log_success "UID:GID = ${_u}:${_g}"; zapret2_update_config
                else
                    log_error "UID и GID — числа 0..65535"
                fi
                press_any_key ;;
            13)
                echo ""
                echo -e "  ${DIM}По умолчанию берётся публичный порт активного транспорта ($(nft_default_port)).${NC}"
                echo -e "  ${DIM}Менять стоит, когда клиенты приходят на другой порт:${NC}"
                echo -e "  ${DIM}проброс, балансировщик, свой DNAT.${NC}"
                echo -e "  ${DIM}Пусто — вернуться к порту из конфига.${NC}"
                local _mp; read_line _mp "  Основной порт [$(zapret2_main_port)]: "
                if [ -z "$_mp" ]; then
                    if [ -n "${ZAPRET2_PORT:-}" ]; then
                        ZAPRET2_PORT=""; save_nft_settings
                        log_success "Основной порт снова из конфига: $(nft_default_port)"
                        zapret2_update_config
                    fi
                elif [[ "$_mp" =~ ^[0-9]+$ ]] && [ "$_mp" -ge 1 ] && [ "$_mp" -le 65535 ]; then
                    ZAPRET2_PORT="$_mp"; save_nft_settings
                    log_success "Основной порт = ${_mp}"
                    log_info "Фильтр nfqws2: $(zapret2_filter_ports)"
                    zapret2_update_config
                else
                    log_error "Порт — число 1..65535"
                fi
                press_any_key ;;
            14)
                echo ""
                echo -e "  ${DIM}С фильтром очередь получает только трафик этого адреса —${NC}"
                echo -e "  ${DIM}чужой транзит на том же порту проходит мимо.${NC}"
                echo -e "  ${DIM}Только IPv4: домен в правило nft подставить нельзя.${NC}"
                echo -e "  ${DIM}Нужен адрес из пакетов: за NAT это частный адрес сервера,${NC}"
                echo -e "  ${DIM}а не тот, под которым он виден снаружи.${NC}"
                echo -e "  ${DIM}Несколько адресов — через запятую; «server» — список SERVER_IPS.${NC}"
                echo -e "  ${DIM}«off» — выключить фильтр, «auto» — определить адрес заново.${NC}"
                local _fip; read_line _fip "  IP [${ZAPRET2_FILTER_IP:-не задан}]: "
                case "${_fip,,}" in
                    "") ;;
                    off|нет|выкл)
                        ZAPRET2_FILTER_IP_ENABLED="false"; save_nft_settings
                        log_success "Фильтр по IP выключен — правила ловят весь трафик на порту"
                        zapret2_update_config ;;
                    auto)
                        local _det; _det=$(zapret2_detect_local_ip 2>/dev/null)
                        if zapret2_validate_ipv4 "${_det:-}"; then
                            ZAPRET2_FILTER_IP="$_det"; ZAPRET2_FILTER_IP_ENABLED="true"
                            save_nft_settings
                            log_success "Фильтр по IP = ${_det}"
                            zapret2_update_config
                        else
                            log_error "Не удалось определить IPv4 сервера — задайте адрес вручную"
                        fi ;;
                    *)
                        if _validate_nft_addr_list "$_fip" >/dev/null; then
                            ZAPRET2_FILTER_IP="$_fip"; ZAPRET2_FILTER_IP_ENABLED="true"
                            save_nft_settings
                            log_success "Фильтр по IP = ${_fip}"
                            zapret2_update_config
                        else
                            log_error "Нужен IPv4-адрес или список через запятую, например 1.2.3.4,1.2.3.5 (домен не подойдёт)"
                        fi ;;
                esac
                press_any_key ;;
            15)
                echo ""
                echo -e "  ${DIM}Трафик этих интерфейсов проходит мимо очереди.${NC}"
                echo -e "  ${DIM}Туннели (AmneziaWG, WireGuard, OpenVPN) несут чужой HTTPS,${NC}"
                echo -e "  ${DIM}и десинк по тому же порту ломает его вместе с нашим.${NC}"
                local _present; _present=$(zapret2_tunnel_ifaces_present); _present="${_present% }"
                echo -e "  ${DIM}Список через пробел, можно с «*».${NC}"
                echo -e "  ${DIM}«auto» — найденные сейчас${_present:+ (${_present})}, «std» — маски ${ZAPRET2_DEFAULT_EXCLUDE_IFACES}.${NC}"
                echo -e "  ${DIM}«off» — не исключать ничего.${NC}"
                local _ifs; read_line _ifs "  Интерфейсы [${ZAPRET2_EXCLUDE_IFACES:-нет}]: "
                case "${_ifs,,}" in
                    "") ;;
                    off|нет|выкл)
                        ZAPRET2_EXCLUDE_IFACES=""; save_nft_settings
                        log_success "Ничего не исключаем"
                        zapret2_update_config ;;
                    auto|авто)
                        if [ -z "$_present" ]; then
                            log_warn "Туннелей на сервере не видно — список не меняем"
                        else
                            ZAPRET2_EXCLUDE_IFACES="$_present"; save_nft_settings
                            log_success "Мимо очереди: ${ZAPRET2_EXCLUDE_IFACES}"
                            zapret2_update_config
                        fi ;;
                    std)
                        ZAPRET2_EXCLUDE_IFACES="$ZAPRET2_DEFAULT_EXCLUDE_IFACES"; save_nft_settings
                        log_success "Мимо очереди: ${ZAPRET2_EXCLUDE_IFACES}"
                        zapret2_update_config ;;
                    *)
                        # Имя интерфейса и «*» — всё, что попадёт в правило nft.
                        if [[ "$_ifs" =~ ^[A-Za-z0-9_.*@:-]+([[:space:]]+[A-Za-z0-9_.*@:-]+)*$ ]]; then
                            ZAPRET2_EXCLUDE_IFACES="$_ifs"; save_nft_settings
                            log_success "Мимо очереди: ${ZAPRET2_EXCLUDE_IFACES}"
                            zapret2_update_config
                        else
                            log_error "Только имена интерфейсов через пробел, например: wg0 tun*"
                        fi ;;
                esac
                press_any_key ;;
            0|"") return ;;
        esac
    done
}
