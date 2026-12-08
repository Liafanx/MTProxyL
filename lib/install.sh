#!/bin/bash
# MTProxyL — мастер установки + деинсталлятор

run_installer() {
    show_banner

    echo -e "  ${BRIGHT_GREEN}Добро пожаловать в MTProxyL — менеджер Telegram MTProto прокси${NC}"
    echo -e "  ${DIM}by LiafanX${NC}"
    echo ""

    check_root

    # Проверка на повторную установку
    if [ -f "${INSTALL_DIR}/mtproxyl.sh" ] && [ -f "$SETTINGS_FILE" ]; then
        echo -e "  ${YELLOW}MTProxyL уже установлен.${NC}"
        echo ""
        echo -e "  ${DIM}[1]${NC} Открыть меню"
        echo -e "  ${DIM}[2]${NC} Установка / переустановка"
        echo -e "  ${DIM}[3]${NC} Удалить"
        echo -e "  ${DIM}[0]${NC} Выход"
        local choice; choice=$(read_choice "выбор" "1")
        case "$choice" in
            1) load_settings; load_secrets; load_detect_settings; show_main_menu; return ;;
            2) ;;
            3) load_settings; uninstall; return ;;
            *) exit 0 ;;
        esac
    fi

    draw_header "РЕЖИМ РАБОТЫ"
    echo ""
    echo -e "  ${BOLD}[1]${NC} Manager    ${DIM}— MTProxyL устанавливает и владеет своим telemt или mtdd${NC}"
    echo -e "  ${BOLD}[2]${NC} Reanimator ${DIM}— применить фиксы к уже установленному telemt или mtdd${NC}"
    echo ""
    local _mode_choice; _mode_choice=$(read_choice "выбор" "1")
    if [ "$_mode_choice" = "2" ]; then
        MTPROXYL_MODE="reanimator"
        run_reanimator_installer
        return
    fi
    MTPROXYL_MODE="manager"

    installer_pick_engine_backend

    draw_header "УСТАНОВКА"
    echo ""

    # Зависимости
    log_info "Проверка зависимостей..."
    local missing=()
    command -v curl &>/dev/null || missing+=("curl")
    command -v awk &>/dev/null || missing+=("awk")
    command -v openssl &>/dev/null || missing+=("openssl")
    # jq нужен VLESS-парсеру и штатным командам telemt вида curl /v1/users | jq.
    command -v jq &>/dev/null || missing+=("jq")
    # unzip распаковывает архив Xray-core при vless update.
    command -v unzip &>/dev/null || missing+=("unzip")
    command -v nano &>/dev/null || command -v vim &>/dev/null || missing+=("nano")
    if [ ${#missing[@]} -gt 0 ]; then
        log_info "Установка: ${missing[*]}"
        _wait_apt
        local os; os=$(detect_os)
        case "$os" in
            debian) apt-get update -qq && apt-get install -y -qq "${missing[@]}" ;;
            rhel)   yum install -y -q "${missing[@]}" ;;
            alpine) apk add --no-cache "${missing[@]}" ;;
        esac
    fi
    log_success "Зависимости в порядке"

    # Подкачка до движка: без неё установка на маленькой машине упирается в OOM.
    offer_swap_if_low_ram

    if [ "${ENGINE_KIND:-telemt}" = "mtdd" ]; then
        mtdd_mgr_ctx
        mtdd_mgr_fetch "${_INSTALLER_MTDD_CHANNEL:-main}" || exit 1
    elif [ "${ENGINE_BACKEND:-binary}" = "binary" ] && [ -n "${ENGINE_CUSTOM_URL:-}" ]; then
        binengine_install_custom "$ENGINE_CUSTOM_URL" "${ENGINE_CUSTOM_SHA256:-}" || exit 1
    elif [ "${ENGINE_BACKEND:-binary}" = "binary" ]; then
        binengine_fetch "${ENGINE_VERSION:-latest}" || exit 1
        ENGINE_VERSION=$(binengine_version)
    else
        install_docker || exit 1
        wait_for_docker || exit 1
    fi

    echo ""
    draw_header "НАСТРОЙКА ПРОКСИ"
    echo ""

    installer_pick_proxy_transport

    if [ -z "${PROXY_BIND_IP:-}" ] && [ "$(server_detect_public_ips | wc -l)" -gt 1 ]; then
        echo "  На сервере несколько IPv4. Enter — слушать все адреса."
        local _bind _bind_err
        while true; do
            read_line _bind "  IPv4 для MTProto, WEB и сертификата (80/443): "
            _bind_err=$(_validate_proxy_bind_ip "$_bind") && { PROXY_BIND_IP="$_bind"; break; }
            log_error "$_bind_err"
        done
    fi

    # Порт
    if mtproto_is_enabled; then
    echo -e "  ${BOLD}Порт прокси${NC} ${DIM}(по умолчанию: ${PROXY_PORT:-443})${NC}"
    while true; do
        echo -en "  ${DIM}Порт [${PROXY_PORT:-443}]:${NC} "
        local port_input=""
        read_line port_input
        # Пустой ввод — это выбор порта по умолчанию, его тоже надо проверить
        # на занятость, иначе контейнер молча упадёт после установки.
        [ -z "$port_input" ] && port_input="${PROXY_PORT:-443}"
        if ! validate_port "$port_input"; then
            log_error "Некорректный порт (допустимо 1..65535)"
            continue
        fi
        if ! is_port_available "$port_input" "${PROXY_BIND_IP:-}"; then
            log_warn "Порт ${port_input} уже занят"
            show_port_listener "$port_input"
            echo -e "  ${DIM}Контейнер не сможет занять этот порт и упадёт при запуске.${NC}"
            echo -e "  ${DIM}[1]${NC} Указать другой порт ${DIM}(рекомендуется)${NC}"
            echo -e "  ${DIM}[2]${NC} Всё равно использовать ${port_input}"
            local _pc; _pc=$(read_choice "выбор" "1")
            [ "$_pc" = "2" ] || continue
        fi
        PROXY_PORT="$port_input"
        break
    done
    fi

    # Metrics port — автоматически выбираем свободный
    echo ""
    local _metrics_default
    _metrics_default=$(find_free_metrics_port 9090 9199) || _metrics_default=9090
    PROXY_METRICS_PORT="${_metrics_default}"
    if ! is_port_available "$PROXY_METRICS_PORT" 2>/dev/null; then
        _metrics_default=9090
        PROXY_METRICS_PORT=9090
    fi
    echo -e "  ${BOLD}Порт метрик (Prometheus endpoint, только localhost)${NC}"
    if is_port_available "$PROXY_METRICS_PORT" 2>/dev/null; then
        echo -e "  ${DIM}Автоматически выбран свободный порт: ${PROXY_METRICS_PORT}${NC}"
    else
        echo -e "  ${YELLOW}Порт ${PROXY_METRICS_PORT} занят, рекомендуем выбрать другой${NC}"
    fi
    local metrics_keep; read_line metrics_keep "  ${BOLD}Оставить порт метрик ${PROXY_METRICS_PORT}? [Y/n]:${NC} "
    if [[ "$metrics_keep" =~ ^[nN] ]]; then
        while true; do
            local metrics_input; read_line metrics_input "  ${BOLD}Введите порт метрик [${PROXY_METRICS_PORT}]:${NC} "
            [ -z "$metrics_input" ] && break
            if validate_port "$metrics_input"; then
                if is_port_available "$metrics_input"; then
                    PROXY_METRICS_PORT="$metrics_input"
                    log_success "Порт метрик: ${PROXY_METRICS_PORT}"
                    break
                else
                    log_error "Порт ${metrics_input} уже занят, попробуйте другой"
                fi
            else
                log_error "Некорректный порт"
            fi
        done
    fi

    # Порт REST API — из него панель берёт пользователей и статистику.
    # 9091 занимают и другие сервисы, а движок с занятым портом его не поднимет.
    echo ""
    local _api_default
    _api_default=$(find_free_metrics_port "${PROXY_API_PORT:-9091}" 9199) || _api_default="${PROXY_API_PORT:-9091}"
    PROXY_API_PORT="$_api_default"
    echo -e "  ${BOLD}Порт REST API движка (только localhost)${NC}"
    echo -e "  ${DIM}Через него работает веб-панель: пользователи, статистика, конфиг.${NC}"
    if is_port_available "$PROXY_API_PORT" 2>/dev/null; then
        echo -e "  ${DIM}Автоматически выбран свободный порт: ${PROXY_API_PORT}${NC}"
    else
        echo -e "  ${YELLOW}Порт ${PROXY_API_PORT} занят, рекомендуем выбрать другой${NC}"
    fi
    local api_keep; read_line api_keep "  ${BOLD}Оставить порт API ${PROXY_API_PORT}? [Y/n]:${NC} "
    if [[ "$api_keep" =~ ^[nN] ]]; then
        while true; do
            local api_input; read_line api_input "  ${BOLD}Введите порт API [${PROXY_API_PORT}]:${NC} "
            [ -z "$api_input" ] && break
            if ! validate_port "$api_input"; then
                log_error "Некорректный порт"
                continue
            fi
            if [ "$api_input" = "${PROXY_METRICS_PORT:-9090}" ] \
               || { mtproto_is_enabled && [ "$api_input" = "${PROXY_PORT:-443}" ]; } \
               || { [ "$PROXY_MODE" != "mtproto" ] && [ "$api_input" = "${WEB_PUBLIC_PORT:-443}" ]; }; then
                log_error "Этот порт уже занят самим прокси или метриками"
                continue
            fi
            if is_port_available "$api_input"; then
                PROXY_API_PORT="$api_input"
                log_success "Порт API: ${PROXY_API_PORT}"
                break
            fi
            log_error "Порт ${api_input} уже занят, попробуйте другой"
        done
    fi

    if mtproto_is_enabled; then
        echo ""
        local _det_ip; _det_ip=$(CUSTOM_IP="" get_public_ip)
        echo -e "  ${BOLD}IP или домен для ссылок${NC}"
        echo -e "  ${DIM}Определён: ${_det_ip:-?}${NC}"
        echo -e "  ${DIM}Введите свой IPv4 или домен, либо Enter для автоопределения.${NC}"
        echo ""
        echo -en "  ${BOLD}IP/домен [${_det_ip:-авто}]:${NC} "
        local ip_input=""
        read_line ip_input
        if [ -n "$ip_input" ]; then
            if validate_ip_literal "$ip_input"; then
                CUSTOM_IP="$ip_input"
                log_success "IP: ${CUSTOM_IP}"
            elif validate_domain "$ip_input"; then
                CUSTOM_IP="$ip_input"
                log_success "Домен: ${CUSTOM_IP}"
            else
                log_warn "Некорректный IP/домен: '${ip_input}' — используем автоопределение"
                CUSTOM_IP=""
            fi
        fi
    else
        CUSTOM_IP=""
    fi

    # Несколько публичных адресов: слушаем на всех, а правила NFT и Zapret2
    # сужаем до выбранных — тогда прочие адреса (VPN и т.п.) они не трогают.
    local _pubs; _pubs=$(server_detect_public_ips)
    if [ -z "${PROXY_BIND_IP:-}" ] && [ "$(grep -c . <<< "$_pubs")" -gt 1 ]; then
        echo ""
        echo -e "  ${BOLD}Найдено несколько публичных IPv4:${NC} $(paste -sd, - <<< "$_pubs" | sed 's/,/, /g')"
        echo -e "  ${DIM}Enter — прокси на всех, или перечислите нужные через запятую.${NC}"
        echo -e "  ${DIM}Потом: mtproxyl ips set all | <ip,ip>${NC}"
        echo -en "  ${BOLD}Адреса [все]:${NC} "
        local _ips_in=""; _fix_read _ips_in "${_FIX_ANS_SERVER_IPS-}"
        _ips_in="${_ips_in// /}"
        if [ -z "$_ips_in" ] || [ "$_ips_in" = "all" ]; then
            SERVER_IPS="all"
        elif _validate_server_ips "$_ips_in" >/dev/null; then
            SERVER_IPS="$_ips_in"
        else
            log_warn "Некорректный список '${_ips_in}' — берём все адреса"
            SERVER_IPS="all"
        fi
        log_success "Адреса прокси: $(server_ips | paste -sd, - | sed 's/,/, /g')"
    fi

    # Домен обычного FakeTLS
    local _want_install_selfmask="false"
    if mtproto_is_enabled; then
    echo ""
    echo -e "  ${BOLD}FakeTLS домен (потом можно будет изменить)${NC}"
    echo -e "  ${DIM}[1] autoscout24.ru  [2] m.beboo.ru  [3] twitch.tv  [4] Свой${NC}"
    echo -e "  ${DIM}[5] Selfmask (рекомендуется — свой сайт-заглушка + PQ TLS)${NC}"
    local d; d=$(read_choice "выбор" "1")
    case "$d" in
        2) PROXY_DOMAIN="m.beboo.ru" ;;
        3) PROXY_DOMAIN="twitch.tv" ;;
        4) echo -en "  Домен: "; local cd; read_line cd
           [ -n "$cd" ] && validate_domain "$cd" && PROXY_DOMAIN="$cd" ;;
        5) _want_install_selfmask="true"
           PROXY_DOMAIN="autoscout24.ru"
           log_info "Выбран Selfmask — мастер настройки запустится сразу после старта прокси" ;;
        *) PROXY_DOMAIN="autoscout24.ru" ;;
    esac

    if [ "$_want_install_selfmask" = "true" ]; then
        MASKING_ENABLED="true"
    else
        if [ -n "${PROXY_DOMAIN:-}" ]; then
            auto_set_fake_cert_len "$PROXY_DOMAIN" 2>/dev/null || \
                log_warn "Не удалось определить TLS cert length для '${PROXY_DOMAIN}', оставляем ${FAKE_CERT_LEN:-2048}"
        fi

        # Маскировка
        echo ""
        echo -e "  ${BOLD}Маскировка трафика${NC}"
        local mask_input; read_line mask_input "  ${DIM}Включить? [Y/n]:${NC} "
        [[ "$mask_input" =~ ^[nN] ]] && MASKING_ENABLED="false" || MASKING_ENABLED="true"
    fi
    else
        MASKING_ENABLED="false"
    fi

    if [ "$PROXY_MODE" != "mtproto" ]; then
        echo ""
        echo -e "  ${BOLD}Домен WEB Proxy${NC}"
        echo -e "  ${DIM}A-запись домена должна вести на этот сервер. WEB работает только на 443.${NC}"
        while true; do
            local _web_domain; read_line _web_domain "  ${BOLD}Домен:${NC} "
            _web_domain="${_web_domain,,}"
            if ! validate_domain "$_web_domain"; then
                log_error "Введите корректное доменное имя"
                continue
            fi
            if [ "${PROXY_MODE:-}" = combined ] && [ "${PROXY_PORT:-443}" = 443 ] &&
               [ "$_web_domain" = "${PROXY_DOMAIN,,}" ]; then
                log_error "Этот домен уже выбран для FakeTLS: в shared MTProto попадёт в WEB"
                log_info "Укажите другой WEB-домен либо выберите отдельный порт MTProto"
                continue
            fi
            WEB_DOMAIN="$_web_domain"
            break
        done
        local _behind; read_line _behind "  ${BOLD}Домен за CDN или балансировщиком (A-запись не на этот сервер)? [y/N]:${NC} "
        if [[ "$_behind" =~ ^[yYдД] ]]; then
            WEB_DNS_CHECK="false"
            log_info "A-запись сверяться не будет; public_addr — IP этого сервера"
        fi
        if [ "${PROXY_MODE:-}" = combined ]; then
            log_warn "В shared на :443 WEB и MTProto должны иметь разные домены (SNI)."
            log_info "При совпадении SNI MTProto попадёт в WEB и работать не будет."
            log_info "Можно выбрать другой FakeTLS-домен либо отдельный порт MTProto."
            if [ "${PROXY_PORT:-443}" != 443 ]; then
                WEB_LAYOUT="split"
                log_info "MTProto: :${PROXY_PORT}, WEB: :443 — включена раскладка split"
            fi
        fi
        echo ""
        echo -e "  ${BOLD}Frontend WEB Proxy${NC} ${DIM}(чем держать TLS и заглушку, у всех PQ X25519MLKEM768)${NC}"
        echo -e "  ${DIM}[1] nginx MTProxyL  [2] Caddy MTProxyL  [3] HAProxy MTProxyL  [4] Существующий HAProxy${NC}"
        local _web_frontend_choice; _web_frontend_choice=$(read_choice "выбор" "1")
        case "$_web_frontend_choice" in
            2) FRONT_SERVER="caddy" ;;
            3) FRONT_SERVER="haproxy" ;;
            *) FRONT_SERVER="nginx" ;;
        esac
        if [ "$_web_frontend_choice" = "4" ]; then
            WEB_FRONTEND="haproxy"
            local _haproxy_cert; read_line _haproxy_cert "  ${DIM}PEM сертификат + ключ [$(web_haproxy_cert)]:${NC} "
            [ -n "$_haproxy_cert" ] && WEB_HAPROXY_CERT="$_haproxy_cert"
            log_info "После установки примените фрагмент: mtproxyl web haproxy-config"
        else
            WEB_FRONTEND="nginx"
            SELFMASK_CERT_MODE="letsencrypt"
            read_line SELFMASK_CERT_EMAIL "  ${DIM}Email для Let's Encrypt [необязательно]:${NC} "
        fi

        echo ""
        local _web_decoy_choice; read_line _web_decoy_choice "  ${BOLD}Показывать сайт-заглушку? [y/N]:${NC} "
        if [[ "$_web_decoy_choice" =~ ^[yYдД] ]]; then
            WEB_DECOY_MODE="static_directory"
            installer_pick_web_site
        else
            WEB_DECOY_MODE="empty"
            log_info "Видимая заглушка выключена; обычные запросы получают пустой ответ"
        fi
    fi

    # Ресурсы
    echo ""
    echo -e "  ${BOLD}Ресурсы${NC}"
    if [ "${ENGINE_BACKEND:-binary}" = "binary" ]; then
        echo -e "  ${DIM}Задаются службе systemd: CPUQuota и MemoryMax.${NC}"
    fi
    echo -en "  ${DIM}CPU (напр. 1 (1 ядро)) [Enter без ограничений]:${NC} "; local cpu; read_line cpu
    [ -n "$cpu" ] && PROXY_CPUS="$cpu"
    echo -en "  ${DIM}RAM (напр. 256m, 1g) [Enter без ограничений]:${NC} "; local mem; read_line mem
    [ -n "$mem" ] && PROXY_MEMORY="$mem"

    # Первый секрет
    echo ""
    draw_header "СЕКРЕТ"
    echo ""
    local first_label; read_line first_label "  ${DIM}Метка (имя пользователя) [по умолчанию default]:${NC} "
    [ -z "$first_label" ] && first_label="default"
    [[ "$first_label" =~ ^[a-zA-Z0-9_-]+$ ]] || first_label="default"

    local first_secret; first_secret=$(generate_secret)
    SECRETS_LABELS=("$first_label")
    SECRETS_KEYS=("$first_secret")
    SECRETS_CREATED+=("$(date +%s)")
    SECRETS_ENABLED=("true")
    SECRETS_MAX_CONNS=("0"); SECRETS_MAX_IPS=("0")
    SECRETS_QUOTA=("0"); SECRETS_EXPIRES=("0"); SECRETS_NOTES=("")

    # Сохранение
    mkdir -p "$INSTALL_DIR" "$CONFIG_DIR" "$STATS_DIR" "$BACKUP_DIR"
    # Каталог настроек — 711: листинга нет, но settings.conf по известному имени
    # читается без sudo (см. lib/settings.sh). Конфиг движка остаётся закрытым.
    chmod 700 "$CONFIG_DIR" "$STATS_DIR" "$BACKUP_DIR"
    chmod "${_INSTALL_DIR_MODE:-711}" "$INSTALL_DIR"
    save_settings
    save_secrets

    # Копирование скрипта
    # Главный скрипт уже скачан корневым install.sh, здесь только обновляем симлинк
    ln -sf "${INSTALL_DIR}/mtproxyl.sh" /usr/local/bin/mtproxyl

    run_fix_arsenal_wizard

    mtdd_net_install_wizard || return 1

    # Автозапуск ставим до движка: снятие прежнего юнита дёргает
    # «mtproxyl stop», и делать это после старта — значит остановить только что
    # запущенный движок.
    install_autostart_unit
    engine_clear_other_carrier

    # Запуск
    echo ""
    draw_header "ЗАПУСК ПРОКСИ"
    echo ""
    if [ "$PROXY_MODE" = "mtproto" ]; then
        run_proxy_container || {
            log_error "Установка остановлена: MTProto-прокси не поднялся"
            return 1
        }
    else
        web_enable || {
            log_error "Установка остановлена: WEB Proxy не поднялся"
            return 1
        }
    fi

    if [ "${_want_install_selfmask:-false}" = "true" ]; then
        echo ""
        log_info "Запуск мастера Selfmask..."
        selfmask_setup || log_warn "Selfmask не настроен — можно запустить позже: меню Selfmask или mtproxyl selfmask setup"
        load_settings
    fi

    if command -v systemctl &>/dev/null; then
        install_ip_history_timer
        log_success "Снимки истории IP: каждые $(_ip_history_interval_minutes) мин"
    fi

    install_availability_timer
    # Таймер ставится только при AVAILABILITY_ENABLED=true (по умолчанию выключено).
    if availability_enabled && [ "$(availability_interval_minutes)" -gt 0 ]; then
        log_success "Проверка доступности из РФ: каждые $(availability_interval_minutes) мин"
    else
        log_info "Проверка доступности из РФ по расписанию выключена (включить: mtproxyl availability on)"
    fi

    offer_tgbot_install

    # Итог
    show_install_summary

    echo ""
    echo -en "  ${DIM}Нажмите клавишу для входа в меню...${NC}"
    read -rsn1
    read -rn 256 -t 0.05 _ 2>/dev/null || true
    load_settings; load_secrets
    show_main_menu
}

