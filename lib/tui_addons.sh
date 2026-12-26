#!/bin/bash
# MTProxyL — подменю: дополнения (утилиты)

tui_addons_menu() {
    while true; do
        clear_screen
        draw_header "ДОПОЛНЕНИЯ (УТИЛИТЫ)"
        echo ""

        # Проверять PQ умеет любой OpenSSL 3.5.0+, включая системный: раньше
        # спрашивалась только своя сборка.
        local _pq_available="false" _pq_bin=""
        if _pq_bin=$(_pq_openssl_bin 2>/dev/null); then
            _pq_available="true"
        fi

        if [ "$_pq_available" = "true" ]; then
            local _ver _src
            _ver=$("$_pq_bin" version 2>/dev/null | awk '{print $2}')
            _src=$(_pq_openssl_source)
            if [ -n "$_ver" ] && [[ "$_src" != *"$_ver"* ]]; then
                echo -e "  ${BOLD}PQ OpenSSL:${NC} ${GREEN}есть${NC} — ${_src} (${_ver})"
            else
                echo -e "  ${BOLD}PQ OpenSSL:${NC} ${GREEN}есть${NC} — ${_src:-${_ver:-?}}"
            fi
        else
            echo -e "  ${BOLD}PQ OpenSSL:${NC} ${DIM}нет${NC}"
            echo -e "  ${DIM}Нужен системный OpenSSL ${SELFMASK_MIN_SYSTEM_OPENSSL}+ либо сборка из состава MTProxyL.${NC}"
            echo -e "  ${DIM}Поставить нашу: пункт [9] ниже.${NC}"
        fi

        local _geoip_installed="false"
        geoip_installed && _geoip_installed="true"

        if [ "$_geoip_installed" = "true" ]; then
            echo -e "  ${BOLD}GeoIP:${NC} ${GREEN}установлен${NC}"
        else
            echo -e "  ${BOLD}GeoIP:${NC} ${DIM}не установлен${NC} ${DIM}(страна/город/ASN для истории IP)${NC}"
        fi

        echo ""
        tui_section "Проверки и диагностика"
        echo -e "  ${CYAN}[1]${NC}  Проверить текущий SNI-домен на PQ"
        echo -e "  ${CYAN}[2]${NC}  Проверить произвольный домен на PQ"
        echo -e "  ${CYAN}[3]${NC}  Проверка ограничений       ${DIM}(censorcheck)${NC}"
        echo -e "  ${CYAN}[4]${NC}  Доступность из России      ${DIM}$(availability_status_line)${NC}"
        echo -e "  ${CYAN}[5]${NC}  Дата-центры Telegram       ${DIM}(доходим ли мы до DC)${NC}"
        echo ""
        tui_section "Компоненты и интеграции"
        echo -e "  ${CYAN}[6]${NC}  Selfmask                   ${DIM}(заглушка + сертификат)${NC}"
        echo -e "  ${CYAN}[7]${NC}  Веб-панель MTProxyL-Panel  ${DIM}$(panel_status_line)${NC}"
        echo -e "  ${CYAN}[8]${NC}  API управления             ${DIM}($(api_is_enabled && echo "включён" || echo "выключен"))${NC}"
        echo -e "  ${GREEN}[9]${NC}  Установить PQ OpenSSL      ${DIM}(из Release)${NC}"
        echo -e "  ${GREEN}[10]${NC} $([ "$_geoip_installed" = "true" ] && echo "Переустановить" || echo "Установить") базу GeoIP"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        declare -F tui_show_notice >/dev/null && tui_show_notice
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1)
                if [ "$_pq_available" != "true" ]; then
                    log_error "Нет OpenSSL с поддержкой постквантового обмена ключами"
                    log_info "Нужен системный OpenSSL ${SELFMASK_MIN_SYSTEM_OPENSSL}+ либо сборка из состава MTProxyL (меню [9])"
                else
                    local _target; _target=$(_addon_pq_default_target)
                    if [ -z "$_target" ]; then
                        log_warn "SNI-домен не задан"
                    else
                        _addon_check_pq_domain "$_target"
                    fi
                fi
                press_any_key
                ;;
            2)
                if [ "$_pq_available" != "true" ]; then
                    log_error "Нет OpenSSL с поддержкой постквантового обмена ключами"
                    log_info "Нужен системный OpenSSL ${SELFMASK_MIN_SYSTEM_OPENSSL}+ либо сборка из состава MTProxyL (меню [9])"
                else
                    echo -en "  ${BOLD}Домен (или домен:порт):${NC} "
                    local _input
                    read_line _input
                    [ -n "$_input" ] && _addon_check_pq_domain "$_input"
                fi
                press_any_key
                ;;
            3)
                _addon_censorcheck
                press_any_key
                ;;
            4)
                tui_availability_menu
                ;;
            5)
                tui_dc_menu
                ;;
            6)
                tui_selfmask_menu
                ;;
            7)
                tui_panel_menu
                ;;
            8)
                tui_api_menu
                ;;
            9)
                # Именно инструменты PQ, а не заглушка: этот пункт про openssl
                # для проверки домена, и системный nginx его не заменяет.
                selfmask_install_pq_tools
                press_any_key
                ;;
            10)
                geoip_install
                press_any_key
                ;;
            0|""|q|Q) return ;;
            *) declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${choice}" ;;
        esac
    done
}

