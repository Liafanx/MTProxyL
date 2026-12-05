#!/bin/bash
# MTProxyL — подменю: безопасность и маршрутизация

tui_security_menu() {
    while true; do
        clear_screen
        draw_header "БЕЗОПАСНОСТЬ И МАРШРУТИЗАЦИЯ"
        echo ""
        local sni_label
        case "$UNKNOWN_SNI_ACTION" in
            drop)             sni_label="${RED}Drop${NC} (строгий)" ;;
            accept)           sni_label="${YELLOW}Accept${NC} (пропускать)" ;;
            mask)             sni_label="${YELLOW}Mask${NC} (перенаправление)" ;;
            *)                sni_label="${GREEN}Reject handshake${NC} (TLS-отказ)" ;;
        esac
        echo -e "  ${DIM}[1]${NC} Гео-блокировка"
        # Работает в любом режиме: правила в ядре, а не в конфиге движка.
        # _mtdd — любой mtdd (нет SNI-политики); _mtdd_noroute — цель mtdd в
        # реаниматоре: маршруты mtdd MTProxyL пишет только в свой конфиг (Manager).
        local _mtdd=false _mtdd_noroute=false
        engine_is_mtdd && _mtdd=true
        [ "$_mtdd" = true ] && ! mtdd_mgr_active && _mtdd_noroute=true
        if [ "$_mtdd_noroute" = true ]; then
            echo -e "  ${DIM}[2]${NC} Telegram через WARP: ${DIM}у цели mtdd — нет (есть в Manager)${NC}"
        else
            echo -e "  ${DIM}[2]${NC} Telegram через WARP: $(_tui_warp_state_label)"
        fi
        if [ "$_mtdd" = true ] && [ "${MTPROXYL_MODE:-manager}" = "manager" ]; then
            echo -e "  ${DIM}[3]${NC} Upstream-маршруты ${DIM}(у mtdd: direct и socks5)${NC}"
            echo -e "  ${DIM}[4]${NC} SNI-политика: ${DIM}у mtdd чужой SNI уходит на маскировку${NC}"
        elif [ "${MTPROXYL_MODE:-manager}" = "manager" ] && ! _superexpert_active; then
            echo -e "  ${DIM}[3]${NC} Upstream-маршруты"
            echo -e "  ${DIM}[4]${NC} SNI-политика: ${sni_label}"
        elif _superexpert_active; then
            # Оба пункта пишут в генерируемый config.toml, который в этом
            # режиме всё равно заменяется файлом пользователя.
            echo -e "  ${DIM}────────────────────────────────────${NC}"
            echo -e "  ${DIM}Upstream-маршруты и SNI-политика правят конфиг движка —${NC}"
            echo -e "  ${DIM}в режиме супер эксперта задаются в вашем конфиге:${NC}"
            echo -e "  ${DIM}${SUPEREXPERT_FILE}${NC}"
        else
            echo -e "  ${DIM}────────────────────────────────────${NC}"
            echo -e "  ${DIM}Upstream-маршруты и SNI-политика правят только${NC}"
            echo -e "  ${DIM}собственный генерируемый конфиг менеджера — в режиме${NC}"
            echo -e "  ${DIM}reanimator недоступны (конфиг цели чужой).${NC}"
        fi
        echo -e "  ${DIM}[5]${NC} Блокировка IP адресов: $(_tui_ipblock_state_label)"
        echo -e "  ${DIM}[6]${NC} Ограничение скорости клиентов"
        # Туннель — в любом режиме; конфиг цели правится с копией.
        if [ "$_mtdd_noroute" = true ]; then
            echo -e "  ${DIM}[7]${NC} Туннель AWG до сервера-донора: ${DIM}у цели mtdd — нет (есть в Manager)${NC}"
            echo -e "  ${DIM}[8]${NC} Telegram через свой AWG (конфиг): ${DIM}у цели mtdd — нет (есть в Manager)${NC}"
        else
            echo -e "  ${DIM}[7]${NC} Туннель AWG до сервера-донора: $(_tui_donor_state_label)"
            echo -e "  ${DIM}[8]${NC} Telegram через свой AWG (конфиг): $(_tui_awg_state_label)"
        fi
        if [ "$_mtdd_noroute" = true ]; then
            echo -e "  ${DIM}[9]${NC} Telegram через VLESS: ${DIM}у цели mtdd — нет (есть в Manager)${NC}"
        else
            echo -e "  ${DIM}[9]${NC} Telegram через VLESS: $(_tui_vless_state_label)"
        fi
        if [ "$_mtdd" = true ]; then
            echo -e "  ${DIM}[10]${NC} Медиа-лимиты mtdd ${DIM}(скачивание и отправка)${NC}"
            echo -e "  ${DIM}[11]${NC} Подозрительные адреса ${DIM}(детектор mtdd: $([ "$(mtdd_cfg_get suspects 2>/dev/null)" = true ] && echo вкл || echo выкл))${NC}"
        fi
        echo -e "  ${DIM}[0]${NC} Назад"
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) tui_geoblock_menu ;;
            5) tui_ipblock_menu ;;
            6)
                shaping_menu
                press_any_key ;;
            2|7|8)
                if [ "$_mtdd_noroute" = true ]; then
                    mtdd_unsupported "маршруты (WARP, AWG, донор) для цели mtdd; в режиме Manager они есть"; press_any_key; continue
                fi
                case "$choice" in 2) tui_warp_menu ;; 7) tui_donor_menu ;; 8) tui_awg_menu ;; esac ;;
            9)
                if [ "$_mtdd_noroute" = true ]; then
                    mtdd_unsupported "VLESS для цели mtdd; в режиме Manager он есть"; press_any_key; continue
                fi
                tui_vless_menu ;;
            10) [ "$_mtdd" = true ] && tui_mtdd_media_menu ;;
            11) [ "$_mtdd" = true ] && tui_mtdd_suspects_menu ;;
            3)
                _require_manager_mode || { press_any_key; continue; }
                _require_no_superexpert || { press_any_key; continue; }
                tui_upstream_menu ;;
            4)
                _require_manager_mode || { press_any_key; continue; }
                [ "$_mtdd" = true ] && { mtdd_unsupported "SNI-политика: чужой SNI mtdd отдаёт маскировке"; press_any_key; continue; }
                _require_no_superexpert || { press_any_key; continue; }
                echo ""
                echo -e "  ${BOLD}Что делать с чужим SNI${NC}"
                echo -e "  ${DIM}[1]${NC} ${YELLOW}Mask${NC}              — перенаправлять на mask backend"
                echo -e "  ${DIM}[2]${NC} ${RED}Drop${NC}              — молча закрывать соединение"
                echo -e "  ${DIM}[3]${NC} ${YELLOW}Accept${NC}            — пропускать как есть, разбирается backend"
                echo -e "  ${DIM}[4]${NC} ${GREEN}Reject handshake${NC}  — отвечать TLS-алертом, как обычный сервер (по умолчанию)"
                echo -e "  ${DIM}Mask нужен, когда за mask backend стоит свой веб-сервер или${NC}"
                echo -e "  ${DIM}Nginx Proxy Manager с другими доменами: reject их отрежет.${NC}"
                local sc; sc=$(read_choice "выбор" "0")
                local _new=""
                case "$sc" in
                    1) _new="mask" ;;
                    2) _new="drop" ;;
                    3) _new="accept" ;;
                    4) _new="reject_handshake" ;;
                esac
                if [ -n "$_new" ]; then
                    UNKNOWN_SNI_ACTION="$_new"; save_settings
                    reload_proxy_config 2>/dev/null || true
                    log_success "SNI-политика: ${UNKNOWN_SNI_ACTION}"
                fi
                press_any_key ;;
            0|"") return ;;
        esac
    done
}

