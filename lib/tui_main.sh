#!/bin/bash
# MTProxyL — главное меню

show_banner() {
    echo -e "${BRIGHT_CYAN}"
    cat << 'BANNER'

    ███╗   ███╗████████╗██████╗ ██████╗  ██████╗ ██╗  ██╗██╗   ██╗██╗
    ████╗ ████║╚══██╔══╝██╔══██╗██╔══██╗██╔═══██╗╚██╗██╔╝╚██╗ ██╔╝██║
    ██╔████╔██║   ██║   ██████╔╝██████╔╝██║   ██║ ╚███╔╝  ╚████╔╝ ██║
    ██║╚██╔╝██║   ██║   ██╔═══╝ ██╔══██╗██║   ██║ ██╔██╗   ╚██╔╝  ██║
    ██║ ╚═╝ ██║   ██║   ██║     ██║  ██║╚██████╔╝██╔╝ ██╗   ██║   ███████╗
    ╚═╝     ╚═╝   ╚═╝   ╚═╝     ╚═╝  ╚═╝ ╚═════╝╚═╝  ╚═╝   ╚═╝   ╚══════╝
BANNER
    echo -e "    ${BOLD}MTProxyL v${VERSION}${NC} ${DIM}by LiafanX${NC}"
    echo -e "${NC}"
}