installer_pick_proxy_transport() {
    WEB_ENABLED="false"
    WEB_PUBLIC_PORT="443"
    echo -e "  ${BOLD}Транспорт прокси${NC}"
    echo -e "  ${BOLD}[1]${NC} Только MTProto  ${DIM}— обычный прокси без WEB${NC}"
    echo -e "  ${BOLD}[2]${NC} Только WEB      ${DIM}— сайт и WEB Proxy на 443${NC}"
    echo -e "  ${BOLD}[3]${NC} MTProto + WEB   ${DIM}— оба типа прокси${NC}"
    local _choice; _choice=$(read_choice "выбор" "1")
    case "$_choice" in
        2) PROXY_MODE="web" ;;
        3) PROXY_MODE="combined" ;;
        *) PROXY_MODE="mtproto" ;;
    esac
    WEB_ENABLED="false"
    WEB_PUBLIC_PORT="443"
}

installer_pick_web_site() {
    echo ""
    echo -e "  ${BOLD}Сайт-заглушка WEB${NC}"
    echo -e "  ${DIM}[1]${NC} Обычная"
    echo -e "  ${DIM}[2]${NC} Файловый менеджер"
    echo -e "  ${DIM}[3]${NC} Cat runner"
    echo -e "  ${DIM}[4]${NC} MEKO runner"
    echo -e "  ${CYAN}[5]${NC} URL файла index.html"
    echo -e "  ${CYAN}[6]${NC} Папка с сайтом на этом сервере"
    local _choice; _choice=$(read_choice "выбор" "1")
    case "$_choice" in
        2) SELFMASK_SITE_SOURCE="filemanager" ;;
        3) SELFMASK_SITE_SOURCE="catrunner" ;;
        4) SELFMASK_SITE_SOURCE="mekorunner" ;;
        5)
            local _url; read_line _url "  ${BOLD}URL файла index.html:${NC} "
            [[ "$_url" =~ ^https?:// ]] || { log_error "Нужен URL вида http(s)://..."; return 1; }
            SELFMASK_SITE_SOURCE="$_url"
            ;;
        6)
            echo -e "  ${DIM}Укажите абсолютный путь к папке или к её index.html.${NC}"
            echo -en "  ${BOLD}Путь:${NC} "
            local _path _resolved; read_line _path
            _resolved=$(_selfmask_resolve_local_site "$_path") || return 1
            SELFMASK_SITE_SOURCE="$_resolved"
            ;;
        *) SELFMASK_SITE_SOURCE="stub" ;;
    esac
}

