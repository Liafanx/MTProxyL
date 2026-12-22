#!/bin/bash
# MTProxyL — машинный доступ к собственным настройкам (для веб-панели).
# В менеджере config.toml примонтирован только для чтения, поэтому настройки
# живут в settings.conf и меняются здесь, а не через API движка.
# Формат каталога: "КЛЮЧ|валидатор|описание", валидаторы из _expert_validate.

_SETTINGS_SETTABLE=(
    "PROXY_LOG_LEVEL|enum:silent,normal,verbose,debug|Уровень логирования (RUST_LOG имеет приоритет)"
    "HTTPS_HSTS_ENABLED|bool|HSTS для HTTPS-доменов Selfmask и WEB"
    "HTTPS_PERMISSIONS_ENABLED|bool|Запрет камеры, микрофона и геолокации для Selfmask и WEB"
    "NGINX_ACCESS_LOG|bool|Журнал запросов nginx Selfmask и WEB (/var/log/mtproxyl-nginx/access.log)"
    "PROXY_PORT|range:1:65535|Порт прокси"
    "PROXY_BIND_IP|custom:_validate_proxy_bind_ip|Локальный IPv4 для MTProto, WEB и сертификата (80/443); пусто — все IP"
    "PROXY_IPV6|enum:auto,true,false|Поддержка IPv6: true — вкл, false — выкл, auto — по умолчанию (включает IPv6 для движка, фронтенда и фиксов)"
    "PROXY_DOMAIN|custom:_validate_settings_domain|Домен FakeTLS (SNI)"
    "CUSTOM_IP|custom:_validate_settings_ip|IP или домен для ссылок (пусто — автоопределение)"
    "SERVER_IPS|custom:_validate_server_ips|Публичные IPv4 прокси: all — все с интерфейсов, список через запятую или пусто — один адрес"
    "AD_TAG|custom:_validate_settings_adtag|Рекламная метка от @MTProxybot (пусто — выключена)"
    "MASKING_ENABLED|bool|Маскировка: отдавать настоящий сайт при неудачном рукопожатии"
    "MASKING_HOST|custom:_validate_settings_mask_host|Хост маскировки (пусто — совпадает с доменом)"
    "MASKING_PORT|range:1:65535|Порт хоста маскировки"
    "UNKNOWN_SNI_ACTION|enum:mask,drop,accept,reject_handshake|Что делать с чужим SNI"
    "PROXY_CONCURRENCY|range:1:1000000|Максимум одновременных соединений"
    "FAKE_CERT_LEN|range:512:65536|Длина поддельного сертификата"
    "PROXY_PROTOCOL|bool|Принимать PROXY protocol от вышестоящего балансировщика"
    "PROXY_PROTOCOL_TRUSTED_CIDRS|custom:_validate_cidr_list|Доверенные адреса фронта для PROXY protocol (CIDR через запятую)"
    "PROXY_METRICS_PORT|range:1:65535|Порт метрик Prometheus (только localhost)"
    "PROXY_API_PORT|range:1:65535|Порт REST API движка (через него работает панель)"
    "BACKUP_RETENTION_DAYS|range:0:3650|Сколько дней хранить бэкапы (0 — не удалять)"
    "IP_HISTORY_LIMIT|range:1:100000|Сколько IP хранить в истории на пользователя"
    "IP_HISTORY_INTERVAL|range:0:1440|Как часто снимать адреса в историю, минут (0 — выключить)"
    "DC_THRESHOLD|range:0:100|Порог покрытия дата-центров Telegram, % (0 — без предупреждений)"
    "DC_RESTART_ENABLED|bool|Перезапуск движка в случае падения DC"
    "DC_RESTART_THRESHOLD|range:1:100|Перезапускать, если покрытие DC ниже, %"
    "DC_RESTART_COOLDOWN|range:1:1440|Охлаждение после перезапуска, минут"
    "AVAILABILITY_ENABLED|bool|Проверять доступность из России по расписанию"
    "AVAILABILITY_INTERVAL|range:1:1440|Как часто проверять доступность, минут"
    "AVAILABILITY_PROBES|range:1:50|Сколько российских зондов опрашивать (кредит за зонд)"
    "AVAILABILITY_THRESHOLD|range:0:100|Порог доступности для уведомления, %"
    "AVAILABILITY_HISTORY_LIMIT|range:1:100000|Сколько последних проверок хранить в истории"
    "AVAILABILITY_HOST|custom:_validate_settings_avail_host|Адрес для проверки (пусто — автоопределение)"
    "AVAILABILITY_PORT|custom:_validate_settings_avail_port|Порт для проверки (пусто — порт прокси)"
    "AVAILABILITY_SOCKS|custom:_avail_validate_socks|Локальный SOCKS5 для Globalping (127.0.0.1:порт или [::1]:порт, пусто — напрямую)"
    "AVAILABILITY_SNI|custom:_validate_settings_mask_host|SNI для проверки (пусто — домен FakeTLS)"
)

# ── Валидаторы, которых нет в экспертном каталоге ─────────────
_validate_settings_domain() {
    [ -n "$1" ] || { echo "Домен не может быть пустым"; return 1; }
    validate_domain "$1" && return 0
    echo "Домен вида example.com"; return 1
}

# Пусто — законное значение: означает автоопределение.
_validate_settings_ip() {
    [ -z "$1" ] && return 0
    validate_ip_literal "$1" 2>/dev/null && return 0
    validate_domain "$1" 2>/dev/null && return 0
    echo "IPv4-адрес или домен, либо пусто для автоопределения"; return 1
}

