#!/bin/bash
# MTProxyL — подменю: секреты (полное)

# Пользователи цели в режиме реаниматора. Отдельное меню, а не ветка в
# tui_secrets_menu: там всё построено на SECRETS_* и нумерации по этому массиву,
# а здесь источник — [access.users] конфига цели, и выбирать приходится по метке.
tui_target_users_menu() {
    while true; do
        clear_screen
        target_users_list
        tui_section "Пользователи"
        echo -e "  ${GREEN}[1]${NC}  Добавить пользователя"
        echo -e "  ${RED}[2]${NC}  Удалить"
        echo -e "  ${CYAN}[3]${NC}  Обновить ключ (ротация)"
        echo -e "  ${GREEN}[4]${NC}  Включить"
        echo -e "  ${YELLOW}[5]${NC}  Выключить"
        echo ""
        tui_section "Параметры и ссылки"
        echo -e "  ${CYAN}[6]${NC}  Лимиты"
        echo -e "  ${CYAN}[7]${NC}  Переименовать"
        echo -e "  ${CYAN}[8]${NC}  Ссылка для подключения"
        echo -e "  ${CYAN}[9]${NC}  Рекламная метка"
        echo ""
        tui_section "Перенос"
        echo -e "  ${CYAN}[10]${NC} Экспорт пользователей с лимитами"
        echo -e "  ${CYAN}[11]${NC} Импорт пользователей"
        if _target_is_mtdd; then
            echo ""
            tui_section "Устройства mtdd"
            echo -e "  ${CYAN}[12]${NC} Лимит устройств"
            echo -e "  ${CYAN}[13]${NC} Устройства пользователя"
        fi
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        declare -F tui_show_notice >/dev/null && tui_show_notice
        local choice; choice=$(read_choice "выбор" "0")
        local l
        case "$choice" in
            1)
                echo -en "  ${BOLD}Метка:${NC} "; read_line l
                [ -n "$l" ] && { target_user_add "$l" || true; }; press_any_key ;;
            2)
                echo -en "  ${BOLD}Метка:${NC} "; read_line l
                if [ -n "$l" ]; then
                    local _yn; read_line _yn "  ${YELLOW}Удалить пользователя '${l}'? [y/N]:${NC} "
                    if [[ "$_yn" =~ ^[yYдД] ]]; then
                        target_user_remove "$l" || true
                    else
                        log_info "Отменено"
                    fi
                fi
                press_any_key ;;
            3)
                echo -en "  ${BOLD}Метка:${NC} "; read_line l
                [ -n "$l" ] && { target_user_rotate "$l" || true; }; press_any_key ;;
            4)
                echo -en "  ${BOLD}Метка:${NC} "; read_line l
                [ -n "$l" ] && { target_user_toggle "$l" enable || true; }; press_any_key ;;
            5)
                echo -en "  ${BOLD}Метка:${NC} "; read_line l
                [ -n "$l" ] && { target_user_toggle "$l" disable || true; }; press_any_key ;;
            6)
                echo -en "  ${BOLD}Метка:${NC} "; read_line l
                if [ -n "$l" ]; then
                    target_user_show_limits "$l" || { press_any_key; continue; }
                    echo -e "  ${DIM}0 — снять ограничение${NC}"
                    echo -en "  ${BOLD}Макс. соединений:${NC} "; local mc; read_line mc
                    echo -en "  ${BOLD}Макс. уникальных IP:${NC} "; local mi; read_line mi
                    echo -en "  ${BOLD}Квота, байт:${NC} "; local mq; read_line mq
                    target_user_setlimits "$l" "${mc:-0}" "${mi:-0}" "${mq:-0}" || true
                fi
                press_any_key ;;
            7)
                echo -en "  ${BOLD}Текущая метка:${NC} "; read_line l
                if [ -n "$l" ]; then
                    echo -en "  ${BOLD}Новая метка:${NC} "; local nl; read_line nl
                    [ -n "$nl" ] && { target_user_rename "$l" "$nl" || true; }
                fi
                press_any_key ;;
            8)
                echo -en "  ${BOLD}Метка:${NC} "; read_line l
                if [ -n "$l" ]; then
                    local _link; _link=$(target_user_link "$l")
                    if [ -n "$_link" ]; then
                        echo ""
                        echo -e "  ${CYAN}${_link}${NC}"
                        echo ""
                    else
                        log_error "Пользователь '${l}' не найден у цели"
                    fi
                fi
                press_any_key ;;
            9)
                echo -en "  ${BOLD}Метка пользователя:${NC} "; read_line l
                if [ -n "$l" ]; then
                    echo -e "  ${DIM}Сейчас: $(target_user_adtag "$l" | grep . || echo 'нет')${NC}"
                    echo -e "  ${DIM}32 hex-символа от @MTProxybot, 'remove' — снять${NC}"
                    echo -en "  ${BOLD}Рекламная метка:${NC} "; local at; read_line at
                    [ -n "$at" ] && { target_user_adtag "$l" "$at" || true; }
                fi
                press_any_key ;;
            10)
                local _exp_f; _exp_f=$(mktemp "/tmp/mtproxyl-secrets-$(date +%Y%m%d).XXXXXX.csv") && chmod 600 "$_exp_f" && target_users_export "$_exp_f" || true
                echo -e "  ${DIM}Файл подходит для импорта в режиме менеджера${NC}"
                press_any_key ;;
            11)
                echo -e "  ${DIM}Подойдёт экспорт из менеджера или реаниматора и база ${SECRETS_FILE}${NC}"
                echo -en "  ${BOLD}Файл для импорта:${NC} "; local f; read_line f
                [ -n "$f" ] && { target_users_import "$f" || true; }
                press_any_key ;;
            12|13)
                _target_is_mtdd || continue
                echo -en "  ${BOLD}Метка:${NC} "; read_line l
                if [ -n "$l" ] && [ "$choice" = 12 ]; then
                    echo -e "  ${DIM}Устройство — ключ авторизации Telegram на DC. 0 — без лимита${NC}"
                    local _dv; read_line _dv "  ${BOLD}Устройств:${NC} "
                    [ -n "$_dv" ] && { mtdd_user_setdevices "$l" "$_dv" || true; }
                elif [ -n "$l" ]; then
                    mtdd_user_devices "$l" || true
                fi
                press_any_key ;;
            0|""|q|Q) return ;;
            *) declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${choice}" ;;
        esac
    done
}