# Имя службы бинарника: случайное прячет прокси в списке служб и процессов.
# При переустановке по Enter остаётся текущее.
installer_pick_service_name() {
    local _def=1
    if [ "${ENGINE_SERVICE_NAMING:-}" = "standard" ] \
        || { [ -z "${ENGINE_SERVICE_NAMING:-}" ] && [ -f "/etc/systemd/system/${ENGINE_SERVICE_STANDARD}.service" ]; }; then
        _def=2
    fi
    echo ""
    echo -e "  ${BOLD}Имя службы движка${NC}"
    echo -e "  ${BOLD}[1]${NC} Случайное ${DIM}— обычное на вид имя, по списку служб и процессов не видно прокси$([ "$_def" = 1 ] && echo " (по умолчанию)")${NC}"
    echo -e "  ${BOLD}[2]${NC} Стандартное ${DIM}— ${ENGINE_SERVICE_STANDARD}$([ "$_def" = 2 ] && echo " (сейчас)")${NC}"
    echo -e "  ${DIM}Сменить можно позже: главное меню → Движок → Имя службы.${NC}"
    local _nc; _nc=$(_fix_read_choice "выбор" "$_def" "${_FIX_ANS_ENGINE_NAMING-}")
    if [ "$_nc" = "2" ]; then
        ENGINE_SERVICE_NAMING="standard"
    else
        [ "${ENGINE_SERVICE_NAMING:-}" = "random" ] && [ -n "${ENGINE_SERVICE_NAME:-}" ] \
            || ENGINE_SERVICE_NAME=$(binengine_random_name)
        ENGINE_SERVICE_NAMING="random"
    fi
    binengine_apply_names
    log_success "Служба движка: ${ENGINE_SERVICE}"
}

