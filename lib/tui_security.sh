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
        local _mtdd=false _mtdd_noroute=false
        engine_is_mtdd && _mtdd=true
        [ "$_mtdd" = true ] && ! mtdd_mgr_active && _mtdd_noroute=true

        local -a _m=(back)
        tui_section "Блокировки и скорость"
        tui_menu_item _m geoblock "$CYAN" "Гео-блокировка"
        tui_menu_item _m ipblock  "$CYAN" "Блокировка IP адресов        $(_tui_ipblock_state_label)"
        tui_menu_item _m shaping  "$CYAN" "Ограничение скорости клиентов"
        echo ""
        tui_section "Выход в Telegram (туннели)"
        if [ "$_mtdd_noroute" = true ]; then
            tui_menu_item _m warp  "$DIM" "${DIM}Telegram через WARP          (у цели mtdd нет — есть в Manager)${NC}"
            tui_menu_item _m donor "$DIM" "${DIM}Туннель AWG до донора        (у цели mtdd нет — есть в Manager)${NC}"
            tui_menu_item _m awg   "$DIM" "${DIM}Telegram через свой AWG      (у цели mtdd нет — есть в Manager)${NC}"
            tui_menu_item _m vless "$DIM" "${DIM}Telegram через VLESS         (у цели mtdd нет — есть в Manager)${NC}"
        else
            tui_menu_item _m warp  "$CYAN" "Telegram через WARP          $(_tui_warp_state_label)"
            tui_menu_item _m donor "$CYAN" "Туннель AWG до донора        $(_tui_donor_state_label)"
            tui_menu_item _m awg   "$CYAN" "Telegram через свой AWG      $(_tui_awg_state_label)"
            tui_menu_item _m vless "$CYAN" "Telegram через VLESS         $(_tui_vless_state_label)"
        fi
        echo ""
        tui_section "Маршруты и политики движка"
        if [ "$_mtdd" = true ] && [ "${MTPROXYL_MODE:-manager}" = "manager" ]; then
            tui_menu_item _m upstream "$CYAN" "Upstream-маршруты            ${DIM}(у mtdd: direct и socks5)${NC}"
            tui_menu_item _m sni      "$DIM"  "${DIM}SNI-политика                 (у mtdd чужой SNI идёт на маскировку)${NC}"
        elif [ "${MTPROXYL_MODE:-manager}" = "manager" ] && ! _superexpert_active; then
            tui_menu_item _m upstream "$CYAN" "Upstream-маршруты"
            tui_menu_item _m sni      "$CYAN" "SNI-политика                 ${sni_label}"
        elif _superexpert_active; then
            # Оба пункта пишут в генерируемый config.toml, который в этом
            # режиме всё равно заменяется файлом пользователя.
            echo -e "  ${DIM}Upstream-маршруты и SNI-политика задаются в вашем конфиге:${NC}"
            echo -e "  ${DIM}${SUPEREXPERT_FILE}${NC}"
        else
            echo -e "  ${DIM}Upstream-маршруты и SNI-политика недоступны в режиме reanimator${NC}"
            echo -e "  ${DIM}(конфиг цели чужой).${NC}"
        fi
        if [ "$_mtdd" = true ]; then
            tui_menu_item _m mtdd_media    "$CYAN" "Медиа-лимиты mtdd            ${DIM}(скачивание и отправка)${NC}"
            tui_menu_item _m mtdd_suspects "$CYAN" "Подозрительные адреса        ${DIM}(детектор: $([ "$(mtdd_cfg_get suspects 2>/dev/null)" = true ] && echo вкл || echo выкл))${NC}"
        fi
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
            geoblock) tui_geoblock_menu ;;
            ipblock)  tui_ipblock_menu ;;
            shaping)
                shaping_menu
                press_any_key ;;
            warp|donor|awg)
                if [ "$_mtdd_noroute" = true ]; then
                    mtdd_unsupported "маршруты (WARP, AWG, донор) для цели mtdd; в режиме Manager они есть"; press_any_key; continue
                fi
                case "$_act" in warp) tui_warp_menu ;; donor) tui_donor_menu ;; awg) tui_awg_menu ;; esac ;;
            vless)
                if [ "$_mtdd_noroute" = true ]; then
                    mtdd_unsupported "VLESS для цели mtdd; в режиме Manager он есть"; press_any_key; continue
                fi
                tui_vless_menu ;;
            upstream)
                _require_manager_mode || { press_any_key; continue; }
                _require_no_superexpert || { press_any_key; continue; }
                tui_upstream_menu ;;
            sni)
                _require_manager_mode || { press_any_key; continue; }
                [ "$_mtdd" = true ] && { mtdd_unsupported "SNI-политика: чужой SNI mtdd отдаёт маскировке"; press_any_key; continue; }
                _require_no_superexpert || { press_any_key; continue; }
                echo ""
                echo -e "  ${BOLD}Что делать с чужим SNI${NC}"
                echo -e "  ${DIM}[1]${NC} ${YELLOW}Mask${NC}              — перенаправлять на mask backend"
                echo -e "  ${DIM}[2]${NC} ${RED}Drop${NC}              — молча закрывать соединение"
                echo -e "  ${DIM}[3]${NC} ${YELLOW}Accept${NC}            — пропускать как есть, разбирается backend"
                echo -e "  ${DIM}[4]${NC} ${GREEN}Reject handshake${NC}  — отвечать TLS-алертом, как обычный сервер (по умолчанию)"
                echo -e "  ${DIM}[0] Назад (без изменений)${NC}"
                echo -e "  ${DIM}Mask нужен, когда за mask backend стоит свой веб-сервер или${NC}"
                echo -e "  ${DIM}Nginx Proxy Manager с другими доменами: reject их отрежет.${NC}"
                local sc; sc=$(read_choice "выбор" "0")
                local _new=""
                case "$sc" in
                    1) _new="mask" ;;
                    2) _new="drop" ;;
                    3) _new="accept" ;;
                    4) _new="reject_handshake" ;;
                    0|""|q|Q) continue ;;
                    *) log_warn "Неверный выбор: ${sc}"; press_any_key; continue ;;
                esac
                if [ -n "$_new" ]; then
                    UNKNOWN_SNI_ACTION="$_new"; save_settings
                    reload_proxy_config 2>/dev/null || true
                    log_success "SNI-политика: ${UNKNOWN_SNI_ACTION}"
                fi
                press_any_key ;;
            mtdd_media)    tui_mtdd_media_menu ;;
            mtdd_suspects) tui_mtdd_suspects_menu ;;
            back)          return ;;
        esac
    done
}

