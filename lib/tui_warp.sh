#!/bin/bash
# MTProxyL — подменю: маршрут до Telegram через Cloudflare WARP

_tui_warp_state_label() {
    if [ "${WARP_ENABLED:-false}" != "true" ]; then
        echo -e "${DIM}выключен${NC}"
        return 0
    fi
    local _variant; _variant=$(_warp_variant_letter)
    if warp_route_ready >/dev/null 2>&1; then
        echo -e "${GREEN}вариант ${_variant}${NC}"
    else
        echo -e "${YELLOW}вариант ${_variant}, не запущен${NC}"
    fi
}

# Объяснение висит в меню: от выбора зависит, встанет ли это вообще.
_tui_warp_explain() {
    echo -e "  ${BOLD}Вариант A — SOCKS5 warpscout + redsocks${NC} ${DIM}(совместимость)${NC}"
    echo -e "    ${DIM}Туннель поднимает сам warpscout, ядро ни при чём. Умеет awg и${NC}"
    echo -e "    ${DIM}masque — обфускацию, которая проходит там, где обычный${NC}"
    echo -e "    ${DIM}WireGuard режут по сигнатуре рукопожатия.${NC}"
    echo -e "    ${DIM}Подводные камни: туннель один, без запасного узла — при${NC}"
    echo -e "    ${DIM}обрыве systemd повторяет тот же адрес, watchdog ищет замену;${NC}"
    echo -e "    ${DIM}в тракте лишний процесс redsocks;${NC}"
    echo -e "    ${DIM}заворачивается только TCP.${NC}"
    echo ""
    echo -e "  ${BOLD}Вариант B — интерфейс WireGuard + policy routing${NC}"
    echo -e "    ${DIM}Обычный wg-туннель в ядре, маршрут выбирается по метке.${NC}"
    echo -e "    ${DIM}Переподключается сам, лишних процессов нет, MTU честный.${NC}"
    echo -e "    ${DIM}Подводные камни: только чистый WireGuard — там, где его${NC}"
    echo -e "    ${DIM}блокируют по сигнатуре, рукопожатия не будет вовсе;${NC}"
    echo -e "    ${DIM}нужен модуль ядра wireguard и пакет wireguard-tools.${NC}"
    echo ""
    echo ""
    echo -e "  ${BOLD}Вариант C — socks5-upstream в конфиге движка${NC} ${DIM}(рекомендуем)${NC}"
    echo -e "    ${DIM}Правил в ядре нет вовсе: туннель поднимает warpscout, а telemt${NC}"
    echo -e "    ${DIM}сам ходит через него по своему конфигу. Самый простой путь,${NC}"
    echo -e "    ${DIM}если движок наш.${NC}"
    echo -e "    ${DIM}Подводные камни: через socks уходит весь исходящий трафик${NC}"
    echo -e "    ${DIM}движка, и локальный mask-бэкенд приходится возвращать на прямой${NC}"
    echo -e "    ${DIM}маршрут отдельной областью. В режиме менеджера MTProxyL делает${NC}"
    echo -e "    ${DIM}это сам, у чужой цели — печатает, что дописать в её конфиг.${NC}"
    echo ""
    echo -e "  ${YELLOW}Цена процессора.${NC} ${DIM}В A и C шифрует не ядро, а warpscout в${NC}"
    echo -e "    ${DIM}пользовательском пространстве, и через него идёт весь трафик${NC}"
    echo -e "    ${DIM}прокси. Замер на Xeon E5-2699 v4: 100 МБ за 2,8 с (300 Мбит/с)${NC}"
    echo -e "    ${DIM}стоили 3,8 с процессорного времени — 1,35 ядра. Тот же файл${NC}"
    echo -e "    ${DIM}напрямую: 0,55 с и 0,26 с CPU. Грубо — около половины ядра${NC}"
    echo -e "    ${DIM}на каждые 100 Мбит/с. В B шифрует ядро, и этой платы нет.${NC}"
    echo ""
    echo -e "  ${DIM}Свой telemt — C. Если обычный WG доступен и нужна экономия CPU — B.${NC}"
    echo -e "  ${DIM}A оставлен для совместимости; его дополнительный redsocks даёт ещё${NC}"
    echo -e "  ${DIM}одну точку отказа. SOCKS warpscout сам по себе не имеет failover.${NC}"
}