# Чем менеджер будет держать движок. По умолчанию бинарник: он экономит время
# установки и память, сам Docker тогда не ставится вовсе. Docker — вторым.
# mtdd движком Manager: канал сборки, рекламный тег (по желанию), имя службы.
installer_pick_mtdd() {
    ENGINE_KIND="mtdd"
    ENGINE_BACKEND="binary"
    mtdd_mgr_names; local _old_svc="$MTDD_MGR_SERVICE"
    _INSTALLER_MTDD_CHANNEL=$(mtdd_pick_channel) || return 1
    log_success "Движок: mtdd (${_INSTALLER_MTDD_CHANNEL}) из релизов ${MTDD_REPO}"
    echo ""
    echo -e "  ${BOLD}Рекламный тег${NC}"
    echo -e "  ${DIM}32 hex от @MTProxybot (/newproxy). Enter — без тега: прокси работает без спонсорского канала.${NC}"
    local _t
    while true; do
        read_line _t "  ${BOLD}Тег${AD_TAG:+ [${AD_TAG}]}:${NC} "
        _t="${_t:-${AD_TAG:-}}"
        [ -z "$_t" ] && break
        [[ "$_t" =~ ^[0-9a-fA-F]{32}$ ]] && [ "$_t" != "00000000000000000000000000000000" ] && break
        log_error "Нужны 32 шестнадцатеричных символа, не из одних нулей (или Enter — без тега)"
    done
    AD_TAG="${_t,,}"
    local _def=1
    [ -f "$SETTINGS_FILE" ] && [ -z "${MTDD_SERVICE_NAME:-}" ] && _def=2
    echo ""
    echo -e "  ${BOLD}Имя службы mtdd${NC}"
    echo -e "  ${BOLD}[1]${NC} Случайное ${DIM}— по списку служб и процессов не видно прокси$([ "$_def" = 1 ] && echo " (по умолчанию)")${NC}"
    echo -e "  ${BOLD}[2]${NC} Стандартное ${DIM}— ${MTDD_MGR_STANDARD}$([ "$_def" = 2 ] && echo " (сейчас)")${NC}"
    if [ "$(read_choice "выбор" "$_def")" = "2" ]; then
        MTDD_SERVICE_NAME=""
    else
        [ -n "${MTDD_SERVICE_NAME:-}" ] || MTDD_SERVICE_NAME=$(binengine_random_name)
    fi
    mtdd_mgr_ctx
    local _b; _b=$(PROXY_MODE=mtproto WEB_ENABLED=false mtdd_mgr_switch_blockers)
    if [ -n "$_b" ]; then
        log_error "Поставить mtdd поверх этой установки нельзя:"
        sed 's/^/    • /' <<< "$_b"
        exit 1
    fi
    mtdd_mgr_drop_old_service "$_old_svc"
    log_success "Служба mtdd: ${MTDD_MGR_SERVICE}"
}

