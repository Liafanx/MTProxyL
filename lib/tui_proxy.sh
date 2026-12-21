#!/bin/bash
# MTProxyL — подменю: прокси

tui_proxy_menu() {
    while true; do
        clear_screen
        draw_header "УПРАВЛЕНИЕ ПРОКСИ"
        echo ""
        local _st; is_proxy_running && _st="$(draw_status running)" || _st="$(draw_status stopped)"
        echo -e "  ${BOLD}Статус:${NC}    ${_st}"
        local _manager="false"
        [ "${MTPROXYL_MODE:-manager}" = "manager" ] && _manager="true"
        if [ "$_manager" = "true" ]; then
            local _cst; _cst=$(own_container_state 2>/dev/null)
            if engine_is_binary; then
                echo -e "  ${BOLD}Движок:${NC}    ${_cst} ${DIM}(${ENGINE_SERVICE}.service)${NC}"
            else
                echo -e "  ${BOLD}Контейнер:${NC} ${_cst}"
            fi
            if [ "$_cst" != "running" ] && [ "$_cst" != "absent" ]; then
                local _prob; _prob=$(own_container_problem 2>/dev/null)
                [ -n "$_prob" ] && echo -e "  ${RED}Проблема:${NC}  ${_prob}"
            fi
        fi
        echo ""
        tui_section "Управление"
        echo -e "  ${GREEN}[1]${NC}  Запустить"
        echo -e "  ${YELLOW}[2]${NC}  Остановить"
        echo -e "  ${CYAN}[3]${NC}  Перезапустить"
        echo ""
        tui_section "Диагностика и обслуживание"
        echo -e "  ${CYAN}[4]${NC}  Логи"
        echo -e "  ${CYAN}[5]${NC}  Диагностика"
        if [ "$_manager" = "true" ]; then
            if engine_is_binary; then
                echo -e "  ${RED}[6]${NC}  Снять службу движка ${DIM}(бинарник и конфиг сохранятся)${NC}"
            else
                echo -e "  ${RED}[6]${NC}  Удалить контейнер ${DIM}(образ и конфиг сохранятся)${NC}"
            fi
        fi
        echo -e "  ${CYAN}[7]${NC}  MTProxyL Doctor — проверка сервера"
        echo -e "  ${CYAN}[8]${NC}  Журнал изменений"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) start_target || true; press_any_key ;;
            2) stop_target || true; press_any_key ;;
            3) restart_target || true; press_any_key ;;
            4) echo -e "  ${DIM}Ctrl+C для остановки...${NC}"; show_target_logs 30 || true; press_any_key ;;
            5) health_check || true; press_any_key ;;
            8) changes_show; press_any_key ;;
            7) doctor_run || true; press_any_key ;;
            6)
                if [ "$_manager" != "true" ]; then
                    log_error "Пункт доступен только в режиме manager"
                    press_any_key; continue
                fi
                echo ""
                if engine_is_binary; then
                    echo -e "  ${DIM}Служба будет остановлена и снята. Бинарник, конфиг и секреты${NC}"
                else
                    echo -e "  ${DIM}Контейнер будет остановлен и удалён. Образ, конфиг и секреты${NC}"
                fi
                echo -e "  ${DIM}сохранятся — прокси поднимется заново пунктом [1].${NC}"
                local _yn; read_line _yn "  ${BOLD}Продолжить? [y/N]:${NC} "
                [[ "$_yn" =~ ^[yY] ]] && { remove_own_container || true; } || log_info "Отменено"
                press_any_key ;;
            0|"") return ;;
        esac
    done
}