_tui_warp_scan_pick() {
    echo ""
    echo -e "  ${DIM}[1]${NC} Быстрая A/C ${DIM}(${WARP_PROTO:-awg}, 2 адреса на подсеть)${NC}"
    echo -e "  ${DIM}[2]${NC} Расширенная A/C ${DIM}(${WARP_PROTO:-awg}, 5 адресов и открытые порты)${NC}"
    echo -e "  ${DIM}[3]${NC} Быстрая B ${DIM}(обычный WireGuard)${NC}"
    echo -e "  ${DIM}[4]${NC} Расширенная B ${DIM}(обычный WireGuard)${NC}"
    echo -e "  ${DIM}[5]${NC} Последний результат без новой разведки"
    echo -e "  ${DIM}[0]${NC} Назад"
    local _scan_choice; _scan_choice=$(read_choice "выбор" "1")
    case "$_scan_choice" in
        1) handle_warp_command scan upstream || return 1 ;;
        2) handle_warp_command scan upstream --deep || return 1 ;;
        3) handle_warp_command scan iface || return 1 ;;
        4) handle_warp_command scan iface --deep || return 1 ;;
        5) [ -s "$(_warp_scan_file)" ] || { log_warn "Разведки ещё не было"; return 1; } ;;
        *) return 0 ;;
    esac
    local _n _ep
    jq -r '.nodes | to_entries[] | "  [\(.key+1)] \(.value.node) \(.value.endpoint) — \(.value.tunnel_ping // .value.ping)"' "$(_warp_scan_file)"
    echo "  [0] Назад без выбора. Первый адрес рекомендован по результатам разведки."
    _n=$(read_choice "выбор" "0")
    [[ "$_n" =~ ^[0-9]{1,4}$ ]] && [ "$((10#$_n))" -gt 0 ] || return 1
    _ep=$(jq -r --argjson n "$((10#$_n - 1))" '.nodes[$n].endpoint // empty' "$(_warp_scan_file)")
    [ -n "$_ep" ] || return 1
    handle_warp_command endpoint "$_ep"
}