installer_pick_engine_backend() {
    ENGINE_VERSION=""; ENGINE_CUSTOM_URL=""; ENGINE_CUSTOM_SHA256=""
    local _prev_kind="${ENGINE_KIND:-telemt}"
    ENGINE_KIND="telemt"
    local _mtdd_ok=false
    [ -z "$(mtdd_mgr_unsupported_reason)" ] && _mtdd_ok=true
    # Бинарник живёт службой systemd. Без него (Alpine с OpenRC) выбирать не из
    # чего — молча предложить и упасть на запуске было бы хуже.
    if ! command -v systemctl &>/dev/null; then
        ENGINE_BACKEND="docker"
        log_info "Движок: Docker-образ (бинарнику нужен systemd, а его здесь нет)"
        return 0
    fi
    if ! binengine_arch >/dev/null 2>&1; then
        ENGINE_BACKEND="docker"
        log_info "Движок: Docker-образ (под архитектуру $(uname -m) сборок telemt нет)"
        return 0
    fi
    # Переустановка не меняет движок молча: по Enter остаётся прежний.
    local _def=1 _mark1=" (по умолчанию)" _mark2="" _mark4=""
    if [ -f "$SETTINGS_FILE" ] && [ "$_prev_kind" = "mtdd" ] && [ "$_mtdd_ok" = true ]; then
        _def=4; _mark1=""; _mark4=" (сейчас)"
    elif [ -f "$SETTINGS_FILE" ] && [ "${ENGINE_BACKEND:-binary}" = "docker" ]; then
        _def=2; _mark1=""; _mark2=" (сейчас)"
    fi
    echo ""
    draw_header "ДВИЖОК"
    echo ""
    echo -e "  ${BOLD}[1]${NC} Бинарник MTProxyL-Telemt ${DIM}— служба systemd, без Docker${_mark1}${NC}"
    echo -e "  ${BOLD}[2]${NC} Docker-образ ${DIM}— контейнер mtproxyl${_mark2}${NC}"
    echo -e "  ${BOLD}[3]${NC} Свой бинарник telemt по ссылке ${DIM}— тоже служба systemd${NC}"
    [ "$_mtdd_ok" = true ] && \
        echo -e "  ${BOLD}[4]${NC} mtdd ${DIM}— другой движок (ugDeDe/mtdd), служба systemd, MTProto и WEB${_mark4}${NC}"
    echo ""
    echo -e "  ${DIM}Бинарник ставится за секунды и не тянет за собой Docker: на${NC}"
    echo -e "  ${DIM}свежей машине это минус несколько минут и сотни мегабайт.${NC}"
    echo -e "  ${DIM}Управление, конфиг, панель и бот работают одинаково —${NC}"
    echo -e "  ${DIM}меняется только то, чем запущен движок. Сменить можно позже:${NC}"
    echo -e "  ${DIM}главное меню → Движок.${NC}"
    echo ""
    local _ec; _ec=$(_fix_read_choice "выбор" "$_def" "${_FIX_ANS_ENGINE-}")
    if [ "$_ec" = "4" ] && [ "$_mtdd_ok" = true ]; then
        installer_pick_mtdd
        return 0
    elif [ "$_ec" = "3" ]; then
        ENGINE_BACKEND="binary"
        echo ""
        echo -e "  ${DIM}Ссылка https на бинарник telemt или архив .tar.gz с ним, например:${NC}"
        echo -e "  ${DIM}https://github.com/telemt/telemt/releases/download/3.5.13/telemt-x86_64-linux-musl.tar.gz${NC}"
        local _cu _cs
        while true; do
            read_line _cu "  ${BOLD}Ссылка:${NC} "
            _binengine_url_valid "$_cu" && break
            log_error "Нужна ссылка https://…"
        done
        read_line _cs "  ${BOLD}sha256 [Enter — без проверки]:${NC} "
        [ -z "$_cs" ] || [[ "$_cs" =~ ^[0-9a-fA-F]{64}$ ]] || { log_warn "sha256 не похож на хеш — проверка по нему пропущена"; _cs=""; }
        ENGINE_CUSTOM_URL="$_cu"; ENGINE_CUSTOM_SHA256="${_cs,,}"
        log_success "Движок: свой бинарник telemt"
        installer_pick_service_name
        return 0
    elif [ "$_ec" = "2" ]; then
        ENGINE_BACKEND="docker"
        log_success "Движок: Docker-образ"
    else
        ENGINE_BACKEND="binary"
        log_success "Движок: бинарник MTProxyL-Telemt"
    fi

    [ "$ENGINE_BACKEND" = "binary" ] || return 0
    installer_pick_service_name

    echo ""
    echo -e "  ${BOLD}Версия telemt${NC}"
    echo -en "  ${DIM}Взять последнюю? [Y/n]:${NC} "
    local _lv; _fix_read _lv "${_FIX_ANS_ENGINE_VERSION-}"
    if [[ "$_lv" =~ ^[nN] ]]; then
        _telemt_pick_version
        ENGINE_VERSION="${_TELEMT_PICKED_VERSION}"
    fi
    [ -n "$ENGINE_VERSION" ] && log_info "Версия движка: ${ENGINE_VERSION}" \
        || log_info "Версия движка: последняя"
}

# Автозапуск. У бинарного движка он свой — служба движка стартует
# сам; оболочка mtproxyl.service тогда лишняя и вдобавок опасна: её ExecStart
# дёргал бы systemctl restart на юнит, который systemd поднимает в этот же миг.
install_autostart_unit() {
    command -v systemctl &>/dev/null || return 0

    if [ "${ENGINE_BACKEND:-binary}" = "binary" ] || mtdd_mgr_active; then
        if [ -f /etc/systemd/system/mtproxyl.service ]; then
            systemctl disable --now mtproxyl.service &>/dev/null || true
            rm -f /etc/systemd/system/mtproxyl.service
        fi
        systemctl daemon-reload 2>/dev/null || true
        if mtdd_mgr_active; then
            # Юнита ещё может не быть: его пишет и включает первый запуск.
            mtdd_mgr_names
            systemctl enable "$MTDD_MGR_SERVICE" &>/dev/null || true
            log_success "Автозапуск: ${MTDD_MGR_SERVICE}.service"
        else
            binengine_resolve_naming
            systemctl enable "$ENGINE_SERVICE" &>/dev/null || true
            log_success "Автозапуск: ${ENGINE_SERVICE}.service"
        fi
        # Панель читает журнал движка по имени юнита, и права ей выписаны под
        # прежний носитель — иначе логи в ней просто молчат.
        panel_grant_engine_journal 2>/dev/null || true
        return 0
    fi
    rm -f "/etc/sudoers.d/${PANEL_SERVICE}-engine"

    cat > /etc/systemd/system/mtproxyl.service << 'SVC_EOF'
[Unit]
Description=MTProxyL Telegram Proxy
After=network-online.target docker.service
Wants=network-online.target
Requires=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/mtproxyl start
ExecStop=/usr/local/bin/mtproxyl stop

[Install]
WantedBy=multi-user.target
SVC_EOF
    systemctl daemon-reload 2>/dev/null || true
    systemctl enable mtproxyl.service 2>/dev/null
    log_success "Автозапуск включён"
}

# Телеграм-бот при первой установке. По умолчанию «нет»: для него нужен
# заведённый у BotFather токен, а он есть не у всех и не сразу.
offer_tgbot_install() {
    tgbot_installed 2>/dev/null && return 0
    echo ""
    echo -e "  ${DIM}────────────────────────────────────────${NC}"
    echo ""
    echo -e "  ${BRIGHT_CYAN}${BOLD}Телеграм-бот${NC}"
    echo ""
    echo -e "  ${DIM}Управление прокси кнопками в Telegram: пользователи, ссылки${NC}"
    echo -e "  ${DIM}с QR-кодами, трафик, доступность из России и уведомления,${NC}"
    echo -e "  ${DIM}когда прокси упал или его перестали видеть из РФ.${NC}"
    echo ""
    echo -e "  ${DIM}Понадобится токен от @BotFather. Поставить можно и позже:${NC}"
    echo -e "  ${DIM}главное меню → Телеграм бот.${NC}"
    echo ""
    local _yn; read_line _yn "  ${BOLD}Установить телеграм-бота? [y/N]:${NC} "
    [[ "$_yn" =~ ^[yYдД] ]] || { log_info "Пропускаем — поставите когда понадобится"; return 0; }
    tgbot_install
}

