#!/bin/bash
# MTProxyL — установка и управление веб-панелью MTProxyL-Panel.
# Тонкая обёртка: логика установки живёт в установщике самой панели.

PANEL_SERVICE="mtproxyl-panel"
PANEL_BINARY="/usr/local/bin/mtproxyl-panel"
PANEL_CONFIG_DIR="/etc/mtproxyl-panel"
PANEL_INSTALLER_URL="${GITHUB_RAW}/mtproxyl-panel/install.sh"

panel_installed() {
    [ -x "$PANEL_BINARY" ]
}

# Запуск бинарника панели под непривилегированным пользователем службы.
_panel_run_as_user() {
    local _u
    _u=$(_panel_system_user 2>/dev/null || echo "mtproxyl-panel")
    if [ "$(id -u)" -eq 0 ] && id "$_u" &>/dev/null; then
        if command -v runuser &>/dev/null; then
            runuser -u "$_u" -- "$@"
            return $?
        elif command -v sudo &>/dev/null; then
            sudo -u "$_u" -- "$@"
            return $?
        fi
    fi
    "$@"
}

# Безопасная запись config.toml панели без следования символическим ссылкам.
_panel_cfg_safe_write() {
    local _src="$1" _cfg="$2"
    if [ -L "$PANEL_CONFIG_DIR" ] || [ -L "$_cfg" ]; then
        log_error "Отказ: конфиг панели является символической ссылкой (${_cfg})"
        return 1
    fi
    local _u; _u=$(_panel_system_user 2>/dev/null || echo "mtproxyl-panel")
    chmod 600 "$_src" || return 1
    chown -h "${_u}:${_u}" "$_src" 2>/dev/null || true
    mv -fT "$_src" "$_cfg"
}

panel_version() {
    panel_installed || return 1
    # Подкоманда, не флаг: панель печатает "mtproxyl-panel <версия>".
    _panel_run_as_user "$PANEL_BINARY" version 2>/dev/null | awk '{print $2}'
}

panel_status_line() {
    if ! panel_installed; then
        echo -e "${DIM}не установлена${NC}"
        return
    fi
    local _ver; _ver=$(panel_version)
    # Префикс "v" только для номерных версий: "vsource-dev" выглядит опечаткой.
    local _vs=""
    if [ -n "$_ver" ]; then
        case "$_ver" in
            [0-9]*) _vs=" (v${_ver})" ;;
            *)      _vs=" (${_ver})" ;;
        esac
    fi
    if systemctl is-active "$PANEL_SERVICE" &>/dev/null; then
        echo -e "${GREEN}работает${NC}${_vs}"
    elif ! systemctl is-enabled "$PANEL_SERVICE" &>/dev/null; then
        # Выключена намеренно — это не то же самое, что «упала»: снятая с
        # автозапуска служба не поднимется и после перезагрузки.
        echo -e "${DIM}выключена${NC}${_vs}"
    else
        echo -e "${YELLOW}установлена, не запущена${NC}${_vs}"
    fi
}

# Включена ли панель в автозапуск. Отдельно от is-active: остановленная
# вручную служба вернётся после перезагрузки, а снятая с автозапуска — нет.
panel_autostart_on() {
    systemctl is-enabled "$PANEL_SERVICE" &>/dev/null
}

# Имя, на которое выписан сертификат панели — по другому адресу браузер её
# не откроет. Берём SAN, а не CN: у самоподписанного CN «MTProxyL-Panel».
# localhost отбрасываем, он есть в каждом таком сертификате.
_panel_cert_domain() {
    local _cfg="${PANEL_CONFIG_DIR}/config.toml"
    local _cert
    _cert=$(grep -oE '^[[:space:]]*cert_file[[:space:]]*=[[:space:]]*"[^"]+"' "$_cfg" 2>/dev/null \
        | head -1 | sed 's/.*"\([^"]*\)".*/\1/')
    [ -n "$_cert" ] && [ -r "$_cert" ] || return 1
    command -v openssl &>/dev/null || return 1

    local _dom
    _dom=$(openssl x509 -in "$_cert" -noout -text 2>/dev/null \
        | grep -oE 'DNS:[^,[:space:]]+' | cut -d: -f2 | grep -vFx 'localhost' | head -1)
    [ -n "$_dom" ] || return 1
    echo "$_dom"
}

# Адрес, по которому панель отвечает. Приоритет: acme_domain, затем имя из
# её сертификата, затем реальный внешний адрес. get_public_ip не годится —
# она отдаёт CUSTOM_IP, адрес для tg://-ссылок, к панели отношения не имеющий.
panel_listen_addr() {
    local _cfg="${PANEL_CONFIG_DIR}/config.toml"
    [ -f "$_cfg" ] || return 1
    local _listen
    _listen=$(grep -oE '^[[:space:]]*listen[[:space:]]*=[[:space:]]*"[^"]+"' "$_cfg" 2>/dev/null \
        | head -1 | sed 's/.*"\([^"]*\)".*/\1/')
    [ -n "$_listen" ] || return 1

    local _host="${_listen%:*}" _port="${_listen##*:}"
    local _acme_domain
    # Привязка к петле — самый конкретный ответ, какой вообще бывает: панель
    # отвечает только по этому адресу. Домен из сертификата тут подставлять
    # нельзя, даже если сертификат есть: снаружи по этому имени панели нет.
    case "$_host" in
        "127.0.0.1"|"localhost"|"::1"|"[::1]")
            echo "$_listen"
            return 0
            ;;
    esac

    _acme_domain=$(grep -oE '^[[:space:]]*acme_domain[[:space:]]*=[[:space:]]*"[^"]+"' "$_cfg" 2>/dev/null \
        | head -1 | sed 's/.*"\([^"]*\)".*/\1/')
    if [ -n "$_acme_domain" ]; then
        echo "${_acme_domain}:${_port}"
        return 0
    fi

    local _cert_domain; _cert_domain=$(_panel_cert_domain 2>/dev/null)
    if [ -n "$_cert_domain" ]; then
        echo "${_cert_domain}:${_port}"
        return 0
    fi

    case "$_host" in
        ""|"0.0.0.0"|"::"|"[::]")
            # CUSTOM_IP="" — иначе вернётся домен прокси вместо адреса сервера.
            local _ip; _ip=$(CUSTOM_IP="" get_public_ip 2>/dev/null)
            [ -n "$_ip" ] || _ip=$(hostname -I 2>/dev/null | awk '{print $1}')
            [ -n "$_ip" ] || _ip="<адрес-сервера>"
            # IPv6 без скобок склеивается с портом в нерабочую ссылку.
            case "$_ip" in *:*:*) _ip="[${_ip}]" ;; esac
            echo "${_ip}:${_port}"
            ;;
        *) echo "$_listen" ;;
    esac
}

# Схема, по которой панель отвечает: она умеет HTTPS с самоподписанным
# сертификатом, Let's Encrypt и своим сертификатом. Подсказывать http, когда
# слушается https, — значит отправить пользователя по нерабочей ссылке.
panel_scheme() {
    local _cfg="${PANEL_CONFIG_DIR}/config.toml"
    [ -f "$_cfg" ] || { echo "http"; return 0; }
    if grep -qE '^[[:space:]]*(cert_file|acme_domain)[[:space:]]*=' "$_cfg" 2>/dev/null; then
        echo "https"
    else
        echo "http"
    fi
}

# Внешние URL отличаются от listen, когда TLS завершает nginx Selfmask/WEB,
# а сама панель доступна только локально по общему base_path.
_panel_common_path_valid() {
    [[ "${1:-}" =~ ^/[A-Za-z0-9_-]{1,64}$ ]]
}

# Строки «frontend|URL». Один и тот же путь публикуется на каждом активном
# управляемом frontend, поэтому выводы не должны терять второй адрес.
panel_common_public_urls() {
    [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ] || return 0
    _panel_common_path_valid "${PANEL_SELFMASK_PATH:-}" || return 0

    if web_is_enabled && web_uses_managed_nginx; then
        local _web_port _web_suffix=""
        _web_port=$(web_public_port)
        [ "$_web_port" = 443 ] || _web_suffix=":${_web_port}"
        printf 'WEB|https://%s%s%s/\n' "$(web_domain)" "$_web_suffix" "$PANEL_SELFMASK_PATH"
    fi
    if [ "${SELFMASK_ENABLED:-false}" = "true" ] && [ -n "${SELFMASK_DOMAIN:-}" ]; then
        local _port="${PROXY_PORT:-443}" _suffix=""
        [ "$_port" = "443" ] || _suffix=":${_port}"
        printf 'Selfmask|https://%s%s%s/\n' "$SELFMASK_DOMAIN" "$_suffix" "$PANEL_SELFMASK_PATH"
    fi
}

panel_public_url() {
    local _kind _url
    while IFS='|' read -r _kind _url; do
        [ -n "$_url" ] || continue
        printf '%s\n' "$_url"
        return 0
    done <<< "$(panel_common_public_urls)"

    local _addr; _addr=$(panel_listen_addr) || return 1
    printf '%s://%s\n' "$(panel_scheme)" "$_addr"
}

_panel_log_public_urls() {
    local _rows _kind _url
    _rows=$(panel_common_public_urls)
    if [ -n "$_rows" ]; then
        while IFS='|' read -r _kind _url; do
            [ -n "$_url" ] && log_info "Адрес ${_kind}: ${_url}"
        done <<< "$_rows"
        return 0
    fi
    _url=$(panel_public_url 2>/dev/null)
    [ -n "$_url" ] && log_info "Адрес: ${_url}"
}

_panel_print_public_urls() {
    local _rows _kind _url
    _rows=$(panel_common_public_urls)
    if [ -n "$_rows" ]; then
        while IFS='|' read -r _kind _url; do
            [ -n "$_url" ] && echo -e "  ${BOLD}Адрес ${_kind}:${NC} ${_url}"
        done <<< "$_rows"
        return 0
    fi
    _url=$(panel_public_url 2>/dev/null)
    [ -n "$_url" ] && echo -e "  ${BOLD}Адрес:${NC}     ${_url}"
}

