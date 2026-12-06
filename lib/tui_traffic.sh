#!/bin/bash
# MTProxyL — подменю: логи и трафик

# Состояние снимков истории одной строкой — для пункта меню.
_tui_ip_history_line() {
    local _min; _min=$(_ip_history_interval_minutes)
    if [ "$_min" -gt 0 ] && ip_history_timer_active; then
        echo "снимки каждые ${_min} мин"
    else
        echo "снимки выключены"
    fi
}

# Сокращённый экран для остановленного прокси: статистики нет, но логи и
# история IP работают. Возвращает 0, если надо остаться в меню.
_tui_traffic_actions() {
    tui_section "Действия"
    echo -e "  ${CYAN}[1]${NC}  Потоковые логи"
    echo -e "  ${CYAN}[5]${NC}  История IP                 ${DIM}(${1})${NC}"
    echo ""
    echo -e "  ${DIM}[0]${NC}  Назад"
    echo ""
    local choice; choice=$(read_choice "выбор" "0")
    case "$choice" in
        1) echo -e "  ${DIM}Ctrl+C для остановки...${NC}"; show_target_logs 30; return 0 ;;
        5) tui_ip_history_menu; return 0 ;;
    esac
    return 1
}

# Снимки истории IP. Доступно в обоих режимах: история копится и по чужой цели.
tui_ip_history_menu() {
    while true; do
        clear_screen
        draw_header "ИСТОРИЯ IP"

        local _db="${_USER_IPS_DB}"
        [ "${MTPROXYL_MODE:-manager}" = "reanimator" ] && _db="${_TARGET_USER_IPS_DB}"
        local _min; _min=$(_ip_history_interval_minutes)

        echo ""
        if [ "$_min" -gt 0 ] && ip_history_timer_active; then
            echo -e "  ${BOLD}Снимки:${NC}     ${GREEN}каждые ${_min} мин${NC}"
            local _next
            _next=$(systemctl list-timers "$IP_HISTORY_TIMER" --no-pager 2>/dev/null \
                | awk 'NR == 2 && $5 != "" { printf "%s %s %s (через %s)", $2, $3, $4, $5 }')
            [ -n "$_next" ] && echo -e "  ${BOLD}Следующий:${NC} ${DIM}${_next}${NC}"
        else
            echo -e "  ${BOLD}Снимки:${NC}     ${YELLOW}выключены${NC}"
            echo -e "  ${DIM}Адреса записываются только при обращении к списку${NC}"
            echo -e "  ${DIM}пользователей — то есть пока открыта панель.${NC}"
        fi
        echo -e "  ${BOLD}Записей:${NC}    $(count_lines '^USER|' "$_db")"
        echo -e "  ${BOLD}Хранить:${NC}    $(_user_ip_history_cap) адресов на пользователя"
        echo ""
        tui_section "Управление"
        echo -e "  ${GREEN}[1]${NC}  Снять адреса сейчас"
        echo -e "  ${CYAN}[2]${NC}  Интервал снимков"
        if [ "$_min" -gt 0 ]; then
            echo -e "  ${YELLOW}[3]${NC}  Выключить снимки"
        else
            echo -e "  ${GREEN}[3]${NC}  Включить снимки"
        fi
        echo -e "  ${CYAN}[4]${NC}  Сколько адресов хранить"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""

        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1)
                if ip_history_snapshot; then
                    log_success "Адреса записаны"
                else
                    log_warn "Движок не ответил — снимать нечего"
                fi
                press_any_key ;;
            2)
                local _v; read_line _v "  ${BOLD}Минут между снимками [${_min}, 0 — выключить]:${NC} "
                [ -n "$_v" ] || continue
                if [[ "$_v" =~ ^[0-9]+$ ]] && [ "$_v" -le 1440 ]; then
                    IP_HISTORY_INTERVAL="$_v"
                    save_settings
                    install_ip_history_timer
                    log_success "Интервал: $([ "$_v" -gt 0 ] && echo "${_v} мин" || echo "снимки выключены")"
                else
                    log_error "Нужно число от 0 до 1440"
                fi
                press_any_key ;;
            3)
                if [ "$_min" -gt 0 ]; then
                    IP_HISTORY_INTERVAL="0"
                    save_settings
                    remove_ip_history_timer
                    log_success "Снимки выключены"
                else
                    IP_HISTORY_INTERVAL="5"
                    save_settings
                    install_ip_history_timer
                    log_success "Снимки: каждые 5 мин"
                fi
                press_any_key ;;
            4)
                local _c; read_line _c "  ${BOLD}Адресов на пользователя [$(_user_ip_history_cap)]:${NC} "
                [ -n "$_c" ] || continue
                if [[ "$_c" =~ ^[0-9]+$ ]] && [ "$_c" -ge 1 ] && [ "$_c" -le 100000 ]; then
                    IP_HISTORY_LIMIT="$_c"
                    save_settings
                    log_success "Хранить: ${_c} адресов"
                    log_info "Лишнее подрежется на ближайшем снимке"
                else
                    log_error "Нужно число от 1 до 100000"
                fi
                press_any_key ;;
            0|"") return ;;
        esac
    done
}