# Установка и запуск Zapret2 внутри мастера первичной настройки.
_wizard_install_zapret2() {
    if ! zapret2_download_bundle; then
        log_error "Не удалось скачать zapret2 — можно установить позже: меню NFT → [2]"
        return 1
    fi
    if zapret2_range_in_use "${ZAPRET2_QNUM}"; then
        local _new_q
        _new_q=$(zapret2_find_free_range)
        if [ -n "$_new_q" ]; then
            log_warn "NFQUEUE ${ZAPRET2_QNUM} занята — используем ${_new_q}"
            ZAPRET2_QNUM="$_new_q"
            save_nft_settings
        else
            log_error "Не удалось найти свободную NFQUEUE в диапазоне 201..299"
        fi
    fi

    nft_limiter_yield
    zapret2_autoconfigure_scope
    zapret2_write_conf
    zapret2_write_lua
    zapret2_write_service
    zapret2_apply_nft
    systemctl enable "$ZAPRET2_SERVICE" 2>/dev/null || true
    systemctl start "$ZAPRET2_SERVICE" 2>/dev/null || true
    sleep 1
    if systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null; then
        ZAPRET2_APPLIED="true"
        ZAPRET2_SERVICE_ENABLED="true"
        save_nft_settings
        log_success "Zapret2 MTProto fix ${ZAPRET2_PROFILE} установлен и запущен"
        zapret2_check_wscale "false"
        return 0
    fi
    log_error "zapret2 не запустился"
    journalctl -u "$ZAPRET2_SERVICE" -n 5 --no-pager 2>/dev/null || true
    return 1
}

# Выбор действия при превышении и применение правил выбранного NFT-лимитера.
_wizard_finalize_nft_limiter() {
    if [ "$NFT_MODE" = "smart_dec2026" ] || [ "$NFT_MODE" = "smart" ]; then
        echo ""
        echo -e "  ${BOLD}Действие для non-iOS устройств (Android / Desktop):${NC}"
        echo ""
        echo -e "    ${GREEN}[1]${NC} ${BOLD}icmp-host-unreachable${NC} ${DIM}(рекомендуется)${NC}"
        echo -e "         ${DIM}Мгновенное переключение Telegram, медиа без задержек.${NC}"
        echo -e "    ${CYAN}[2]${NC} reject (tcp reset)"
        echo -e "    ${YELLOW}[3]${NC} drop  ${DIM}(не рекомендуется)${NC}"
        echo ""
        echo -en "  Выбор [1]: "
        local _action_choice; _fix_read _action_choice "${_FIX_ANS_OTHER_ACTION-}"
        local _chosen_action="icmp-host-unreachable"
        case "${_action_choice:-1}" in
            2) _chosen_action="reject" ;;
            3) _chosen_action="drop" ;;
            *) _chosen_action="icmp-host-unreachable" ;;
        esac
        if [ "$NFT_MODE" = "smart_dec2026" ]; then
            NFT_DEC2026_ACTION="$_chosen_action"
            log_success "Action: ${NFT_DEC2026_ACTION}"
        else
            NFT_OTHER_ACTION="$_chosen_action"
            log_success "Other Action: ${NFT_OTHER_ACTION}"
        fi
        save_nft_settings
    fi

    # Без привязки к IP: правило для всех адресов сервера. Выбраны адреса
    # прокси — только для них. Изменить — в настройках NFT.
    if [ -n "${SERVER_IPS:-}" ]; then
        NFT_SERVER_IP="server"
        log_info "Правило NFT — для адресов прокси: $(server_ips | paste -sd, - | sed 's/,/, /g')"
    else
        NFT_SERVER_IP=""
        log_info "Правило NFT — для всех IP сервера (привязка к IP — в настройках NFT)"
    fi

    save_nft_settings
    apply_nft_rules || log_warn "Не удалось применить NFT правила"
    install_nft_service || log_warn "Не удалось установить службу NFT"
}

# ── Общий блок фиксов (NFT/Zapret2/MEKO) — manager и reanimator ──
run_fix_arsenal_wizard() {
    load_nft_settings 2>/dev/null || true

    # При установке с WEB Proxy предлагаем по умолчанию Smart Limiter December 2026 или Zapret2 v5.
    if [ "${PROXY_MODE:-mtproto}" != "mtproto" ]; then
        echo ""
        echo -e "  ${DIM}────────────────────────────────────────${NC}"
        echo ""
        echo -e "  ${BRIGHT_GREEN}${BOLD}Защита и лимитер для WEB Proxy${NC}"
        echo ""
        echo -e "  ${DIM}Оба варианта безопасны для WEB Proxy и iOS:${NC}"
        echo -e "    ${BRIGHT_GREEN}[1]${NC} ${BOLD}★ Smart Limiter December 2026${NC} ${DIM}(по умолчанию — чистый nftables, нулевая нагрузка)${NC}"
        echo -e "    ${BRIGHT_CYAN}[2]${NC} ${BOLD}Zapret2 v5${NC} ${DIM}(безопасный лимитер + фрагментация ServerHello)${NC}"
        echo -e "    ${DIM}[0]${NC} Не применять"
        echo ""

        local _web_fix_choice=""
        if [ "${_FIX_ANS_ZAPRET2_SET:-false}" = "true" ] && [[ ! "${_FIX_ANS_ZAPRET2:-}" =~ ^[nN] ]]; then
            _web_fix_choice="2"
        elif [ "${_FIX_ANS_LIMITER_SET:-false}" = "true" ]; then
            case "${_FIX_ANS_LIMITER:-}" in
                0) _web_fix_choice="0" ;;
                2) _web_fix_choice="classic" ;;
                3) _web_fix_choice="smart" ;;
                *) _web_fix_choice="1" ;;
            esac
        elif [ "${_FIX_ANS_ZAPRET2_SET:-false}" = "true" ] && [[ "${_FIX_ANS_ZAPRET2:-}" =~ ^[nN] ]]; then
            _web_fix_choice="0"
        else
            echo -en "  ${BOLD}Выбор [1 по умолчанию]:${NC} "
            _fix_read _web_fix_choice "1"
        fi

        case "${_web_fix_choice:-1}" in
            2)
                [ -z "${_IA_ZAPRET2_PROFILE:-}" ] && ZAPRET2_PROFILE="v5"
                save_nft_settings
                _wizard_install_zapret2 || true
                ;;
            0)
                log_info "Лимитер / Zapret2 не применён. Можно включить позже: меню NFT"
                ;;
            classic)
                apply_nft_preset classic
                _wizard_finalize_nft_limiter
                ;;
            smart)
                apply_nft_preset smart
                _wizard_finalize_nft_limiter
                ;;
            *)
                apply_nft_preset smart_dec2026
                _wizard_finalize_nft_limiter
                ;;
        esac

        run_meko_optimization_wizard
        return 0
    fi

    # Обычная установка MTProto: Zapret2 v3 или Smart Limiter December 2026
    echo ""
    echo -e "  ${DIM}────────────────────────────────────────${NC}"
    echo ""
    echo -e "  ${BRIGHT_CYAN}${BOLD}Zapret2 MTProto fix ${ZAPRET2_PROFILE}${NC}"
    echo ""
    if [ "$ZAPRET2_PROFILE" = v3 ] && [ "$ZAPRET2_V3_CHOP" != 0 ]; then
        case "$ZAPRET2_IOS" in
            exclude|split) echo -e "  ${DIM}Для распознанных iOS включена только фрагментация ответа.${NC}" ;;
        esac
    fi
    echo -e "  ${DIM}Серверная обработка MTProto прокси на уровне TCP-пакетов.${NC}"
    echo -e "  ${DIM}Метод: disorder + badsum + TCP window control.${NC}"
    echo -e "  ${DIM}Работает на сервере — клиент ничего не устанавливает.${NC}"
    echo -e "  ${DIM}При установке заменяет SYN limiter.${NC}"
    echo ""
    echo -en "  ${BOLD}Установить Zapret2 MTProto fix ${ZAPRET2_PROFILE}? [Y/n]:${NC} "
    local _yn_zapret2; _fix_read _yn_zapret2 "${_FIX_ANS_ZAPRET2-}"
    local _zapret2_installed="false"
    if [[ ! "$_yn_zapret2" =~ ^[nN] ]]; then
        _wizard_install_zapret2 && _zapret2_installed="true"
    else
        log_info "Zapret2 fix не установлен. Можно установить позже: меню NFT → [2]"
    fi

    # NFT SYN limiter (только если zapret2 не установлен)
    if [ "$_zapret2_installed" != "true" ]; then
        echo ""
        echo -e "  ${BOLD}NFT SYN Limiter${NC}"
        echo -e "  ${DIM}Ограничение входящих SYN-пакетов клиента.${NC}"
        echo ""
        echo -e "  ${DIM}Режимы:${NC}"
        echo -e "    ${BRIGHT_GREEN}[1]${NC} ${BOLD}★ Smart Limiter December 2026${NC} ${DIM}(по умолчанию — 6-set state machine в nftables)${NC}"
        echo -e "    ${RED}[2]${NC} Classic — 1/sec burst 1"
        echo -e "    ${DIM}[3] Smart By-MEKO (устаревший — iOS/Android + REJECT)${NC}"
        echo -e "    ${DIM}[0] Не применять${NC}"
        echo ""
        echo -en "  ${BOLD}Применить NFT limiter? [1 по умолчанию]:${NC} "
        local _nft_choice; _fix_read _nft_choice "${_FIX_ANS_LIMITER-}"

        local _nft_applied="true"
        case "$_nft_choice" in
            2) apply_nft_preset classic ;;
            3) apply_nft_preset smart ;;
            0) _nft_applied="false"; log_info "NFT limiter не применён" ;;
            *) apply_nft_preset smart_dec2026 ;;
        esac

        if [ "$_nft_applied" = "true" ]; then
            _wizard_finalize_nft_limiter
        fi
    fi

    run_meko_optimization_wizard
}