panel_install() {
    check_root || return 1

    # --update: то же самое, но без вопроса «ставить поверх?» — при обновлении
    # ответ на него заранее известен.
    local _mode="${1:-}"
    if panel_installed; then
        log_info "Панель уже установлена: $(panel_status_line)"
        if [ "$_mode" != "--update" ]; then
            echo ""
            local _yn; read_line _yn "  ${BOLD}Запустить установщик повторно (обновление/перенастройка)? [y/N]:${NC} "
            [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }
        fi
    elif [ "$_mode" = "--update" ]; then
        log_info "Панель ещё не установлена — ставим с нуля"
    fi

    if [ "${MTPROXYL_MODE:-manager}" = "manager" ] && ! _own_install_exists; then
        log_warn "Свой telemt ещё не установлен"
        log_info "Панели нужен работающий движок с доступным API — сначала выполните установку"
        return 1
    fi

    echo ""
    if engine_is_mtdd; then
        log_info "Цель — mtdd: его API другой, поэтому панель работает с ним через MTProxyL"
        log_info "Адрес API telemt установщик не спросит; разделов, которых у mtdd нет"
        log_info "(Телеметрия, Безопасность, Апстримы, Конфигурация), панель не покажет"
        log_info "Установщик спросит логин и пароль администратора"
    else
        log_info "Установщик панели спросит адрес API telemt, логин и пароль администратора"
        log_info "Интеграция с MTProxyL будет предложена автоматически"
    fi

    # В режиме реаниматора цель чужая, и её API может слушать не на порту по
    # умолчанию — подсказываем найденный, чтобы не подбирать вручную.
    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ] && ! _target_is_mtdd; then
        local _api_port; _api_port=$(_get_telemt_api_port 2>/dev/null)
        if [ -n "$_api_port" ]; then
            # У цели в bridge-сети адрес не 127.0.0.1: панели нужен тот же
            # адрес, по которому ходим мы сами.
            local _api_host; _api_host=$(_telemt_api_host 2>/dev/null || echo "127.0.0.1")
            log_info "API обнаруженной цели: http://${_api_host}:${_api_port}"
            if [ "$_api_host" != "127.0.0.1" ]; then
                log_warn "Это адрес контейнера — он меняется при пересоздании цели"
                log_info "Устойчивее опубликовать порт: -p 127.0.0.1:${_api_port}:${_api_port}"
            fi
            if ! _telemt_api_enabled 2>/dev/null; then
                log_warn "API цели сейчас недоступен: $(_telemt_api_unavailable_reason 2>/dev/null)"
                log_warn "Без работающего API панель не сможет показывать данные"
                _telemt_api_bridge_hint 2>/dev/null || true
            fi
        else
            log_warn "Не удалось определить порт API цели — уточните его в конфиге цели"
        fi
    fi
    echo ""

    # Установщик интерактивный, поэтому запускаем его с терминалом, а не
    # через пайп: curl | sh лишил бы его stdin и все ответы ушли бы в никуда.
    local _tmp; _tmp=$(_mktemp) || return 1
    if ! curl -fsSL "$PANEL_INSTALLER_URL" -o "$_tmp"; then
        log_error "Не удалось скачать установщик панели"
        log_info "URL: ${PANEL_INSTALLER_URL}"
        return 1
    fi
    chmod +x "$_tmp"

    # На не-main ветке релиз собран с main и правок этой ветки не содержит:
    # ставить его — обманчиво «успешная» установка не того кода.
    if [ "$GITHUB_BRANCH" != "main" ]; then
        log_info "CLI установлен из ветки ${GITHUB_BRANCH} — собираем панель из тех же исходников"
        log_info "(релиз панели собран с main и может не содержать правок этой ветки)"
        _panel_report_build_toolchain
        log_info "Нужен git; сборка занимает несколько минут"

        sh "$_tmp" install "--from-source=${GITHUB_BRANCH}" \
            || { log_error "Сборка из исходников не удалась (причина выше)"; return 1; }
        _panel_install_report
        return 0
    fi

    # main: обычная установка из релиза.
    if sh "$_tmp" install; then
        _panel_install_report
        return 0
    fi

    # Установщик уже объяснил причину своим сообщением. Самая частая — релиза
    # панели ещё нет; в этом случае можно собрать её прямо из ветки.
    echo ""
    log_warn "Установка из релиза не удалась (причина выше)"
    echo ""
    log_info "Панель можно собрать из исходников ветки ${GITHUB_BRANCH}"
    _panel_report_build_toolchain
    log_info "Нужен git; сборка занимает несколько минут"
    local _yn; read_line _yn "  ${BOLD}Собрать из исходников? [y/N]:${NC} "
    [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 1; }

    sh "$_tmp" install "--from-source=${GITHUB_BRANCH}" \
        || { log_error "Сборка из исходников не удалась (причина выше)"; return 1; }
    _panel_install_report
}

# Права sudo у панели — список разрешённых подкоманд. Новая версия панели
# зовёт команды, которых в старом списке нет, поэтому список надо перевыпускать
# при каждом обновлении — и MTProxyL, и самой панели.
panel_grant() {
    # Обновлятор до 1.8.28 включительно вызывает panel_grant без пути к архиву.
    local _stage_root=""
    if [ -n "${_RELEASE_STAGE:-}" ]; then
        _stage_root=$(_release_root) || return 1
    fi
    _panel_grant "$_stage_root"
}

_panel_grant() {
    check_root || return 1
    panel_installed || { log_error "Панель не установлена"; return 1; }

    local _installer _tmp="" _rc=0
    if [ -n "${1:-}" ] && [ -f "$1/mtproxyl-panel/install.sh" ]; then
        _installer="$1/mtproxyl-panel/install.sh"
    else
        log_info "Скачиваем установщик панели для обновления прав sudo (до 15 секунд)..."
        _tmp=$(_mktemp) || return 1
        curl -fsSL --connect-timeout 5 --max-time 15 "$PANEL_INSTALLER_URL" -o "$_tmp" || {
            _rc=$?
            rm -f "$_tmp"
            log_error "Не удалось скачать установщик панели (curl $_rc): $PANEL_INSTALLER_URL"
            return 1
        }
        _installer="$_tmp"
    fi
    sh "$_installer" grant || _rc=$?
    [ -z "$_tmp" ] || rm -f "$_tmp"
    if [ "$_rc" -ne 0 ]; then
        log_error "Установщик панели не смог выдать права sudo (код $_rc)"
        return 1
    fi
    panel_grant_engine_journal
}

# Чем будет собираться панель из исходников. С движком-бинарником Docker на
# сервере может не быть вовсе — тогда нужен тулчейн, и сказать об этом надо
# до запуска сборки, а не после её падения.
_panel_report_build_toolchain() {
    if command -v docker &>/dev/null && docker info &>/dev/null 2>&1; then
        log_info "Сборка пойдёт в Docker — тулчейн на сервере не останется"
        return 0
    fi
    log_warn "Docker недоступен: понадобятся Go 1.25+ и Node.js 20+ на сервере"
    if engine_is_binary; then
        log_info "Движок работает бинарником, поэтому Docker здесь не ставился"
        log_info "Либо поставьте Go и Node.js, либо Docker — только ради сборки панели"
    fi
}

_panel_install_report() {
    # Установщик может вложенно включить маршрут Selfmask и сохранить новые
    # значения отдельным процессом — перечитываем их перед адресом и проверкой.
    [ -f "${SETTINGS_FILE:-}" ] && load_settings
    echo ""
    if panel_installed; then
        log_success "Панель установлена"
        _panel_log_public_urls
    fi
    if [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ] &&
       { [ "${SELFMASK_ENABLED:-false}" = "true" ] || { web_is_enabled && web_uses_managed_nginx; }; }; then
        panel_selfmask_enable || \
            log_warn "Общий маршрут панели не обновлён — повторите: mtproxyl panel selfmask on"
    fi
    _panel_offer_cert_after_install
}

# Стоит ли в конфиге панели самоподписанный сертификат.
_panel_config_self_signed() {
    grep -qE '^[[:space:]]*self_signed[[:space:]]*=[[:space:]]*true' \
        "${PANEL_CONFIG_DIR}/config.toml" 2>/dev/null
}

# Домен, который назвали при установке. Установщик кладёт его в
# self_signed_hosts, когда поднимает панель на временном сертификате в
# ожидании выпуска: acme_domain там не годится, панель заняла бы порт 80.
_panel_requested_domain() {
    grep -oE '^[[:space:]]*self_signed_hosts[[:space:]]*=.*' \
        "${PANEL_CONFIG_DIR}/config.toml" 2>/dev/null \
        | head -1 | grep -oE '"[^"]+"' | head -1 | tr -d '"'
}

# Собственный ACME панели требует порт 80 — и при старте, и при каждом
# продлении. Установщик этого не умеет: занятый порт он может только назвать.
# Здесь тот же выпуск, что и пунктом [8] меню, — он умеет и отдать проверку
# заглушке Selfmask, и освободить порт на несколько секунд.
_panel_offer_cert_after_install() {
    panel_installed || return 0
    local _cfg="${PANEL_CONFIG_DIR}/config.toml"
    [ -f "$_cfg" ] || return 0
    # Отвечать некому — не начинаем выпуск сам собой: при переезде A-запись
    # ещё смотрит на старый сервер, и certbot только зря сходит к Let's Encrypt.
    if [ "${MTPROXYL_NONINTERACTIVE:-false}" = "true" ] || [ ! -t 0 ]; then
        _panel_config_self_signed && \
            log_info "Сертификат: панель на самоподписанном, выпустить — mtproxyl panel cert <домен>"
        return 0
    fi

    local _domain _reason=""
    if grep -qE '^[[:space:]]*acme_domain[[:space:]]*=' "$_cfg" 2>/dev/null; then
        _panel_port80_busy || return 0
        _domain=$(panel_cert_domain 2>/dev/null)
        _reason="панель выпускает сертификат сама, но порт 80 занят"
    elif _panel_config_self_signed; then
        # Только если домен назвали при установке: сам по себе самоподписанный
        # сертификат — законный выбор, и звать в Let's Encrypt тут незачем.
        _domain=$(_panel_requested_domain)
        _reason="панель работает на самоподписанном сертификате"
    else
        return 0
    fi
    [ -n "$_domain" ] && validate_domain "$_domain" || return 0
    # Let's Encrypt не выдаёт сертификаты на голый IP, а панель по IP —
    # обычный и осознанный выбор: предлагать тут нечего.
    validate_ip_literal "$_domain" && return 0

    echo ""
    log_warn "Сертификат для ${_domain} не выпущен: ${_reason}"
    local _holders; _holders=$(_panel_port80_holders)
    if _panel_selfmask_serves_acme "$_domain"; then
        log_info "Проверку домена отдаст nginx Selfmask — останавливать ничего не придётся"
    elif [ -n "$_holders" ]; then
        log_info "Порт 80 держит: ${_holders} — на время выпуска остановим и вернём обратно"
    elif _panel_port80_busy; then
        log_error "Порт 80 занят посторонним процессом — освободите его и повторите"
        log_info "После этого: mtproxyl panel cert ${_domain}"
        return 0
    fi

    echo ""
    local _yn; read_line _yn "  ${BOLD}Выпустить сертификат Let's Encrypt сейчас? [Y/n]:${NC} "
    if [[ "$_yn" =~ ^[nN] ]]; then
        log_info "Позже: mtproxyl panel cert ${_domain} (меню панели → [8])"
        return 0
    fi
    panel_issue_cert "$_domain" || \
        log_info "Повторить: mtproxyl panel cert ${_domain}"
}

