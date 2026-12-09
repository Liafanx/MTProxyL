#!/bin/bash
# MTProxyL — меню: туннель AWG до сервера-донора

_tui_donor_state_label() {
    local _l; _l=$(donor_state_label 2>/dev/null)
    case "$_l" in
        "через "*)  echo -e "${GREEN}${_l}${NC}" ;;
        "не настроен"|"") echo -e "${DIM}не настроен${NC}" ;;
        *)          echo -e "${YELLOW}${_l}${NC}" ;;
    esac
}

_tui_donor_auto() {
    echo ""
    echo -e "  ${DIM}Нужен сервер, откуда Telegram открывается: Debian или Ubuntu на KVM,${NC}"
    echo -e "  ${DIM}вход root по паролю или ключу. Пароль нужен только на время настройки.${NC}"
    echo ""
    local _host _port _user _awg _i1
    read_line _host "  ${BOLD}IP или домен донора:${NC} "
    _host="${_host// /}"
    [ -n "$_host" ] || return 0
    _donor_valid_host "$_host" || { log_error "Нужен IPv4-адрес или домен"; return 1; }
    read_line _port "  ${BOLD}Порт SSH [22]:${NC} "
    read_line _user "  ${BOLD}Пользователь [root]:${NC} "
    read_line _awg "  ${BOLD}UDP-порт туннеля на доноре [случайный]:${NC} "
    read_line _i1 "  ${BOLD}Маскировка I1 (quic:домен / dtls:домен / dns:домен / off) [по умолчанию]:${NC} "
    local -a _args=("$_host" --ssh-port "${_port:-22}" --user "${_user:-root}")
    [ -n "$_awg" ] && _args+=(--awg-port "$_awg")
    [ -n "$_i1" ] && _args+=(--i1 "$_i1")
    donor_setup "${_args[@]}"
}

_tui_donor_manual() {
    echo ""
    echo -e "  ${DIM}Скрипт настройки донора будет сохранён в файл — его запускают на доноре${NC}"
    echo -e "  ${DIM}от root сами. Пароль донора сюда вводить не нужно.${NC}"
    echo ""
    local _host _awg _i1
    read_line _host "  ${BOLD}IP или домен донора:${NC} "
    _host="${_host// /}"
    [ -n "$_host" ] || return 0
    read_line _awg "  ${BOLD}UDP-порт туннеля на доноре [случайный]:${NC} "
    read_line _i1 "  ${BOLD}Маскировка I1 (quic:домен / dtls:домен / dns:домен / off) [по умолчанию]:${NC} "
    local -a _margs=("$_host" "$_awg")
    [ -n "$_i1" ] && _margs+=(--i1 "$_i1")
    donor_manual "${_margs[@]}" || return 1
    _tui_donor_finish
}