run_meko_optimization_wizard() {
    echo ""
    echo -e "  ${BOLD}Базовая сетевая оптимизация${NC}"
    echo -e "  ${DIM}TCP keepalive 45s, BBR, расширенные очереди.${NC}"
    echo -e "  ${DIM}Текущие значения ядра будут сохранены для отката.${NC}"
    echo ""
    echo -en "  ${BOLD}Применить базовую сетевую оптимизацию? [Y/n]:${NC} "
    local _meko_choice; _fix_read _meko_choice "${_FIX_ANS_MEKO-}"
    if [[ ! "$_meko_choice" =~ ^[nN] ]]; then
        load_nft_settings 2>/dev/null || true
        meko_opt_apply || log_warn "Не удалось применить базовую сетевую оптимизацию"
    fi
}

show_install_summary() {
    echo ""
    local server_ip; server_ip=$(get_public_ip)

    echo -e "  ${BRIGHT_GREEN}${BOLD}УСТАНОВКА ЗАВЕРШЕНА${NC}"
    echo ""
    echo -e "  ${BOLD}Сервер:${NC} ${server_ip:-?}"
    echo -e "  ${BOLD}Режим:${NC}  $(proxy_transport_mode_title)"
    if mtproto_is_enabled; then
        echo -e "  ${BOLD}MTProto:${NC} ${PROXY_PORT}, SNI ${PROXY_DOMAIN}"
    fi
    web_is_enabled && echo -e "  ${BOLD}WEB:${NC}    https://$(web_domain 2>/dev/null)"
    if mtdd_mgr_active; then
        echo -e "  ${BOLD}Движок:${NC} $(engine_title), служба ${MTDD_MGR_SERVICE}"
    else
        echo -e "  ${BOLD}Движок:${NC} telemt (Rust), $(engine_backend_title)"
    fi
    echo ""

    if [ -n "$server_ip" ]; then
        echo -e "  ${BOLD}ССЫЛКИ${NC}"
        echo ""
        local i
        for i in "${!SECRETS_LABELS[@]}"; do
            [ "${SECRETS_ENABLED[$i]}" = "true" ] || continue
            echo -e "  ${BRIGHT_GREEN}${SECRETS_LABELS[$i]}:${NC}"
            local _kind _fs _dom
            while mtproto_is_enabled && IFS='|' read -r _kind _fs _dom; do
                [ -n "$_fs" ] || continue
                echo -e "  ${DIM}$(link_kind_title "$_kind" "$_dom"):${NC} ${CYAN}tg://proxy?server=${server_ip}&port=${PROXY_PORT}&secret=${_fs}${NC}"
            done <<< "$(build_link_secrets "${SECRETS_KEYS[$i]}")"
            if web_is_enabled; then
                local _wl; _wl=$(web_link_for_secret "${SECRETS_KEYS[$i]}" 2>/dev/null)
                [ -n "$_wl" ] && echo -e "  ${DIM}WEB:${NC} ${CYAN}${_wl}${NC}"
            fi
            echo ""
        done
    fi

    echo -e "  ${BOLD}КОМАНДЫ${NC}"
    echo -e "  ${GREEN}mtproxyl${NC}              Меню управления"
    echo -e "  ${GREEN}mtproxyl status${NC}       Статус"
    echo -e "  ${GREEN}mtproxyl secret add${NC}   Добавить пользователя"
    echo -e "  ${GREEN}mtproxyl help${NC}         Справка"
    echo ""
    if ! web_is_enabled; then
        echo -e "  ${YELLOW}Фаервол: откройте TCP порт ${PROXY_PORT}${NC}"
    elif web_is_only_mode; then
        echo -e "  ${YELLOW}Фаервол: откройте TCP 80 и 443${NC}"
    else
        echo -e "  ${YELLOW}Фаервол: откройте TCP ${PROXY_PORT}, 80 и 443${NC}"
    fi
    echo ""
}