# ── Дата-центры Telegram ──────────────────────────────────────
# Та же таблица, что у команды `mtproxyl dc`: из меню её не хватало.
# «Доступность из России» отвечает на обратный вопрос — доходят ли до нас.
tui_dc_menu() {
    while true; do
        clear_screen
        dc_show || true
        dc_restart_show
        echo ""
        local _ar="${DIM}выключен${NC}"
        [ "${DC_RESTART_ENABLED:-false}" = "true" ] && _ar="${GREEN}включён${NC}"
        tui_section "Проверка и автоперезапуск"
        echo -e "  ${CYAN}[1]${NC}  Проверить заново"
        echo -e "  ${CYAN}[2]${NC}  Порог покрытия             ${DIM}($(_dc_threshold)%, 0 — без предупреждений)${NC}"
        echo -e "  ${CYAN}[3]${NC}  Перезапуск при падении DC  ${_ar}"
        echo -e "  ${CYAN}[4]${NC}  Порог перезапуска          ${DIM}(покрытие ниже $(_dc_restart_threshold)%)${NC}"
        echo -e "  ${CYAN}[5]${NC}  Охлаждение                 ${DIM}($(_dc_restart_cooldown) мин)${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1) ;;
            2)
                local _v; read_line _v "  ${BOLD}Порог в процентах${NC} ${DIM}(0..100, 0 или off — без предупреждений)${NC}: "
                [ -n "$_v" ] && { dc_set_threshold "$_v"; press_any_key; }
                ;;
            3)
                if [ "${DC_RESTART_ENABLED:-false}" = "true" ]; then
                    dc_restart_set off
                else
                    echo -e "  ${DIM}Если покрытие DC два замера подряд (минута) ниже порога, движок${NC}"
                    echo -e "  ${DIM}перезапускается. Следующий перезапуск — не раньше охлаждения.${NC}"
                    dc_restart_set on
                fi
                press_any_key
                ;;
            4)
                local _t; read_line _t "  ${BOLD}Перезапускать, если покрытие ниже, %${NC} ${DIM}(1..100)${NC}: "
                [ -n "$_t" ] && { dc_restart_set threshold "$_t"; press_any_key; }
                ;;
            5)
                local _c; read_line _c "  ${BOLD}Охлаждение после перезапуска, минут${NC} ${DIM}(1..1440)${NC}: "
                [ -n "$_c" ] && { dc_restart_set cooldown "$_c"; press_any_key; }
                ;;
            0|"") return ;;
        esac
    done
}

