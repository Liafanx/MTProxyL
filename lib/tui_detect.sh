#!/bin/bash
# MTProxyL — подменю: цель / режим (Manager ⇄ Reanimator)

# Версия telemt цели: меняется только бинарник, конфиг цели остаётся.
_tui_target_engine() {
    clear_screen
    if _target_is_mtdd; then draw_header "СБОРКА MTDD ЦЕЛИ"; else draw_header "ВЕРСИЯ TELEMT ЦЕЛИ"; fi
    echo ""
    target_engine_status
    echo ""
    if [ -n "$(target_engine_unsupported_reason)" ]; then
        press_any_key
        return
    fi
    echo -e "  ${DIM}Меняется только бинарник, конфиг цели не трогается. Если новая версия${NC}"
    echo -e "  ${DIM}не поднимется с этим конфигом, прежняя вернётся сама.${NC}"
    echo ""
    tui_section "Действия"
    if _target_is_mtdd; then
        echo -e "  ${GREEN}[1]${NC}  Поставить свежую сборку    ${DIM}(main / dev, с датами)${NC}"
    else
        echo -e "  ${GREEN}[1]${NC}  Поставить версию из списка"
    fi
    echo -e "  ${YELLOW}[2]${NC}  Откатить на предыдущую"
    _target_is_mtdd && echo -e "  ${CYAN}[3]${NC}  Сетевая оптимизация mtdd"
    echo ""
    echo -e "  ${DIM}[0]${NC}  Назад"
    echo ""
    local _c; _c=$(read_choice "выбор" "0")
    case "$_c" in
        1) handle_engine_command update || true; press_any_key ;;
        2) handle_engine_command rollback || true; press_any_key ;;
        3) _target_is_mtdd && tui_mtdd_net_menu ;;
    esac
}

tui_target_menu() {
    while true; do
        clear_screen
        draw_header "ЦЕЛЬ / РЕЖИМ"
        echo ""
        echo -e "  ${BOLD}Текущий режим:${NC} ${MTPROXYL_MODE:-manager}"
        if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
            echo -e "  ${BOLD}Цель:${NC}          ${DETECTED_MODE:-unknown}$([ -n "$DETECTED_CONTAINER" ] && echo " (${DETECTED_CONTAINER})")"
            echo -e "  ${BOLD}Конфиг цели:${NC}   ${DETECTED_CONFIG_PATH:-нет}"
            echo -e "  ${BOLD}Сеть Docker:${NC}   ${DETECTED_NETWORK_MODE:-?}"
        fi
        echo ""
        # Установка оригинального telemt — только в реаниматоре: в режиме
        # менеджера MTProxyL ставит и обслуживает свой движок сам.
        local _telemt_item="false"
        [ "${MTPROXYL_MODE:-manager}" = "reanimator" ] && _telemt_item="true"

        tui_section "Режим и обнаружение"
        echo -e "  ${CYAN}[1]${NC}  Повторить обнаружение цели"
        if [ "${MTPROXYL_MODE:-manager}" = "manager" ]; then
            echo -e "  ${CYAN}[2]${NC}  Переключиться в Reanimator"
        else
            echo -e "  ${CYAN}[2]${NC}  Переключиться в Manager"
        fi
        local _eng_name="telemt"
        _target_is_mtdd && _eng_name="mtdd"
        if [ "$_telemt_item" = "true" ]; then
            if [ "${TOOLS_ONLY:-false}" = "true" ]; then
                echo -e "  ${GREEN}[3]${NC}  Только оптимизация         ${GREEN}вкл${NC} ${DIM}(вернуть работу с движком)${NC}"
            else
                echo -e "  ${CYAN}[3]${NC}  Только оптимизация         ${DIM}(без движка: только фиксы)${NC}"
            fi
            echo ""
            tui_section "Движок цели (${_eng_name})"
            if [ "$_eng_name" = "mtdd" ]; then
                echo -e "  ${GREEN}[4]${NC}  Обновить mtdd              ${DIM}(свежая сборка main / dev)${NC}"
                echo -e "  ${RED}[5]${NC}  Удалить mtdd               ${DIM}(штатная команда mtdd)${NC}"
            else
                echo -e "  ${GREEN}[4]${NC}  Установить / обновить telemt ${DIM}(официальный установщик)${NC}"
                echo -e "  ${RED}[5]${NC}  Удалить telemt             ${DIM}(официальный установщик)${NC}"
            fi
            echo -e "  ${CYAN}[6]${NC}  Версия ${_eng_name}              ${DIM}(обновить или откатить бинарник)${NC}"
            if [ "$_eng_name" = "telemt" ] && ! mtdd_unit_exists; then
                echo -e "  ${CYAN}[7]${NC}  Установить mtdd вместо telemt ${DIM}(без WEB и upstream)${NC}"
            fi
        fi
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) run_target_detection; save_detect_settings; sync_port_from_target; press_any_key ;;
            2)
                if [ "${MTPROXYL_MODE:-manager}" = "manager" ]; then
                    switch_to_reanimator_mode
                else
                    switch_to_manager_mode
                fi
                press_any_key ;;
            3)
                [ "$_telemt_item" = "true" ] || continue
                if [ "${TOOLS_ONLY:-false}" = "true" ]; then
                    TOOLS_ONLY="false"; save_settings
                    log_success "Работа с движком включена обратно"
                    run_target_detection 2>/dev/null && save_detect_settings 2>/dev/null || true
                else
                    echo ""
                    echo -e "  ${DIM}Пользователи, ссылки и статистика движка уйдут из меню:${NC}"
                    echo -e "  ${DIM}их неоткуда брать. Останутся фиксы хоста — zapret2, лимитер,${NC}"
                    echo -e "  ${DIM}базовая сетевая оптимизация, гео-блокировка, дополнения.${NC}"
                    local _yn; read_line _yn "  ${BOLD}Включить режим «только оптимизация»? [y/N]:${NC} "
                    if [[ "$_yn" =~ ^[yY] ]]; then
                        TOOLS_ONLY="true"; save_settings
                        log_success "Только оптимизация: движок больше не трогаем"
                    fi
                fi
                press_any_key ;;
            4)
                [ "$_telemt_item" = "true" ] || continue
                if [ "$_eng_name" = "mtdd" ]; then
                    handle_engine_command update || true
                else
                    install_original_telemt || true
                fi
                press_any_key ;;
            5)
                [ "$_telemt_item" = "true" ] || continue
                if [ "$_eng_name" = "mtdd" ]; then
                    uninstall_original_mtdd || true
                else
                    uninstall_original_telemt || true
                fi
                press_any_key ;;
            6)
                [ "$_telemt_item" = "true" ] || continue
                _tui_target_engine ;;
            7)
                [ "$_telemt_item" = "true" ] && [ "$_eng_name" = "telemt" ] || continue
                if ! _no_telemt_target; then
                    log_warn "На сервере уже есть telemt (${DETECTED_MODE}). Два прокси на одном порту не уживутся:"
                    echo -e "  ${DIM}сначала удалите telemt пунктом [5], потом ставьте mtdd.${NC}"
                else
                    install_original_mtdd || true
                fi
                press_any_key ;;
            0|"") return ;;
        esac
    done
}