uninstall() {
    clear_screen
    echo ""
    echo -e "  ${BRIGHT_RED}${BOLD}УДАЛЕНИЕ MTPROXYL${NC}"
    echo ""
    echo -e "  ${YELLOW}Будет удалено:${NC}"
    if [ "${MTPROXYL_MODE:-manager}" = "manager" ]; then
        if engine_is_binary; then
            echo -e "  ${DIM}- Движок MTProxyL-Telemt: бинарник и служба${NC}"
        else
            echo -e "  ${DIM}- Контейнер и Docker-образ MTProxyL${NC}"
        fi
    fi
    echo -e "  ${DIM}- Конфигурация и секреты${NC}"
    echo -e "  ${DIM}- Systemd-сервисы MTProxyL${NC}"
    echo -e "  ${DIM}- NFT правила и iOS фиксы${NC}"
    echo -e "  ${DIM}- Selfmask и PQ nginx (если установлены)${NC}"
    echo -e "  ${DIM}- /usr/local/bin/mtproxyl${NC}"
    if panel_installed 2>/dev/null; then
        echo -e "  ${DIM}- Веб-панель MTProxyL-Panel (спросим отдельно)${NC}"
    fi
    if tgbot_installed 2>/dev/null; then
        echo -e "  ${DIM}- Телеграм-бот${NC}"
    fi
    echo ""
    echo -e "  ${GREEN}НЕ будет удалено:${NC}"
    echo -e "  ${DIM}- Docker (сам движок)${NC}"
    echo -e "  ${DIM}- Оригинальный telemt, если он стоит отдельно${NC}"
    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        echo -e "  ${DIM}- Обнаруженная цель (контейнер/процесс/конфиг telemt) — она не наша${NC}"
    fi
    echo -e "  ${DIM}- Другие Docker-образы и контейнеры${NC}"
    echo -e "  ${DIM}- Глобальный Docker build cache${NC}"
    echo ""

    local confirm; read_line confirm "  ${BOLD}Введите 'yes' для подтверждения:${NC} "
    [ "$confirm" != "yes" ] && { log_info "Отменено"; return; }

    # Экспорт секретов
    local export_choice; read_line export_choice "  ${BOLD}Сохранить секреты перед удалением? [y/N]:${NC} "
    if [[ "$export_choice" =~ ^[yY] ]]; then
        local export_file="${HOME}/mtproxyl-secrets-backup.txt"
        if [ -f "$SECRETS_FILE" ]; then
            cp "$SECRETS_FILE" "$export_file" 2>/dev/null || true
            chmod 600 "$export_file" 2>/dev/null || true
            log_success "Секреты сохранены: ${export_file}"
        else
            log_warn "Файл секретов не найден — нечего сохранять"
        fi
    fi

    # Сначала останавливаем обновления и снимаем tc. Если это не удалось,
    # оставляем конфиг и состояние на месте для безопасного повторного удаления.
    shaping_uninstall || return 1
    mtdd_net_disable || return 1

    # Веб-панель спрашиваем первой: если её оставить, нужно снять права sudo —
    # они разрешают запуск файла, который сейчас исчезнет.
    if panel_installed 2>/dev/null; then
        echo ""
        echo -e "  ${BOLD}Установлена веб-панель MTProxyL-Panel${NC}"
        echo -e "  ${DIM}Без MTProxyL она останется работать как обычная панель telemt,${NC}"
        echo -e "  ${DIM}но разделы режима, Selfmask и лимитера в ней перестанут работать.${NC}"
        local _panel_yn; read_line _panel_yn "  ${BOLD}Удалить панель тоже? [Y/n]:${NC} "
        if [[ ! "$_panel_yn" =~ ^[nN] ]]; then
            panel_uninstall --no-confirm || log_warn "Не удалось удалить панель — проверьте вручную"
        fi
        # Панель могла остаться и после «удалить»: у panel_uninstall своё
        # подтверждение, а установщик панели мог не скачаться. В любом случае,
        # если она на месте — снимаем права sudo на исчезающий скрипт.
        if panel_installed 2>/dev/null; then
            log_info "Панель осталась — отключаем интеграцию с MTProxyL"
            _panel_detach_mtproxyl
        fi
    fi

    # Телеграм-бот: без MTProxyL он бесполезен — все его команды идут в скрипт,
    # который сейчас исчезнет.
    if tgbot_installed 2>/dev/null; then
        echo ""
        log_info "Удаляем телеграм-бота: без MTProxyL ему нечем управлять"
        systemctl disable --now "$TGBOT_SERVICE" &>/dev/null
        rm -f "/etc/systemd/system/${TGBOT_SERVICE}" "$TGBOT_SUDOERS"
        systemctl daemon-reload 2>/dev/null
        rm -rf "$TGBOT_DIR"
        userdel "$TGBOT_USER" 2>/dev/null || true
        log_success "Телеграм-бот удалён"
    fi

    # Selfmask и PQ nginx
    if [ "${SELFMASK_ENABLED:-false}" = "true" ] || [ -d "${SELFMASK_PQ_PREFIX:-/opt/mtproxyl-nginx}" ]; then
        echo ""
        echo -e "  ${BOLD}Обнаружен Selfmask / PQ nginx${NC}"
        echo -en "  ${BOLD}Удалить PQ nginx и отключить selfmask? [Y/n]:${NC} "
        local _sm_yn
        read_line _sm_yn
        if [[ ! "$_sm_yn" =~ ^[nN] ]]; then
            log_info "Удаление selfmask и PQ nginx..."
            _selfmask_cleanup_for_uninstall 2>/dev/null || true
            log_success "Selfmask и PQ nginx удалены"
        else
            log_info "PQ nginx оставлен без изменений"
        fi
    fi

    # NFT очистка
    log_info "Удаление NFT правил..."
    load_nft_settings 2>/dev/null || true
    nft_full_cleanup 2>/dev/null || true

    # Systemd сервисы
    log_info "Удаление сервисов..."
    systemctl stop mtproxyl.service >/dev/null 2>&1 || true
    systemctl disable mtproxyl.service >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/mtproxyl.service
    remove_ip_history_timer >/dev/null 2>&1 || true
    remove_availability_timer >/dev/null 2>&1 || true
    remove_dc_watch_timer >/dev/null 2>&1 || true
    if _warp_has_artifacts; then
        handle_warp_command remove || { log_error "WARP занят или не удалён. Повторите удаление после завершения операции"; return 1; }
    fi
    if [ -d "$(_donor_dir)" ] || [ -f "$(_donor_awg_conf)" ]; then
        donor_load
        [ "${DONOR_ENGINE_ROUTED:-}" = "target" ] && _donor_drop_target >/dev/null 2>&1
        [ -n "${DONOR_REMOTE_IFACE:-}" ] && \
            log_info "Туннель на доноре ${DONOR_HOST} (${DONOR_REMOTE_IFACE}) остаётся — уберите его там сами"
        donor_purge_local
    fi
    if [ -d "$(_awg_dir)" ] || [ -f "$(_awg_sys_conf)" ]; then
        awg_purge
    fi
    systemctl daemon-reload >/dev/null 2>&1 || true

    # Гео-блокировка
    log_info "Удаление гео-блокировки..."
    geoblock_remove_service >/dev/null 2>&1 || true
    geoblock_remove_all >/dev/null 2>&1 || true

    # mtdd движка Manager — и когда он сейчас стоит, и когда остался после
    # возврата на telemt.
    [ "${MTPROXYL_MODE:-manager}" = "manager" ] && mtdd_mgr_purge
    if [ "${MTPROXYL_MODE:-manager}" = "manager" ] && engine_is_binary; then
        log_info "Удаление движка MTProxyL-Telemt..."
        binengine_purge
    elif [ "${MTPROXYL_MODE:-manager}" = "manager" ]; then
        # Docker контейнер
        log_info "Удаление контейнера..."
        docker stop "$CONTAINER_NAME" >/dev/null 2>&1 || true
        docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true

        # Docker образы — только MTProxyL
        log_info "Удаление образов MTProxyL..."
        docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null \
            | grep "^${DOCKER_IMAGE_BASE}:" \
            | while IFS= read -r _img; do
                docker rmi "$_img" >/dev/null 2>&1 || true
            done || true

        docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null \
            | grep "^${REGISTRY_IMAGE}:" \
            | while IFS= read -r _img; do
                docker rmi "$_img" >/dev/null 2>&1 || true
            done || true
    else
        log_info "Reanimator-режим: обнаруженная цель (${DETECTED_MODE:-unknown}) не трогается"
    fi

    # Файлы
    log_info "Удаление файлов..."
    rm -rf "$INSTALL_DIR"
    rm -f /usr/local/bin/mtproxyl
    # Алиас 'mtproxyl → sudo mtproxyl' от установщика. Строки в ~/.bashrc
    # пользователей не трогаем — они безобидны (алиас на несуществующую
    # команду) и лезть в чужие dotfiles при удалении не стоит.
    rm -f /etc/profile.d/mtproxyl.sh

    # Параметры ядра, которые ставили фиксы. В отличие от алиаса это не
    # безобидный остаток: удалённый MTProxyL продолжал бы менять поведение
    # TCP на каждой загрузке. Значения вернутся к дефолтам ядра.
    rm -f /etc/sysctl.d/99-mtproxyl-zapret2.conf \
          /etc/sysctl.d/99-mtproxyl-wscale.conf \
          /etc/sysctl.d/99-mtproxyl-keepalive.conf \
          /etc/sysctl.d/99-mtproxyl-meko-opt.conf

    echo ""
    log_success "MTProxyL полностью удалён"
    echo ""
}