# ── Доступность из России ─────────────────────────────────────
# Проверка живёт в скрипте, а не в панели: ею пользуются и панель, и
# телеграм-бот, и таймер — каждый со своей стороны.
tui_availability_menu() {
    while true; do
        clear_screen
        draw_header "ДОСТУПНОСТЬ ИЗ РОССИИ"
        availability_show_status --no-title

        tui_section "Проверка"
        echo -e "  ${GREEN}[1]${NC}  Проверить сейчас"
        echo -e "  ${CYAN}[2]${NC}  Все зонды последней проверки"
        echo ""
        tui_section "Расписание и параметры"
        echo -e "  ${CYAN}[3]${NC}  Автопроверка               $(availability_timer_active && echo "${GREEN}включена${NC}" || echo "${DIM}выключена${NC}")"
        echo -e "  ${CYAN}[4]${NC}  Интервал проверки          ${DIM}($(availability_interval_minutes) мин)${NC}"
        echo -e "  ${CYAN}[5]${NC}  Число зондов               ${DIM}($(availability_probe_limit), кредит за зонд)${NC}"
        echo -e "  ${CYAN}[6]${NC}  Порог уведомления          ${DIM}($(availability_threshold)%)${NC}"
        echo -e "  ${CYAN}[7]${NC}  Что проверять              ${DIM}(адрес, порт, SNI)${NC}"
        echo -e "  ${CYAN}[8]${NC}  Токен Globalping           ${DIM}($([ -n "$(availability_token)" ] && echo "задан, 500/ч" || echo "нет, 250/ч"))${NC}"
        echo -e "  ${CYAN}[9]${NC}  Размер истории             ${DIM}($(availability_history_limit) проверок)${NC}"
        echo -e "  ${CYAN}[10]${NC} SOCKS5 для Globalping      ${DIM}(${AVAILABILITY_SOCKS:-выключен})${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""

        local choice; choice=$(read_choice "выбор" "0")
        case "$choice" in
            1)
                log_info "Опрашиваем российские зонды, это до минуты..."
                availability_check
                press_any_key
                ;;
            2)
                _tui_availability_probes
                press_any_key
                ;;
            3)
                if availability_timer_active; then
                    handle_availability_command off
                else
                    handle_availability_command on
                fi
                press_any_key
                ;;
            4)
                local _v; read_line _v "  ${BOLD}Интервал в минутах${NC} ${DIM}(текущий $(availability_interval_minutes))${NC}: "
                [ -n "$_v" ] && { settings_set_param AVAILABILITY_INTERVAL "$_v"; press_any_key; }
                ;;
            5)
                echo -e "  ${DIM}Каждый зонд — кредит. 20 зондов раз в 15 минут это 80 кредитов в час${NC}"
                local _v; read_line _v "  ${BOLD}Зондов (1-50)${NC} ${DIM}(текущее $(availability_probe_limit))${NC}: "
                [ -n "$_v" ] && { settings_set_param AVAILABILITY_PROBES "$_v"; press_any_key; }
                ;;
            6)
                echo -e "  ${DIM}Ниже этого процента телеграм-бот пришлёт предупреждение${NC}"
                local _v; read_line _v "  ${BOLD}Порог в процентах${NC} ${DIM}(текущий $(availability_threshold))${NC}: "
                [ -n "$_v" ] && { settings_set_param AVAILABILITY_THRESHOLD "$_v"; press_any_key; }
                ;;
            7)
                _tui_availability_target
                press_any_key
                ;;
            8)
                _tui_availability_token
                press_any_key
                ;;
            9)
                local _v; read_line _v "  ${BOLD}Хранить проверок (1-100000)${NC} ${DIM}(текущее $(availability_history_limit))${NC}: "
                [ -n "$_v" ] && { settings_set_param AVAILABILITY_HISTORY_LIMIT "$_v"; press_any_key; }
                ;;
            10)
                echo -e "  ${DIM}Только запросы к Globalping. DNS через SOCKS5, без авторизации.${NC}"
                echo -e "  ${DIM}Порт или адрес 127.0.0.1:1080, [::1]:1080. off — отключить, Enter — оставить.${NC}"
                local _v; read_line _v "  ${BOLD}Локальный SOCKS5${NC}: "
                [ -n "$_v" ] && { handle_availability_command socks "$_v"; press_any_key; }
                ;;
            0|"") return ;;
        esac
    done
}

# Пустое поле — законный ответ: значит «определяй сам».
_tui_availability_target() {
    local _t _h _p _s _v
    _t=$(availability_target); IFS='|' read -r _h _p _s <<< "$_t"
    echo ""
    echo -e "  ${DIM}Сейчас проверяется ${_h}:${_p}${_s:+ (SNI: ${_s})}${NC}"
    echo -e "  ${DIM}Пустой ответ на вопрос означает автоопределение${NC}"
    echo ""

    echo -en "  ${BOLD}Адрес${NC} ${DIM}(сейчас: ${AVAILABILITY_HOST:-авто})${NC}: "
    read_line _v; settings_set_param AVAILABILITY_HOST "$_v"

    echo -en "  ${BOLD}Порт${NC} ${DIM}(сейчас: ${AVAILABILITY_PORT:-авто})${NC}: "
    read_line _v; settings_set_param AVAILABILITY_PORT "$_v"

    echo -en "  ${BOLD}SNI${NC} ${DIM}(сейчас: ${AVAILABILITY_SNI:-авто})${NC}: "
    read_line _v; settings_set_param AVAILABILITY_SNI "$_v"
}