tui_secrets_menu() {
    if _superexpert_active; then
        clear_screen
        draw_header "ПОЛЬЗОВАТЕЛИ (СЕКРЕТЫ)"
        echo ""
        log_warn "Включён режим супер эксперта — пользователями управляете вы"
        echo -e "  ${DIM}Секреты живут в секции [access.users] вашего конфига:${NC}"
        echo -e "  ${BOLD}${SUPEREXPERT_FILE}${NC}"
        echo -e "  ${DIM}Добавьте/удалите строки вида ${BOLD}имя = \"32 hex\"${NC}${DIM} и перезапустите прокси.${NC}"
        echo ""
        echo -e "  ${DIM}Ссылки для подключения: главное меню → Ссылки на прокси${NC}"
        press_any_key
        return
    fi
    local _page=1 _per_page=15 _filter="" _show_all=false
    while true; do
        clear_screen
        if [ "$_show_all" = true ]; then
            secret_list --filter "$_filter"
        else
            secret_list --page "$_page" --per-page "$_per_page" --filter "$_filter"
            _page="${_SECRET_LIST_PAGE:-1}"
        fi
        if [ "${_SECRET_LIST_TOTAL:-0}" -gt "$_per_page" ] || [ -n "$_filter" ]; then
            local _nav=""
            if [ "$_show_all" != true ] && [ "${_SECRET_LIST_PAGES:-1}" -gt 1 ]; then
                _nav+="${CYAN}[n]${NC} след.  ${CYAN}[p]${NC} пред.  "
            fi
            _nav+="${CYAN}[f]${NC} фильтр  "
            [ -n "$_filter" ] && _nav+="${YELLOW}[c]${NC} сброс  "
            if [ "${_SECRET_LIST_MATCHED:-0}" -gt "$_per_page" ]; then
                if [ "$_show_all" = true ]; then
                    _nav+="${DIM}[a] по стр.${NC}"
                else
                    _nav+="${DIM}[a] все${NC}"
                fi
            fi
            echo -e "  ${_nav}"
            echo ""
        fi
        tui_section "Пользователи"
        echo -e "  ${GREEN}[1]${NC}  Добавить пользователя"
        echo -e "  ${RED}[2]${NC}  Удалить пользователя"
        echo -e "  ${CYAN}[3]${NC}  Обновить ключ (ротация)"
        echo -e "  ${CYAN}[4]${NC}  Включить / выключить"
        echo -e "  ${CYAN}[5]${NC}  Установить лимиты"
        echo -e "  ${CYAN}[6]${NC}  Клонировать"
        echo -e "  ${CYAN}[7]${NC}  Переименовать"
        echo ""
        tui_section "Информация и ключи"
        echo -e "  ${CYAN}[8]${NC}  Полная информация"
        echo -e "  ${CYAN}[9]${NC}  Ссылки для подключения"
        echo -e "  ${CYAN}[10]${NC} Изменить ключ на свой"
        echo ""
        tui_section "Перенос и заметки"
        echo -e "  ${CYAN}[11]${NC} Экспорт пользователей"
        echo -e "  ${CYAN}[12]${NC} Импорт пользователей"
        echo -e "  ${CYAN}[13]${NC} Рекламная метка пользователя"
        echo -e "  ${CYAN}[14]${NC} Заметка к пользователю"
        if mtdd_mgr_active; then
            echo ""
            tui_section "Устройства mtdd"
            echo -e "  ${CYAN}[15]${NC} Лимит устройств"
            echo -e "  ${CYAN}[16]${NC} Устройства пользователя"
        fi
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        declare -F tui_show_notice >/dev/null && tui_show_notice
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1)
                echo -en "  ${BOLD}Метка:${NC} "; local l; read_line l
                [ -n "$l" ] && { secret_add "$l" || true; }; press_any_key ;;
            2)
                echo -en "  ${BOLD}Метка или #:${NC} "; local l; read_line l
                if [[ "$l" =~ ^[0-9]+$ ]] && [ "$l" -ge 1 ] && [ "$l" -le "${#SECRETS_LABELS[@]}" ]; then
                    l="${SECRETS_LABELS[$((l - 1))]}"; fi
                [ -n "$l" ] && { secret_remove "$l" || true; }; press_any_key ;;
            3)
                echo -en "  ${BOLD}Метка или #:${NC} "; local l; read_line l
                if [[ "$l" =~ ^[0-9]+$ ]] && [ "$l" -ge 1 ] && [ "$l" -le "${#SECRETS_LABELS[@]}" ]; then
                    l="${SECRETS_LABELS[$((l - 1))]}"; fi
                [ -n "$l" ] && { secret_rotate "$l" || true; }; press_any_key ;;
            4)
                echo -en "  ${BOLD}Метка или #:${NC} "; local l; read_line l
                if [[ "$l" =~ ^[0-9]+$ ]] && [ "$l" -ge 1 ] && [ "$l" -le "${#SECRETS_LABELS[@]}" ]; then
                    l="${SECRETS_LABELS[$((l - 1))]}"; fi
                [ -n "$l" ] && { secret_toggle "$l" || true; }; press_any_key ;;
            5)
                secret_show_limits; echo ""
                echo -en "  ${BOLD}Метка или #:${NC} "; local l; read_line l
                if [[ "$l" =~ ^[0-9]+$ ]] && [ "$l" -ge 1 ] && [ "$l" -le "${#SECRETS_LABELS[@]}" ]; then
                    l="${SECRETS_LABELS[$((l - 1))]}"; fi
                if [ -n "$l" ]; then
                    echo -en "  ${BOLD}Макс. соединений (0=∞):${NC} "; local mc; read_line mc
                    echo -en "  ${BOLD}Макс. IP (0=∞):${NC} "; local mi; read_line mi
                    echo -en "  ${BOLD}Квота (напр. 5G, 0=∞):${NC} "; local dq; read_line dq
                    echo -en "  ${BOLD}Срок (YYYY-MM-DD, 0=нет):${NC} "; local ex; read_line ex
                    secret_set_limits "$l" "${mc:-0}" "${mi:-0}" "${dq:-0}" "${ex:-0}" || true
                fi; press_any_key ;;
            6)
                echo -en "  ${BOLD}Источник:${NC} "; local s; read_line s
                if [[ "$s" =~ ^[0-9]+$ ]] && [ "$s" -ge 1 ] && [ "$s" -le "${#SECRETS_LABELS[@]}" ]; then
                    s="${SECRETS_LABELS[$((s - 1))]}"; fi
                echo -en "  ${BOLD}Новая метка:${NC} "; local n; read_line n
                [ -n "$s" ] && [ -n "$n" ] && { secret_clone "$s" "$n" || true; }; press_any_key ;;
            7)
                echo -en "  ${BOLD}Старая:${NC} "; local o; read_line o
                if [[ "$o" =~ ^[0-9]+$ ]] && [ "$o" -ge 1 ] && [ "$o" -le "${#SECRETS_LABELS[@]}" ]; then
                    o="${SECRETS_LABELS[$((o - 1))]}"; fi
                echo -en "  ${BOLD}Новая:${NC} "; local n; read_line n
                [ -n "$o" ] && [ -n "$n" ] && { secret_rename "$o" "$n" || true; }; press_any_key ;;
            8)
                echo -en "  ${BOLD}Метка или #:${NC} "; local l; read_line l
                if [[ "$l" =~ ^[0-9]+$ ]] && [ "$l" -ge 1 ] && [ "$l" -le "${#SECRETS_LABELS[@]}" ]; then
                    l="${SECRETS_LABELS[$((l - 1))]}"; fi
                [ -n "$l" ] && { secret_show_limits "$l" || true; }; press_any_key ;;
            9)
                echo -en "  ${BOLD}Метка или #:${NC} "; local l; read_line l
                if [[ "$l" =~ ^[0-9]+$ ]] && [ "$l" -ge 1 ] && [ "$l" -le "${#SECRETS_LABELS[@]}" ]; then
                    l="${SECRETS_LABELS[$((l - 1))]}"; fi
                if [ -n "$l" ]; then
                    local link; link=$(get_proxy_link "$l") || true
                    if [ -n "$link" ]; then
                        echo -e "  ${CYAN}${link}${NC}"
                        echo ""
                    fi
                fi; press_any_key ;;
            10)
                echo -en "  ${BOLD}Метка или #:${NC} "; local l; read_line l
                if [[ "$l" =~ ^[0-9]+$ ]] && [ "$l" -ge 1 ] && [ "$l" -le "${#SECRETS_LABELS[@]}" ]; then
                    l="${SECRETS_LABELS[$((l - 1))]}"; fi
                if [ -n "$l" ]; then
                    local idx=-1 ii
                    for ii in "${!SECRETS_LABELS[@]}"; do [ "${SECRETS_LABELS[$ii]}" = "$l" ] && { idx=$ii; break; }; done
                    if [ $idx -ge 0 ]; then
                        echo -e "  ${DIM}Текущий: ${SECRETS_KEYS[$idx]}${NC}"
                        echo -en "  ${BOLD}Новый ключ (32 hex):${NC} "; local nk; read_line nk
                        local _own=""
                        [[ "$nk" =~ ^[0-9a-fA-F]{32}$ ]] && _own=$(_secret_key_owner "$nk" "$idx")
                        if [ -n "$_own" ]; then
                            log_error "Этот ключ уже у пользователя '${_own}'"
                        elif [[ "$nk" =~ ^[0-9a-fA-F]{32}$ ]]; then
                            SECRETS_KEYS[$idx]="${nk,,}"
                            save_secrets; reload_proxy_config 2>/dev/null || true
                            log_success "Ключ для '${l}' изменён"
                        elif [ -n "$nk" ]; then log_error "Ключ должен быть ровно 32 hex-символа"; fi
                    else log_error "Секрет '${l}' не найден"; fi
                fi; press_any_key ;;
            11)
                local _exp_f; _exp_f=$(mktemp "/tmp/mtproxyl-secrets-$(date +%Y%m%d).XXXXXX.csv") && chmod 600 "$_exp_f" && secret_export_file "$_exp_f" || true
                press_any_key ;;
            12)
                echo -e "  ${DIM}Подойдёт экспорт из пункта [11] (и из реаниматора), и сама база ${SECRETS_FILE}${NC}"
                echo -en "  ${BOLD}Файл для импорта:${NC} "; local f; read_line f
                [ -n "$f" ] && { secret_import_file "$f" || true; }
                press_any_key ;;
            13)
                echo -en "  ${BOLD}Метка или #:${NC} "; local l; read_line l
                if [[ "$l" =~ ^[0-9]+$ ]] && [ "$l" -ge 1 ] && [ "$l" -le "${#SECRETS_LABELS[@]}" ]; then
                    l="${SECRETS_LABELS[$((l - 1))]}"; fi
                if [ -n "$l" ]; then
                    echo -e "  ${DIM}Своя метка перекрывает общую из настроек, остальных не трогает.${NC}"
                    echo -e "  ${DIM}Сейчас: $(secret_set_adtag "$l" | grep . || echo 'нет')${NC}"
                    echo -e "  ${DIM}32 hex-символа от @MTProxybot, 'remove' — снять${NC}"
                    echo -en "  ${BOLD}Рекламная метка:${NC} "; local at; read_line at
                    [ -n "$at" ] && { secret_set_adtag "$l" "$at" || true; }
                fi
                press_any_key ;;
            14)
                echo -en "  ${BOLD}Метка или #:${NC} "; local l; read_line l
                if [[ "$l" =~ ^[0-9]+$ ]] && [ "$l" -ge 1 ] && [ "$l" -le "${#SECRETS_LABELS[@]}" ]; then
                    l="${SECRETS_LABELS[$((l - 1))]}"; fi
                if [ -n "$l" ]; then
                    echo -e "  ${DIM}Сейчас: $(secret_set_note "$l" 2>/dev/null | grep . || echo 'нет')${NC}"
                    echo -e "  ${DIM}До 200 символов, '-' — стереть, Enter — оставить${NC}"
                    echo -en "  ${BOLD}Заметка:${NC} "; local nt; read_line nt
                    [ -n "$nt" ] && { secret_set_note "$l" "$nt" || true; }
                fi
                press_any_key ;;
            15|16)
                mtdd_mgr_active || continue
                echo -en "  ${BOLD}Метка или #:${NC} "; local l; read_line l
                if [[ "$l" =~ ^[0-9]+$ ]] && [ "$l" -ge 1 ] && [ "$l" -le "${#SECRETS_LABELS[@]}" ]; then
                    l="${SECRETS_LABELS[$((l - 1))]}"; fi
                if [ -n "$l" ] && [ "$choice" = 15 ]; then
                    echo -e "  ${DIM}Устройство — ключ авторизации Telegram на DC. Сейчас: $(mtdd_devices_get "$l" | grep . || echo 'без лимита'). 0 — снять${NC}"
                    local _dv; read_line _dv "  ${BOLD}Устройств:${NC} "
                    [ -n "$_dv" ] && { secret_set_devices "$l" "$_dv" || true; }
                elif [ -n "$l" ]; then
                    secret_show_devices "$l" || true
                fi
                press_any_key ;;
            n|N)
                if [ "$_show_all" != true ] && [ "${_SECRET_LIST_PAGES:-1}" -gt 1 ]; then
                    if [ "$_page" -lt "${_SECRET_LIST_PAGES:-1}" ]; then _page=$((_page + 1)); else _page=1; fi
                fi ;;
            p|P)
                if [ "$_show_all" != true ] && [ "${_SECRET_LIST_PAGES:-1}" -gt 1 ]; then
                    if [ "$_page" -gt 1 ]; then _page=$((_page - 1)); else _page="${_SECRET_LIST_PAGES:-1}"; fi
                fi ;;
            f|F|/)
                local _q; read_line _q "  ${BOLD}Фильтр по метке или заметке (пусто — сбросить):${NC} "
                _filter="$_q"; _page=1 ;;
            c|C)
                _filter=""; _page=1 ;;
            a|A)
                [ "$_show_all" = true ] && _show_all=false || _show_all=true; _page=1 ;;
            0|""|q|Q) return ;;
            *) declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${choice}" ;;
        esac
    done
}