tui_geoblock_menu() {
    while true; do
        clear_screen
        draw_header "ГЕО-БЛОКИРОВКА"
        echo ""
        echo -e "  ${BOLD}Режим:${NC}   $(geoblock_mode_title)"
        echo -e "  ${BOLD}Страны:${NC}  ${BLOCKLIST_COUNTRIES:-${DIM}нет${NC}}"
        echo -e "  ${BOLD}После загрузки:${NC} $(geoblock_service_enabled && echo -e "${GREEN}восстановятся${NC}" || echo -e "${YELLOW}служба не включена${NC}")"
        if [ "${GEOBLOCK_MODE:-blacklist}" = "whitelist" ] && [ -z "${BLOCKLIST_COUNTRIES:-}" ]; then
            echo -e "  ${BOLD}Ограничения:${NC} ${YELLOW}не активны до добавления первой страны${NC}"
        fi
        if [ -n "${BLOCKLIST_COUNTRIES:-}" ]; then
            if geoblock_rules_active; then
                local _gp; _gp=$(geoblock_rules_ports | paste -sd, -)
                if ! geoblock_rules_match_ports; then
                    echo -e "  ${BOLD}Правила:${NC} ${YELLOW}на портах ${_gp:-—}, нужны $(geoblock_ports_label) — переприменить${NC}"
                else
                    echo -e "  ${BOLD}Правила:${NC} ${GREEN}активны${NC}"
                fi
            else
                echo -e "  ${BOLD}Правила:${NC} ${RED}отсутствуют${NC} ${DIM}(сброшены перезагрузкой?)${NC}"
            fi
        fi
        echo ""
        echo -e "  ${DIM}[1]${NC} Сменить режим"
        echo -e "  ${DIM}[2]${NC} Добавить страну"
        echo -e "  ${DIM}[3]${NC} Удалить страну"
        echo -e "  ${DIM}[4]${NC} Переприменить правила"
        echo -e "  ${DIM}[5]${NC} Очистить все"
        echo -e "  ${DIM}[0]${NC} Назад"
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) local _next="blacklist"
               [ "$GEOBLOCK_MODE" = "blacklist" ] && _next="whitelist"
               if [ "$_next" = "whitelist" ]; then
                   if [ -n "${BLOCKLIST_COUNTRIES:-}" ]; then
                       echo -e "  ${YELLOW}Доступ к прокси останется только у выбранных стран.${NC}"
                   else
                       echo -e "  ${YELLOW}Пока список пуст, подключения ограничиваться не будут.${NC}"
                   fi
                   local _yn; read_line _yn "  ${BOLD}Включить реверсивный режим? [y/N]:${NC} "
                   [[ "$_yn" =~ ^[yYдД] ]] && handle_geoblock_command mode "$_next"
               else
                   handle_geoblock_command mode "$_next"
               fi
               press_any_key ;;
            2) echo -e "  ${DIM}Коды: US DE NL FR GB SG JP CN RU IR${NC}"
               echo -en "  ${BOLD}Код:${NC} "; local cc; read_line cc
               [ -n "$cc" ] && handle_geoblock_command add "$cc"; press_any_key ;;
            3) echo -en "  ${BOLD}Код:${NC} "; local cc; read_line cc
               [ -n "$cc" ] && handle_geoblock_command remove "$cc"; press_any_key ;;
            4) handle_geoblock_command reapply; press_any_key ;;
            5) handle_geoblock_command clear; press_any_key ;;
            0|"") return ;;
        esac
    done
}