tui_warp_menu() {
    while true; do
        load_settings
        clear_screen
        draw_header "TELEGRAM ЧЕРЕЗ WARP"
        echo ""
        echo -e "  ${DIM}A/B направляют в WARP подсети Telegram; C — исходящие${NC}"
        echo -e "  ${DIM}соединения telemt. Путь клиентов до сервера не меняется.${NC}"
        echo ""

        if [ "${WARP_ENABLED:-false}" = "true" ]; then
            local _variant="A — SOCKS5 + redsocks"
            [ "$(_warp_mode)" = "iface" ] && _variant="B — интерфейс ${WARP_IFACE}"
            [ "$(_warp_mode)" = "upstream" ] && _variant="C — socks5-upstream движка"
            echo -e "  ${BOLD}Состояние:${NC}     $(_tui_warp_state_label) ${DIM}(${_variant})${NC}"
            echo -e "  ${BOLD}Рабочий адрес:${NC} $(_warp_active_endpoint)"
            echo -e "  ${BOLD}Закреплённый:${NC}  ${WARP_ENDPOINT:-${DIM}автовыбор${NC}}"
            local _exit; _exit=$(warp_exit_info 2>/dev/null)
            if [ -n "$_exit" ]; then
                local _ip _loc _colo; IFS='|' read -r _ip _loc _colo <<< "$_exit"
                echo -e "  ${BOLD}Выход:${NC}         ${_ip}, loc ${_loc} ${DIM}(узел ${_colo})${NC}"
                echo -e "  ${BOLD}Уведено:${NC}       $(warp_matched_packets) пакетов до Telegram"
            fi
        else
            echo -e "  ${BOLD}Состояние:${NC}     ${DIM}выключен, трафик до Telegram идёт напрямую${NC}"
        fi
        echo ""

        tui_section "Вариант подключения"
        echo -e "  ${GREEN}[1]${NC}  Вариант A                  ${DIM}(SOCKS5 + redsocks; совместимость)${NC}"
        echo -e "  ${GREEN}[2]${NC}  Вариант B                  ${DIM}(WireGuard в ядре; низкий CPU)${NC}"
        echo -e "  ${GREEN}[3]${NC}  Вариант C                  ${DIM}(SOCKS5-upstream; рекомендуется)${NC}"
        echo -e "  ${YELLOW}[4]${NC}  Выключить"
        echo ""
        tui_section "Эндпоинт и параметры"
        echo -e "  ${CYAN}[5]${NC}  Локация выхода             ${DIM}(${WARP_LOCATION:-лучший по задержке})${NC}"
        echo -e "  ${CYAN}[6]${NC}  Разведка эндпоинтов        ${DIM}(быстрая / расширенная)${NC}"
        echo -e "  ${CYAN}[7]${NC}  Эндпоинт                   ${DIM}(${WARP_ENDPOINT:-автовыбор})${NC}"
        echo -e "  ${CYAN}[8]${NC}  Протокол A и C             ${DIM}(${WARP_PROTO:-awg})${NC}"
        echo -e "  ${CYAN}[9]${NC}  Автовосстановление         ${DIM}(${WARP_WATCHDOG_ENABLED:-true})${NC}"
        echo -e "  ${CYAN}[10]${NC} Исключённые узлы           ${DIM}($( _warp_excluded | sed 's/^$/нет/' ))${NC}"
        echo -e "  ${CYAN}[11]${NC} MTU туннеля                ${DIM}($( _warp_mtu ), по умолчанию 1280)${NC}"
        echo ""
        tui_section "Обслуживание и диагностика"
        echo -e "  ${CYAN}[12]${NC} Подробное состояние"
        echo -e "  ${CYAN}[13]${NC} Чем отличаются варианты"
        echo -e "  ${CYAN}[14]${NC} Переприменить правила"
        echo -e "  ${CYAN}[15]${NC} Подсказка для конфига цели ${DIM}(вариант C)${NC}"
        echo -e "  ${CYAN}[16]${NC} Применить сохранённый выбор"
        echo -e "  ${CYAN}[17]${NC} Восстановить туннель"
        echo -e "  ${CYAN}[18]${NC} Обновить warpscout"
        echo -e "  ${RED}[19]${NC} Удалить warpscout и службы"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""

        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) _tui_warp_enable socks ;;
            2) _tui_warp_enable iface ;;
            3) _tui_warp_enable upstream ;;
            4) handle_warp_command off; press_any_key ;;
            5) _tui_warp_location ;;
            6) _tui_warp_scan_pick; press_any_key ;;
            7) _tui_warp_endpoint ;;
            8) _tui_warp_proto ;;
            9)
                if [ "${WARP_WATCHDOG_ENABLED:-true}" = true ]; then
                    handle_warp_command watchdog off
                else
                    handle_warp_command watchdog on
                fi
                press_any_key ;;
            10) _tui_warp_exclude ;;
            11)
                local _mtu
                read_line _mtu "  MTU туннеля, 1000–1500 [$(_warp_mtu)]: "
                handle_warp_command mtu "${_mtu:-$(_warp_mtu)}"
                press_any_key ;;
            12) warp_status; press_any_key ;;
            13) echo ""; _tui_warp_explain; press_any_key ;;
            14) handle_warp_command reapply; press_any_key ;;
            15) _warp_upstream_manual_hint; press_any_key ;;
            16) handle_warp_command apply; press_any_key ;;
            17) handle_warp_command recover; press_any_key ;;
            18) handle_warp_command install; press_any_key ;;
            19)
                echo ""
                local _yn; read_line _yn "  ${BOLD}Удалить warpscout, службы и правила? [y/N]:${NC} "
                [[ "$_yn" =~ ^[yY] ]] && handle_warp_command remove
                press_any_key ;;
            0|"") return ;;
        esac
    done
}

_tui_warp_enable() {
    local _mode="$1"
    echo ""
    if [ "$_mode" = "iface" ]; then
        echo -e "  ${DIM}Вариант B работает только по чистому WireGuard. Если его режут${NC}"
        echo -e "  ${DIM}по сигнатуре, разведка не найдёт ни одного живого эндпоинта —${NC}"
        echo -e "  ${DIM}тогда берите вариант C с протоколом awg.${NC}"
    elif [ "$_mode" = "upstream" ]; then
        echo -e "  ${DIM}Вариант C ничего не пишет в ядро: маршрут задаёт сам движок.${NC}"
        echo -e "  ${DIM}В режиме менеджера MTProxyL пропишет его сам; у чужой цели${NC}"
        echo -e "  ${DIM}поднимет туннель и покажет, что дописать в её конфиг.${NC}"
    else
        echo -e "  ${DIM}Вариант A поднимает туннель в самом warpscout: обфускация awg${NC}"
        echo -e "  ${DIM}проходит там, где обычный WireGuard блокируют.${NC}"
    fi
    echo -e "  ${DIM}Подходящий сохранённый адрес используется сразу. Если его нет,${NC}"
    echo -e "  ${DIM}запустится быстрая разведка (до 2 адресов на подсеть).${NC}"
    echo ""
    handle_warp_command on "$_mode"
    press_any_key
}