_validate_settings_adtag() {
    # mtdd 1.0.0+ работает и без тега (без спонсорского канала), а тег из нулей не примет.
    if declare -F mtdd_mgr_active >/dev/null && mtdd_mgr_active; then
        [ -z "$1" ] && return 0
        [[ "$1" =~ ^[0-9a-fA-F]{32}$ ]] && [ "$1" != "00000000000000000000000000000000" ] && return 0
        echo "у mtdd: 32 шестнадцатеричных символа от @MTProxybot, не из одних нулей, либо пусто"; return 1
    fi
    [ -z "$1" ] && return 0
    [[ "$1" =~ ^[0-9a-fA-F]{32}$ ]] && return 0
    echo "32 шестнадцатеричных символа либо пусто"; return 1
}

_validate_settings_mask_host() {
    [ -z "$1" ] && return 0
    validate_domain "$1" 2>/dev/null && return 0
    validate_ip_literal "$1" 2>/dev/null && return 0
    echo "Домен или IP, либо пусто"; return 1
}

# У сервера может не быть домена вовсе, а адрес — быть только шестым.
_validate_settings_avail_host() {
    [ -z "$1" ] && return 0
    validate_ip_literal "$1" 2>/dev/null && return 0
    [[ "$1" =~ ^[0-9A-Fa-f:]+$ ]] && [[ "$1" == *:* ]] && return 0
    validate_domain "$1" 2>/dev/null && return 0
    echo "IPv4, IPv6 или домен, либо пусто для автоопределения"; return 1
}

# Пусто — законное значение: означает «тот же порт, что у прокси».
_validate_settings_avail_port() {
    [ -z "$1" ] && return 0
    [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 1 ] && [ "$1" -le 65535 ] && return 0
    echo "Порт 1-65535 либо пусто"; return 1
}

_settings_find() {
    local _key="$1" _entry
    for _entry in "${_SETTINGS_SETTABLE[@]}"; do
        [ "${_entry%%|*}" = "$_key" ] && { echo "$_entry"; return 0; }
    done
    return 1
}

# Ключ конфига telemt, которого у движка mtdd (Manager) нет: молча сохранить
# и ничего не сделать хуже отказа. Панель скрывает их по "supported":false.
_settings_mtdd_unsupported() {
    declare -F mtdd_mgr_active >/dev/null && mtdd_mgr_active || return 1
    case "$1" in
        UNKNOWN_SNI_ACTION|PROXY_LOG_LEVEL|FAKE_CERT_LEN|PROXY_CONCURRENCY|PROXY_SECRET_URL|PROXY_CONFIG_V4_URL|PROXY_CONFIG_V6_URL) return 0 ;;
    esac
    return 1
}

# Список настроек с текущими значениями — панель строит по нему форму.
settings_settable_json() {
    local PROXY_LOG_LEVEL; PROXY_LOG_LEVEL=$(proxy_log_level)
    local _entry _key _validator _desc _rest _first=1 _sup
    local _JSON_ESCAPE_OUT _key_json _valid_json _desc_json
    printf '['
    for _entry in "${_SETTINGS_SETTABLE[@]}"; do
        _key="${_entry%%|*}"
        _rest="${_entry#*|}"
        _validator="${_rest%%|*}"
        _desc="${_rest#*|}"
        _sup=true; _settings_mtdd_unsupported "$_key" && _sup=false
        [ $_first -eq 1 ] || printf ','
        _first=0
        json_escape_fast "$_key"; _key_json="$_JSON_ESCAPE_OUT"
        json_escape_fast "$_validator"; _valid_json="$_JSON_ESCAPE_OUT"
        json_escape_fast "$_desc"; _desc_json="$_JSON_ESCAPE_OUT"
        json_escape_fast "${!_key:-}"
        printf '{"key":"%s","validator":"%s","description":"%s","value":"%s","supported":%s}' \
            "$_key_json" "$_valid_json" "$_desc_json" "$_JSON_ESCAPE_OUT" "$_sup"
    done
    printf ']\n'
}