tui_traffic_menu() {
    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        _tui_traffic_menu_reanimator
        return
    fi

    while true; do
        clear_screen
        draw_header "ЛОГИ И ТРАФИК"

        # Раньше остановленный прокси закрывал весь экран. Снимки истории IP
        # настраиваются и без него, поэтому уходит только статистика.
        local _running="true"
        is_proxy_running || _running="false"
        if [ "$_running" != "true" ]; then
            echo ""
            echo -e "  ${DIM}Прокси не запущен — статистика недоступна${NC}"
            echo ""
            _tui_traffic_actions "$(_tui_ip_history_line)" && continue
            return
        fi

        flush_traffic_to_disk 2>/dev/null || true

        local t_in t_out conns
        read -r t_in t_out conns <<< "$(get_persistent_stats)"
        local s_in s_out s_conns
        read -r s_in s_out s_conns <<< "$(get_proxy_stats)"
        echo ""
        echo -e "  ${BOLD}Общий трафик (с учётом перезагрузок):${NC}"
        echo -e "  ${SYM_DOWN} Скачано:    $(format_bytes "$t_in")"
        echo -e "  ${SYM_UP} Отправлено: $(format_bytes "$t_out")"
        echo ""
        echo -e "  ${BOLD}Текущая сессия:${NC}"
        echo -e "  ${SYM_DOWN} Скачано:    $(format_bytes "$s_in")"
        echo -e "  ${SYM_UP} Отправлено: $(format_bytes "$s_out")"
        echo -e "  ${BOLD}Активных соединений:${NC} ${s_conns}"
        # Уникальные IP отдаёт только API движка — метрики их не считают.
        declare -A _UIPS=()
        local _uips_total="н/д" _eu _een _ec _eips _eoct _rows_api
        if _rows_api=$(_engine_user_stats 2>/dev/null); then
            _uips_total=0
            while IFS='|' read -r _eu _een _ec _eips _eoct; do
                [ -n "$_eu" ] || continue
                _UIPS["$_eu"]="${_eips:-0}"
                _uips_total=$(( _uips_total + ${_eips:-0} ))
            done <<< "$_rows_api"
        fi
        echo -e "  ${BOLD}Уникальных IP:${NC}       ${_uips_total}"
        echo ""

        echo -e "  ${BOLD}По пользователям${NC}"
        echo -e "  ${DIM}$(_repeat '─' 60)${NC}"
        # В режиме супер эксперта пользователи заданы в конфиге пользователя,
        # а не в secrets.conf — иначе показали бы только «своих».
        local _labels=()
        if _superexpert_active; then
            local _su _sk
            while IFS='|' read -r _su _sk; do
                [ -n "$_su" ] && _labels+=("$_su")
            done <<< "$(_superexpert_users)"
        else
            local i
            for i in "${!SECRETS_LABELS[@]}"; do
                [ "${SECRETS_ENABLED[$i]}" = "true" ] && _labels+=("${SECRETS_LABELS[$i]}")
            done
        fi
        local label _a _b _rows=""
        _user_stats_bulk
        for label in "${_labels[@]}"; do
            _fmt_bytes_v "${_US_TOT_IN[$label]:-0}"; _a="$_FB_OUT"
            _fmt_bytes_v "${_US_TOT_OUT[$label]:-0}"; _b="$_FB_OUT"
            _rows+="  ${GREEN}${SYM_OK}${NC} ${BOLD}${label}${NC}"$'\n'"    Всего: ${SYM_DOWN} ${_a}  ${SYM_UP} ${_b}"$'\n'
            _fmt_bytes_v "${_US_CUR_IN[$label]:-0}"; _a="$_FB_OUT"
            _fmt_bytes_v "${_US_CUR_OUT[$label]:-0}"; _b="$_FB_OUT"
            _rows+="    Сессия: ${SYM_DOWN} ${_a}  ${SYM_UP} ${_b}  соед: ${_US_CUR_CONNS[$label]:-0}  уник. IP: ${_UIPS[$label]:-0}"$'\n'
        done
        printf '%b' "$_rows"
        echo ""
        tui_section "Логи и метрики"
        echo -e "  ${CYAN}[1]${NC}  Потоковые логи"
        echo -e "  ${CYAN}[2]${NC}  Метрики движка"
        echo -e "  ${CYAN}[3]${NC}  Метрики движка (live)"
        echo -e "  ${CYAN}[4]${NC}  Активные соединения"
        echo ""
        tui_section "История и сброс"
        echo -e "  ${CYAN}[5]${NC}  История IP                 ${DIM}($( _tui_ip_history_line ))${NC}"
        echo -e "  ${YELLOW}[6]${NC}  Сбросить накопленное"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) echo -e "  ${DIM}Ctrl+C для остановки...${NC}"; show_target_logs 30; ;;
            2) if engine_is_mtdd; then show_metrics || true; else show_metrics 2>/dev/null || log_error "Метрики недоступны"; fi
               press_any_key ;;
            3) tui_metrics_live ;;
            4) show_connections; press_any_key ;;
            5) tui_ip_history_menu ;;
            6) tui_stats_reset_menu ;;
            0|"") return ;;
        esac
    done
}

