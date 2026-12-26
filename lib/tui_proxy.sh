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
        local -a _m=(back)
        tui_section "Управление"
        tui_menu_item _m start   "$GREEN"  "Запустить"
        tui_menu_item _m stop    "$YELLOW" "Остановить"
        tui_menu_item _m restart "$CYAN"   "Перезапустить"
        echo ""
        tui_section "Диагностика и обслуживание"
        tui_menu_item _m logs    "$CYAN"   "Логи"
        tui_menu_item _m health  "$CYAN"   "Диагностика"
        if [ "$_manager" = "true" ]; then
            if engine_is_binary; then
                tui_menu_item _m remove "$RED" "Снять службу движка ${DIM}(бинарник и конфиг сохранятся)${NC}"
            else
                tui_menu_item _m remove "$RED" "Удалить контейнер ${DIM}(образ и конфиг сохранятся)${NC}"
            fi
        fi
        tui_menu_item _m doctor  "$CYAN"   "MTProxyL Doctor — проверка сервера"
        tui_menu_item _m certs   "$CYAN"   "Сертификаты TLS ${DIM}(сроки, продление, хук)${NC}"
        tui_menu_item _m changes "$CYAN"   "Журнал изменений"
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
            start)   start_target || true; press_any_key ;;
            stop)    stop_target || true; press_any_key ;;
            restart) restart_target || true; press_any_key ;;
            logs)    echo -e "  ${DIM}Ctrl+C для остановки...${NC}"; show_target_logs 30 || true; press_any_key ;;
            health)  health_check || true; press_any_key ;;
            doctor)  doctor_run || true; press_any_key ;;
            certs)   tui_certs_menu ;;
            changes) changes_show; press_any_key ;;
            remove)
                echo ""
                if engine_is_binary; then
                    echo -e "  ${DIM}Служба будет остановлена и снята. Бинарник, конфиг и секреты${NC}"
                else
                    echo -e "  ${DIM}Контейнер будет остановлен и удалён. Образ, конфиг и секреты${NC}"
                fi
                echo -e "  ${DIM}сохранятся — прокси поднимется заново пунктом [1].${NC}"
                local _yn; read_line _yn "  ${BOLD}Продолжить? [y/N]:${NC} "
                [[ "$_yn" =~ ^[yYдД] ]] && { remove_own_container || true; } || log_info "Отменено"
                press_any_key ;;
            back)    return ;;
        esac
    done
}