# Изменить одну настройку. Ключи с побочными действиями (гео-блокировка
# прибита к порту и т.п.) отдаём готовым командам, а не присваиваем напрямую.
settings_set_param() {
    local _key="$1" _val="$2"
    [ -n "$_key" ] || { log_error "Использование: settings set <ключ> <значение>"; return 1; }

    local _entry
    _entry=$(_settings_find "$_key") || {
        log_error "Параметр '${_key}' недоступен для изменения"
        log_info "Список: mtproxyl settings list"
        return 1
    }

    # Раздельные объявления намеренно: в одном `local a=... b="${a}"` bash
    # сперва обнулит оба, и пустой валидатор пропустит что угодно.
    local _rest _validator
    _rest="${_entry#*|}"
    _validator="${_rest%%|*}"
    local _err
    _err=$(_expert_validate "$_validator" "$_val" 2>&1) || {
        log_error "Недопустимое значение для ${_key}: ${_err}"
        return 1
    }

    # До любых действий: PROXY_LOG_LEVEL ниже писал оверрайд telemt и при mtdd.
    if _settings_mtdd_unsupported "$_key"; then
        case "$_key" in
            PROXY_CONCURRENCY) mtdd_unsupported "PROXY_CONCURRENCY — настройка telemt; у mtdd лимит подключений: mtproxyl expert set connections max_connections N" ;;
            *) mtdd_unsupported "${_key} — настройка telemt" ;;
        esac
        return 1
    fi

    case "$_key" in
        PROXY_API_PORT)
            check_root
            api_port_set "$_val"
            return $?
            ;;
        PROXY_LOG_LEVEL)
            check_root
            _require_manager_mode && _require_no_superexpert || return 1
            save_expert_override general log_level "$_val" || return 1
            load_secrets
            generate_telemt_config || return 1
            if is_proxy_running; then
                if engine_is_binary; then
                    binengine_reload || return 1
                else
                    docker kill -s SIGHUP "$CONTAINER_NAME" >/dev/null || return 1
                fi
            fi
            log_success "Уровень логирования: $_val"
            log_info "Если у движка задан RUST_LOG, он имеет приоритет"
            return 0
            ;;
        HTTPS_HSTS_ENABLED|HTTPS_PERMISSIONS_ENABLED|NGINX_ACCESS_LOG)
            check_root
            local _old="${!_key}"
            printf -v "$_key" '%s' "$_val"
            if [ "${NGINX_CUSTOM_ENABLED:-false}" = "true" ]; then
                log_info "Свой nginx-конфиг: это настраивается в нём вручную"
            elif [ "${SELFMASK_ENABLED:-false}" = "true" ] || web_is_enabled; then
                if web_is_enabled && ! web_uses_managed_nginx; then
                    log_info "Перенесите обновлённый фрагмент: mtproxyl web haproxy-config"
                elif ! _selfmask_configure_nginx; then
                    printf -v "$_key" '%s' "$_old"
                    return 1
                fi
            fi
            save_settings
            return $?
            ;;
        PROXY_BIND_IP)
            proxy_bind_ip_set "$_val"
            return $?
            ;;
        PROXY_IPV6)
            proxy_ipv6_set "$_val"
            return $?
            ;;
        PROXY_PORT)
            # Переносит гео-блокировку на новый порт и перезапускает контейнер.
            handle_port_command "$_val"
            return $?
            ;;
        PROXY_DOMAIN)
            handle_domain_command "$_val"
            return $?
            ;;
        CUSTOM_IP)
            handle_ip_command "${_val:-auto}"
            return $?
            ;;
        SERVER_IPS)
            check_root
            server_ips_set "$_val"
            return $?
            ;;
        MASKING_HOST|MASKING_PORT)
            # Пересчитывает длину поддельного сертификата под новый хост.
            local _host="${MASKING_HOST:-${PROXY_DOMAIN}}" _port="${MASKING_PORT:-443}"
            [ "$_key" = "MASKING_HOST" ] && _host="${_val:-${PROXY_DOMAIN}}"
            [ "$_key" = "MASKING_PORT" ] && _port="$_val"
            handle_mask_backend "${_host}:${_port}"
            return $?
            ;;
    esac

    check_root

    # Настройки самого MTProxyL в конфиг движка не попадают, поэтому доступны
    # и в реаниматоре, и при супер эксперте: чужой конфиг они не трогают.
    local _own_setting="false"
    case "$_key" in
        BACKUP_RETENTION_DAYS|IP_HISTORY_LIMIT|IP_HISTORY_INTERVAL|AVAILABILITY_*|DC_THRESHOLD|DC_RESTART_*)
            _own_setting="true" ;;
    esac
    if [ "$_own_setting" != "true" ]; then
        _require_manager_mode || return 1
        _require_no_superexpert || return 1
    fi
    if [ "$_key" = "DC_RESTART_ENABLED" ] && [ "$_val" = "true" ] && engine_is_mtdd; then
        mtdd_unsupported "перезапуск при падении DC (покрытие ME у mtdd на простое бывает нулевым)"
        return 1
    fi
    local _prev="${!_key:-}"
    printf -v "$_key" '%s' "$_val"
    save_settings || return 1
    # mtdd: конфиг проверяет сама сборка (ключ, которого она не знает,
    # например proxy_protocol). Об успехе — после пересборки; не принятое — откатываем.
    local _mtdd_cfg=false
    mtdd_mgr_active && [ "$_own_setting" != "true" ] && [ "$_key" != PROXY_METRICS_PORT ] && _mtdd_cfg=true
    [ "$_mtdd_cfg" = true ] || log_success "${_key} = ${_val:-<пусто>}"

    # Порты метрик и API попадают в конфиг движка, но на лету не подхватываются:
    # движок открывает сокеты при старте.
    case "$_key" in
        PROXY_METRICS_PORT)
            generate_telemt_config >/dev/null || return 1
            log_info "Порт применится после перезапуска: mtproxyl restart"
            ;;
        BACKUP_RETENTION_DAYS|IP_HISTORY_LIMIT|DC_THRESHOLD|DC_RESTART_THRESHOLD|DC_RESTART_COOLDOWN|\
        AVAILABILITY_THRESHOLD|AVAILABILITY_HOST|AVAILABILITY_PORT|AVAILABILITY_SNI|AVAILABILITY_SOCKS)
            # Настройки самого MTProxyL — в конфиг движка не попадают.
            ;;
        AVAILABILITY_PROBES)
            _avail_schedule_warn
            ;;
        AVAILABILITY_HISTORY_LIMIT)
            # Уменьшенный лимит применяется сразу, а не после новой проверки.
            availability_history_compact || \
                log_warn "Лимит сохранён, но очистить старую историю сейчас не удалось"
            ;;
        AVAILABILITY_ENABLED|AVAILABILITY_INTERVAL)
            # Интервал зашит в юнит таймера, его надо переписать.
            install_availability_timer
            [ "$_key" = "AVAILABILITY_ENABLED" ] && [ "$_val" = "false" ] && \
                log_info "Проверка по расписанию выключена: остаётся ручная, mtproxyl availability check"
            _avail_schedule_warn
            ;;
        DC_RESTART_ENABLED)
            dc_install_watch || { log_error "Не удалось поставить таймер ${DC_WATCH_UNIT}"; return 1; }
            ;;
        IP_HISTORY_INTERVAL)
            # Интервал зашит в юнит таймера, его надо переписать.
            install_ip_history_timer
            [ "$_val" = "0" ] && log_info "Снимки выключены: история пополняется, только пока открыта панель"
            ;;
        *)
            if [ "$_mtdd_cfg" = true ]; then
                if ! mtdd_mgr_config_check; then
                    printf -v "$_key" '%s' "$_prev"
                    save_settings || return 1
                    if [ -n "${_CH_EXPECT:-}" ]; then _CH_WROTE=0; _CH_RESULT=rollback; fi
                    log_error "${_key} не изменён: mtdd не принял конфиг (прежнее значение: ${_prev:-<пусто>})"
                    return 1
                fi
                log_success "${_key} = ${_val:-<пусто>}"
                reload_proxy_config || { log_warn "Настройка сохранена, но применить её сейчас не удалось — проверьте: mtproxyl status"; return 1; }
            else
                reload_proxy_config || return 1
            fi
            ;;
    esac
    return 0
}