_tui_warp_location() {
    echo ""
    echo -e "  ${BOLD}Где выходить в интернет${NC}"
    echo -e "  ${DIM}[1]${NC} Лучший по задержке ${DIM}(по умолчанию: берём самый быстрый живой)${NC}"
    echo -e "  ${DIM}[2]${NC} Конкретная локация"
    echo -e "  ${DIM}[0]${NC} Отмена"
    local _c; _c=$(read_choice "выбор" "0")
    case "$_c" in
        1) handle_warp_command settings keep clear clear ;;
        2)
            warp_scan_print 2>/dev/null || true
            echo ""
            echo -e "  ${DIM}Вводите через запятую, регистр не важен:${NC}"
            echo -e "  ${DIM}  страны узла двумя буквами — DE, NL, FI, SE, TR;${NC}"
            echo -e "  ${DIM}  узлы Cloudflare тремя, по коду аэропорта — FRA, AMS, HEL, ARN.${NC}"
            echo -e "  ${DIM}Это местонахождение узла, не GeoIP WARP-адреса (loc).${NC}"
            echo -e "  ${DIM}Можно смешивать: DE,AMS. Чем уже список, тем выше шанс,${NC}"
            echo -e "  ${DIM}что живых эндпоинтов не найдётся вовсе.${NC}"
            local _v; read_line _v "  ${BOLD}Локация:${NC} "
            [ -n "$_v" ] && handle_warp_command settings keep "$_v" clear
            ;;
        *) return 0 ;;
    esac
    press_any_key
}

_tui_warp_exclude() {
    echo ""
    echo -e "  ${BOLD}Узлы, исключённые из выбора${NC}"
    echo -e "  ${DIM}Через них разведка и автовосстановление туннель не выведут.${NC}"
    echo -e "  ${DIM}По умолчанию исключён DME: Telegram через него не отвечает.${NC}"
    echo -e "  ${DIM}Сейчас: $(_warp_excluded | sed 's/^$/нет/')${NC}"
    echo ""
    echo -e "  ${DIM}[1]${NC} Задать список ${DIM}(коды узлов через запятую: DME,LED)${NC}"
    echo -e "  ${DIM}[2]${NC} По умолчанию ${DIM}(DME)${NC}"
    echo -e "  ${DIM}[3]${NC} Без исключений"
    echo -e "  ${DIM}[0]${NC} Отмена"
    local _c; _c=$(read_choice "выбор" "0")
    case "$_c" in
        1)
            local _v; read_line _v "  ${BOLD}Узлы:${NC} "
            [ -n "$_v" ] && handle_warp_command exclude "$_v" ;;
        2) handle_warp_command exclude default ;;
        3) handle_warp_command exclude none ;;
        *) return 0 ;;
    esac
    press_any_key
}

_tui_warp_endpoint() {
    echo ""
    echo -e "  ${DIM}Закреплённый адрес избавляет от полной разведки при старте.${NC}"
    echo -e "  ${DIM}Если он замолчит, MTProxyL всё равно найдёт новый.${NC}"
    echo -e "  ${DIM}Формат: 188.114.98.58:2408, «clear» — выбирать разведкой.${NC}"
    local _v; read_line _v "  ${BOLD}Эндпоинт:${NC} "
    [ -n "$_v" ] && handle_warp_command endpoint "$_v"
    press_any_key
}

_tui_warp_proto() {
    echo ""
    echo -e "  ${BOLD}Протокол туннеля (варианты A и C)${NC}"
    echo -e "  ${DIM}[1]${NC} awg ${DIM}— обфусцированный WireGuard, проходит чаще всего${NC}"
    echo -e "  ${DIM}[2]${NC} wg  ${DIM}— обычный WireGuard, быстрее, но заметнее${NC}"
    echo -e "  ${DIM}[3]${NC} masque ${DIM}— второй транспорт Cloudflare поверх QUIC${NC}"
    echo -e "  ${DIM}[4]${NC} masque-h2 ${DIM}— транспорт Cloudflare поверх HTTP/2${NC}"
    echo -e "  ${DIM}[5]${NC} awg3.1 ${DIM}— AmneziaWG 3.1: расширенная обфускация и тайминги (padding, rekey, trailers)${NC}"
    local _c; _c=$(read_choice "выбор" "0")
    case "$_c" in
        1) handle_warp_command proto awg ;;
        2) handle_warp_command proto wg ;;
        3) handle_warp_command proto masque ;;
        4) handle_warp_command proto masque-h2 ;;
        5) handle_warp_command proto awg3.1 ;;
        *) return 0 ;;
    esac
    press_any_key
}
