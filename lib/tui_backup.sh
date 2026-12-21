#!/bin/bash
# MTProxyL — подменю: обновления и бэкапы

tui_backup_menu() {
    local builder_item
    while true; do
        builder_item=12
        clear_screen
        # В менеджере отсюда же уезжают на другой сервер — название об этом.
        if [ "${MTPROXYL_MODE:-manager}" = "manager" ]; then
            draw_header "ОБНОВЛЕНИЕ, БЭКАПЫ И МИГРАЦИЯ"
        else
            draw_header "ОБНОВЛЕНИЯ И БЭКАПЫ"
        fi
        echo ""
        if [ -n "$_UPDATE_AVAILABLE" ]; then
            echo -e "  ${YELLOW}${BOLD}⬆ Доступно: v${VERSION} → v${_UPDATE_AVAILABLE}${NC}"
        else
            echo -e "  ${GREEN}${SYM_CHECK}${NC} ${DIM}Версия актуальна (v${VERSION})${NC}"
        fi
        echo ""
        tui_section "Обновление"
        echo -e "  ${GREEN}[1]${NC}  Обновление, выбор версии и откат"
        if [ "${MTPROXYL_MODE:-manager}" = "manager" ]; then
            echo ""
            tui_section "Бэкапы"
            echo -e "  ${GREEN}[2]${NC}  Создать бэкап"
            echo -e "  ${CYAN}[3]${NC}  Проверить или восстановить бэкап"
            echo -e "  ${CYAN}[4]${NC}  Список бэкапов"
            echo -e "  ${GREEN}[5]${NC}  Зашифрованный бэкап"
            echo -e "  ${CYAN}[6]${NC}  Зашифрованный архив по пути"
            echo -e "  ${YELLOW}[7]${NC}  Автоочистка"
            echo ""
            tui_section "Миграция и перенос"
            echo -e "  ${CYAN}[8]${NC}  Экспорт (миграция)"
            echo -e "  ${CYAN}[9]${NC}  Импорт (миграция)"
            echo -e "  ${CYAN}[10]${NC} Переезд на другой сервер   ${DIM}(по SSH, копия целиком)${NC}"
            echo -e "  ${CYAN}[11]${NC} Перенос аргументами        ${DIM}(команда для новой машины)${NC}"
        else
            echo ""
            echo -e "  ${DIM}Бэкапы и миграция работают с конфигом менеджера —${NC}"
            echo -e "  ${DIM}в режиме reanimator недоступны.${NC}"
            builder_item=2
            if _target_is_mtdd; then
                builder_item=3
                echo -e "  ${CYAN}[2]${NC}  Перенос аргументами        ${DIM}(команда для такого же mtdd)${NC}"
            fi
        fi
        echo ""
        echo -e "  ${CYAN}[$builder_item]${NC} Конструктор новой установки"
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            "$builder_item") handle_builder_command || true; press_any_key ;;
            1) tui_update_menu ;;
            2)
                if [ "${MTPROXYL_MODE:-manager}" != "manager" ] && _target_is_mtdd; then
                    tui_args_export_menu
                else
                    _require_manager_mode && { create_backup || true; }; press_any_key
                fi ;;
            3)
                _require_manager_mode || { press_any_key; continue; }
                local _backups=()
                local _idx=0
                echo ""
                if [ -d "$BACKUP_DIR" ]; then
                    while IFS= read -r _bf; do
                        [ -z "$_bf" ] && continue
                        _idx=$((_idx + 1))
                        _backups+=("$_bf")
                        local _sz; _sz=$(du -h "$_bf" 2>/dev/null | awk '{print $1}')
                        echo -e "  ${DIM}[${_idx}]${NC} $(basename "$_bf")  ${DIM}(${_sz})${NC}"
                    done < <(ls -1t "${BACKUP_DIR}"/mtproxyl-*.tar.gz{,.enc} 2>/dev/null)
                fi
                if [ $_idx -eq 0 ]; then
                    log_info "Нет бэкапов"; press_any_key; continue
                fi
                echo ""
                local _sel; read_line _sel "  ${BOLD}Номер бэкапа или полный путь:${NC} "
                local _file=""
                if [[ "$_sel" =~ ^[0-9]+$ ]] && [ "$_sel" -ge 1 ] && [ "$_sel" -le "$_idx" ]; then
                    _file="${_backups[$((_sel - 1))]}"
                elif [ -f "$_sel" ]; then
                    _file="$_sel"
                else
                    log_error "Некорректный выбор"
                fi
                if [ -n "$_file" ]; then _tui_backup_select "$_file" || true; fi
                press_any_key ;;
            4) _require_manager_mode && list_backups; press_any_key ;;
            5) _require_manager_mode && { backup_create_encrypted || true; }; press_any_key ;;
            6) _require_manager_mode || { press_any_key; continue; }
               echo -en "  ${BOLD}Файл:${NC} "; local f; read_line f
               [ -n "$f" ] && _tui_backup_select "$f" true || true; press_any_key ;;
            7) _require_manager_mode || { press_any_key; continue; }
               echo -en "  ${BOLD}Удалить старше дней [${BACKUP_RETENTION_DAYS:-30}]:${NC} "; local d; read_line d
               backup_autoclean "${d:-${BACKUP_RETENTION_DAYS:-30}}" || true; press_any_key ;;
            8) _require_manager_mode && { migrate_export || true; }; press_any_key ;;
            9) _require_manager_mode || { press_any_key; continue; }
               echo -en "  ${BOLD}Файл:${NC} "; local f; read_line f
               [ -n "$f" ] && migrate_import "$f" || true; press_any_key ;;
            10) _require_manager_mode || { press_any_key; continue; }
                _tui_migrate_ssh; press_any_key ;;
            11) tui_args_export_menu ;;
            0|"") return ;;
        esac
    done
}