# Смена listener'ов с проверкой свободных портов и восстановлением прежнего адреса.
proxy_bind_ip_set() {
    local _new="$1" _err _old="${PROXY_BIND_IP:-}"
    _require_manager_mode && _require_no_superexpert || return 1
    check_root
    _err=$(_validate_proxy_bind_ip "$_new") || { log_error "$_err"; return 1; }
    [ "$_old" != "$_new" ] || return 0
    if [ "${NGINX_CUSTOM_ENABLED:-false}" = true ]; then
        log_error "Сначала отключите свой конфиг фронтенда или измените его listener вручную"
        return 1
    fi
    local _running=false _front=false _managed=false
    is_proxy_running && _running=true
    if { [ "${SELFMASK_ENABLED:-false}" = true ] || web_is_enabled; } && web_uses_managed_nginx; then
        _managed=true
        front_is_active && _front=true
    fi
    load_secrets
    load_upstreams
    PROXY_BIND_IP="$_new"
    if [ -n "$_new" ] && web_is_enabled && web_dns_must_point_to_this_server && ! web_dns_check_disabled; then
        local _dips; _dips=$(web_domain_ips 2>/dev/null)
        if ! grep -Fxq "$_new" <<< "$_dips"; then
            PROXY_BIND_IP="$_old"
            log_error "A-запись $(web_domain) должна вести на ${_new}; сначала измените DNS"
            return 1
        fi
    fi
    if [ "$_managed" = true ] && [ -n "$_new" ] && [ "${SELFMASK_CERT_MODE:-letsencrypt}" = letsencrypt ]; then
        local -a _names=()
        [ "${SELFMASK_ENABLED:-false}" != true ] || _names+=("$SELFMASK_DOMAIN")
        if web_is_enabled; then
            local _name
            while IFS= read -r _name; do _names+=("$_name"); done < <(web_exact_hostnames)
        fi
        if ! _selfmask_cert_bind_dns "${_names[@]}"; then PROXY_BIND_IP="$_old"; return 1; fi
    fi
    if mtdd_mgr_active && ! mtdd_mgr_config_check; then
        PROXY_BIND_IP="$_old"
        return 1
    fi
    # Освобождаем только собственные listener'ы; соседние службы не останавливаем.
    if [ "$_front" = true ] && ! front_stop; then PROXY_BIND_IP="$_old"; return 1; fi
    local _ok=true _p
    if [ "$_running" = true ] && ! stop_proxy_container; then _ok=false; fi
    if [ "$_ok" = true ]; then
        local _ports=""
        if mtproto_is_enabled && { ! web_is_enabled || web_layout_is_split; }; then _ports="${PROXY_PORT:-443}"; fi
        if web_is_enabled && ! web_frontend_has_haproxy; then _ports+=" $(web_public_port)"; fi
        if [ "$_managed" = true ] && [ "${SELFMASK_CERT_MODE:-letsencrypt}" = letsencrypt ]; then _ports+=" 80"; fi
        for _p in $_ports; do
            if ! is_port_available "$_p" "$_new"; then
                log_error "Порт $(proxy_listen_endpoint "$_p") занят: проверьте привязку соседней службы к IP"
                show_port_listener "$_p"
                _ok=false; break
            fi
        done
    fi
    if [ "$_ok" = true ]; then
        save_settings && generate_telemt_config || _ok=false
    fi
    if [ "$_ok" = true ] && [ "$_running" = true ]; then restart_proxy_container || _ok=false; fi
    if [ "$_ok" = true ] && [ "$_managed" = true ]; then
        _selfmask_configure_nginx || _ok=false
        [ "$_front" = true ] || front_stop || _ok=false
    fi
    if [ "$_ok" != true ]; then
        [ "$_managed" = true ] && front_stop >/dev/null 2>&1 || true
        [ "$_running" = true ] && stop_proxy_container >/dev/null 2>&1 || true
        PROXY_BIND_IP="$_old"
        save_settings
        local _restored=true
        generate_telemt_config || _restored=false
        if [ "$_running" = true ]; then restart_proxy_container || _restored=false; fi
        if [ "$_managed" = true ]; then
            _selfmask_configure_nginx || _restored=false
            [ "$_front" = true ] || front_stop || _restored=false
        fi
        log_error "IPv4 не изменён: восстановлен прежний адрес ${_old:-все IP}"
        [ "$_restored" = true ] || log_error "Не удалось восстановить службу — проверьте mtproxyl status и журнал движка"
        return 1
    fi
    load_nft_settings 2>/dev/null || true
    if [ "${NFT_ENABLED:-false}" = true ]; then
        apply_nft_rules && install_nft_service || log_warn "Проверьте правила: mtproxyl nft apply"
    fi
    if zapret2_in_effect 2>/dev/null; then
        zapret2_update_config || log_warn "Не удалось обновить правила zapret2"
    fi
    if [ -n "${BLOCKLIST_COUNTRIES:-}" ]; then
        geoblock_remove_all && geoblock_reapply_all || log_warn "Проверьте правила гео-блокировки"
    fi
    log_success "IPv4 MTProto, WEB и HTTP-01: ${PROXY_BIND_IP:-все IP}"
    web_frontend_has_haproxy && log_info "Примените обновлённый фрагмент: mtproxyl web haproxy-config"
    return 0
}