tui_geoblock_menu() {
    while true; do
        clear_screen
        draw_header "ГЕО-БЛОКИРОВКА"
        echo ""
        echo -e "  ${BOLD}Режим:${NC}          $(geoblock_mode_title)"
        echo -e "  ${BOLD}Страны:${NC}         ${BLOCKLIST_COUNTRIES:-${DIM}нет${NC}}"
        echo -e "  ${BOLD}После загрузки:${NC} $(geoblock_service_enabled && echo -e "${GREEN}восстановятся${NC}" || echo -e "${YELLOW}служба не включена${NC}")"
        if [ "${GEOBLOCK_MODE:-blacklist}" = "whitelist" ] && [ -z "${BLOCKLIST_COUNTRIES:-}" ]; then
            echo -e "  ${BOLD}Ограничения:${NC}    ${YELLOW}не активны до добавления первой страны${NC}"
        fi
        if [ -n "${BLOCKLIST_COUNTRIES:-}" ]; then
            if geoblock_rules_active; then
                local _gp; _gp=$(geoblock_rules_ports | paste -sd, -)
                if ! geoblock_rules_match_ports; then
                    echo -e "  ${BOLD}Правила:${NC}        ${YELLOW}на портах ${_gp:-—}, нужны $(geoblock_ports_label) — переприменить${NC}"
                else
                    echo -e "  ${BOLD}Правила:${NC}        ${GREEN}активны${NC}"
                fi
            else
                echo -e "  ${BOLD}Правила:${NC}        ${RED}отсутствуют${NC} ${DIM}(сброшены перезагрузкой?)${NC}"
            fi
        fi
        echo ""
        tui_section "Управление"
        echo -e "  ${CYAN}[1]${NC}  Сменить режим"
        echo -e "  ${GREEN}[2]${NC}  Добавить страну"
        echo -e "  ${YELLOW}[3]${NC}  Удалить страну"
        echo -e "  ${CYAN}[4]${NC}  Переприменить правила"
        echo -e "  ${RED}[5]${NC}  Очистить все"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        declare -F tui_show_notice >/dev/null && tui_show_notice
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
            5) local _yn; read_line _yn "  ${YELLOW}Очистить все правила геоблокировки? [y/N]:${NC} "
               if [[ "$_yn" =~ ^[yYдД] ]]; then
                   handle_geoblock_command clear
               else
                   log_info "Отменено"
               fi
               press_any_key ;;
            0|""|q|Q) return ;;
            *) declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${choice}" ;;
        esac
    done
}

tui_upstream_menu() {
    while true; do
        clear_screen
        upstream_list
        tui_section "Управление"
        echo -e "  ${GREEN}[1]${NC}  Добавить"
        echo -e "  ${RED}[2]${NC}  Удалить"
        echo -e "  ${CYAN}[3]${NC}  Вкл / выкл"
        echo -e "  ${CYAN}[4]${NC}  Тест"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        declare -F tui_show_notice >/dev/null && tui_show_notice
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) echo -en "  ${BOLD}Имя (Enter — отмена):${NC} "; local n; read_line n
               if [ -z "$n" ]; then continue; fi
               echo -e "  ${DIM}[1] SOCKS5  [2] SOCKS4  [3] Direct  [4] Shadowsocks  [0] Отмена${NC}"
               local tc; tc=$(read_choice "тип" "0")
               local t=""
               case "$tc" in
                   1) t="socks5" ;;
                   2) t="socks4" ;;
                   3) t="direct" ;;
                   4) t="shadowsocks" ;;
                   0|""|q|Q) continue ;;
                   *) log_warn "Неверный выбор: ${tc}"; press_any_key; continue ;;
               esac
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
            2) echo -en "  ${BOLD}Имя:${NC} "; local n; read_line n
               if [ -n "$n" ]; then
                   local _yn; read_line _yn "  ${YELLOW}Удалить маршрут '${n}'? [y/N]:${NC} "
                   if [[ "$_yn" =~ ^[yYдД] ]]; then
                       upstream_remove "$n" || true
                   else
                       log_info "Отменено"
                   fi
               fi
               press_any_key ;;
            3) echo -en "  ${BOLD}Имя:${NC} "; local n; read_line n; [ -n "$n" ] && upstream_toggle "$n" || true; press_any_key ;;
            4) echo -en "  ${BOLD}Имя:${NC} "; local n; read_line n; [ -n "$n" ] && upstream_test "$n" || true; press_any_key ;;
            0|""|q|Q) return ;;
            *) declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${choice}" ;;
        esac
    done
}