# Быстрый поиск разделов меню и параметров обоих движков прямо из главного меню.
_tui_main_quick_search() {
    local _q="${1:-}"
    if [ -z "$_q" ]; then
        echo ""
        read_line _q "  ${BOLD}Поиск (раздел, ключ или слово, Enter — назад):${NC} "
    fi
    _q="${_q#"${_q%%[![:space:]]*}"}"
    _q="${_q%"${_q##*[![:space:]]}"}"
    [ -n "$_q" ] || return 0

    clear_screen
    draw_header "ПОИСК: ${_q}"
    echo ""
    local _ql="${_q,,}" _sec_hits=0 _line _hay _title _where _cmd
    while IFS='|' read -r _title _hay _where _cmd; do
        [ -n "$_title" ] || continue
        if [[ "${_title,,} ${_hay,,}" == *"$_ql"* ]]; then
            [ "$_sec_hits" -eq 0 ] && tui_section "Разделы меню"
            echo -e "  ${CYAN}${_title}${NC}  ${DIM}→ ${_where}${NC}"
            [ -n "$_cmd" ] && echo -e "      ${DIM}CLI: ${_cmd}${NC}"
            _sec_hits=$((_sec_hits + 1))
        fi
    done << 'SECTIONS'
MTProxyL Doctor|doctor доктор диагностика проверка здоровья|Главное меню [d] или [1] Управление прокси|mtproxyl doctor
Сертификаты TLS|certs certbot ssl tls сертификат продление сроки хук|Главное меню [c], [1] Прокси или [4] Настройки|mtproxyl certs status
Пользователи и секреты|users secrets клиенты ключи квоты лимиты устройства|[2] Пользователи (секреты)|mtproxyl secret list
Ссылки подключения|links tg proxy qr ссылки|[3] Ссылки на прокси|mtproxyl secret link
Настройки прокси|settings port domain sni ipv6 bind ip masking adtag|[4] Настройки|mtproxyl settings list
WEB Proxy|web http2 webrtc carrier decoy hosts прямой|[5] WEB Proxy|mtproxyl web status
Selfmask и заглушка|selfmask nginx caddy haproxy заглушка заголовки|[4] Настройки → Selfmask или [14] Дополнения|mtproxyl selfmask status
Гео и IP блокировка|geoblock ipblock страны блокировка firewall|[6] Безопасность и маршрутизация|mtproxyl geoblock list
Туннели и маршруты|warp awg vless donor upstream маршруты выход|[6] Безопасность и маршрутизация|mtproxyl upstream list
Ограничение скорости|shaping лимит скорость медиа tc|[6] Безопасность и маршрутизация|mtproxyl shaping status
Логи и трафик|logs traffic stats metrics графики статистика|[7] Логи и трафик|mtproxyl stats
NFT лимитер и Zapret2|nft zapret2 limiter syn bbr dec2026 оптимизация|[8] NFT лимитер, Zapret2 и фиксы|mtproxyl nft status
Движок telemt / mtdd|engine telemt mtdd смена обновление движка|[9] Движок|mtproxyl engine status
Обновление и бэкапы|update backup restore migrate журнал бэкап|[10] Обновление, бэкапы и миграция|mtproxyl backup list
Экспертные параметры|expert tune superexpert конфиг|[11] Эксперт / [12] Супер эксперт|mtproxyl tune list
Telegram бот|tgbot bot бот уведомления|[13] Телеграм бот|mtproxyl tgbot status
Веб-панель и API|panel api веб-панель порт пароль доступ|[14] Дополнения → Панель / API|mtproxyl panel status
Доступность и DC|availability dc globalping censorcheck pq проверка|[14] Дополнения (утилиты)|mtproxyl availability status
SECTIONS
    [ "$_sec_hits" -gt 0 ] && echo ""

    if declare -F parameter_search >/dev/null; then
        local _res _total=0 _shown=0
        _res=$(parameter_search "$_q" 2>/dev/null || true)
        if [ -n "$_res" ] && [ "$_res" != "Параметры не найдены" ]; then
            tui_section "Параметры и ключи"
            while IFS= read -r _line; do
                [ -n "$_line" ] || continue
                _total=$((_total + 1))
                if [ "$_shown" -lt 25 ]; then
                    echo -e "  ${_line}"
                    _shown=$((_shown + 1))
                fi
            done <<< "$_res"
            if [ "$_total" -gt "$_shown" ]; then
                echo -e "  ${DIM}… и ещё $((_total - _shown)). Уточните запрос или: mtproxyl search ${_q}${NC}"
            fi
            echo ""
        elif [ "$_sec_hits" -eq 0 ]; then
            echo -e "  ${DIM}По запросу «${_q}» ничего не найдено.${NC}"
            echo ""
        fi
    elif [ "$_sec_hits" -eq 0 ]; then
        echo -e "  ${DIM}По запросу «${_q}» ничего не найдено.${NC}"
        echo ""
    fi
    press_any_key
}

# Построить блок состояния для шапки главного меню и обновить кеш строк.
_tui_main_build_status() {
    local _reanimator="$1"
    local _running=false
    _RUNNING_CACHE=""
    _RUNNING_CACHE_OK=1
    is_proxy_running && _running=true

    local status_str uptime_str t_in t_out conns uips="—"
    if [ "$_running" = "true" ]; then
        status_str=$(draw_status running)
        local up_secs; up_secs=$(get_proxy_uptime)
        uptime_str=$(format_duration "$up_secs")
        if [ "$_reanimator" != "true" ]; then
            _user_stats_bulk || return 1
            t_in=$_US_TOTAL_IN; t_out=$_US_TOTAL_OUT; conns=$_US_CONNECTIONS
            # Уникальные IP считает только API движка: в метриках их нет.
            uips=$(_engine_unique_ips 2>/dev/null) || uips="—"
        fi
    else
        status_str=$(draw_status stopped)
        uptime_str="—"; t_in=0; t_out=0; conns=0
    fi

    local active=0 disabled=0 i _target_stats_ok="false"
    if [ "$_reanimator" = "true" ]; then
        fetch_target_stats && _target_stats_ok="true"
        conns="${TARGET_STATS_CONNS:-0}"
        active="${TARGET_STATS_ACTIVE:-0}"
        disabled="${TARGET_STATS_DISABLED:-0}"
    elif _superexpert_active; then
        # Пользователи заданы в конфиге супер эксперта, а не в secrets.conf
        active=$(_superexpert_users 2>/dev/null | count_lines)
    else
        for i in "${!SECRETS_ENABLED[@]}"; do
            [ "${SECRETS_ENABLED[$i]}" = "true" ] && active=$((active+1)) || disabled=$((disabled+1))
        done
    fi

    load_nft_settings 2>/dev/null
    _MAIN_WEB_ST=$(web_status_line 2>/dev/null || echo "${DIM}—${NC}")
    _MAIN_TGBOT_ST=$(tgbot_status_line 2>/dev/null || echo "")
    _MAIN_MTDD_VER=""
    mtdd_mgr_active 2>/dev/null && _MAIN_MTDD_VER=$(mtdd_mgr_version 2>/dev/null || true)

    local _nft_tables="" _z_active="false" _l_active="false"
    _nft_tables=$(nft list tables 2>/dev/null || true)
    grep -Fxq "table ip ${ZAPRET2_NFT_TABLE:-MTProtoL}" <<< "$_nft_tables" && _z_active="true"
    grep -Fxq "table inet ${NFT_TABLE:-mtproxyl_limit}" <<< "$_nft_tables" && _l_active="true"

    _MAIN_STATUS_BUF=$(
        if [ "$_reanimator" = "true" ]; then
            if [ "${TOOLS_ONLY:-false}" = "true" ]; then
                echo -e "  ${BOLD}Режим:${NC}        ${BRIGHT_CYAN}Только оптимизация${NC}"
            else
                echo -e "  ${BOLD}Режим:${NC}        ${BRIGHT_CYAN}Reanimator${NC}  ${BOLD}Статус:${NC} ${status_str}"
            fi
            if [ "${TOOLS_ONLY:-false}" = "true" ]; then
                echo -e "  ${DIM}Движок не наш и не нужен: MTProxyL здесь — набор фиксов${NC}"
                echo -e "  ${DIM}для хоста (zapret2, лимитер, оптимизация, гео).${NC}"
            else
                echo -e "  ${BOLD}Цель:${NC}         ${DETECTED_MODE:-unknown}$([ -n "$DETECTED_CONTAINER" ] && echo " (${DETECTED_CONTAINER})")"
                echo -e "  ${BOLD}Конфиг цели:${NC}  ${DETECTED_CONFIG_PATH:-${DIM}не найден${NC}}"
                if _no_telemt_target; then
                    if [ -n "${DETECTED_CONFIG_PATH:-}" ] && [ -f "${DETECTED_CONFIG_PATH}" ]; then
                        echo -e "  ${YELLOW}⚠ Конфиг остался, но самого прокси нет${NC}"
                        echo -e "  ${DIM}  Поставить заново: пункт «Установить telemt или mtdd» ниже${NC}"
                    else
                        echo -e "  ${YELLOW}⚠ Ни telemt, ни mtdd на сервере не найдены — чинить нечего${NC}"
                        echo -e "  ${DIM}  Поставить прокси: пункт «Установить telemt или mtdd» ниже${NC}"
                    fi
                fi
            fi
        else
            echo -e "  ${BOLD}Движок:${NC}       $(engine_title --carrier)  ${BOLD}Статус:${NC} ${status_str}"
            echo -e "  ${BOLD}Транспорт:${NC}    $(proxy_transport_mode_title)"
            if _superexpert_active; then
                echo -e "  ${YELLOW}${BOLD}Режим супер эксперта включён${NC} ${DIM}(конфиг: ${SUPEREXPERT_FILE})${NC}"
            elif [ "${SUPEREXPERT_ENABLED:-false}" = "true" ]; then
                echo -e "  ${RED}${BOLD}Режим супер эксперта включён, но файл не найден${NC}"
            fi
            if [ "$_running" != "true" ]; then
                local _prob; _prob=$(own_container_problem 2>/dev/null)
                [ -n "$_prob" ] && echo -e "  ${RED}Движок:${NC}       ${_prob}"
            fi
        fi

        if [ "$_reanimator" != "true" ] || [ "${TOOLS_ONLY:-false}" != "true" ]; then
            if web_is_only_mode 2>/dev/null; then
                echo -e "  ${BOLD}WEB порт:${NC}     $(web_public_port)            ${BOLD}Работает:${NC} ${uptime_str}"
            else
                echo -e "  ${BOLD}Порт:${NC}         ${PROXY_PORT}            ${BOLD}Работает:${NC} ${uptime_str}"
            fi
            if [ "$_reanimator" = "true" ] && [ -n "${DETECTED_PORT:-}" ] && [ "${DETECTED_PORT}" != "${PROXY_PORT}" ]; then
                echo -e "  ${YELLOW}⚠ Порт цели ${DETECTED_PORT}, а фиксы применяются к ${PROXY_PORT}${NC}"
                echo -e "  ${DIM}  Синхронизировать: Цель/режим → Повторить обнаружение${NC}"
            fi
            if web_is_only_mode 2>/dev/null; then
                echo -e "  ${BOLD}WEB домен:${NC}    $(web_domain 2>/dev/null || echo —)"
            else
                echo -e "  ${BOLD}Домен(SNI):${NC}   $(_current_sni_display)"
            fi
            if [ "$_reanimator" = "true" ]; then
                if [ "$_target_stats_ok" = "true" ]; then
                    echo -e "  ${BOLD}Трафик:${NC}       $(format_bytes "${TARGET_STATS_OCTETS:-0}")  ${BOLD}Соед.:${NC} ${conns}  ${BOLD}Уник. IP:${NC} ${TARGET_STATS_IPS:-0}"
                    echo -e "  ${BOLD}Пользователи:${NC} ${active} активных / ${disabled} выключенных"
                else
                    local _api_why; _api_why=$(_telemt_api_unavailable_reason 2>/dev/null)
                    echo -e "  ${BOLD}Трафик:${NC}       ${DIM}н/д — ${_api_why:-API цели недоступен}${NC}"
                    echo -e "  ${BOLD}Пользователи:${NC} ${DIM}н/д${NC}"
                fi
            elif _superexpert_active; then
                echo -e "  ${BOLD}Трафик:${NC}       ${SYM_DOWN} $(format_bytes "$t_in")  ${SYM_UP} $(format_bytes "$t_out")  ${BOLD}Соед.:${NC} ${conns}  ${BOLD}Уник. IP:${NC} ${uips}"
                echo -e "  ${BOLD}Пользователи:${NC} ${active} ${DIM}(из вашего конфига)${NC}"
            else
                echo -e "  ${BOLD}Трафик:${NC}       ${SYM_DOWN} $(format_bytes "$t_in")  ${SYM_UP} $(format_bytes "$t_out")  ${BOLD}Соед.:${NC} ${conns}  ${BOLD}Уник. IP:${NC} ${uips}"
                echo -e "  ${BOLD}Пользователи:${NC} ${active} активных / ${disabled} выключенных"
            fi
        fi

        echo -e "  ${BOLD}Zapret2 fix:${NC}  $(zapret2_status 2>/dev/null || echo "${DIM}—${NC}")"
        if [ "$_z_active" != "true" ] || [ "$_l_active" = "true" ]; then
            echo -e "  ${BOLD}NFT лимитер:${NC}  $(nft_status_line 2>/dev/null || echo "${DIM}—${NC}")"
        fi
        [ "${IOS_FIX_ENABLED:-false}" = "true" ] && echo -e "  ${BOLD}iOS фикс v1:${NC}  $(ios_fix_status_line 2>/dev/null || echo "${DIM}—${NC}")"
        [ "${IOS2_FIX_ENABLED:-false}" = "true" ] && echo -e "  ${BOLD}iOS фикс v2:${NC}  $(ios2_fix_status_line 2>/dev/null || echo "${DIM}—${NC}")"
        echo -e "  ${BOLD}Сет. оптим.:${NC}  $(meko_opt_status 2>/dev/null || echo "${DIM}—${NC}")"
        echo -e "  ${BOLD}Selfmask:${NC}     $(selfmask_status_line 2>/dev/null || echo "${DIM}—${NC}")"
        if engine_is_mtdd; then
            echo -e "  ${BOLD}Медиа mtdd:${NC}   $(mtdd_media_summary 2>/dev/null || echo 'без лимита')"
        else
            echo -e "  ${BOLD}WEB Proxy:${NC}    ${_MAIN_WEB_ST}"
        fi
        warp_menu_line 2>/dev/null || true
        donor_menu_line 2>/dev/null || true
        awg_menu_line 2>/dev/null || true

        local _shaping_summary _shape_calc _shape_applied
        _shaping_summary=$(shaping_home_summary 2>/dev/null) || _shaping_summary=""
        if [ -n "$_shaping_summary" ]; then
            IFS=$'	' read -r _shape_calc _shape_applied <<< "$_shaping_summary"
            echo -e "  ${BOLD}Шейпинг:${NC}      ${_shape_calc}"
            echo -e "  ${DIM}  ${_shape_applied}${NC}"
        fi

        if [ -n "${_UPDATE_AVAILABLE:-}" ]; then
            echo ""
            echo -e "  ${YELLOW}${BOLD}⬆ Доступно обновление: v${VERSION} → v${_UPDATE_AVAILABLE}${NC}"
            echo -e "  ${DIM}  Обновить: меню обновлений → Проверить обновления${NC}"
        fi
    )
    _RUNNING_CACHE_OK=0
    _RUNNING_CACHE=""
}

show_main_menu() {
    local _main_refresh=true
    local _MAIN_STATUS_BUF="" _MAIN_WEB_ST="" _MAIN_TGBOT_ST="" _MAIN_MTDD_VER=""
    while true; do
        declare -F refresh_term_width >/dev/null && refresh_term_width
        local _reanimator="false"
        [ "${MTPROXYL_MODE:-manager}" = "reanimator" ] && _reanimator="true"

        if [ "$_main_refresh" = true ]; then
            _tui_main_build_status "$_reanimator" || return 1
            _main_refresh=false
        fi

        clear 2>/dev/null || printf '\033[2J\033[H'
        show_banner
        printf '%s
' "$_MAIN_STATUS_BUF"
        echo ""

        # Пункты нумеруются подряд, Enter обновляет экран, 0/q — выход, / — поиск.
        local choice
        if [ "$_reanimator" = "true" ] && [ "${TOOLS_ONLY:-false}" = "true" ]; then
            tui_section "Инструменты"
            echo -e "  ${CYAN}[1]${NC}  NFT лимитер, Zapret2 и фиксы"
            echo -e "  ${CYAN}[2]${NC}  Безопасность и маршрутизация"
            echo -e "  ${CYAN}[3]${NC}  Дополнения (утилиты)"
            echo ""
            tui_section "Система"
            echo -e "  ${CYAN}[4]${NC}  Обновление MTProxyL"
            echo -e "  ${CYAN}[5]${NC}  Информация"
            echo -e "  ${CYAN}[6]${NC}  Цель / режим ${DIM}(вернуться к работе с движком)${NC}"
            echo -e "  ${GREEN}[7]${NC}  Установка / переустановка"
            echo -e "  ${RED}[8]${NC}  Удаление"
            echo ""
            echo -e "  ${CYAN}[/]${NC} Поиск   ${DIM}[Enter] Обновить   [0]/[q] Выход${NC}"
            echo ""
            declare -F tui_show_notice >/dev/null && tui_show_notice
            choice=$(read_choice "выбор" "")
            case "$choice" in
                1) tui_nft_menu; _main_refresh=true ;;
                2) tui_security_menu; _main_refresh=true ;;
                3) tui_addons_menu; _main_refresh=true ;;
                4) tui_backup_menu; _main_refresh=true ;;
                5) show_server_info; press_any_key ;;
                6) tui_target_menu; _main_refresh=true ;;
                7) run_installer; _main_refresh=true ;;
                8) uninstall; exit 0 ;;
                /) _tui_main_quick_search ;;
                /*) _tui_main_quick_search "${choice#/}" ;;
                ""|r|R) _main_refresh=true ;;
                0|q|Q) exit 0 ;;
                *) declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${choice}" ;;
            esac
        elif [ "$_reanimator" = "true" ]; then
            local _n_telemt="__none__" _n_setup=14 _n_uninstall=15
            if _no_telemt_target; then
                _n_telemt=14; _n_setup=15; _n_uninstall=16
            fi
            tui_section "Прокси и пользователи"
            echo -e "  ${CYAN}[1]${NC}  Управление прокси ${DIM}(логи, Doctor, сертификаты)${NC}"
            echo -e "  ${CYAN}[2]${NC}  Пользователи цели"
            echo -e "  ${CYAN}[3]${NC}  Ссылки на прокси"
            echo ""
            tui_section "Сеть, защита и аналитика"
            echo -e "  ${CYAN}[4]${NC}  Безопасность и маршрутизация"
            echo -e "  ${CYAN}[5]${NC}  Логи и трафик"
            echo -e "  ${CYAN}[6]${NC}  NFT лимитер, Zapret2 и фиксы"
            echo ""
            tui_section "Обслуживание и инструменты"
            echo -e "  ${CYAN}[7]${NC}  Обновление MTProxyL"
            echo -e "  ${CYAN}[8]${NC}  Телеграм бот  ${DIM}${_MAIN_TGBOT_ST}${NC}"
            echo -e "  ${CYAN}[9]${NC}  Дополнения (утилиты)"
            echo -e "  ${CYAN}[10]${NC} Цель / режим ${DIM}(Manager ⇄ Reanimator)${NC}"
            echo -e "  ${CYAN}[11]${NC} Редактировать конфиг цели"
            echo -e "  ${CYAN}[12]${NC} Информация"
            if _target_is_mtdd; then
                echo -e "  ${CYAN}[13]${NC} WEB Proxy mtdd ${DIM}(настройки и ссылки)${NC}"
            else
                echo -e "  ${CYAN}[13]${NC} WEB Proxy  ${DIM}${_MAIN_WEB_ST}${NC}"
            fi
            echo ""
            tui_section "Система"
            [ "$_n_telemt" != "__none__" ] &&                 echo -e "  ${GREEN}[${_n_telemt}]${NC} Установить telemt или mtdd ${DIM}(официальный установщик)${NC}"
            echo -e "  ${GREEN}[${_n_setup}]${NC} Установка / переустановка"
            echo -e "  ${RED}[${_n_uninstall}]${NC} Удаление"
            echo ""
            echo -e "  ${CYAN}[/]${NC} Поиск  ${CYAN}[d]${NC} Doctor  ${CYAN}[c]${NC} Сертификаты  ${DIM}[Enter] Обновить  [0]/[q] Выход${NC}"
            echo ""
            declare -F tui_show_notice >/dev/null && tui_show_notice
            choice=$(read_choice "выбор" "")
            case "$choice" in
                1)  tui_proxy_menu; _main_refresh=true ;;
                2)  tui_target_users_menu; _main_refresh=true ;;
                3)  tui_links_menu ;;
                4)  tui_security_menu; _main_refresh=true ;;
                5)  tui_traffic_menu; _main_refresh=true ;;
                6)  tui_nft_menu; _main_refresh=true ;;
                7)  tui_backup_menu; _main_refresh=true ;;
                8)  tui_tgbot_menu; _main_refresh=true ;;
                9)  tui_addons_menu; _main_refresh=true ;;
                10) tui_target_menu; _main_refresh=true ;;
                11) edit_target_config || true; _main_refresh=true; press_any_key ;;
                12) show_server_info; press_any_key ;;
                13) tui_web_menu; _main_refresh=true ;;
                "$_n_telemt")    offer_install_original_telemt true || true; _main_refresh=true; press_any_key ;;
                "$_n_setup")     run_installer; _main_refresh=true ;;
                "$_n_uninstall") uninstall; exit 0 ;;
                /)  _tui_main_quick_search ;;
                /*) _tui_main_quick_search "${choice#/}" ;;
                d|D) doctor_run || true; press_any_key ;;
                c|C) tui_certs_menu; _main_refresh=true ;;
                ""|r|R) _main_refresh=true ;;
                0|q|Q) exit 0 ;;
                *) declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${choice}" ;;
            esac
        else
            local _mm=false; mtdd_mgr_active && _mm=true
            tui_section "Прокси и пользователи"
            echo -e "  ${CYAN}[1]${NC}  Управление прокси ${DIM}(логи, Doctor, сертификаты)${NC}"
            echo -e "  ${CYAN}[2]${NC}  Пользователи (секреты)"
            echo -e "  ${CYAN}[3]${NC}  Ссылки на прокси"
            echo -e "  ${CYAN}[4]${NC}  Настройки"
            echo -e "  ${CYAN}[5]${NC}  WEB Proxy  ${DIM}${_MAIN_WEB_ST}${NC}"
            echo ""
            tui_section "Сеть, защита и аналитика"
            echo -e "  ${CYAN}[6]${NC}  Безопасность и маршрутизация"
            echo -e "  ${CYAN}[7]${NC}  Логи и трафик"
            echo -e "  ${CYAN}[8]${NC}  NFT лимитер, Zapret2 и фиксы"
            echo ""
            tui_section "Движок и обслуживание"
            if [ "$_mm" = true ]; then
                echo -e "  ${CYAN}[9]${NC}  Движок mtdd  ${DIM}${_MAIN_MTDD_VER}${NC}"
            else
                echo -e "  ${CYAN}[9]${NC}  Движок Telemt"
            fi
            echo -e "  ${CYAN}[10]${NC} Обновление, бэкапы и миграция"
            if [ "$_mm" = true ]; then
                echo -e "  ${CYAN}[11]${NC} Экспертные параметры mtdd"
                echo -e "  ${CYAN}[12]${NC} Сменить движок на telemt"
            else
                echo -e "  ${CYAN}[11]${NC} Режим эксперта ${DIM}(override поверх конфига движка)${NC}"
                echo -e "  ${CYAN}[12]${NC} Режим супер эксперта ${DIM}(свой конфиг движка)${NC}"
            fi
            echo -e "  ${CYAN}[13]${NC} Телеграм бот  ${DIM}${_MAIN_TGBOT_ST}${NC}"
            echo -e "  ${CYAN}[14]${NC} Дополнения (утилиты)"
            echo -e "  ${CYAN}[15]${NC} Цель / режим ${DIM}(Manager ⇄ Reanimator)${NC}"
            echo -e "  ${CYAN}[16]${NC} Информация"
            echo ""
            tui_section "Система"
            echo -e "  ${GREEN}[17]${NC} Установка / переустановка"
            echo -e "  ${RED}[18]${NC} Удаление"
            echo ""
            echo -e "  ${CYAN}[/]${NC} Поиск  ${CYAN}[d]${NC} Doctor  ${CYAN}[c]${NC} Сертификаты  ${DIM}[Enter] Обновить  [0]/[q] Выход${NC}"
            echo ""
            declare -F tui_show_notice >/dev/null && tui_show_notice
            choice=$(read_choice "выбор" "")
            case "$choice" in
                1)  tui_proxy_menu; _main_refresh=true ;;
                2)  tui_secrets_menu; _main_refresh=true ;;
                3)  tui_links_menu ;;
                4)  tui_settings_menu; _main_refresh=true ;;
                5)  tui_web_menu; _main_refresh=true ;;
                6)  tui_security_menu; _main_refresh=true ;;
                7)  tui_traffic_menu; _main_refresh=true ;;
                8)  tui_nft_menu; _main_refresh=true ;;
                9)  tui_engine_menu; _main_refresh=true ;;
                10) tui_backup_menu; _main_refresh=true ;;
                11) if [ "$_mm" = true ]; then tui_mtdd_expert_menu; else tui_expert_menu; fi; _main_refresh=true ;;
                12) if [ "$_mm" = true ]; then engine_switch_kind telemt; load_settings; press_any_key
                    else tui_superexpert_menu; fi; _main_refresh=true ;;
                13) tui_tgbot_menu; _main_refresh=true ;;
                14) tui_addons_menu; _main_refresh=true ;;
                15) tui_target_menu; _main_refresh=true ;;
                16) show_server_info; press_any_key ;;
                17) run_installer; _main_refresh=true ;;
                18) uninstall; exit 0 ;;
                /)  _tui_main_quick_search ;;
                /*) _tui_main_quick_search "${choice#/}" ;;
                d|D) doctor_run || true; press_any_key ;;
                c|C) tui_certs_menu; _main_refresh=true ;;
                ""|r|R) _main_refresh=true ;;
                0|q|Q) exit 0 ;;
                *) declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${choice}" ;;
            esac
        fi
    done
}