proxy_ipv6_set() {
    local _raw="${1:-}" _new _old="${PROXY_IPV6:-auto}"
    case "${_raw,,}" in
        true|yes|on)  _new=true ;;
        false|no|off) _new=false ;;
        auto)         _new=auto ;;
        *) log_error "PROXY_IPV6: true (on/yes), false (off/no) или auto"; return 1 ;;
    esac
    _require_manager_mode && _require_no_superexpert || return 1
    check_root
    [ "$_old" != "$_new" ] || { log_info "Поддержка IPv6 уже: $(proxy_ipv6_label "$_new")"; return 0; }
    local _kind="telemt" _scope=public
    mtdd_mgr_active && _kind="mtdd"
    if [ "$_kind" = mtdd ] && web_is_enabled 2>/dev/null && [ "${MTDD_WEB_DIRECT:-false}" != true ]        && { ! web_layout_is_split 2>/dev/null || [ "${PROXY_MODE:-mtproto}" = web ]; }; then
        _scope=front
    fi
    proxy_ipv6_check "$_new" "$_kind" "${PROXY_BIND_IP:-}" "$_scope" || return 1
    if [ "$_kind" != mtdd ] && [ "$_new" != auto ]; then
        local _nv6; _nv6=$(get_expert_override_value network ipv6 2>/dev/null) || _nv6=""
        if [ -n "$_nv6" ] && [ "$_nv6" != "$_new" ]; then
            log_error "Конфликт с экспертным параметром network.ipv6=${_nv6}. Сбросьте его или выберите auto"
            return 1
        fi
    fi
    local _running=false _front=false _managed=false
    is_proxy_running && _running=true
    if { [ "${SELFMASK_ENABLED:-false}" = true ] || web_is_enabled 2>/dev/null; } && web_uses_managed_nginx 2>/dev/null; then
        _managed=true
        front_is_active 2>/dev/null && _front=true
    fi
    load_secrets
    load_upstreams
    PROXY_IPV6="$_new"
    if mtdd_mgr_active && ! mtdd_mgr_config_check; then
        PROXY_IPV6="$_old"
        return 1
    fi
    if [ "$_front" = true ] && ! front_stop; then PROXY_IPV6="$_old"; return 1; fi
    local _ok=true
    if [ "$_running" = true ] && ! stop_proxy_container; then _ok=false; fi
    if [ "$_ok" = true ]; then
        save_settings && generate_telemt_config || _ok=false
    fi
    if [ "$_ok" = true ] && [ "$_running" = true ]; then restart_proxy_container || _ok=false; fi
    if [ "$_ok" = true ] && [ "$_managed" = true ]; then
        _selfmask_configure_nginx || _ok=false
        [ "$_front" = true ] || front_stop || _ok=false
    fi
    if [ "$_ok" != true ]; then
        [ "$_managed" = true ] && front_stop >/dev/null 2>&1 || true
        [ "$_running" = true ] && stop_proxy_container >/dev/null 2>&1 || true
        PROXY_IPV6="$_old"
        save_settings
        local _restored=true
        generate_telemt_config || _restored=false
        if [ "$_running" = true ]; then restart_proxy_container || _restored=false; fi
        if [ "$_managed" = true ]; then
            _selfmask_configure_nginx || _restored=false
            [ "$_front" = true ] || front_stop || _restored=false
        fi
        log_error "IPv6 не изменён: восстановлено $(proxy_ipv6_label "$_old")"
        [ "$_restored" = true ] || log_error "Не удалось восстановить службу — проверьте mtproxyl status"
        return 1
    fi
    load_nft_settings 2>/dev/null || true
    if [ "${NFT_ENABLED:-false}" = true ]; then
        apply_nft_rules >/dev/null 2>&1 && log_success "SYN-лимитер: правила обновлены"             || log_warn "SYN-лимитер: не удалось обновить правила — mtproxyl nft apply"
    fi
    if [ "${ZAPRET2_APPLIED:-false}" = true ] && declare -F zapret2_reapply_network >/dev/null; then
        zapret2_reapply_network || log_warn "Zapret2: не удалось обновить правила — проверьте mtproxyl nft zapret2 status"
    fi
    if [ "${NGINX_CUSTOM_ENABLED:-false}" = true ] && { [ "${SELFMASK_ENABLED:-false}" = true ] || web_is_enabled 2>/dev/null; }; then
        log_warn "Включён свой конфиг фронтенда — обновите listen [::] в нём вручную"
    fi
    web_frontend_has_haproxy 2>/dev/null && log_info "Примените обновлённый фрагмент: mtproxyl web haproxy-config"
    log_success "Поддержка IPv6: $(proxy_ipv6_label "$PROXY_IPV6")"
    return 0
}