# Reanimator: трафик/соединения/пользователи берём из API цели
# (/v1/users), т.к. Prometheus-метрики у telemt по умолчанию выключены.
# Метрики движка показываем только если цель их реально отдаёт.
_tui_traffic_menu_reanimator() {
    while true; do
        clear_screen
        draw_header "ЛОГИ И ТРАФИК (ЦЕЛЬ)"

        if ! is_proxy_running; then
            echo ""
            echo -e "  ${DIM}Цель не запущена — статистика недоступна${NC}"
            echo ""
            _tui_traffic_actions "$(_tui_ip_history_line)" && continue
            return
        fi

        local _json _rc _rows=""
        _json=$(_get_telemt_users_json "" --no-links --no-ips 2>/dev/null); _rc=$?
        [ $_rc -eq 0 ] && _rows=$(_target_user_stats "$_json")

        echo ""
        if [ $_rc -ne 0 ]; then
            log_warn "Статистика недоступна: $(_telemt_api_unavailable_reason)"
            [ $_rc -eq 2 ] && log_info "Включите [server.api] enabled = true в конфиге цели и перезапустите её"
            _telemt_api_bridge_hint
        else
            local _tot_oct _tot_conn _tot_ips
            _tot_oct=$(_json_sum_field "$_json" "total_octets")
            _tot_conn=$(_json_sum_field "$_json" "current_connections")
            _tot_ips=$(_json_sum_field "$_json" "active_unique_ips")
            echo -e "  ${BOLD}Всего по цели${NC} ${DIM}(API 127.0.0.1:$(_get_telemt_api_port))${NC}:"
            echo -e "  Передано:            $(format_bytes "$_tot_oct")"
            echo -e "  Активных соединений: ${_tot_conn}"
            echo -e "  Уникальных IP:       ${_tot_ips}"
            echo ""
            echo -e "  ${BOLD}По пользователям${NC}"
            echo -e "  ${DIM}$(_repeat '─' 60)${NC}"
            local _u _en _c _ips _oct _mark
            while IFS='|' read -r _u _en _c _ips _oct; do
                [ -z "$_u" ] && continue
                if [ "$_en" = "false" ]; then
                    _mark="${DIM}${SYM_CROSS}${NC}"
                else
                    _mark="${GREEN}${SYM_OK}${NC}"
                fi
                echo -e "  ${_mark} ${BOLD}${_u}${NC}"
                echo -e "    Передано: $(format_bytes "$_oct")  соед: ${_c}  уник. IP: ${_ips}"
            done <<< "$_rows"
        fi

        echo ""
        tui_section "Логи и метрики"
        echo -e "  ${CYAN}[1]${NC}  Потоковые логи"
        echo -e "  ${CYAN}[2]${NC}  Обновить статистику"
        echo -e "  ${CYAN}[3]${NC}  Метрики движка цели"
        echo -e "  ${CYAN}[4]${NC}  Метрики движка цели (live)"
        echo ""
        tui_section "История и сброс"
        echo -e "  ${CYAN}[5]${NC}  История IP                 ${DIM}($( _tui_ip_history_line ))${NC}"
        echo -e "  ${YELLOW}[6]${NC}  Сбросить накопленное"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) echo -e "  ${DIM}Ctrl+C для остановки...${NC}"; show_target_logs 30 ;;
            2) ;;
            6) tui_stats_reset_menu ;;
            3)
                if _target_is_mtdd; then
                    show_metrics || true
                elif _target_metrics_available; then
                    show_metrics 2>/dev/null || log_error "Не удалось разобрать метрики"
                else
                    _target_metrics_hint
                fi
                press_any_key ;;
            4)
                if _target_is_mtdd || _target_metrics_available; then
                    tui_metrics_live
                else
                    _target_metrics_hint
                    press_any_key
                fi ;;
            5) tui_ip_history_menu ;;
            0|"") return ;;
        esac
    done
}