# panel_uninstall [--no-confirm] — флаг пропускает вопрос «продолжить»,
# когда согласие уже получено вызывающим.
panel_uninstall() {
    check_root || return 1
    panel_installed || { log_info "Панель не установлена"; return 0; }

    if [ "${1:-}" != "--no-confirm" ]; then
        echo ""
        log_warn "Панель, служба и права sudo будут удалены"
        local _yn; read_line _yn "  ${BOLD}Продолжить? [Y/n]:${NC} "
        [[ "$_yn" =~ ^[nN] ]] && { log_info "Отменено"; return 0; }
    fi

    # Сначала убрать proxy location и вернуть прежний listen/base_path.
    # Иначе после удаления останется публичный маршрут в nginx с ответом 502.
    if [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ]; then
        panel_selfmask_disable || {
            log_error "Доступ через Selfmask снять не удалось — удаление отменено"
            return 1
        }
    fi

    # Конфиг хранит логин, хеш пароля и настройки. Если его оставить, повторная
    # установка пропустит мастер и пароль останется прежним — спрашиваем явно.
    echo ""
    echo -e "  ${DIM}Конфиг ${PANEL_CONFIG_DIR}/config.toml хранит логин и пароль.${NC}"
    echo -e "  ${DIM}Если оставить, при новой установке мастер будет пропущен${NC}"
    echo -e "  ${DIM}и пароль останется прежним.${NC}"
    local _purge; read_line _purge "  ${BOLD}Удалить конфиг и данные тоже? [Y/n]:${NC} "
    local _cmd="purge"
    [[ "$_purge" =~ ^[nN] ]] && _cmd="uninstall"

    local _tmp; _tmp=$(_mktemp) || return 1
    if curl -fsSL "$PANEL_INSTALLER_URL" -o "$_tmp"; then
        chmod +x "$_tmp"
        sh "$_tmp" "$_cmd" || log_warn "Установщик вернул ошибку при удалении"
    else
        log_warn "Установщик недоступен, удаляем вручную"
        systemctl disable --now "$PANEL_SERVICE" &>/dev/null || true
        rm -f "$PANEL_BINARY" "/etc/systemd/system/${PANEL_SERVICE}.service"
        rm -f "/etc/sudoers.d/${PANEL_SERVICE}" "/etc/sudoers.d/${PANEL_SERVICE}-mtproxyl" \
              "/etc/sudoers.d/${PANEL_SERVICE}-engine" "/etc/sudoers.d/${PANEL_SERVICE}-quiet"
        rm -f /usr/lib/mtproxyl-panel/{exec,logs.allow,cli.allow,engine.allow}
        systemctl daemon-reload &>/dev/null || true
    fi
    log_success "Панель удалена"
}

# Права панели на журнал бинарного движка. Установщик панели прописывает их
# сам, но движок можно сменить и после установки панели — тогда логи движка
# в ней замолкают, пока не появится это правило.
panel_grant_engine_journal() {
    panel_installed 2>/dev/null || return 0
    command -v systemctl &>/dev/null || return 0
    local _user; _user=$(_panel_system_user)
    [ -n "$_user" ] || return 0
    local _sc _jc _svc="$ENGINE_SERVICE"
    # Движок Manager — mtdd: журнал и перезапуск его службы.
    mtdd_mgr_active 2>/dev/null && _svc="$MTDD_MGR_SERVICE"
    _sc=$(command -v systemctl); _jc=$(command -v journalctl)
    [ -n "$_sc" ] && [ -n "$_jc" ] || return 0

    [[ "$_svc" =~ ^[a-zA-Z0-9_@.][a-zA-Z0-9_@.-]*$ ]] || return 1
    local _f="/etc/sudoers.d/${PANEL_SERVICE}-engine"
    local _tmp; _tmp=$(_mktemp) || return 1
    cat > "$_tmp" <<SUDO_EOF
# MTProxyL: журнал движка ${_svc}.service для веб-панели
${_user} ALL=(root) NOPASSWD: ${_sc} restart ${_svc}
${_user} ALL=(root) NOPASSWD: ${_sc} start ${_svc}
${_user} ALL=(root) NOPASSWD: ${_jc} -u ${_svc} -n * --no-pager -o short-iso
${_user} ALL=(root) NOPASSWD: ${_jc} -u ${_svc} -n * --since * --no-pager -o short-iso
${_user} ALL=(root) NOPASSWD: ${_jc} -u ${_svc} -f --no-pager -o short-iso
${_user} ALL=(root) NOPASSWD: ${_jc} -u ${_svc} -f --since * --no-pager -o short-iso
SUDO_EOF
    local _policy=/usr/lib/mtproxyl-panel _rules=""
    if [ -x "$_policy/exec" ] && visudo -V 2>&1 | grep -q 'visudo-rs'; then
        _rules=$(_mktemp "$_policy") || return 1
        awk -v cmd="$_jc" '$4 == cmd {sub(/^.*NOPASSWD: /,""); print}' "$_tmp" >"$_rules" || return 1
        sed -i '/NOPASSWD: .*\*/d' "$_tmp" || return 1
    fi
    if command -v visudo &>/dev/null && ! visudo -cf "$_tmp" >/dev/null 2>&1; then
        log_warn "Правило sudo для журнала движка отклонено visudo — пропускаем"
        rm -f "$_tmp"
        [ -z "$_rules" ] || rm -f "$_rules"
        return 1
    fi
    if [ -n "$_rules" ]; then
        mv -f "$_rules" "$_policy/engine.allow" || return 1
    fi
    install -m 0440 "$_tmp" "$_f" && rm -f "$_tmp" \
        && log_success "Панель получила доступ к журналу ${_svc}"
}