# ── Несколько публичных IP ────────────────────────────────────
# Сохраняет SERVER_IPS и переприменяет правила, которые на него ссылаются.
server_ips_set() {
    local _val="$1" _err
    _err=$(_validate_server_ips "$_val") || { log_error "SERVER_IPS: ${_err}"; return 1; }
    if [ "$_val" = "all" ] && [ -z "$(server_detect_public_ips)" ]; then
        log_error "На интерфейсах нет публичных IPv4 (сервер за NAT?) — перечислите адреса вручную"
        return 1
    fi
    SERVER_IPS="$_val"
    save_settings || return 1
    log_success "SERVER_IPS = ${_val:-<пусто>}${_val:+ ($(server_ips | paste -sd, - | sed 's/,/, /g'))}"
    load_nft_settings 2>/dev/null || true
    if [ "${NFT_ENABLED:-false}" = "true" ] && [ "${NFT_SERVER_IP:-}" = "server" ]; then
        apply_nft_rules >/dev/null 2>&1 && log_success "SYN-лимитер: правила обновлены" \
            || log_warn "SYN-лимитер: не удалось применить правила — mtproxyl nft apply"
    fi
    if [ "${ZAPRET2_APPLIED:-false}" = "true" ] && [ "${ZAPRET2_FILTER_IP_ENABLED:-false}" = "true" ] \
       && [ "${ZAPRET2_FILTER_IP:-}" = "server" ]; then
        zapret2_update_config >/dev/null 2>&1 && log_success "Zapret2: правила обновлены" \
            || log_warn "Zapret2: не удалось обновить правила"
    fi
    web_is_enabled 2>/dev/null && ! web_dns_check_disabled \
        && log_info "WEB: A-запись домена сверяется с новым списком при следующем web enable / restart"
    return 0
}

# Что и на каких адресах работает. Сетевые проверки DNS — только в выводе
# для человека: JSON зовёт панель.
_server_ips_rule_text() {
    local _v="${1:-}" _set
    [ -n "$_v" ] || { echo "все IP сервера"; return 0; }
    _set=$(nft_addr_spec "$_v") || { echo "все IP сервера (SERVER_IPS пуст)"; return 0; }
    [ "$_v" = "server" ] && echo "SERVER_IPS: ${_set}" || echo "$_set"
}

server_ips_show() {
    load_nft_settings 2>/dev/null || true
    local _sel _det _nft _z _links
    _sel=$(server_ips | paste -sd, - | sed 's/,/, /g')
    _det=$(server_detect_public_ips | paste -sd, - | sed 's/,/, /g')
    if [ "${NFT_ENABLED:-false}" = "true" ]; then _nft=$(_server_ips_rule_text "${NFT_SERVER_IP:-}"); else _nft="выключен"; fi
    if [ "${ZAPRET2_APPLIED:-false}" != "true" ]; then _z="не установлен"
    elif [ "${ZAPRET2_FILTER_IP_ENABLED:-false}" = "true" ]; then _z=$(_server_ips_rule_text "${ZAPRET2_FILTER_IP:-}")
    else _z="все IP сервера"; fi
    if [ "${1:-}" = "--json" ]; then
        # Без сетевых запросов: JSON входит в nft status, его опрашивает панель.
        printf '{"server_ips":"%s","selected":[%s],"detected":[%s],"listen_port":%s,"nft":"%s","zapret2":"%s","links_host":"%s"}\n' \
            "$(json_escape "${SERVER_IPS:-}")" \
            "$(server_ips | sed 's/.*/"&"/' | paste -sd, -)" \
            "$(server_detect_public_ips | sed 's/.*/"&"/' | paste -sd, -)" \
            "${PROXY_PORT:-443}" "$(json_escape "$_nft")" "$(json_escape "$_z")" "$(json_escape "${CUSTOM_IP:-}")"
        return 0
    fi
    _links=$(proxy_link_host 2>/dev/null)
    echo ""
    echo -e "  ${BOLD}Публичные IP прокси${NC}"
    case "${SERVER_IPS:-}" in
        "")  echo -e "  Выбрано:          ${DIM}не задано — один адрес${NC}" ;;
        all) echo -e "  Выбрано:          ${GREEN}все с интерфейсов${NC} (${_sel:-нет})" ;;
        *)   echo -e "  Выбрано:          ${GREEN}${_sel}${NC}" ;;
    esac
    echo -e "  На интерфейсах:   ${_det:-${DIM}публичных IPv4 нет (NAT)${NC}}"
    echo ""
    echo -e "  MTProto и WEB:    ${PROXY_BIND_IP:-все адреса сервера}, порт $(web_public_port 2>/dev/null || echo "${PROXY_PORT:-443}")"
    echo -e "  SYN-лимитер:      ${_nft}"
    echo -e "  Zapret2:          ${_z}"
    if web_is_enabled 2>/dev/null; then
        if web_dns_check_disabled; then
            echo -e "  WEB A-запись:     ${DIM}не сверяется (WEB_DNS_CHECK=false)${NC}"
        else
            echo -e "  WEB A-запись:     $(web_domain 2>/dev/null) → $(web_domain_ips 2>/dev/null | paste -sd, - | sed 's/,/, /g')"
        fi
    fi
    echo -e "  Ссылки:           ${_links:-${DIM}автоопределение${NC}} ${DIM}(один адрес; клиенты могут ходить на любой выбранный)${NC}"
    echo -e "  Панель и API:     ${DIM}не меняются${NC}"
    echo ""
}