_tui_availability_token() {
    echo ""
    echo -e "  ${DIM}Бесплатный токен на https://dash.globalping.io/ поднимает${NC}"
    echo -e "  ${DIM}часовой лимит с 250 до 500 кредитов. Пусто — оставить как есть,${NC}"
    echo -e "  ${DIM}слово ${BOLD}удалить${NC}${DIM} — стереть сохранённый.${NC}"
    echo ""
    local _v; read_line _v "  ${BOLD}Токен:${NC} "
    case "$_v" in
        "")      log_info "Токен не изменён" ;;
        удалить) availability_set_token "" && log_success "Токен удалён" ;;
        *)       availability_set_token "$_v" && log_success "Токен сохранён" ;;
    esac
}

_tui_availability_probes() {
    local _f; _f=$(_avail_state_file)
    if [ ! -s "$_f" ] || ! command -v jq &>/dev/null; then
        log_warn "Результатов ещё нет"
        return 0
    fi
    echo ""
    jq -r '.probes[]? |
        (if .tls_success then "  [+] " else "  [-] " end)
        + ((.city // "?") + ", " + (.network // "?"))
        + (if .tls_success then "" else " — " + .error end)' "$_f" 2>/dev/null
    echo ""
}

# Проверка ограничений (censorship) сервера — портировано без изменений
# из MTproxy-reanimation (mtpr.sh:611-624, check_censor()). Работает по
# внешнему IP/порту сервера, не зависит от режима manager/reanimator.
_addon_censorcheck() {
    echo ""
    echo -e "  ${BOLD}Проверка ограничений на сервере${NC}"
    echo -e "  ${DIM}Источник: https://censorcheck.tlab.pw${NC}"
    echo ""
    log_warn "Будет скачан и выполнен сторонний bash-скрипт с https://censorcheck.tlab.pw от root."
    local _yn=""
    read_line _yn "  ${BOLD}Продолжить? [y/N]:${NC} "
    [[ "$_yn" =~ ^[yY]$ ]] || { log_info "Отменено"; return 0; }
    local _tmp; _tmp=$(mktemp) || return 1
    chmod 600 "$_tmp"
    if command -v curl &>/dev/null; then
        curl -fsSL --proto '=https' --max-time 30 https://censorcheck.tlab.pw -o "$_tmp" || { rm -f "$_tmp"; log_error "Не удалось скачать скрипт проверки"; return 1; }
    elif command -v wget &>/dev/null; then
        wget -qO "$_tmp" --https-only --timeout=30 https://censorcheck.tlab.pw || { rm -f "$_tmp"; log_error "Не удалось скачать скрипт проверки"; return 1; }
    else
        rm -f "$_tmp"
        log_error "Не найден curl или wget"
        return 1
    fi
    bash "$_tmp"
    local _rc=$?
    rm -f "$_tmp"
    return "$_rc"
}

# Свой SNI-домен с портом прокси. Именно там отвечает наш FakeTLS: на 443
# обычно никто не слушает, и проверка упиралась в connection refused.
_addon_pq_default_target() {
    local _d; _d=$(_current_sni_domain 2>/dev/null)
    [ -n "$_d" ] || return 1
    local _p="${PROXY_PORT:-}"
    [[ "$_p" =~ ^[0-9]+$ ]] || _p=443
    echo "${_d}:${_p}"
}

_addon_check_pq_domain() {
    local _raw="$1"
    local _host _port

    _raw="${_raw#http://}"
    _raw="${_raw#https://}"
    _raw="${_raw%%/*}"

    if [[ "$_raw" == *:* ]]; then
        _host="${_raw%%:*}"
        _port="${_raw##*:}"
    else
        _host="$_raw"
        _port="443"
    fi

    [ -z "$_host" ] && { log_error "Пустой домен"; return 1; }

    echo ""
    draw_header "ПРОВЕРКА PQ: ${_host}:${_port}"
    echo ""

    # Системный OpenSSL 3.5.0+ умеет X25519MLKEM768 сам — своя сборка нужна
    # только там, где он старее.
    local _openssl; _openssl=$(_pq_openssl_bin) || {
        log_error "Нет OpenSSL с поддержкой постквантового обмена ключами"
        log_info "Нужен системный OpenSSL ${SELFMASK_MIN_SYSTEM_OPENSSL}+ либо сборка из состава MTProxyL"
        log_info "Поставить нашу: mtproxyl selfmask pq-install (или из панели, раздел «Дополнения»)"
        return 1
    }
    echo -e "  ${DIM}Проверяем через: $(_pq_openssl_source)${NC}"

    # DNS
    local _ips
    _ips=$(getent ahostsv4 "$_host" 2>/dev/null | awk '{print $1}' | sort -u | head -5)
    if [ -n "$_ips" ]; then
        echo -e "  ${BOLD}IP:${NC} $(echo "$_ips" | tr '\n' ', ' | sed 's/,$//')"
    else
        log_warn "Не удалось определить IP для ${_host}"
    fi
    echo ""

    # 1. PQ-подключение
    echo -e "  ${BOLD}━━━ PQ-подключение ━━━${NC}"
    local _pq_out
    _pq_out=$("$_openssl" s_client \
        -connect "${_host}:${_port}" \
        -servername "$_host" \
        -groups X25519MLKEM768 \
        -brief </dev/null 2>&1 || true)

    if echo "$_pq_out" | grep -q "CONNECTION ESTABLISHED"; then
        local _proto _cipher _temp _cert _sig _hash
        _proto=$(_pq_parse_field "$_pq_out" "Protocol version")
        _cipher=$(_pq_parse_field "$_pq_out" "Ciphersuite")
        _temp=$(_pq_negotiated_group "$_pq_out")
        _cert=$(_pq_parse_field "$_pq_out" "Peer certificate")
        _sig=$(_pq_parse_field "$_pq_out" "Signature type")
        _hash=$(_pq_parse_field "$_pq_out" "Hash used")

        echo -e "  ${GREEN}✅ Статус: поддерживается${NC}"
        [ -n "$_proto" ] && echo -e "    Протокол:    ${_proto}"
        [ -n "$_cipher" ] && echo -e "    Шифронабор:  ${_cipher}"
        [ -n "$_temp" ] && echo -e "    Группа:      ${_temp}"
        [ -n "$_cert" ] && echo -e "    Сертификат:  ${_cert}"
        [ -n "$_sig" ] && echo -e "    Подпись:     ${_sig}"
        [ -n "$_hash" ] && echo -e "    Хэш:        ${_hash}"

        echo ""
        echo -e "  ${GREEN}${BOLD}🟢 Маркер: НЕТ${NC} — сервер принимает X25519MLKEM768"
        return 0
    fi

    echo -e "  ${YELLOW}🔸 PQ не поддерживается${NC}"

    local _reason
    _reason=$(echo "$_pq_out" | grep -E "alert|error:" | head -1)
    [ -n "$_reason" ] && echo -e "    ${DIM}${_reason}${NC}"
    echo ""

    # 2. Обычное TLS
    echo -e "  ${BOLD}━━━ Обычное TLS ━━━${NC}"
    local _std_out
    _std_out=$("$_openssl" s_client \
        -connect "${_host}:${_port}" \
        -servername "$_host" \
        -brief </dev/null 2>&1 || true)

    if ! echo "$_std_out" | grep -q "CONNECTION ESTABLISHED"; then
        echo -e "  ${RED}❌ TLS-подключение не удалось${NC}"
        local _err
        _err=$(echo "$_std_out" | grep -E "alert|error:" | head -1)
        [ -n "$_err" ] && echo -e "    ${DIM}${_err}${NC}"
        return 1
    fi

    local _proto _cipher _temp _cert _sig _hash
    _proto=$(_pq_parse_field "$_std_out" "Protocol version")
    _cipher=$(_pq_parse_field "$_std_out" "Ciphersuite")
    _temp=$(_pq_negotiated_group "$_std_out")
    _cert=$(_pq_parse_field "$_std_out" "Peer certificate")
    _sig=$(_pq_parse_field "$_std_out" "Signature type")
    _hash=$(_pq_parse_field "$_std_out" "Hash used")

    echo -e "  ${GREEN}Подключение: OK${NC}"
    [ -n "$_proto" ] && echo -e "    Протокол:    ${_proto}"
    [ -n "$_cipher" ] && echo -e "    Шифронабор:  ${_cipher}"
    [ -n "$_temp" ] && echo -e "    Группа:      ${_temp}"
    [ -n "$_cert" ] && echo -e "    Сертификат:  ${_cert}"
    [ -n "$_sig" ] && echo -e "    Подпись:     ${_sig}"
    [ -n "$_hash" ] && echo -e "    Хэш:        ${_hash}"

    echo ""
    echo -e "  ${BOLD}━━━ Вердикт ━━━${NC}"

    if [ -z "${_temp:-}" ]; then
        echo -e "  ${YELLOW}${BOLD}🟡 Маркер: неизвестно${NC}"
        echo -e "  ${DIM}Группа обмена ключами не определилась по выводу openssl${NC}"
    elif [[ "${_temp:-}" == X25519 ]]; then
        echo -e "  ${RED}${BOLD}🔴 МАРКЕР: ДА${NC}"
        echo -e "  ${RED}PQ не поддерживается + группа обмена ключами = X25519${NC}"
        echo -e "  ${YELLOW}⚠️ iOS-клиенты могут подключаться нестабильно${NC}"
    else
        echo -e "  ${GREEN}${BOLD}🟢 Маркер: НЕТ${NC}"
        echo -e "  ${DIM}PQ не поддерживается, но группа обмена ключами не X25519${NC}"
    fi
}

_pq_parse_field() {
    local _text="$1" _key="$2"
    echo "$_text" | while IFS= read -r _line; do
        local _stripped="${_line#"${_line%%[![:space:]]*}"}"
        if [[ "$_stripped" == "${_key}:"* ]]; then
            echo "${_stripped#*: }"
            return 0
        fi
    done
}

# Какая группа обмена ключами согласована. До 3.5 openssl писал «Peer Temp
# Key», с 3.5 — «Negotiated TLS1.3 group»; ждали только первую.
_pq_negotiated_group() {
    local _text="$1" _val
    _val=$(_pq_parse_field "$_text" "Negotiated TLS1.3 group")
    [ -z "$_val" ] && _val=$(_pq_parse_field "$_text" "Negotiated group")
    if [ -z "$_val" ]; then
        # «X25519, 253 bits» — от старого формата нужно только имя группы.
        _val=$(_pq_parse_field "$_text" "Peer Temp Key")
        _val="${_val%%,*}"
    fi
    echo "$_val"
}

tui_api_menu() {
    while true; do
        clear_screen
        draw_header "API УПРАВЛЕНИЯ"
        api_show_status
        echo -e "  ${DIM}Пользователи и их лимиты из других проектов по HTTP. Описание: api.md в репозитории.${NC}"
        echo ""
        tui_section "Управление"
        if api_is_enabled; then
            echo -e "  ${YELLOW}[1]${NC}  Выключить"
        else
            echo -e "  ${GREEN}[1]${NC}  Включить"
        fi
        echo -e "  ${CYAN}[2]${NC}  Новый ключ"
        echo -e "  ${CYAN}[3]${NC}  Адрес и порт               ${DIM}(${API_LISTEN:-127.0.0.1:9190})${NC}"
        echo -e "  ${CYAN}[4]${NC}  Разрешённые адреса         ${DIM}(${API_ALLOW:-любые})${NC}"
        echo -e "  ${CYAN}[5]${NC}  HTTPS на cert Selfmask     ${DIM}(${API_TLS:-off})${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local _c _v; _c=$(read_choice "выбор" "0")
        case "$_c" in
            1) if api_is_enabled; then api_disable; else api_enable; fi; press_any_key ;;
            2) api_rotate_key; press_any_key ;;
            3) read_line _v "  ${BOLD}Адрес:порт, например 0.0.0.0:9190:${NC} "
               [ -n "$_v" ] && api_set_param API_LISTEN "$_v"; press_any_key ;;
            4) read_line _v "  ${BOLD}IP/подсети через запятую, «-» — любые:${NC} "
               [ -n "$_v" ] && api_set_param API_ALLOW "$_v"; press_any_key ;;
            5) if [ "${API_TLS:-off}" = "selfmask" ]; then api_set_param API_TLS off
               else api_set_param API_TLS selfmask; fi; press_any_key ;;
            0|"") return ;;
        esac
    done
}