# Панель ходит к движку по [telemt] url из своего конфига и читает его при
# старте. Перезапуск отложен и вынесен из её cgroup: команду могла вызвать
# сама панель, и мгновенный restart оборвал бы ответ ей.
panel_sync_api_port() {
    local _port="$1" _cfg="${PANEL_CONFIG_DIR}/config.toml" _url _new _tmp
    panel_installed 2>/dev/null && [ -f "$_cfg" ] || return 0
    _url=$(awk '
        /^[[:space:]]*\[/ { insect = ($0 ~ /^[[:space:]]*\[telemt\]/) }
        insect && /^[[:space:]]*url[[:space:]]*=/ { sub(/^[^=]*=[[:space:]]*"/, ""); sub(/".*$/, ""); print; exit }
    ' "$_cfg")
    [ -n "$_url" ] || return 0
    _new=$(printf '%s' "${_url%/}" | sed -E "s#^([a-z]+://[^/]*):[0-9]+#\\1:${_port}#; t; s#^([a-z]+://[^/:]+)#\\1:${_port}#")
    [ "$_new" != "$_url" ] || return 0
    _panel_telemt_cfg_set url "$_new" || return 1
    _panel_restart_later
    log_success "Панель переключена на ${_new} и перезапустится через несколько секунд"
}

# Тот же заголовок, что требует движок, — в [telemt] auth_header панели.
panel_sync_api_auth() {
    local _v="$1" _cfg="${PANEL_CONFIG_DIR}/config.toml" _cur
    panel_installed 2>/dev/null && [ -f "$_cfg" ] || return 0
    _cur=$(awk '
        /^[[:space:]]*\[/ { insect = ($0 ~ /^[[:space:]]*\[telemt\]/) }
        insect && /^[[:space:]]*auth_header[[:space:]]*=/ { sub(/^[^=]*=[[:space:]]*"/, ""); sub(/"[[:space:]]*$/, ""); print; exit }
    ' "$_cfg")
    [ "$_cur" != "$_v" ] || return 0
    _panel_telemt_cfg_set auth_header "$_v" || return 1
    _panel_restart_later
    log_success "Панель получила новый заголовок и перезапустится через несколько секунд"
}

# Ключ секции [telemt] конфига панели; пустое значение удаляет строку. Правим
# на месте: файл принадлежит пользователю панели.
_panel_telemt_cfg_set() {
    local _key="$1" _val="$2" _cfg="${PANEL_CONFIG_DIR}/config.toml" _tmp
    _tmp=$(_mktemp "$PANEL_CONFIG_DIR") || return 1
    awk -v k="$_key" -v v="$_val" '
        function put() { if (v != "") print k " = \"" v "\""; done = 1 }
        /^[[:space:]]*\[/ {
            if (insect && !done) put()
            insect = ($0 ~ /^[[:space:]]*\[telemt\]/)
        }
        insect && !done && $0 ~ ("^[[:space:]]*" k "[[:space:]]*=") { put(); next }
        { print }
        END { if (insect && !done) put() }
    ' "$_cfg" > "$_tmp" && _panel_cfg_safe_write "$_tmp" "$_cfg"
    rm -f "$_tmp"
}

# Отложенно и вне cgroup панели: команду могла вызвать сама панель.
_panel_restart_later() {
    if ! systemd-run --quiet --on-active=3 --unit="mtproxyl-panel-reload-$$-${RANDOM}" \
            systemctl restart "$PANEL_SERVICE" &>/dev/null; then
        systemctl restart "$PANEL_SERVICE" &>/dev/null || true
    fi
}

# Пользователь, от которого работает панель: в юните он и записан.
_panel_system_user() {
    local _u
    _u=$(systemctl show "$PANEL_SERVICE" -p User --value 2>/dev/null)
    [ -n "$_u" ] && { echo "$_u"; return 0; }
    grep -oE '^[[:space:]]*User=.*' "/etc/systemd/system/${PANEL_SERVICE}.service" 2>/dev/null \
        | head -1 | cut -d= -f2- | tr -d ' '
}

# Отключить интеграцию с MTProxyL, не удаляя панель. Нужно при удалении
# MTProxyL: иначе остаётся sudoers на путь, которого больше нет, и он
# сработает, если путь появится снова.
_panel_detach_mtproxyl() {
    if [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ]; then
        panel_selfmask_disable || \
            log_warn "Не удалось восстановить прямой адрес панели перед отключением MTProxyL"
    fi

    rm -f "/etc/sudoers.d/${PANEL_SERVICE}-mtproxyl" "/etc/sudoers.d/${PANEL_SERVICE}-engine"
    rm -f /usr/lib/mtproxyl-panel/{cli.allow,engine.allow}

    local _cfg="${PANEL_CONFIG_DIR}/config.toml"
    if [ -f "$_cfg" ]; then
        # Правим на месте: файл принадлежит пользователю панели, и mv из
        # временного каталога сменил бы владельца — панель перестала бы его
        # читать и не поднялась после перезапуска.
        local _tmp; _tmp=$(_mktemp "$PANEL_CONFIG_DIR") || return 1
        if awk '
            /^[[:space:]]*\[/ { insect = ($0 ~ /^[[:space:]]*\[mtproxyl\]/) }
            insect && /^[[:space:]]*enabled[[:space:]]*=/ { print "enabled = false"; next }
            { print }
        ' "$_cfg" > "$_tmp"; then
            _panel_cfg_safe_write "$_tmp" "$_cfg" || true
        fi
        rm -f "$_tmp"
    fi

    systemctl restart "$PANEL_SERVICE" &>/dev/null || true
    log_success "Интеграция отключена, права sudo сняты"
    log_info "Панель продолжит работать как обычная панель telemt"
}

# Смена пароля администратора: установщик пропускает мастер при готовом
# конфиге, иначе пароль было бы не поменять.
_panel_restart_action() {
    [ "${_CH_STAGING:-}" = 1 ] && return 0
    local _defer="${1:-false}"
    if [ "$_defer" = "true" ]; then
        nohup bash -c "sleep 1; systemctl restart '${PANEL_SERVICE}' &>/dev/null || true" </dev/null >/dev/null 2>&1 &
        return 0
    fi
    systemctl restart "$PANEL_SERVICE" &>/dev/null
}

_panel_auth_value() {
    local _key="$1" _cfg="${PANEL_CONFIG_DIR}/config.toml"
    awk -v wanted="$_key" '
        { line = $0; sub(/\r$/, "", line) }
        line ~ /^[[:space:]]*#/ { next }
        line ~ /^[[:space:]]*\[/ { insect = (line ~ /^[[:space:]]*\[auth\][[:space:]]*(#.*)?$/); next }
        !insect { next }
        {
            eq = index(line, "="); if (!eq) next
            name = substr(line, 1, eq - 1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", name)
            if (name != wanted) next
            val = substr(line, eq + 1); sub(/^[[:space:]]+/, "", val)
            q = substr(val, 1, 1); if (q != "\"" && q != "\047") exit
            val = substr(val, 2); c = index(val, q); if (!c) exit
            print substr(val, 1, c - 1); exit
        }
    ' "$_cfg" 2>/dev/null
}

_panel_auth_set() {
    local _key="$1" _val="$2" _cfg="${PANEL_CONFIG_DIR}/config.toml"
    [ -f "$_cfg" ] || { log_error "Конфиг не найден: ${_cfg}"; return 1; }
    local _tmp; _tmp=$(_mktemp "$PANEL_CONFIG_DIR") || return 1
    if ! awk -v k="$_key" -v v="$_val" '
        /^[[:space:]]*\[/ { insect = ($0 ~ /^[[:space:]]*\[auth\][[:space:]]*(#.*)?$/) }
        insect && $0 ~ ("^[[:space:]]*" k "[[:space:]]*=") && !done {
            print k " = \"" v "\""
            done = 1; next
        }
        { print }
        END { if (!done) exit 3 }
    ' "$_cfg" > "$_tmp"; then
        rm -f "$_tmp"
        log_error "В секции [auth] конфига нет строки ${_key} — правьте ${_cfg} вручную"
        return 1
    fi
    _panel_cfg_safe_write "$_tmp" "$_cfg" || { rm -f "$_tmp"; return 1; }
}

panel_access_json() {
    panel_installed || { printf '{"installed":false}\n'; return 0; }
    local _listen _port _base _user _sm="false"
    _listen=$(_panel_config_value listen)
    _port="${_listen##*:}"
    [[ "$_port" =~ ^[0-9]+$ ]] || _port=0
    _base=$(_panel_config_value base_path)
    _user=$(_panel_auth_value username)
    [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ] && _sm="true"
    printf '{"installed":true,"guarded":true,"listen":"%s","port":%d,"base_path":"%s","username":"%s","selfmask_enabled":%s}\n' \
        "$(json_escape "$_listen")" "$_port" "$(json_escape "$_base")" "$(json_escape "$_user")" "$_sm"
}

panel_password() {
    check_root || return 1
    panel_installed || { log_error "Панель не установлена"; return 1; }

    local _cfg="${PANEL_CONFIG_DIR}/config.toml" _from_stdin=false _defer=false _arg
    [ -f "$_cfg" ] || { log_error "Конфиг не найден: ${_cfg}"; return 1; }
    for _arg in "$@"; do
        case "$_arg" in
            --stdin) _from_stdin=true ;;
            --defer-restart) _defer=true ;;
        esac
    done

    local _p1="" _p2=""
    if [ "$_from_stdin" = true ]; then
        IFS= read -r _p1 || true
        _p1="${_p1%$'\r'}"
        [ -n "$_p1" ] || { log_error "Пароль не может быть пустым"; return 1; }
    else
        echo ""
        echo -en "  ${BOLD}Новый пароль администратора:${NC} "
        read -rs _p1; echo ""
        [ -n "$_p1" ] || { log_error "Пароль не может быть пустым"; return 1; }
        echo -en "  ${BOLD}Повторите пароль:${NC} "
        read -rs _p2; echo ""
        [ "$_p1" = "$_p2" ] || { log_error "Пароли не совпадают"; return 1; }
    fi

    # Хеш считает сама панель — тем же кодом, что проверяет его при входе.
    local _hash
    _hash=$(printf '%s\n' "$_p1" | _panel_run_as_user "$PANEL_BINARY" hash-password 2>/dev/null) \
        || { log_error "Не удалось вычислить хеш пароля"; return 1; }
    [ -n "$_hash" ] || { log_error "Пустой хеш пароля"; return 1; }

    _panel_auth_set password_hash "$_hash" || return 1
    log_success "Пароль изменён"

    _panel_restart_action "$_defer" \
        && log_info "Панель перезапущена, войдите с новым паролем" \
        || log_warn "Перезапустите панель вручную: mtproxyl panel restart"
}

panel_username() {
    check_root || return 1
    panel_installed || { log_error "Панель не установлена"; return 1; }
    local _user="" _defer=false _arg
    for _arg in "$@"; do
        case "$_arg" in
            --defer-restart) _defer=true ;;
            *) [ -z "$_user" ] && _user="$_arg" ;;
        esac
    done
    local _cur; _cur=$(_panel_auth_value username)
    if [ -z "$_user" ]; then
        echo ""
        read_line _user "  ${BOLD}Новый логин администратора${_cur:+ [${_cur}]}:${NC} "
        [ -n "$_user" ] || { log_info "Отменено"; return 0; }
    fi
    [[ "$_user" =~ ^[A-Za-z0-9._-]{1,64}$ ]] || {
        log_error "Логин: 1–64 символов (латиница, цифры, . _ -)"
        return 1
    }
    if [ "$_user" = "$_cur" ]; then
        log_info "Логин не изменился (${_cur})"
        return 0
    fi
    _panel_auth_set username "$_user" || return 1
    log_success "Логин администратора изменён: ${_user}"
    _panel_restart_action "$_defer" \
        && log_info "Панель перезапущена, войдите с новым логином" \
        || log_warn "Перезапустите панель вручную: mtproxyl panel restart"
}

panel_port() {
    check_root || return 1
    panel_installed || { log_error "Панель не установлена"; return 1; }
    local _port="" _defer=false _arg
    for _arg in "$@"; do
        case "$_arg" in
            --defer-restart) _defer=true ;;
            *) [ -z "$_port" ] && _port="$_arg" ;;
        esac
    done
    local _cur_listen _cur_host _cur_port _cur_base
    _cur_listen=$(_panel_config_value listen)
    _cur_base=$(_panel_config_value base_path)
    [ -n "$_cur_listen" ] || { log_error "Не удалось прочитать listen из ${PANEL_CONFIG_DIR}/config.toml"; return 1; }
    _cur_host="${_cur_listen%:*}"
    _cur_port="${_cur_listen##*:}"
    if [ -z "$_port" ]; then
        echo ""
        read_line _port "  ${BOLD}Новый порт панели [${_cur_port}]:${NC} "
        [ -n "$_port" ] || { log_info "Отменено"; return 0; }
    fi
    [[ "$_port" =~ ^[0-9]+$ ]] && [ "$_port" -ge 1 ] && [ "$_port" -le 65535 ] || {
        log_error "Порт должен быть числом от 1 до 65535"
        return 1
    }
    if [ "$_port" = "$_cur_port" ]; then
        log_info "Порт панели уже ${_port}"
        return 0
    fi
    if ss -Htln 2>/dev/null | awk '{print $4}' | grep -qE "(^|:|])${_port}\$"; then
        log_error "Порт ${_port} уже занят другим процессом"
        return 1
    fi
    local _new_listen="${_cur_host}:${_port}"
    _panel_config_set_access "$_new_listen" "$_cur_base" || {
        log_error "Не удалось обновить listen в ${PANEL_CONFIG_DIR}/config.toml"
        return 1
    }
    chown -h mtproxyl-panel:mtproxyl-panel "${PANEL_CONFIG_DIR}/config.toml" 2>/dev/null || true
    if [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ]; then
        if ! _panel_selfmask_refresh_nginx 2>/dev/null; then
            if [ "${_CH_STAGING:-}" = 1 ]; then
                log_error "Не удалось обновить nginx. Возвращаем прежний порт панели."
                return 1
            fi
            log_warn "Не удалось обновить nginx под новый локальный порт панели"
        fi
    else
        case "$_cur_host" in
            127.0.0.1|localhost|::1|"[::1]") ;;
            *)
                if command -v ufw &>/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
                    ufw allow "${_port}/tcp" comment "mtproxyl-panel" >/dev/null 2>&1 || true
                fi
                ;;
        esac
    fi
    log_success "Порт панели изменён: ${_cur_port} → ${_port} (${_new_listen})"
    _panel_restart_action "$_defer" \
        && log_info "Панель перезапущена" \
        || log_warn "Перезапустите панель вручную: mtproxyl panel restart"
    [ "$_defer" = true ] || _panel_log_public_urls
}

panel_path() {
    check_root || return 1
    panel_installed || { log_error "Панель не установлена"; return 1; }
    local _path="" _defer=false _arg
    for _arg in "$@"; do
        case "$_arg" in
            --defer-restart) _defer=true ;;
            *) [ -z "$_path" ] && _path="$_arg" ;;
        esac
    done
    local _cur_listen _cur_base
    _cur_listen=$(_panel_config_value listen)
    _cur_base=$(_panel_config_value base_path)
    [ -n "$_cur_listen" ] || { log_error "Не удалось прочитать listen из ${PANEL_CONFIG_DIR}/config.toml"; return 1; }
    if [ -z "$_path" ]; then
        echo ""
        echo -e "  ${DIM}Укажите путь (например /panel) или «/» / «-», чтобы вернуть панель в корень.${NC}"
        read_line _path "  ${BOLD}Путь (директория) панели [${_cur_base:-/}]:${NC} "
        [ -n "$_path" ] || { log_info "Отменено"; return 0; }
    fi
    if [ "$_path" = "/" ] || [ "$_path" = "-" ]; then
        _path=""
    else
        case "$_path" in /*) ;; *) _path="/${_path}" ;; esac
        _path="${_path%/}"
        [[ "$_path" =~ ^/[A-Za-z0-9._/-]{1,128}$ ]] && [[ "$_path" != *".."* ]] && [[ "$_path" != *"//"* ]] || {
            log_error "Некорректный путь: используйте латиницу, цифры, / _ . - (например /panel)"
            return 1
        }
    fi
    if [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ]; then
        [ -n "$_path" ] || {
            log_error "При общем пути через Selfmask / WEB панель нельзя разместить в корне (/)"
            return 1
        }
        if [ "$_defer" = true ]; then
            _panel_common_path_valid "$_path" || {
                log_error "Для Selfmask путь: 1–64 латинских букв, цифр, _ или - (один сегмент)"
                return 1
            }
            [ -z "${WEB_BASE_PATH:-}" ] || [ "${_path#/}" != "${WEB_BASE_PATH%%/*}" ] || {
                log_error "Путь ${_path} занят WEB (WEB_BASE_PATH = ${WEB_BASE_PATH})"
                return 1
            }
            PANEL_SELFMASK_PATH="$_path"
            _panel_config_set_access "$_cur_listen" "$_path" || return 1
            chown -h mtproxyl-panel:mtproxyl-panel "${PANEL_CONFIG_DIR}/config.toml" 2>/dev/null || true
            save_settings || return 1
            _panel_selfmask_refresh_nginx || return 1
            log_success "Путь панели изменён: ${_path}"
            _panel_restart_action true
            return 0
        fi
        panel_selfmask_enable "$_path"
        return $?
    fi
    if [ "$_path" = "$_cur_base" ]; then
        log_info "Путь панели не изменился (${_cur_base:-/})"
        return 0
    fi
    _panel_config_set_access "$_cur_listen" "$_path" || {
        log_error "Не удалось обновить base_path в ${PANEL_CONFIG_DIR}/config.toml"
        return 1
    }
    chown -h mtproxyl-panel:mtproxyl-panel "${PANEL_CONFIG_DIR}/config.toml" 2>/dev/null || true
    log_success "Путь панели изменён: ${_cur_base:-/} → ${_path:-/}"
    _panel_restart_action "$_defer" \
        && log_info "Панель перезапущена" \
        || log_warn "Перезапустите панель вручную: mtproxyl panel restart"
    [ "$_defer" = true ] || _panel_log_public_urls
}

panel_restart() {
    check_root || return 1
    panel_installed || { log_error "Панель не установлена"; return 1; }
    systemctl restart "$PANEL_SERVICE" \
        && log_success "Панель перезапущена" \
        || log_error "Не удалось перезапустить панель"
}

# Выключить панель, не удаляя: служба останавливается и снимается с
# автозапуска, всё остальное — бинарник, конфиг, пароль, сертификаты — на
# месте. Удаление для этого слишком грубо: после него панель ставят заново
# и заново настраивают.
panel_disable() {
    check_root || return 1
    panel_installed || { log_error "Панель не установлена"; return 1; }
    if ! systemctl is-active "$PANEL_SERVICE" &>/dev/null && ! panel_autostart_on; then
        log_info "Панель уже выключена"
        return 0
    fi
    systemctl disable --now "$PANEL_SERVICE" &>/dev/null || {
        log_error "Не удалось выключить панель"
        return 1
    }
    log_success "Панель выключена: служба остановлена и снята с автозапуска"
    log_info "Файлы и настройки остались — включить обратно: mtproxyl panel enable"
}

panel_enable() {
    check_root || return 1
    panel_installed || { log_error "Панель не установлена"; return 1; }
    systemctl enable --now "$PANEL_SERVICE" &>/dev/null || {
        log_error "Не удалось включить панель — журнал: journalctl -u ${PANEL_SERVICE} -n 50"
        return 1
    }
    log_success "Панель включена"
    _panel_log_public_urls
}

panel_show_status() {
    echo ""
    draw_header "MTPROXYL-PANEL"
    echo ""
    echo -e "  ${BOLD}Состояние:${NC} $(panel_status_line)"
    if panel_installed; then
        _panel_print_public_urls
        if [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ]; then
            echo -e "  ${BOLD}Путь панели:${NC} ${PANEL_SELFMASK_PATH}"
        fi
        echo -e "  ${BOLD}Бинарник:${NC}  ${PANEL_BINARY}"
        echo -e "  ${BOLD}Конфиг:${NC}    ${PANEL_CONFIG_DIR}/config.toml"
        echo -e "  ${BOLD}Логи:${NC}      journalctl -u ${PANEL_SERVICE} -f"
    else
        echo ""
        echo -e "  ${DIM}Установка: mtproxyl panel install${NC}"
    fi
    echo ""
}

# ── Let's Encrypt для панели ─────────────────────────────────────────────────
# Своё ACME панели нужен свободный порт 80, а с Selfmask он занят постоянно.
# Здесь выпускает certbot, панель получает копию файлов: challenge отдаёт
# nginx заглушки из общего webroot либо порт занят ровно на время выпуска.
PANEL_CERT_DIR="/var/lib/mtproxyl-panel/certs"

# Годен ли сертификат: не истекает в ближайший месяц и выписан на этот домен.
_panel_cert_is_valid() {
    local _dir="$1" _domain="$2"
    [ -f "${_dir}/fullchain.pem" ] && [ -f "${_dir}/privkey.pem" ] || return 1
    command -v openssl &>/dev/null || return 1
    openssl x509 -in "${_dir}/fullchain.pem" -noout -checkend 2592000 &>/dev/null || return 1
    openssl x509 -in "${_dir}/fullchain.pem" -noout -text 2>/dev/null \
        | grep -oE 'DNS:[^,[:space:]]+' | cut -d: -f2 | grep -Fxq "$_domain"
}

# Домен, на который панель хочет (или уже имеет) сертификат.
panel_cert_domain() {
    local _cfg="${PANEL_CONFIG_DIR}/config.toml"
    [ -f "$_cfg" ] || return 1
    local _d
    _d=$(grep -oE '^[[:space:]]*acme_domain[[:space:]]*=[[:space:]]*"[^"]+"' "$_cfg" 2>/dev/null \
        | head -1 | sed 's/.*"\([^"]*\)".*/\1/')
    if [ -z "$_d" ] && [ -f "${PANEL_CERT_DIR}/panel.crt" ]; then
        _d=$(openssl x509 -in "${PANEL_CERT_DIR}/panel.crt" -noout -text 2>/dev/null \
            | grep -oE 'DNS:[^,[:space:]]+' | cut -d: -f2 | head -1)
    fi
    [ -n "$_d" ] || return 1
    echo "$_d"
}

# Отдаёт панели копию сертификата и переводит конфиг на файлы. Копия, а не
# путь в /etc/letsencrypt: панель работает под своим пользователем.
_panel_adopt_cert() {
    local _lineage="$1"
    local _cfg="${PANEL_CONFIG_DIR}/config.toml"

    id mtproxyl-panel &>/dev/null || { log_error "Пользователь mtproxyl-panel не найден"; return 1; }
    [ -f "$_cfg" ] || { log_error "Конфиг панели не найден: ${_cfg}"; return 1; }

    mkdir -p "$PANEL_CERT_DIR"
    install -o mtproxyl-panel -g mtproxyl-panel -m 0644 \
        "${_lineage}/fullchain.pem" "${PANEL_CERT_DIR}/panel.crt" || {
        log_error "Не удалось скопировать сертификат для панели"; return 1; }
    install -o mtproxyl-panel -g mtproxyl-panel -m 0600 \
        "${_lineage}/privkey.pem" "${PANEL_CERT_DIR}/panel.key" || {
        log_error "Не удалось скопировать ключ для панели"; return 1; }

    # acme_domain снимаем: с ним панель продолжит занимать порт 80 под свой
    # (теперь не нужный) обработчик challenge. self_signed — тоже: сертификат
    # настоящий, и оставленный флаг врёт про недоверенный сертификат везде,
    # где по нему судят.
    local _tmp; _tmp=$(_mktemp) || return 1
    awk -v certs="$PANEL_CERT_DIR" '
        /^[[:space:]]*acme_domain[[:space:]]*=/       { next }
        /^[[:space:]]*acme_cache_dir[[:space:]]*=/    { next }
        /^[[:space:]]*cert_file[[:space:]]*=/         { next }
        /^[[:space:]]*key_file[[:space:]]*=/          { next }
        /^[[:space:]]*self_signed[[:space:]]*=/       { next }
        /^[[:space:]]*self_signed_hosts[[:space:]]*=/ { next }
        /^\[tls\]/ {
            print
            print "cert_file = \"" certs "/panel.crt\""
            print "key_file = \"" certs "/panel.key\""
            found=1
            next
        }
        { print }
        END { if (!found) exit 3 }
    ' "$_cfg" > "$_tmp" || {
        log_error "В конфиге панели нет секции [tls] — добавьте её и повторите"
        return 1
    }

    _panel_cfg_safe_write "$_tmp" "$_cfg" || { rm -f "$_tmp"; return 1; }
    log_success "Панель переведена на выпущенный сертификат"
    return 0
}

# Умеет ли nginx заглушки отдать HTTP-01 за нас — тогда порт 80 останавливать
# не нужно. Проверяем делом, а не разбором конфига: он бывает старый.
_panel_selfmask_serves_acme() {
    local _domain="$1"
    [ -n "$_domain" ] || return 1
    [ -n "${SELFMASK_SITE_DIR:-}" ] && [ -d "$SELFMASK_SITE_DIR" ] || return 1
    systemctl is-active "$(front_service)" &>/dev/null || return 1
    command -v curl &>/dev/null || return 1

    local _dir="${SELFMASK_SITE_DIR}/.well-known/acme-challenge"
    mkdir -p "$_dir" 2>/dev/null || return 1
    local _token="mtproxyl-probe-$$"
    printf 'ok' > "${_dir}/${_token}" 2>/dev/null || return 1
    chmod 644 "${_dir}/${_token}" 2>/dev/null || true

    local _code
    _code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 \
        -H "Host: ${_domain}" \
        "http://127.0.0.1/.well-known/acme-challenge/${_token}" 2>/dev/null)
    rm -f "${_dir}/${_token}" 2>/dev/null || true
    [ "$_code" = "200" ]
}

# Кто сейчас держит порт 80 — из тех, кого мы вправе трогать.
_panel_port80_holders() {
    local _out=""
    systemctl is-active "$(front_service)" &>/dev/null \
        && _out+="$(front_service) "
    systemctl is-active nginx &>/dev/null && _out+="nginx "
    systemctl is-active apache2 &>/dev/null && _out+="apache2 "
    echo "$_out"
}

_panel_port80_busy() {
    local _listen=""
    if command -v ss &>/dev/null; then
        _listen=$(ss -tln 2>/dev/null)
    elif command -v netstat &>/dev/null; then
        _listen=$(netstat -tln 2>/dev/null)
    else
        return 1
    fi
    printf '%s\n' "$_listen" | awk '{print $4}' | grep -qE '(^|:|])80$'
}

# true, если панель привязана к петле и снаружи её нет.
_panel_listens_locally() {
    local _cfg="${PANEL_CONFIG_DIR}/config.toml"
    [ -f "$_cfg" ] || return 1
    local _listen
    _listen=$(grep -oE '^[[:space:]]*listen[[:space:]]*=[[:space:]]*"[^"]+"' "$_cfg" 2>/dev/null \
        | head -1 | sed 's/.*"\([^"]*\)".*/\1/')
    case "${_listen%:*}" in
        "127.0.0.1"|"localhost"|"::1"|"[::1]") return 0 ;;
    esac
    return 1
}

# Выпуск сертификата Let's Encrypt для панели.
panel_issue_cert() {
    check_root || return 1
    panel_installed || { log_error "Панель не установлена"; return 1; }

    local _domain="${1:-}" _email="${2:-}"

    echo ""
    draw_header "СЕРТИФИКАТ LET'S ENCRYPT ДЛЯ ПАНЕЛИ"
    echo ""

    # У панели на петле снаружи нет ни домена, ни доступа: сертификат было бы
    # некуда применить, а продление — некому использовать.
    if _panel_listens_locally; then
        log_warn "Панель слушает только 127.0.0.1 — снаружи она недоступна"
        log_info "Сертификат такой панели не нужен: до неё ходят через ssh-туннель,"
        log_info "а он шифрует соединение сам. Чтобы открыть панель наружу,"
        log_info "смените listen в ${PANEL_CONFIG_DIR}/config.toml и перезапустите её."
        echo ""
        local _yn_local; read_line _yn_local "  ${BOLD}Всё равно выпустить? [y/N]:${NC} "
        [[ "$_yn_local" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }
    fi

    if [ -z "$_domain" ]; then
        local _suggest; _suggest=$(panel_cert_domain 2>/dev/null)
        read_line _domain "  ${BOLD}Домен панели${_suggest:+ [${_suggest}]}:${NC} "
        [ -n "$_domain" ] || _domain="$_suggest"
    fi
    [ -n "$_domain" ] || { log_error "Домен не задан"; return 1; }
    if ! validate_domain "$_domain"; then
        log_error "Некорректный домен: ${_domain}"
        return 1
    fi
    if validate_ip_literal "$_domain"; then
        log_error "${_domain} — это IP-адрес, а Let's Encrypt на голый IP сертификаты не выдаёт"
        log_info "Нужен домен с A-записью на этот сервер; по IP панель работает на самоподписанном"
        return 1
    fi

    local _lineage="/etc/letsencrypt/live/${_domain}"

    # Сертификат мог уже выпустить selfmask на этот же домен — тогда всё, что
    # нужно, это отдать копию панели.
    if _panel_cert_is_valid "$_lineage" "$_domain"; then
        log_success "Сертификат для ${_domain} уже есть — используем его"
        _panel_adopt_cert "$_lineage" || return 1
        _panel_finish_cert
        return 0
    fi

    if ! command -v certbot &>/dev/null; then
        log_info "Устанавливаем certbot..."
        _wait_apt 2>/dev/null || true
        apt-get update -qq &>/dev/null || true
        apt-get install -y -qq certbot &>/dev/null || {
            log_error "Не удалось установить certbot"
            log_info "Поставьте его вручную (apt install certbot) и повторите"
            return 1
        }
    fi

    if [ -z "$_email" ]; then
        echo -e "  ${DIM}Email нужен только для писем об истечении сертификата.${NC}"
        echo -e "  ${DIM}Можно оставить пустым — выпуск от этого не зависит.${NC}"
        read_line _email "  ${BOLD}Email для Let's Encrypt${SELFMASK_CERT_EMAIL:+ [${SELFMASK_CERT_EMAIL}]}:${NC} "
        [ -n "$_email" ] || _email="${SELFMASK_CERT_EMAIL:-}"
    fi

    # Let's Encrypt регистрирует аккаунт и без адреса; certbot в этом случае
    # требует явного согласия вместо -m.
    local _email_args
    if [ -n "$_email" ]; then
        _email_args="-m $_email"
    else
        _email_args="--register-unsafely-without-email"
        log_info "Email не указан — писем об истечении не будет, продление автоматическое"
    fi

    echo ""
    log_info "Домен: ${_domain}"

    local _rc=1
    if _panel_selfmask_serves_acme "$_domain"; then
        # Ничего останавливать не нужно: заглушка сама отдаёт challenge.
        log_info "Проверку домена отдаёт nginx Selfmask — порт 80 не освобождаем"
        certbot certonly --webroot -w "$SELFMASK_SITE_DIR" \
            -d "$_domain" --non-interactive --agree-tos $_email_args \
            --cert-name "$_domain" && _rc=0
    else
        local _stopped=""
        if _panel_port80_busy; then
            local _holders; _holders=$(_panel_port80_holders)
            if [ -z "$_holders" ]; then
                log_error "Порт 80 занят посторонним процессом — освободите его и повторите"
                return 1
            fi
            echo ""
            log_warn "Порт 80 занят: ${_holders}"
            echo -e "  ${DIM}На время выпуска эти службы будут остановлены и сразу запущены обратно.${NC}"
            echo -e "  ${DIM}Обычно это несколько секунд.${NC}"
            echo ""
            local _yn; read_line _yn "  ${BOLD}Продолжить? [Y/n]:${NC} "
            [[ "$_yn" =~ ^[nN] ]] && { log_info "Отменено"; return 0; }

            local _svc
            for _svc in $_holders; do
                systemctl stop "$_svc" &>/dev/null && _stopped+="${_svc} "
            done
            [ -n "$_stopped" ] && log_info "Временно остановлено: ${_stopped}"
        fi

        certbot certonly --standalone \
            -d "$_domain" --non-interactive --agree-tos $_email_args \
            --cert-name "$_domain" && _rc=0

        # Возвращаем всё на место в любом случае — и после ошибки тоже.
        local _svc
        for _svc in $_stopped; do
            systemctl start "$_svc" &>/dev/null || log_warn "Не удалось запустить обратно: ${_svc}"
        done
        [ -n "$_stopped" ] && log_info "Остановленные службы запущены обратно"
    fi

    if [ "$_rc" -ne 0 ]; then
        log_error "Не удалось выпустить сертификат"
        log_info "Проверьте A-запись домена ${_domain} на этот сервер и доступность порта 80 извне"
        return 1
    fi
    log_success "Сертификат получен"

    _panel_adopt_cert "$_lineage" || return 1
    # Продление тоже должно доехать до панели: хук копирует новые файлы и
    # перезапускает её.
    _selfmask_install_deploy_hook 2>/dev/null || true
    _panel_finish_cert
}

# Перезапуск панели и подсказка по адресу — общий хвост выпуска/принятия.
_panel_finish_cert() {
    if [ "${MTPROXYL_ASSUME_YES:-}" = "1" ]; then
        log_warn "Панель прочитает сертификат после перезапуска:"
        log_info "  sudo systemctl restart ${PANEL_SERVICE}"
        return 0
    fi
    systemctl restart "$PANEL_SERVICE" &>/dev/null \
        && log_success "Панель перезапущена" \
        || log_warn "Перезапустите панель вручную: mtproxyl panel restart"
    _panel_log_public_urls
}

# ── Доступ через домен Selfmask ─────────────────────────────────────────────

_panel_config_value() {
    local _key="$1" _cfg="${PANEL_CONFIG_DIR}/config.toml"
    # TOML допускает и basic strings в двойных кавычках, и literal strings
    # в одинарных. Go-парсер панели принимает оба варианта; CLI должен
    # читать их так же. Нужны только верхнеуровневые listen/base_path, поэтому
    # после первой TOML-секции поиск прекращаем.
    awk -v wanted="$_key" '
        {
            line = $0
            sub(/\r$/, "", line)
        }
        line ~ /^[[:space:]]*#/ { next }
        line ~ /^[[:space:]]*\[/ { exit }
        {
            equals = index(line, "=")
            if (!equals) next

            name = substr(line, 1, equals - 1)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", name)
            if (name != wanted) next

            value = substr(line, equals + 1)
            sub(/^[[:space:]]+/, "", value)
            quote = substr(value, 1, 1)
            if (quote != "\"" && quote != "\047") exit

            value = substr(value, 2)
            closing = index(value, quote)
            if (!closing) exit
            print substr(value, 1, closing - 1)
            exit
        }
    ' "$_cfg" 2>/dev/null
}

# Меняет только два верхнеуровневых параметра, сохраняя владельца, права и
# остальные настройки. Пустой base_path означает удаление строки.
_panel_config_set_access() {
    local _listen="$1" _base_path="$2" _cfg="${PANEL_CONFIG_DIR}/config.toml"
    local _port="${_listen##*:}"
    [[ "$_port" =~ ^[0-9]+$ ]] && [ "$_port" -ge 1 ] && [ "$_port" -le 65535 ] || return 1
    [[ "$_base_path" =~ ^(/[A-Za-z0-9._~/%+:,@=-]*)?$ ]] || return 1
    [ -f "$_cfg" ] && [ ! -L "$_cfg" ] && [ ! -L "$PANEL_CONFIG_DIR" ] || return 1

    local _tmp; _tmp=$(_mktemp "$PANEL_CONFIG_DIR") || return 1
    if ! awk -v listen="$_listen" -v base="$_base_path" '
        !section && /^[[:space:]]*listen[[:space:]]*=/ {
            print "listen = \"" listen "\""; found_listen=1; next
        }
        !section && /^[[:space:]]*base_path[[:space:]]*=/ {
            if (base != "") print "base_path = \"" base "\""
            handled_base=1; next
        }
        !handled_base && /^[[:space:]]*\[/ {
            if (base != "") print "base_path = \"" base "\""
            handled_base=1
        }
        /^[[:space:]]*\[/ { section=1 }
        { print }
        END {
            if (!handled_base && base != "") print "base_path = \"" base "\""
            if (!found_listen) exit 3
        }
    ' "$_cfg" > "$_tmp"; then
        rm -f "$_tmp"
        return 1
    fi

    _panel_cfg_safe_write "$_tmp" "$_cfg" || {
        rm -f "$_tmp"; return 1
    }
}

_panel_selfmask_random_path() {
    command -v openssl &>/dev/null || return 1
    local _token; _token=$(openssl rand -hex 16 2>/dev/null) || return 1
    [ -n "$_token" ] || return 1
    printf '/%s\n' "$_token"
}

_panel_selfmask_read_custom_path() {
    local _target="$1" _value=""
    read_line _value "  ${BOLD}Путь панели${NC} ${DIM}(например /panel):${NC} "
    case "$_value" in /*) ;; *) _value="/${_value}" ;; esac
    if ! _panel_common_path_valid "$_value"; then
        log_error "Путь: 1–64 латинских букв, цифр, _ или -; один сегмент без пробелов"
        return 1
    fi
    printf -v "$_target" '%s' "$_value"
}

# При включении/выключении панели через Selfmask пересобираем конфиг telemt
# с загруженными секретами и маршрутами, чтобы обновить таймауты masking relay.
_panel_selfmask_sync_engine() {
    [ "${MTPROXYL_MODE:-manager}" = "manager" ] || return 0
    [ "${SUPEREXPERT_ENABLED:-false}" != "true" ] || return 0
    [ "${SELFMASK_ENABLED:-false}" = "true" ] || return 0
    type engine_is_mtdd &>/dev/null && engine_is_mtdd && return 0
    type generate_telemt_config &>/dev/null && type engine_config_path &>/dev/null || return 0
    local _cfg _before="" _after=""
    _cfg=$(engine_config_path)
    [ -f "$_cfg" ] || return 0
    _before=$(sha256sum "$_cfg" 2>/dev/null | awk '{print $1}')
    type load_secrets &>/dev/null && load_secrets
    type load_upstreams &>/dev/null && load_upstreams
    generate_telemt_config || { log_warn "Не удалось обновить таймауты маскировки в конфиге движка"; return 0; }
    _after=$(sha256sum "$_cfg" 2>/dev/null | awk '{print $1}')
    if [ "$_before" != "$_after" ] && type restart_target &>/dev/null; then
        restart_target || log_warn "Конфиг движка обновлён — перезапустите прокси: mtproxyl restart"
    fi
    return 0
}

panel_selfmask_enable() {
    check_root || return 1
    panel_installed || { log_error "Панель не установлена"; return 1; }
    { [ "${SELFMASK_ENABLED:-false}" = "true" ] && [ -n "${SELFMASK_DOMAIN:-}" ]; } ||
    { web_is_enabled && web_uses_managed_nginx; } || {
        log_error "Для общего пути включите Selfmask или WEB с nginx MTProxyL"
        return 1
    }
    [ "${NGINX_CUSTOM_ENABLED:-false}" != "true" ] || {
        log_error "Включён пользовательский nginx-конфиг Selfmask"
        log_info "Автоматически добавить безопасный location нельзя: выключите свой конфиг или добавьте proxy location вручную"
        return 1
    }

    local _requested="${1:-}" _path _old_listen _old_base _port _local_listen
    if [ -z "$_requested" ] && [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ]; then
        local _configured_listen _configured_base
        _configured_listen=$(_panel_config_value listen)
        _configured_base=$(_panel_config_value base_path)
        case "${_configured_listen%:*}" in
            127.0.0.1|localhost|::1|"[::1]")
                if [ "$_configured_base" = "${PANEL_SELFMASK_PATH:-}" ]; then
                    _selfmask_configure_nginx || {
                        log_error "Не удалось обновить маршрут панели в nginx"
                        return 1
                    }
                    _panel_selfmask_sync_engine
                    log_success "Общий маршрут панели обновлён"
                    _panel_log_public_urls
                    log_info "Путь панели: ${PANEL_SELFMASK_PATH}"
                    return 0
                fi
                ;;
        esac
        # Конфиг мог быть перенесён или изменён отдельно от settings.conf.
        # Возвращаем сохранённый путь и loopback-привязку, не перезаписывая
        # снимок настроек, сделанный до первого включения.
        _requested="$PANEL_SELFMASK_PATH"
    fi
    _path="$_requested"
    [ -n "$_path" ] || _path=$(_panel_selfmask_random_path) || {
        log_error "Не удалось создать случайный путь"; return 1; }
    case "$_path" in /*) ;; *) _path="/${_path}" ;; esac
    _panel_common_path_valid "$_path" || {
        log_error "Путь должен содержать 1–64 латинских букв, цифр, _ или -"
        return 1
    }
    [ -z "${WEB_BASE_PATH:-}" ] || [ "${_path#/}" != "${WEB_BASE_PATH%%/*}" ] || {
        log_error "Путь ${_path} занят WEB (WEB_BASE_PATH = ${WEB_BASE_PATH}) — выберите другой"
        return 1
    }

    _old_listen=$(_panel_config_value listen)
    _old_base=$(_panel_config_value base_path)
    if [ -z "$_old_listen" ]; then
        log_error "Не удалось прочитать listen из ${PANEL_CONFIG_DIR}/config.toml"
        log_info 'Ожидается строка вида: listen = "0.0.0.0:8080"'
        return 1
    fi
    _port="${_old_listen##*:}"
    [[ "$_port" =~ ^[0-9]+$ ]] && [ "$_port" -ge 1 ] && [ "$_port" -le 65535 ] || {
        log_error "В listen панели указан некорректный порт: ${_old_listen}"
        return 1
    }
    [[ "$_old_base" =~ ^(/[A-Za-z0-9._~/%+:,@=-]*)?$ ]] || {
        log_error "Текущий base_path содержит неподдерживаемые символы — автоматическое переключение отменено"
        return 1
    }
    _local_listen="127.0.0.1:${_port}"

    local _was_enabled="${PANEL_SELFMASK_ENABLED:-false}"
    local _saved_path="${PANEL_SELFMASK_PATH:-}"
    local _saved_prev_listen="${PANEL_SELFMASK_PREV_LISTEN:-}"
    local _saved_prev_base="${PANEL_SELFMASK_PREV_BASE_PATH:-}"
    if [ "$_was_enabled" != "true" ]; then
        PANEL_SELFMASK_PREV_LISTEN="$_old_listen"
        PANEL_SELFMASK_PREV_BASE_PATH="$_old_base"
    fi
    PANEL_SELFMASK_ENABLED="true"
    PANEL_SELFMASK_PATH="$_path"

    if ! _panel_config_set_access "$_local_listen" "$_path" ||
       ! save_settings ||
       ! systemctl restart "$PANEL_SERVICE"; then
        PANEL_SELFMASK_ENABLED="$_was_enabled"
        PANEL_SELFMASK_PATH="$_saved_path"
        PANEL_SELFMASK_PREV_LISTEN="$_saved_prev_listen"
        PANEL_SELFMASK_PREV_BASE_PATH="$_saved_prev_base"
        _panel_config_set_access "$_old_listen" "$_old_base" 2>/dev/null || true
        save_settings 2>/dev/null || true
        systemctl restart "$PANEL_SERVICE" &>/dev/null || true
        log_error "Не удалось перевести панель на локальный backend — прежние настройки возвращены"
        return 1
    fi

    if ! _selfmask_configure_nginx; then
        PANEL_SELFMASK_ENABLED="$_was_enabled"
        PANEL_SELFMASK_PATH="$_saved_path"
        PANEL_SELFMASK_PREV_LISTEN="$_saved_prev_listen"
        PANEL_SELFMASK_PREV_BASE_PATH="$_saved_prev_base"
        _panel_config_set_access "$_old_listen" "$_old_base" 2>/dev/null || true
        save_settings 2>/dev/null || true
        systemctl restart "$PANEL_SERVICE" &>/dev/null || true
        _selfmask_configure_nginx &>/dev/null || true
        log_error "nginx не принял конфигурацию — прежние настройки возвращены"
        return 1
    fi

    _panel_selfmask_sync_engine
    log_success "Панель доступна по общему пути Selfmask / WEB"
    _panel_log_public_urls
    log_info "Путь панели: ${PANEL_SELFMASK_PATH}"
    log_info "Вход: обычные логин и пароль панели"
    log_info "Порт панели снаружи закрыт: backend слушает только ${_local_listen}"
}

panel_selfmask_disable() {
    check_root || return 1
    [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ] || {
        log_info "Общий путь панели уже выключен"; return 0; }

    local _current_listen _current_base _restore_listen _restore_base
    local _saved_path="$PANEL_SELFMASK_PATH"
    local _saved_prev_listen="${PANEL_SELFMASK_PREV_LISTEN:-}"
    local _saved_prev_base="${PANEL_SELFMASK_PREV_BASE_PATH:-}"
    _current_listen=$(_panel_config_value listen)
    _current_base=$(_panel_config_value base_path)
    _restore_listen="${PANEL_SELFMASK_PREV_LISTEN:-$_current_listen}"
    _restore_base="${PANEL_SELFMASK_PREV_BASE_PATH:-}"

    PANEL_SELFMASK_ENABLED="false"
    if ! _panel_selfmask_refresh_nginx ||
       ! _panel_config_set_access "$_restore_listen" "$_restore_base"; then
        PANEL_SELFMASK_ENABLED="true"
        PANEL_SELFMASK_PATH="$_saved_path"
        _panel_config_set_access "$_current_listen" "$_current_base" 2>/dev/null || true
        _panel_selfmask_refresh_nginx &>/dev/null || true
        log_error "Не удалось отключить proxy location — общий путь оставлен"
        return 1
    fi

    PANEL_SELFMASK_PATH=""
    PANEL_SELFMASK_PREV_LISTEN=""
    PANEL_SELFMASK_PREV_BASE_PATH=""
    if ! save_settings || ! systemctl restart "$PANEL_SERVICE"; then
        PANEL_SELFMASK_ENABLED="true"
        PANEL_SELFMASK_PATH="$_saved_path"
        PANEL_SELFMASK_PREV_LISTEN="$_saved_prev_listen"
        PANEL_SELFMASK_PREV_BASE_PATH="$_saved_prev_base"
        _panel_config_set_access "$_current_listen" "$_current_base" 2>/dev/null || true
        save_settings 2>/dev/null || true
        systemctl restart "$PANEL_SERVICE" &>/dev/null || true
        _panel_selfmask_refresh_nginx &>/dev/null || true
        log_error "Панель не приняла восстановленные настройки — общий путь оставлен"
        return 1
    fi
    _panel_selfmask_sync_engine
    log_success "Общий путь панели через Selfmask / WEB выключен"
    _panel_log_public_urls
}

_panel_selfmask_refresh_nginx() {
    if [ "${SELFMASK_ENABLED:-false}" = "true" ] || web_is_enabled 2>/dev/null; then
        _selfmask_configure_nginx
    fi
}

panel_selfmask_status() {
    if [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ]; then
        if [ "${SELFMASK_ENABLED:-false}" = "true" ] || { web_is_enabled && web_uses_managed_nginx; }; then
            log_success "Общий путь панели через Selfmask / WEB включён"
            _panel_log_public_urls
            log_info "Путь панели: ${PANEL_SELFMASK_PATH}"
            log_info "Вход: обычные логин и пароль панели"
        else
            log_warn "Маршрут панели настроен, но Selfmask и WEB с nginx выключены"
            log_info "Панель пока доступна только на локальном backend"
        fi
        log_info "Локальный backend: $(_panel_config_value listen)"
    else
        log_info "Общий путь панели выключен"
        { [ "${SELFMASK_ENABLED:-false}" = "true" ] || web_is_enabled; } && \
            log_info "Включить: mtproxyl panel selfmask on"
    fi
}

handle_panel_selfmask_command() {
    case "${1:-status}" in
        on|enable) panel_selfmask_enable "${2:-}" ;;
        rotate)    panel_selfmask_enable "$(_panel_selfmask_random_path)" ;;
        off|disable) panel_selfmask_disable ;;
        status)    panel_selfmask_status ;;
        *)
            log_error "Использование: mtproxyl panel selfmask [status|on [путь]|rotate|off]"
            return 1
            ;;
    esac
}

handle_panel_command() {
    case "${1:-status}" in
        install)   panel_install ;;
        update)    panel_install --update ;;
        grant)     panel_grant ;;
        uninstall) panel_uninstall ;;
        restart)   panel_restart ;;
        disable|off) panel_disable ;;
        enable|on)   panel_enable ;;
        password)  shift; panel_password "$@" ;;
        user|username) shift; panel_username "$@" ;;
        port|path)
            if [ "${3:-}" = "--guard" ]; then
                _change_panel_guard "$1" "$2"
            elif [ "$1" = port ]; then shift; panel_port "$@"
            else shift; panel_path "$@"; fi ;;
        access)
            if [ "${2:-}" = "--json" ]; then panel_access_json; else panel_show_status; fi ;;
        cert)      panel_issue_cert "${2:-}" "${3:-}" ;;
        selfmask)  handle_panel_selfmask_command "${2:-status}" "${3:-}" ;;
        api-port)
            if [ -n "${2:-}" ]; then check_root; _change_guard PROXY_API_PORT api_port_set "$2"; else api_port_current; fi ;;
        api-auth)
            check_root
            case "${2:-}" in
                set)
                    local _v="${3:-}"
                    [ "$_v" = "-" ] && { IFS= read -r _v || true; }
                    [ -n "$_v" ] || { log_error "Использование: panel api-auth set <заголовок|->"; return 1; }
                    api_auth_set "$_v" ;;
                clear) api_auth_set "" ;;
                --json)
                    printf '{"set":%s}\n' "$([ -n "$(api_auth_current)" ] && echo true || echo false)" ;;
                *)
                    [ -n "$(api_auth_current)" ] && echo "задан" || echo "не задан" ;;
            esac ;;
        status)    panel_show_status ;;
        *)
            echo -e "  ${BOLD}MTProxyL-Panel (веб-панель):${NC}"
            echo -e "    ${GREEN}panel status${NC}     Состояние"
            echo -e "    ${GREEN}panel install${NC}    Установить / переустановить"
            echo -e "    ${GREEN}panel update${NC}     Обновить до последней версии"
            echo -e "    ${GREEN}panel grant${NC}      Перевыпустить права sudo под текущие команды"
            echo -e "    ${GREEN}panel restart${NC}    Перезапустить"
            echo -e "    ${GREEN}panel disable${NC}    Выключить, не удаляя (снять с автозапуска)"
            echo -e "    ${GREEN}panel enable${NC}     Включить обратно"
            echo -e "    ${GREEN}panel password${NC}   Сменить пароль администратора"
            echo -e "    ${GREEN}panel user${NC} [логин] Сменить логин администратора"
            echo -e "    ${GREEN}panel port${NC} [порт]  Сменить порт панели"
            echo -e "    ${GREEN}panel path${NC} [путь]  Сменить путь (директорию) панели (/ или - — корень)"
            echo -e "    ${GREEN}panel cert${NC} [домен] [email]"
            echo -e "                     Выпустить сертификат Let's Encrypt"
            echo -e "    ${GREEN}panel selfmask${NC} [status|on [путь]|rotate|off]"
            echo -e "                     Общий путь панели через Selfmask / WEB"
            echo -e "    ${GREEN}panel api-port${NC} [порт]"
            echo -e "                     Порт REST API движка, через который работает панель"
            echo -e "    ${GREEN}panel api-auth${NC} [set <заголовок|->|clear]"
            echo -e "                     Заголовок Authorization для REST API движка"
            echo -e "    ${GREEN}panel uninstall${NC}  Удалить"
            ;;
    esac
}

# ── Подменю панели ───────────────────────────────────────────────────────────
tui_panel_menu() {
    while true; do
        clear_screen
        panel_show_status

        local _toggle="Выключить (без удаления)"
        if panel_installed && ! panel_autostart_on; then
            _toggle="Включить"
        fi
        local -a _m=(back)
        if panel_installed; then
            local _p_listen _p_port _p_base _p_user
            _p_listen=$(_panel_config_value listen)
            _p_port="${_p_listen##*:}"
            _p_base=$(_panel_config_value base_path)
            _p_user=$(_panel_auth_value username)
            tui_section "Служба"
            tui_menu_item _m restart "$CYAN" "Перезапустить"
            if panel_autostart_on; then
                tui_menu_item _m toggle "$YELLOW" "${_toggle}"
            else
                tui_menu_item _m toggle "$GREEN"  "${_toggle}"
            fi
            tui_menu_item _m logs "$CYAN" "Показать логи"
            echo ""
            tui_section "Доступ и сеть"
            tui_menu_item _m password "$CYAN" "Сменить пароль администратора"
            tui_menu_item _m username "$CYAN" "Сменить логин              ${DIM}(${_p_user:-admin})${NC}"
            tui_menu_item _m port     "$CYAN" "Сменить порт панели        ${DIM}(${_p_port:-?})${NC}"
            tui_menu_item _m path     "$CYAN" "Сменить путь панели        ${DIM}(${_p_base:-/})${NC}"
            tui_menu_item _m cert     "$CYAN" "Сертификат Let's Encrypt$([ "${SELFMASK_ENABLED:-false}" = "true" ] && echo "   ${DIM}(учитывает порт 80 Selfmask)${NC}")"
            if [ "${SELFMASK_ENABLED:-false}" = "true" ] || web_is_enabled ||
               [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ]; then
                local _selfmask_action="Открыть через Selfmask / WEB ${DIM}(https://домен/путь/)${NC}"
                [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ] && \
                    _selfmask_action="Путь на домене Selfmask/WEB ${DIM}(сменить / выключить)${NC}"
                tui_menu_item _m selfmask "$CYAN" "${_selfmask_action}"
            fi
            tui_menu_item _m api_port "$CYAN" "Порт REST API движка       ${DIM}($(api_port_current))${NC}"
            tui_menu_item _m api_auth "$CYAN" "Авторизация API            ${DIM}($([ -n "$(api_auth_current 2>/dev/null)" ] && echo задана || echo 'не задана'))${NC}"
            echo ""
            tui_section "Установка и удаление"
            tui_menu_item _m install   "$GREEN" "Переустановить / перенастроить"
            tui_menu_item _m uninstall "$RED"   "Удалить панель"
        else
            tui_section "Установка"
            tui_menu_item _m install "$GREEN" "Установить"
            echo ""
            echo -e "  ${DIM}Панель даёт веб-интерфейс: пользователи, трафик, режим,${NC}"
            echo -e "  ${DIM}Selfmask, лимитер, бэкапы — всё то же, что и в этом меню.${NC}"
        fi
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""

        local choice _act; choice=$(read_choice "выбор" "0")
        _act=$(tui_menu_action _m "$choice") || continue
        if panel_installed; then
            case "$_act" in
                restart) panel_restart; press_any_key ;;
                toggle) if panel_autostart_on; then panel_disable; else panel_enable; fi
                   press_any_key ;;
                logs) journalctl -u "$PANEL_SERVICE" -n 50 --no-pager; press_any_key ;;
                password) panel_password; press_any_key ;;
                username) panel_username; press_any_key ;;
                port) panel_port; press_any_key ;;
                path) panel_path; press_any_key ;;
                cert) panel_issue_cert; press_any_key ;;
                selfmask)
                    if [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ]; then
                        echo ""
                        panel_selfmask_status
                        local -a _sm=(back)
                        if [ "${SELFMASK_ENABLED:-false}" = "true" ] || web_is_enabled; then
                            tui_menu_item _sm rand   "$CYAN" "Создать новый случайный путь"
                            tui_menu_item _sm custom "$CYAN" "Установить свой путь"
                        fi
                        tui_menu_item _sm off "$CYAN" "Выключить общий путь"
                        echo -e "  ${DIM}[0]${NC}  Отмена"
                        local _sm_choice _sm_act; _sm_choice=$(read_choice "выбор" "0")
                        _sm_act=$(tui_menu_action _sm "$_sm_choice") || _sm_act=back
                        case "$_sm_act" in
                            rand) panel_selfmask_enable "$(_panel_selfmask_random_path)" ;;
                            custom)
                                local _custom_path=""
                                _panel_selfmask_read_custom_path _custom_path && \
                                    panel_selfmask_enable "$_custom_path"
                                ;;
                            off) panel_selfmask_disable ;;
                        esac
                    elif [ "${SELFMASK_ENABLED:-false}" != "true" ] && ! web_is_enabled; then
                        log_warn "Сначала включите Selfmask или WEB"
                    else
                        echo ""
                        log_info "Панель получит общий путь на активных доменах Selfmask / WEB"
                        log_info "Её порт будет привязан к 127.0.0.1 и перестанет быть доступен напрямую"
                        echo -e "  ${CYAN}[1]${NC}  Сгенерировать случайный путь ${DIM}(рекомендуется)${NC}"
                        echo -e "  ${CYAN}[2]${NC}  Указать свой путь"
                        local _path_choice; _path_choice=$(read_choice "путь" "1")
                        local _requested_path=""
                        if [ "$_path_choice" = "2" ]; then
                            _panel_selfmask_read_custom_path _requested_path || {
                                press_any_key
                                continue
                            }
                        fi
                        local _sm_yes; read_line _sm_yes "  ${BOLD}Включить? [Y/n]:${NC} "
                        [[ "$_sm_yes" =~ ^[nN] ]] || panel_selfmask_enable "$_requested_path"
                    fi
                    press_any_key
                    ;;
                api_port)
                    echo ""
                    echo -e "  ${DIM}Движок перезапустится, панель переключится на новый порт сама.${NC}"
                    [ "${MTPROXYL_MODE:-manager}" = "reanimator" ] && \
                        echo -e "  ${DIM}Порт запишется в [server.api] конфига цели.${NC}"
                    local _ap; read_line _ap "  ${BOLD}Новый порт API [$(api_port_current)]:${NC} "
                    [ -n "$_ap" ] && { api_port_set "$_ap" || true; }
                    press_any_key ;;
                api_auth)
                    echo ""
                    echo -e "  ${DIM}Значение заголовка Authorization, например: Bearer <токен>.${NC}"
                    echo -e "  ${DIM}Движок перезапустится, панель получит заголовок сама. «-» — снять.${NC}"
                    local _ah; read_line _ah "  ${BOLD}Заголовок [Enter — оставить]:${NC} "
                    if [ "$_ah" = "-" ]; then api_auth_set "" || true
                    elif [ -n "$_ah" ]; then api_auth_set "$_ah" || true; fi
                    press_any_key ;;
                install) panel_install; press_any_key ;;
                uninstall) panel_uninstall; press_any_key ;;
                back) return ;;
            esac
        else
            case "$_act" in
                install) panel_install; press_any_key ;;
                back) return ;;
            esac
        fi
    done
}