# Ссылки пользователя на каждый выбранный адрес: секрет тот же, меняется
# только server=. WEB-ссылки идут по домену — их не размножаем.
server_ips_links() {
    local _label="${1:-}" _ips _out _l _ip
    [ -n "$_label" ] || { log_error "Использование: mtproxyl ips links <пользователь>"; return 1; }
    _ips=$(server_ips)
    [ -n "$_ips" ] || { log_error "Адреса не выбраны: mtproxyl ips set all | <ip,ip>"; return 1; }
    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        _out=$(handle_target_user_command link "$_label" 2>/dev/null)
    else
        _out=$(get_proxy_links "$_label" 2>/dev/null)
    fi
    _out=$(grep -o 'tg://proxy?[^[:space:]]*' <<< "$_out" | awk '!s[$0]++')
    [ -n "$_out" ] || { log_error "У '${_label}' нет ссылок MTProto (пользователь не найден или выключен?)"; return 1; }
    while IFS= read -r _ip; do
        echo -e "  ${BOLD}${_ip}${NC}"
        while IFS= read -r _l; do
            printf '    %s\n' "$(sed "s/\([?&]server=\)[^&]*/\1${_ip}/" <<< "$_l")"
        done <<< "$_out"
    done <<< "$_ips"
}

handle_ips_command() {
    case "${1:-show}" in
        show|"")  server_ips_show ;;
        --json)   server_ips_show --json ;;
        detect)   server_detect_public_ips ;;
        links)    server_ips_links "${2:-}" ;;
        set)      check_root; server_ips_set "${2:-}" ;;
        none|clear) check_root; server_ips_set "" ;;
        *)
            echo -e "  ${BOLD}Публичные IP:${NC}"
            echo -e "    ${GREEN}ips${NC}                          Выбранные адреса и охват модулей"
            echo -e "    ${GREEN}ips --json${NC}                   То же в JSON"
            echo -e "    ${GREEN}ips detect${NC}                   Публичные IPv4 на интерфейсах"
            echo -e "    ${GREEN}ips links${NC} <пользователь>       Ссылки на каждый выбранный адрес"
            echo -e "    ${GREEN}ips set${NC} all | <ip,ip>        Выбрать адреса"
            echo -e "    ${GREEN}ips none${NC}                     Один адрес, как раньше"
            echo -e "    ${DIM}NFT и Zapret2 берут список при значении «server»: mtproxyl nft set NFT_SERVER_IP server${NC}" ;;
    esac
}

# Порт REST API движка: в менеджере — наша настройка, в реаниматоре —
# [server.api] listen цели. Через этот порт работает панель.
api_port_current() {
    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        _get_telemt_api_port
    else
        echo "${PROXY_API_PORT:-9091}"
    fi
}

api_port_set() {
    local _port="$1" _cur
    _target_is_mtdd && { mtdd_unsupported "смена порта API из MTProxyL: у mtdd он 127.0.0.1:9090, его задаёт установщик"; return; }
    [[ "$_port" =~ ^[0-9]+$ ]] && [ "$_port" -ge 1 ] && [ "$_port" -le 65535 ] \
        || { log_error "Порт: число от 1 до 65535"; return 1; }
    _cur=$(api_port_current)
    if [ "$_port" = "$_cur" ]; then
        log_info "Порт API уже ${_port}"
        panel_sync_api_port "$_port"
        return 0
    fi
    is_port_available "$_port" || { log_error "Порт ${_port} уже занят"; return 1; }

    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        _api_port_set_target "$_port" || return 1
    else
        _require_manager_mode && _require_no_superexpert || return 1
        if [ "$_port" = "${PROXY_PORT:-443}" ] || [ "$_port" = "${PROXY_METRICS_PORT:-9090}" ]; then
            log_error "Порт ${_port} занят самим прокси или метриками"; return 1
        fi
        PROXY_API_PORT="$_port"
        save_settings || return 1
        load_secrets; load_upstreams
        generate_telemt_config >/dev/null || return 1
        log_success "Порт API: ${_port}"
        if is_proxy_running; then
            log_info "Перезапуск прокси: движок слушает API только с момента старта"
            restart_target && _change_ready "$_port" || return 1
        fi
    fi
    panel_sync_api_port "$_port"
}