tui_metrics_live() {
    if engine_is_mtdd; then mtdd_metrics_dashboard live; return; fi
    local interval=5
    trap 'return 0' INT
    while true; do
        clear_screen
        show_metrics 2>/dev/null || { log_error "Метрики недоступны"; break; }
        echo -e "  ${DIM}[обновление каждые ${interval}с, Ctrl+C для остановки]${NC}"
        sleep "$interval" || break
    done
    trap - INT
}


# Сброс накопленного. Настройки и пользователи не трогаются — уходят только
# счётчики трафика и история адресов.
tui_stats_reset_menu() {
    while true; do
        clear_screen
        draw_header "СБРОС НАКОПЛЕННОГО"
        stats_overview
        tui_section "Что сбросить"
        echo -e "  ${RED}[1]${NC}  Всё: трафик и история IP"
        echo -e "  ${YELLOW}[2]${NC}  Только счётчики трафика"
        echo -e "  ${YELLOW}[3]${NC}  Только историю IP"
        echo -e "  ${CYAN}[4]${NC}  Только данные удалённых пользователей"
        echo -e "  ${CYAN}[5]${NC}  По одному пользователю"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) _tui_stats_confirm "Сбросить трафик и историю IP?" || { press_any_key; continue; }
               handle_stats_command reset all; press_any_key ;;
            2) _tui_stats_confirm "Сбросить счётчики трафика?" || { press_any_key; continue; }
               handle_stats_command reset traffic; press_any_key ;;
            3) _tui_stats_confirm "Очистить историю IP?" || { press_any_key; continue; }
               handle_stats_command reset ips; press_any_key ;;
            4) _tui_stats_confirm "Убрать данные удалённых пользователей?" || { press_any_key; continue; }
               handle_stats_command reset orphans; press_any_key ;;
            5) echo ""
               local _l; read_line _l "  ${BOLD}Метка пользователя:${NC} "
               if [ -n "$_l" ]; then
                   _tui_stats_confirm "Сбросить статистику ${_l}?" \
                       && handle_stats_command reset user "$_l"
               fi
               press_any_key ;;
            0|"") return ;;
        esac
    done
}

_tui_stats_confirm() {
    echo ""
    local _a; read_line _a "  ${YELLOW}${1}${NC} [y/N]: "
    [[ "$_a" =~ ^[yYдД] ]] && return 0
    log_info "Отменено"
    return 1
}
