#!/bin/bash
# MTProxyL — подменю: движок

_tui_engine_custom() {
    echo ""
    echo -e "  ${DIM}Своя сборка telemt: ссылка https на бинарник или архив .tar.gz с ним,${NC}"
    echo -e "  ${DIM}например релиз с GitHub:${NC}"
    echo -e "  ${DIM}https://github.com/telemt/telemt/releases/download/3.5.13/telemt-x86_64-linux-musl.tar.gz${NC}"
    echo -e "  ${DIM}Бинарник запускается от root — ставьте только сборки, которым доверяете.${NC}"
    echo -e "  ${DIM}Вернуться к прежнему: пункт «Откатить».${NC}"
    echo ""
    local _url _sha
    read_line _url "  ${BOLD}Ссылка:${NC} "
    [ -n "$_url" ] || { log_info "Отменено"; return 0; }
    read_line _sha "  ${BOLD}sha256 [Enter — без проверки]:${NC} "
    engine_install_custom "$_url" ${_sha:+--sha256 "$_sha"}
}

_tui_engine_service_name() {
    echo ""
    echo -e "  ${BOLD}Имя службы и бинарника движка${NC}"
    echo -e "  ${DIM}Сейчас: ${ENGINE_SERVICE} — $(binengine_naming_title | sed 's/ (.*//')${NC}"
    echo -e "  ${CYAN}[1]${NC}  случайное ${DIM}обычное на вид имя, по списку служб не видно прокси; повторный выбор — новое имя${NC}"
    echo -e "  ${CYAN}[2]${NC}  стандартное ${DIM}${ENGINE_SERVICE_STANDARD}${NC}"
    echo -e "  ${DIM}[0]${NC}  Отмена"
    local _c; _c=$(read_choice "выбор" "0")
    case "$_c" in
        1) binengine_set_naming random ;;
        2) binengine_set_naming standard ;;
    esac
}

# Прежнее имя меню: теперь это «Экспертные параметры mtdd».
tui_mtdd_tune_menu() { tui_mtdd_expert_menu; }

# Движок Manager — mtdd: каналы сборок вместо версий, смена на telemt.
tui_mtdd_mgr_engine_menu() {
    while mtdd_mgr_active; do
        clear_screen
        draw_header "ДВИЖОК MTDD"
        echo ""
        echo -e "  ${BOLD}Версия:${NC}    $(mtdd_mgr_version)"
        echo -e "  ${BOLD}Бинарник:${NC}  ${MTDD_MGR_BIN} ${DIM}(из релизов ${MTDD_REPO})${NC}"
        echo -e "  ${BOLD}Служба:${NC}    ${MTDD_MGR_SERVICE}.service"
        echo ""
        tui_section "Версии и сборки"
        echo -e "  ${CYAN}[1]${NC}  Список версий mtdd"
        echo -e "  ${GREEN}[2]${NC}  Установить версию mtdd"
        echo -e "  ${YELLOW}[3]${NC}  Откатить на предыдущую сборку"
        echo ""
        tui_section "Параметры и движок"
        echo -e "  ${CYAN}[4]${NC}  Экспертные параметры mtdd"
        echo -e "  ${CYAN}[5]${NC}  Медиа-лимиты mtdd"
        echo -e "  ${CYAN}[6]${NC}  Сетевая оптимизация mtdd"
        echo -e "  ${YELLOW}[7]${NC}  Сменить движок на telemt   ${DIM}(ключи и ссылки сохранятся)${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) handle_engine_command list; press_any_key ;;
            2) handle_engine_command update; press_any_key ;;
            3) handle_engine_command rollback; press_any_key ;;
            4) tui_mtdd_tune_menu ;;
            5) tui_mtdd_media_menu ;;
            6) tui_mtdd_net_menu ;;
            7) engine_switch_kind telemt; load_settings; press_any_key ;;
            0|"") return ;;
        esac
    done
}