_api_port_set_target() {
    local _port="$1" _cfg="${DETECTED_CONFIG_PATH:-}" _listen _host
    [ -n "$_cfg" ] && [ -f "$_cfg" ] || { log_error "Конфиг цели не найден — выполните 'mtproxyl detect'"; return 1; }
    [ "$_port" != "$(_get_telemt_metrics_port)" ] || { log_error "Порт ${_port} занят метриками цели"; return 1; }
    # Порт опубликованного контейнера задан при его создании, конфигом его не сменить.
    if [ "${DETECTED_MODE:-}" = "docker" ] && [ -n "${DETECTED_CONTAINER:-}" ] \
       && [ "$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$DETECTED_CONTAINER" 2>/dev/null)" != "host" ]; then
        log_error "Контейнер цели работает не в сети хоста: порт API задан публикацией (-p) при его создании"
        log_info "Пересоздайте контейнер с новым портом и выполните: mtproxyl settings set PROXY_API_PORT <порт>"
        return 1
    fi
    _listen=$(_toml_get_string_in_section "server.api" "listen" "$_cfg")
    _host="${_listen%:*}"; [ -n "$_listen" ] && [ "$_host" != "$_listen" ] || _host="127.0.0.1"
    backup_target_config "api" "true" || true
    if grep -qE '^[[:space:]]*\[server\.api\][[:space:]]*(#.*)?$' "$_cfg"; then
        _toml_safe_set "listen" "\"${_host}:${_port}\"" "server.api" "$_cfg" || {
            log_error "Не удалось записать порт в конфиг цели"; return 1; }
    else
        printf '\n[server.api]\nlisten = "%s:%s"\n' "$_host" "$_port" >> "$_cfg"
    fi
    log_success "Порт API цели: ${_port} (${_cfg})"
    [ -n "${TARGET_CONFIG_BACKUP:-}" ] && log_info "Резервная копия: ${TARGET_CONFIG_BACKUP}"
    restart_target
}

# Заголовок Authorization, который движок требует на REST API ([server.api]
# auth_header). В менеджере живёт экспертной настройкой, в реаниматоре — в
# конфиге цели. Панель шлёт его же: её конфиг правится следом.
api_auth_current() {
    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        _get_telemt_auth_header
    else
        get_expert_override_value server.api auth_header
    fi
}

api_auth_set() {
    local _v="$1" _cfg
    engine_is_mtdd && { mtdd_unsupported "заголовок авторизации API: токен mtdd лежит в $(mtdd_env_file), MTProxyL читает его сам"; return; }
    if [ ${#_v} -gt 512 ] || ! [[ "$_v" =~ ^[[:print:]]*$ ]] || [[ "$_v" == *[\"\'\\\|]* ]]; then
        log_error "Заголовок: до 512 печатных символов, без кавычек, \\ и |"
        return 1
    fi
    if [ "$_v" = "$(api_auth_current)" ]; then
        log_info "Заголовок авторизации API не изменился"
        panel_sync_api_auth "$_v"
        return 0
    fi
    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        _cfg="${DETECTED_CONFIG_PATH:-}"
        [ -n "$_cfg" ] && [ -f "$_cfg" ] || { log_error "Конфиг цели не найден — выполните 'mtproxyl detect'"; return 1; }
        backup_target_config "api" "true" || true
        if [ -z "$_v" ]; then
            _toml_safe_unset "auth_header" "server.api" "$_cfg" 2>/dev/null || true
        elif grep -qE '^[[:space:]]*\[server\.api\][[:space:]]*(#.*)?$' "$_cfg"; then
            _toml_safe_set "auth_header" "\"${_v}\"" "server.api" "$_cfg" || {
                log_error "Не удалось записать заголовок в конфиг цели"; return 1; }
        else
            printf '\n[server.api]\nauth_header = "%s"\n' "$_v" >> "$_cfg"
        fi
        [ -n "${TARGET_CONFIG_BACKUP:-}" ] && log_info "Резервная копия: ${TARGET_CONFIG_BACKUP}"
        restart_target
    else
        _require_manager_mode && _require_no_superexpert || return 1
        if [ -z "$_v" ]; then
            delete_expert_override server.api auth_header || return 1
        else
            save_expert_override server.api auth_header "$_v" || return 1
        fi
        load_secrets
        generate_telemt_config >/dev/null || return 1
        if is_proxy_running; then
            log_info "Перезапуск прокси, чтобы движок принял заголовок"
            restart_target || return 1
        fi
    fi
    if [ -n "$_v" ]; then log_success "Заголовок авторизации API задан"
    else log_success "Заголовок авторизации API снят — API без авторизации, только localhost"; fi
    panel_sync_api_auth "$_v"
}

handle_settings_command() {
    local PROXY_LOG_LEVEL; PROXY_LOG_LEVEL=$(proxy_log_level)
    local _sub="${1:-list}"; shift 2>/dev/null || true
    case "$_sub" in
        list)
            # В реаниматоре показываем порт цели; save_settings здесь не зовётся.
            # Значение берём до local: иначе api_port_current видит пустую
            # переменную и всегда отвечает 9091.
            local _api_port; _api_port=$(api_port_current)
            local PROXY_API_PORT="$_api_port"
            if [ "${1:-}" = "--json" ]; then
                settings_settable_json
            else
                local _entry _key _rest _desc
                echo ""
                echo -e "  ${BOLD}Настройки MTProxyL${NC}"
                echo ""
                for _entry in "${_SETTINGS_SETTABLE[@]}"; do
                    _key="${_entry%%|*}"
                    _rest="${_entry#*|}"
                    _desc="${_rest#*|}"
                    printf "    %-26s %s\n" "$_key" "${!_key:-<пусто>}"
                    printf "    %-26s ${DIM}%s${NC}\n" "" "$_desc"
                done
                echo ""
            fi ;;
        set)  _change_guard "${1:-}" settings_set_param "${1:-}" "${2:-}" ;;
        *)
            echo -e "  ${BOLD}Настройки:${NC}"
            echo -e "    ${GREEN}settings list${NC} [--json]        Показать настройки"
            echo -e "    ${GREEN}settings set${NC} <ключ> <значение> Изменить"
            ;;
    esac
}