# Интерактивный выбор режима I1 для донора и своего AWG; результат в _TUI_I1_SPEC.
_tui_awg_i1_pick() {
    local _allow_default=true
    [ "${1:-}" = "--no-default" ] && _allow_default=false
    _TUI_I1_SPEC=""

    echo ""
    tui_section "Маскировка первого пакета (I1)"
    echo -e "  ${DIM}Пакет I1 уходит перед рукопожатием AmneziaWG, чтобы поток${NC}"
    echo -e "  ${DIM}начинался как обычный QUIC / DTLS / DNS с выбранным доменом.${NC}"
    echo -e "  ${DIM}Настраивается только на клиенте — сервер-донор трогать не нужно.${NC}"
    echo ""
    echo -e "  ${GREEN}[1]${NC}  QUIC Initial с доменом   ${DIM}(SNI + ALPN h3, рекомендуется)${NC}"
    echo -e "  ${CYAN}[2]${NC}  DTLS 1.2 с доменом       ${DIM}(открытый SNI в ClientHello)${NC}"
    echo -e "  ${CYAN}[3]${NC}  DNS-запрос к домену      ${DIM}(UDP DNS query)${NC}"
    echo -e "  ${CYAN}[4]${NC}  Своя строка CPS          ${DIM}(<b 0x...>, <r N>, <t>, <c>)${NC}"
    if [ "$_allow_default" = true ]; then
        echo -e "  ${CYAN}[5]${NC}  Стандартная сигнатура    ${DIM}(по умолчанию)${NC}"
        echo -e "  ${YELLOW}[6]${NC}  Выключить I1             ${DIM}(без пакетов маскировки)${NC}"
    else
        echo -e "  ${YELLOW}[5]${NC}  Убрать I1                ${DIM}(очистить I1–I5 в конфиге)${NC}"
    fi
    echo ""
    echo -e "  ${DIM}[0]${NC}  Назад"
    echo ""

    local _mc; _mc=$(read_choice "выбор" "0")
    local _proto=""
    case "$_mc" in
        1) _proto="quic" ;;
        2) _proto="dtls" ;;
        3) _proto="dns" ;;
        4)
            echo ""
            echo -e "  ${DIM}Теги CPS: <b 0xHEX>, <r N>, <rc N>, <rd N>, <c>, <t> (до 1400 байт).${NC}"
            local _cps; read_line _cps "  ${BOLD}Строка CPS:${NC} "
            [ -n "$_cps" ] || return 1
            _TUI_I1_SPEC="custom:${_cps}"
            return 0 ;;
        5)
            if [ "$_allow_default" = true ]; then
                _TUI_I1_SPEC="default"
            else
                _TUI_I1_SPEC="off"
            fi
            return 0 ;;
        6)
            [ "$_allow_default" = true ] || return 1
            _TUI_I1_SPEC="off"
            return 0 ;;
        *) return 1 ;;
    esac

    echo ""
    tui_section "Домен для ${_proto^^}"
    echo -e "  ${CYAN}[1]${NC}  vk.com"
    echo -e "  ${CYAN}[2]${NC}  yandex.ru"
    echo -e "  ${CYAN}[3]${NC}  google.com"
    echo -e "  ${CYAN}[4]${NC}  cloudflare.com"
    echo -e "  ${GREEN}[5]${NC}  Ввести свой домен"
    echo ""
    echo -e "  ${DIM}[0]${NC}  Отмена"
    echo ""
    local _dc _dom=""
    _dc=$(read_choice "выбор" "0")
    case "$_dc" in
        1) _dom="vk.com" ;;
        2) _dom="yandex.ru" ;;
        3) _dom="google.com" ;;
        4) _dom="cloudflare.com" ;;
        5) read_line _dom "  ${BOLD}Домен (например, example.org):${NC} " ;;
        *) return 1 ;;
    esac
    _dom="${_dom// /}"
    [ -n "$_dom" ] || return 1
    _TUI_I1_SPEC="${_proto}:${_dom}"
}

_tui_donor_finish() {
    echo ""
    local _key
    read_line _key "  ${BOLD}Публичный ключ донора (Enter — ввести позже):${NC} "
    _key="${_key// /}"
    [ -n "$_key" ] || { log_info "Позже: пункт «Ввести ключ донора» или mtproxyl donor finish <ключ>"; return 0; }
    donor_finish "$_key"
}

_tui_donor_remove() {
    echo ""
    log_warn "Туннель будет удалён, движок вернётся на прямые маршруты"
    local _yn _remote=()
    read_line _yn "  ${BOLD}Удалить и на доноре ${DONOR_HOST}? Понадобится пароль [Y/n]:${NC} "
    [[ "$_yn" =~ ^[nN] ]] || _remote=(--remote)
    read_line _yn "  ${BOLD}Удалить туннель? [y/N]:${NC} "
    [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }
    donor_remove "${_remote[@]}"
}