tui_upstream_menu() {
    while true; do
        clear_screen
        upstream_list
        echo -e "  ${DIM}[1]${NC} Добавить"
        echo -e "  ${DIM}[2]${NC} Удалить"
        echo -e "  ${DIM}[3]${NC} Вкл/выкл"
        echo -e "  ${DIM}[4]${NC} Тест"
        echo -e "  ${DIM}[0]${NC} Назад"
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) echo -en "  ${BOLD}Имя:${NC} "; local n; read_line n
               echo -e "  ${DIM}[1] SOCKS5  [2] SOCKS4  [3] Direct  [4] Shadowsocks${NC}"
               local tc; read -erp "  > " tc
               local t; case "$tc" in 1) t="socks5" ;; 2) t="socks4" ;; 4) t="shadowsocks" ;; *) t="direct" ;; esac
               local a="" us="" ps="" ifc=""
               case "$t" in
                   shadowsocks)
                       echo -e "  ${DIM}ss://МЕТОД:ПАРОЛЬ@host:port — метод и пароль уже внутри URL${NC}"
                       echo -en "  ${BOLD}ss-URL:${NC} "; read_line a ;;
                   socks4)
                       echo -en "  ${BOLD}Адрес (host:port):${NC} "; read_line a
                       echo -en "  ${BOLD}user_id:${NC} "; read_line us ;;
                   socks5)
                       echo -en "  ${BOLD}Адрес (host:port):${NC} "; read_line a
                       echo -en "  ${BOLD}Логин:${NC} "; read_line us
                       echo -en "  ${BOLD}Пароль:${NC} "; read_line ps ;;
                   direct)
                       echo -en "  ${BOLD}Интерфейс или локальный IP (можно пусто):${NC} "; read_line ifc ;;
               esac
               echo -en "  ${BOLD}Вес [10]:${NC} "; local w; read_line w; w="${w:-10}"
               echo -e "  ${DIM}Область — теги через запятую. Пусто = маршрут для всего трафика.${NC}"
               echo -en "  ${BOLD}Область (можно пусто):${NC} "; local sc; read_line sc
               upstream_add "$n" "$t" "$a" "$us" "$ps" "$w" "$ifc" "$sc" || true; press_any_key ;;
            2) echo -en "  ${BOLD}Имя:${NC} "; local n; read_line n; [ -n "$n" ] && upstream_remove "$n" || true; press_any_key ;;
            3) echo -en "  ${BOLD}Имя:${NC} "; local n; read_line n; [ -n "$n" ] && upstream_toggle "$n" || true; press_any_key ;;
            4) echo -en "  ${BOLD}Имя:${NC} "; local n; read_line n; [ -n "$n" ] && upstream_test "$n" || true; press_any_key ;;
            0|"") return ;;
        esac
    done
}