# Подозрительные адреса mtdd: таблица, учёт, теневой бан, блок через «Блокировку IP».
tui_mtdd_suspects_menu() {
    while true; do
        clear_screen
        mtdd_suspects_list 0 || true
        local _on _ban; _on=$(mtdd_cfg_get suspects 2>/dev/null); _ban=$(mtdd_cfg_get suspect_ban_score 2>/dev/null)
        echo -e "  ${DIM}Учёт: $([ "$_on" = true ] && echo включён || echo выключен) · теневой бан: $([ "${_ban:-0}" -gt 0 ] 2>/dev/null && echo "score ≥ ${_ban}" || echo выкл) · в «Блокировке IP»: $(mtdd_suspects_blocked | wc -l | tr -d ' ')${NC}"
        echo ""
        tui_section "Управление"
        if [ "$_on" = true ]; then
            echo -e "  ${YELLOW}[1]${NC}  Выключить учёт"
        else
            echo -e "  ${GREEN}[1]${NC}  Включить учёт"
        fi
        echo -e "  ${CYAN}[2]${NC}  Теневой бан по score       ${DIM}(уходят на маскировку)${NC}"
        echo -e "  ${CYAN}[3]${NC}  Добавить в «Блокировку IP» ${DIM}(по score, переживает перезагрузку)${NC}"
        echo -e "  ${YELLOW}[4]${NC}  Убрать их из «Блокировки IP»"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local _c; _c=$(read_choice "выбор" "0")
        case "$_c" in
            1) if [ "$_on" = true ]; then handle_suspects_command off || true; else handle_suspects_command on || true; fi
               press_any_key ;;
            2) local _s; read_line _s "  ${BOLD}Score 1–100 (0 — выключить):${NC} "
               [ -n "$_s" ] && { handle_suspects_command ban "$_s" || true; }
               press_any_key ;;
            3) local _s; read_line _s "  ${BOLD}Мин. score [60]:${NC} "
               handle_suspects_command block "${_s:-60}" || true
               if [ "${IPBLOCK_ENABLED:-false}" != true ]; then
                   local _yn; read_line _yn "  ${BOLD}Включить «Блокировку IP» сейчас? [y/N]:${NC} "
                   [[ "$_yn" =~ ^[yYдД] ]] && { ipblock_enable || true; }
               fi
               press_any_key ;;
            4) handle_suspects_command unblock || true; press_any_key ;;
            0|"") return ;;
        esac
    done
}

tui_engine_menu() {
    mtdd_mgr_active && { tui_mtdd_mgr_engine_menu; return; }
    while true; do
        clear_screen
        draw_header "ДВИЖОК TELEMT"
        echo ""
        echo -e "  ${BOLD}Носитель:${NC}  $(engine_backend_title)"
        echo -e "  ${BOLD}Версия:${NC}    telemt v$(get_telemt_version)"
        if engine_is_binary; then
            echo -e "  ${BOLD}Бинарник:${NC}  ${ENGINE_BIN_PATH}"
            echo -e "  ${BOLD}Служба:${NC}    ${ENGINE_SERVICE}.service ${DIM}— имя $(binengine_naming_title | sed 's/ (.*//')${NC}"
            binengine_is_custom && echo -e "  ${BOLD}Источник:${NC}  свой бинарник — $(binengine_source)"
        else
            echo -e "  ${BOLD}Закреплён:${NC} commit ${TELEMT_COMMIT}"
        fi
        echo ""
        local -a _m=(back)
        tui_section "Версии и обновления"
        tui_menu_item _m list     "$CYAN"   "Список версий"
        tui_menu_item _m update   "$GREEN"  "Обновить до версии"
        tui_menu_item _m rollback "$YELLOW" "Откатить"
        if engine_is_binary; then
            tui_menu_item _m rebuild "$CYAN" "Перекачать текущую версию"
        else
            tui_menu_item _m rebuild "$CYAN" "Пересобрать"
        fi
        command -v systemctl >/dev/null && tui_menu_item _m custom "$CYAN" "Свой бинарник telemt по ссылке"
        echo ""
        tui_section "Носитель и служба"
        if engine_is_binary; then
            tui_menu_item _m backend "$CYAN" "Перейти на Docker-образ"
        else
            tui_menu_item _m backend "$CYAN" "Перейти на бинарник        ${DIM}(без Docker)${NC}"
        fi
        command -v systemctl >/dev/null && tui_menu_item _m svc_name "$CYAN"   "Имя службы движка"
        command -v docker >/dev/null    && tui_menu_item _m cleanup  "$YELLOW" "Очистить неиспользуемые Docker-образы"
        [ -z "$(mtdd_mgr_unsupported_reason)" ] && \
            tui_menu_item _m to_mtdd "$CYAN" "Сменить движок на mtdd     ${DIM}(выбор канала или версии)${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice _act; choice=$(read_choice "выбор" "0")
        _act=$(tui_menu_action _m "$choice") || continue
        case "$_act" in
            list)     handle_engine_command list; press_any_key ;;
            update)   handle_engine_command update; press_any_key ;;
            rollback) handle_engine_command rollback; press_any_key ;;
            rebuild)  handle_engine_command rebuild; press_any_key ;;
            custom)   _tui_engine_custom; load_settings; press_any_key ;;
            backend)  if engine_is_binary; then
                          engine_switch_backend docker
                      else
                          engine_switch_backend binary
                      fi
                      load_settings; press_any_key ;;
            svc_name) _tui_engine_service_name; load_settings; press_any_key ;;
            cleanup)  handle_engine_command cleanup; press_any_key ;;
            to_mtdd)  engine_switch_kind mtdd; load_settings; mtdd_mgr_active && return; press_any_key ;;
            back)     return ;;
        esac
    done
}