tui_donor_menu() {
    while true; do
        clear_screen
        draw_header "ТУННЕЛЬ AWG ДО СЕРВЕРА-ДОНОРА"
        echo ""
        echo -e "  ${DIM}Для серверов, откуда не открываются Telegram или его дата-центры.${NC}"
        echo -e "  ${DIM}Движок выходит к Telegram через донор по AmneziaWG (ME работает).${NC}"
        donor_status
        donor_load
        local _ready=false _pending=false
        [ "$DONOR_STAGE" = ready ] && donor_configured && _ready=true
        [ "$DONOR_STAGE" = pending ] && _pending=true

        tui_section "Настройка"
        echo -e "  ${GREEN}[1]${NC}  Настроить автоматически    ${DIM}(SSH к донору)${NC}"
        echo -e "  ${CYAN}[2]${NC}  Ручная настройка           ${DIM}(скрипт для донора)${NC}"
        [ "$_pending" = true ] && echo -e "  ${GREEN}[3]${NC}  Ввести ключ донора         ${DIM}(завершить ручную настройку)${NC}"
        if [ "$_ready" = true ]; then
            echo ""
            tui_section "Управление туннелем"
            echo -e "  ${CYAN}[4]${NC}  Проверить туннель"
            if [ "$DONOR_ENABLED" = true ]; then
                echo -e "  ${YELLOW}[5]${NC}  Выключить                  ${DIM}(вернуть прямые маршруты)${NC}"
            else
                echo -e "  ${GREEN}[5]${NC}  Включить                   ${DIM}(направить движок через донор)${NC}"
            fi
        fi
        echo ""
        tui_section "Параметры и обслуживание"
        if donor_configured; then
            echo -e "  ${CYAN}[6]${NC}  Сменить адрес донора       ${DIM}(IP или домен, без перенастройки)${NC}"
            echo -e "  ${CYAN}[7]${NC}  Маскировка I1              ${DIM}($( _awg_i1_human "${DONOR_I1_MODE:-default}" "${DONOR_I1_VALUE:-}" ))${NC}"
            echo -e "  ${RED}[8]${NC}  Удалить туннель"
        fi
        echo -e "  ${CYAN}[9]${NC}  Очистить призрачные интерфейсы mtpl* на доноре"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local _c; _c=$(read_choice "выбор" "0")
        case "$_c" in
            1) _tui_donor_auto; press_any_key ;;
            2) _tui_donor_manual; press_any_key ;;
            3) [ "$_pending" = true ] && { _tui_donor_finish; press_any_key; } ;;
            4) [ "$_ready" = true ] && { donor_check; press_any_key; } ;;
            5)
                [ "$_ready" = true ] || continue
                if [ "$DONOR_ENABLED" = true ]; then
                    local _yn; read_line _yn "  ${BOLD}Выключить туннель и вернуть прямые маршруты? [y/N]:${NC} "
                    [[ "$_yn" =~ ^[yY] ]] && donor_disable
                else
                    donor_enable
                fi
                press_any_key ;;
            6)
                donor_configured || continue
                echo ""
                echo -e "  ${DIM}С доменом туннель сам переходит на новый адрес из A-записи.${NC}"
                local _nh; read_line _nh "  ${BOLD}Новый IP или домен [${DONOR_HOST}]:${NC} "
                _nh="${_nh// /}"
                [ -n "$_nh" ] && donor_set_host "$_nh"
                press_any_key ;;
            7)
                donor_configured || continue
                if _tui_awg_i1_pick; then
                    donor_set_i1 "$_TUI_I1_SPEC"
                fi
                press_any_key ;;
            8) donor_configured && { _tui_donor_remove; press_any_key; } ;;
            9)
                echo ""
                local _ch _cp _cu _all_yn
                read_line _ch "  ${BOLD}IP или домен донора [${DONOR_HOST:-}]:${NC} "
                _ch="${_ch// /}"; _ch="${_ch:-$DONOR_HOST}"
                if [ -n "$_ch" ]; then
                    read_line _cp "  ${BOLD}Порт SSH [${DONOR_SSH_PORT:-22}]:${NC} "
                    read_line _cu "  ${BOLD}Пользователь [${DONOR_SSH_USER:-root}]:${NC} "
                    read_line _all_yn "  ${BOLD}Удалить только сломанные/неактивные [1] или вообще все mtpl* [2]? [1]:${NC} "
                    local -a _cargs=("$_ch" --ssh-port "${_cp:-${DONOR_SSH_PORT:-22}}" --user "${_cu:-${DONOR_SSH_USER:-root}}")
                    [ "$_all_yn" = "2" ] && _cargs+=(--all)
                    donor_cleanup "${_cargs[@]}"
                fi
                press_any_key ;;
            0|"") return ;;
        esac
    done
}