_tui_backup_select() {
    local file=$1 encrypted=${2:-false} data scope rc=0
    local pass=""
    if [[ "$file" = *.enc || "$encrypted" = true ]]; then
        _backup_password "Пароль расшифровки" pass || return 1
    fi
    data=$(_backup_process "$file" verify "" "$encrypted" --fd3 3<<< "$pass") || { log_error "Проверьте файл и пароль архива"; return 1; }
    _backup_summary "$data"
    echo "  [1] Всё"
    jq -r '.parts[] | if .=="users" then "  [2] Пользователи и лимиты" elif .=="upstreams" then "  [3] Маршруты" else "  [4] История доступности" end' <<< "$data"
    echo "  [0] Назад без изменений"
    case "$(read_choice "Что восстановить" "0")" in
        1) scope=all ;; 2) scope=users ;; 3) scope=upstreams ;; 4) scope=availability ;; *) return 0 ;;
    esac
    if [ "$scope" != all ] && ! jq -e --arg scope "$scope" '.parts|index($scope)!=null' <<< "$data" >/dev/null; then
        log_error "В архиве нет этого раздела"; return 1
    fi
    cli_lock 10 restore || return 1
    _change_begin restore
    _SETTINGS_READ_ONLY=1 load_settings
    _require_manager_mode && _backup_process "$file" "$scope" "$(jq -r .digest <<< "$data")" "$encrypted" --fd3 3<<< "$pass" || rc=$?
    unset pass
    _change_end "$rc"
    cli_unlock
    load_settings; load_secrets; load_upstreams; load_detect_settings; load_nft_settings
    return "$rc"
}

tui_update_menu() {
    while true; do
        clear_screen
        draw_header "ОБНОВЛЕНИЕ И ОТКАТ"
        echo ""
        echo -e "  ${BOLD}Установлена:${NC} v${VERSION}"
        local _prev; _prev=$(release_previous)
        [ -n "$_prev" ] && echo -e "  ${BOLD}Прошлая:${NC}     v${_prev}"
        [ -n "$_UPDATE_AVAILABLE" ] && echo -e "  ${YELLOW}${BOLD}⬆ Доступна:${NC}   v${_UPDATE_AVAILABLE}"
        echo ""
        tui_section "Действия"
        echo -e "  ${GREEN}[1]${NC}  Обновить до последней"
        echo -e "  ${CYAN}[2]${NC}  Установить конкретную версию"
        echo -e "  ${YELLOW}[3]${NC}  Откатить на прошлую${_prev:+ ${DIM}(v${_prev})${NC}}"
        echo -e "  ${CYAN}[4]${NC}  Список версий"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) self_update || true; press_any_key ;;
            2) release_list
               local _v; read_line _v "  ${BOLD}Версия (например 1.7.17):${NC} "
               [ -n "$_v" ] && { self_update --version "$_v" || true; }
               press_any_key ;;
            3) self_update --rollback || true; press_any_key ;;
            4) release_list; press_any_key ;;
            0|"") return ;;
        esac
    done
}

# Переезд спрашивает одно — куда. Остальное берётся из текущих настроек.
_tui_migrate_ssh() {
    echo ""
    echo -e "  ${BOLD}Переезд на другой сервер${NC}"
    echo -e "  ${DIM}Поднимаем там копию: порт, домен ссылок, секреты с лимитами,${NC}"
    echo -e "  ${DIM}метка, маскировка, Zapret2, Selfmask, панель и бот.${NC}"
    echo -e "  ${DIM}Вход только по ключу; A-запись домена переводите сами.${NC}"
    echo ""
    echo -e "  ${DIM}Например: root@203.0.113.10 или root@203.0.113.10:2222${NC}"
    local _t; read_line _t "  ${BOLD}Новый сервер:${NC} "
    [ -n "$_t" ] || { log_info "Отменено"; return 0; }
    handle_migrate_command "$_t"
}
