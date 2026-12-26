#!/bin/bash
# MTProxyL — подменю: настройки

tui_settings_menu() {
    if _superexpert_active; then
        clear_screen
        draw_header "НАСТРОЙКИ"
        echo ""
        log_warn "Включён режим супер эксперта — настройки движка задаёте вы"
        echo -e "  ${DIM}Порт, домен, маскировка и всё остальное берутся из вашего конфига:${NC}"
        echo -e "  ${BOLD}${SUPEREXPERT_FILE}${NC}"
        echo -e "  ${DIM}Правка: главное меню → Режим супер эксперта → Редактировать конфиг${NC}"
        echo ""
        echo -e "  ${DIM}Настройки хоста (NFT, Zapret2, selfmask, гео-блокировка, бэкапы)${NC}"
        echo -e "  ${DIM}работают как обычно — они не про конфиг движка.${NC}"
        press_any_key
        return
    fi
    while true; do
        clear_screen
        draw_header "НАСТРОЙКИ"
        echo ""
        echo -e "  ${BOLD}Транспорт:${NC}         $(proxy_transport_mode_title)"
        if web_is_only_mode; then
            echo -e "  ${BOLD}WEB:${NC}               $(web_domain 2>/dev/null || echo '—'):$(web_public_port 2>/dev/null || echo 443)"
            echo -e "  ${BOLD}Порт MTProto:${NC}      ${PROXY_PORT} ${DIM}(резерв для совместного режима)${NC}"
        else
            echo -e "  ${BOLD}Порт:${NC}              ${PROXY_PORT}"
        fi
        echo -e "  ${BOLD}Слушать IPv4:${NC}      ${PROXY_BIND_IP:-все IP}"
        echo -e "  ${BOLD}Поддержка IPv6:${NC}    $(proxy_ipv6_label)"
        echo -e "  ${BOLD}IP/домен сервера:${NC}  ${CUSTOM_IP:-$(get_public_ip 2>/dev/null) ${DIM}(авто)${NC}}"
        echo -e "  ${BOLD}Домен(SNI):${NC}        ${PROXY_DOMAIN}$([ "${PROXY_MODE:-mtproto}" = "web" ] && echo " ${DIM}(резерв)${NC}")"
        echo -e "  ${BOLD}CPU / Память:${NC}      ${PROXY_CPUS:-без лимита} / ${PROXY_MEMORY:-без лимита}"
        echo -e "  ${BOLD}Маскировка:${NC}        ${MASKING_ENABLED}$([ "$MASKING_ENABLED" = "true" ] && echo " → ${MASKING_HOST:-${PROXY_DOMAIN}}:${MASKING_PORT:-443}")"
        echo -e "  ${BOLD}Selfmask:${NC}          $(selfmask_status_line 2>/dev/null || echo "${DIM}выключен${NC}")"
        echo -e "  ${BOLD}SNI / PROXY proto:${NC} ${UNKNOWN_SNI_ACTION} · ${PROXY_PROTOCOL}"
        echo -e "  ${BOLD}Рекл. метка:${NC}       ${AD_TAG:-${DIM}не задана${NC}}"
        echo -e "  ${BOLD}Метрики / API:${NC}     127.0.0.1:${PROXY_METRICS_PORT} · 127.0.0.1:$(api_port_current 2>/dev/null)"
        echo -e "  ${BOLD}Движок:${NC}            $(engine_title)"
        echo ""
        local -a _m=(back)
        tui_section "Сеть и ресурсы"
        tui_menu_item _m port        "$CYAN" "Изменить порт               ${DIM}(${PROXY_PORT})${NC}"
        tui_menu_item _m ip          "$CYAN" "Изменить IP/домен сервера"
        tui_menu_item _m domain      "$CYAN" "Изменить домен (SNI)        ${DIM}(${PROXY_DOMAIN})${NC}"
        tui_menu_item _m resources   "$CYAN" "Ресурсы (CPU / RAM)"
        tui_menu_item _m bind_ipv4   "$CYAN" "IPv4 привязка               ${DIM}(${PROXY_BIND_IP:-все IP})${NC}"
        tui_menu_item _m ipv6        "$CYAN" "Поддержка IPv6              ${DIM}($(proxy_ipv6_label))${NC}"
        echo ""
        tui_section "Маскировка и SNI"
        tui_menu_item _m mask_toggle "$CYAN" "Маскировка вкл/выкл         ${DIM}(${MASKING_ENABLED})${NC}"
        tui_menu_item _m mask_host   "$CYAN" "Mask backend (хост:порт)"
        tui_menu_item _m ad_tag      "$CYAN" "Рекламная метка"
        tui_menu_item _m sni_policy  "$CYAN" "SNI-политика                ${DIM}(${UNKNOWN_SNI_ACTION})${NC}"
        tui_menu_item _m proxy_proto "$CYAN" "PROXY protocol вкл/выкл     ${DIM}(${PROXY_PROTOCOL})${NC}"
        tui_menu_item _m selfmask    "$CYAN" "Selfmask (заглушка + сертификат)"
        tui_menu_item _m certs       "$CYAN" "Сертификаты TLS             ${DIM}(сроки, продление, хук)${NC}"
        echo ""
        tui_section "Движок, порты и диагностика"
        tui_menu_item _m engine      "$CYAN" "Управление движком"
        tui_menu_item _m metrics     "$CYAN" "Порт метрик                 ${DIM}(${PROXY_METRICS_PORT})${NC}"
        tui_menu_item _m show_cfg    "$CYAN" "Просмотр текущего конфига"
        tui_menu_item _m tune        "$CYAN" "$(mtdd_mgr_active && echo "Экспертные параметры mtdd" || echo "Тюнинг движка (tune) Telemt")"
        tui_menu_item _m tg_urls     "$CYAN" "Пользовательские URL Telegram"
        tui_menu_item _m api_port    "$CYAN" "Порт API движка             ${DIM}($(api_port_current 2>/dev/null))${NC}"
        tui_menu_item _m log_level   "$CYAN" "Уровень логирования         ${DIM}($(proxy_log_level))${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        declare -F tui_show_notice >/dev/null && tui_show_notice
        local choice _act; choice=$(read_choice "выбор" "0")
        if ! _act=$(tui_menu_action _m "$choice"); then
            declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${choice}"
            continue
        fi
        # У mtdd нет SNI-политики, своих URL Telegram и уровня логов.
        if mtdd_mgr_active; then
            case "$_act" in
                sni_policy|tg_urls|log_level) mtdd_unsupported "этот пункт есть только у telemt"; press_any_key; continue ;;
                tune) tui_mtdd_expert_menu; continue ;;
            esac
        fi
        case "$_act" in
            bind_ipv4)
                echo "  Локальный IPv4 сервера. Enter — оставить, all — слушать все IP."
                local _bind; read_line _bind "  IPv4 [${PROXY_BIND_IP:-all}]: "
                case "$_bind" in "") ;; all) settings_set_param PROXY_BIND_IP "" ;; *) settings_set_param PROXY_BIND_IP "$_bind" ;; esac
                press_any_key ;;
            ipv6)
                echo ""
                echo -e "  ${DIM}Включает IPv6 для движка, фронтенда, Zapret2 и SYN-лимитера.${NC}"
                echo -e "  ${DIM}[1] Включить (true)  [2] Выключить (false)  [3] Авто (auto)  [0] Назад${NC}"
                local _v6c; _v6c=$(read_choice "выбор" "0")
                case "$_v6c" in
                    1) settings_set_param PROXY_IPV6 true ;;
                    2) settings_set_param PROXY_IPV6 false ;;
                    3) settings_set_param PROXY_IPV6 auto ;;
                esac
                press_any_key ;;
            api_port)
                echo ""
                echo -e "  ${DIM}REST API движка (только localhost). Через него работает веб-панель.${NC}"
                echo -e "  ${DIM}Прокси перезапустится, панель переключится на новый порт сама.${NC}"
                local _ap; read_line _ap "  ${BOLD}Новый порт API [$(api_port_current)]:${NC} "
                [ -n "$_ap" ] && { _change_menu_apply PROXY_API_PORT api_port_set "$_ap" || true; }
                press_any_key ;;
            log_level)
                echo "  [1] Тихий  [2] Обычный  [3] Подробный  [4] Отладка  [0] Назад"
                local _log; _log=$(read_choice "выбор" "0")
                case "$_log" in
                    1) settings_set_param PROXY_LOG_LEVEL silent ;;
                    2) settings_set_param PROXY_LOG_LEVEL normal ;;
                    3) settings_set_param PROXY_LOG_LEVEL verbose ;;
                    4) settings_set_param PROXY_LOG_LEVEL debug ;;
                esac
                press_any_key ;;
            port)
                echo -en "  ${BOLD}Новый порт:${NC} "; local p; read_line p
                if validate_port "$p"; then
                    _change_menu_apply PROXY_PORT handle_port_command "$p" || true
                elif [ -n "$p" ]; then log_error "Некорректный порт"; fi
                press_any_key ;;
            ip)
                echo ""
                echo -e "  ${DIM}Введите IPv4-адрес или домен для ссылок на прокси.${NC}"
                echo -e "  ${DIM}auto / clear — использовать автоопределение IP сервера.${NC}"
                echo -e "  ${DIM}Enter — оставить текущее значение.${NC}"
                echo ""
                echo -en "  ${BOLD}IP/домен [${CUSTOM_IP:-авто}]:${NC} "
                local ip=""
                read_line ip
                # Через handle_ip_command, а не своим save_settings: там же
                # перегенерируется конфиг движка, иначе ссылки в панели и у
                # самого движка остаются со старым адресом.
                case "$ip" in
                    auto|clear|AUTO|CLEAR) handle_ip_command auto ;;
                    "") ;;
                    *)
                        if validate_ip_literal "$ip" || validate_domain "$ip"; then
                            handle_ip_command "$ip"
                        else
                            log_error "Некорректный IP-адрес или домен"
                        fi
                        ;;
                esac
                press_any_key ;;
            domain)
                if [ "${SELFMASK_ENABLED:-false}" = "true" ]; then
                    log_warn "Selfmask активен. Домен меняется через меню Selfmask"
                    press_any_key
                    continue
                fi
                echo ""
                echo -e "  ${DIM}[1] autoscout24.ru  [2] m.beboo.ru  [3] twitch.tv  [4] Свой  [0] Отмена${NC}"
                local d
                d=$(read_choice "выбор" "0")
                case "$d" in
                    0|"")
                        log_info "Отменено"
                        press_any_key
                        continue
                        ;;
                    1) PROXY_DOMAIN="autoscout24.ru" ;;
                    2) PROXY_DOMAIN="m.beboo.ru" ;;
                    3) PROXY_DOMAIN="twitch.tv" ;;
                    4)
                        echo -en "  ${BOLD}Домен:${NC} "
                        local cd=""
                        read_line cd
                        if [ -z "$cd" ]; then
                            log_info "Отменено"
                            press_any_key
                            continue
                        fi
                        if validate_domain "$cd"; then
                            PROXY_DOMAIN="$cd"
                        else
                            log_error "Некорректный домен: ${cd}"
                            press_any_key
                            continue
                        fi
                        ;;
                    *)
                        log_error "Некорректный выбор"
                        press_any_key
                        continue
                        ;;
                esac

                _change_menu_apply PROXY_DOMAIN handle_domain_command "$PROXY_DOMAIN" || true
                press_any_key ;;
            resources)
                echo -en "  ${BOLD}CPU [${PROXY_CPUS:-∞}]:${NC} "; local c; read_line c
                [ -n "$c" ] && PROXY_CPUS="$c"
                echo -en "  ${BOLD}RAM (напр. 256m, 1g) [${PROXY_MEMORY:-∞}]:${NC} "; local m; read_line m
                [ -n "$m" ] && PROXY_MEMORY="$m"
                save_settings; log_success "Ресурсы обновлены"
                press_any_key ;;
            mask_toggle)
                [ "$MASKING_ENABLED" = "true" ] && MASKING_ENABLED="false" || MASKING_ENABLED="true"
                _change_menu_apply MASKING_ENABLED settings_set_param MASKING_ENABLED "$MASKING_ENABLED" || true
                press_any_key ;;
            mask_host)
                if [ "${SELFMASK_ENABLED:-false}" = "true" ]; then
                    log_warn "Selfmask активен. Локальный mask backend управляется через меню Selfmask"
                    press_any_key
                    continue
                fi
                echo -e "  ${DIM}Текущий: ${MASKING_HOST:-${PROXY_DOMAIN}}:${MASKING_PORT:-443}${NC}"
                echo -en "  ${BOLD}Хост:${NC} "; local mh; read_line mh
                echo -en "  ${BOLD}Порт [${MASKING_PORT:-443}]:${NC} "; local mp; read_line mp
                [ -n "$mh" ] && MASKING_HOST="$mh"
                [ -n "$mp" ] && [[ "$mp" =~ ^[0-9]+$ ]] && MASKING_PORT="$mp"
                _change_menu_apply MASKING_HOST handle_mask_backend "${MASKING_HOST:-$PROXY_DOMAIN}:${MASKING_PORT:-443}" || true
                press_any_key ;;
            ad_tag)
                echo -en "  ${BOLD}Рекл. метка (32 hex, 'remove'):${NC} "; local at; read_line at
                if mtdd_mgr_active && { [ "$at" = "remove" ] || [ -n "$at" ]; } \
                    && ! _err=$(_validate_settings_adtag "$([ "$at" = remove ] || echo "$at")"); then
                    log_error "$_err"; press_any_key; continue
                fi
                if [ "$at" = "remove" ]; then AD_TAG=""; log_success "Метка удалена"
                elif [[ "$at" =~ ^[0-9a-fA-F]{32}$ ]]; then AD_TAG="$at"; log_success "Метка установлена"
                elif [ -n "$at" ]; then log_error "Нужно 32 hex-символа"; fi
                save_settings; load_secrets; reload_proxy_config 2>/dev/null || true
                press_any_key ;;
            sni_policy)
                echo -e "  ${DIM}[1] Mask (перенаправлять)      [2] Drop (закрывать)${NC}"
                echo -e "  ${DIM}[3] Accept (пропускать как есть) [4] Reject handshake (TLS-отказ)${NC}"
                echo -e "  ${DIM}[0] Назад (без изменений)${NC}"
                local sc _new=""
                sc=$(read_choice "выбор" "0")
                case "$sc" in
                    1) _new="mask" ;;
                    2) _new="drop" ;;
                    3) _new="accept" ;;
                    4) _new="reject_handshake" ;;
                    0|""|q|Q) continue ;;
                    *) log_warn "Неверный выбор: ${sc}"; press_any_key; continue ;;
                esac
                UNKNOWN_SNI_ACTION="$_new"
                _change_menu_apply UNKNOWN_SNI_ACTION settings_set_param UNKNOWN_SNI_ACTION "$UNKNOWN_SNI_ACTION" || true
                press_any_key ;;
            proxy_proto)
                [ "$PROXY_PROTOCOL" = "true" ] && PROXY_PROTOCOL="false" || PROXY_PROTOCOL="true"
                if [ "$PROXY_PROTOCOL" = "true" ]; then
                    echo -en "  ${BOLD}Доверенные CIDR (через запятую):${NC} "; local cidrs; read_line cidrs
                    if [ -z "${cidrs//[[:space:]]/}" ] || ! _validate_cidr_list "$cidrs" >/dev/null 2>&1; then
                        log_error "Нужен непустой список CIDR, например 127.0.0.1/32,10.0.0.5/32"
                        PROXY_PROTOCOL="false"
                        PROXY_PROTOCOL_TRUSTED_CIDRS=""
                    else
                        PROXY_PROTOCOL_TRUSTED_CIDRS="$cidrs"
                    fi
                else PROXY_PROTOCOL_TRUSTED_CIDRS=""; fi
                _change_menu_apply PROXY_PROTOCOL _tui_protocol_apply "$PROXY_PROTOCOL" "$PROXY_PROTOCOL_TRUSTED_CIDRS" || true
                press_any_key ;;
            selfmask) tui_selfmask_menu ;;
            certs) tui_certs_menu ;;
            engine) tui_engine_menu ;;
            metrics)
                echo ""
                echo -e "  ${DIM}Порт Prometheus endpoint метрик (только localhost).${NC}"
                echo -e "  ${DIM}Текущий: 127.0.0.1:${PROXY_METRICS_PORT:-9090}${NC}"
                echo ""
                while true; do
                    local _mp; read_line _mp "  ${BOLD}Новый порт метрик [${PROXY_METRICS_PORT:-9090}]:${NC} "
                    [ -z "$_mp" ] && break
                    if validate_port "$_mp"; then
                        if is_port_available "$_mp"; then
                            PROXY_METRICS_PORT="$_mp"
                            save_settings
                            log_success "Порт метрик установлен: ${PROXY_METRICS_PORT}"
                            is_proxy_running && { load_secrets; restart_proxy_container || true; }
                            break
                        else
                            log_error "Порт ${_mp} уже занят, попробуйте другой"
                        fi
                    else
                        log_error "Некорректный порт"
                    fi
                done
                press_any_key ;;
            show_cfg) show_config; press_any_key ;;
            tune)
                run_tune_wizard
                press_any_key ;;
            tg_urls)
                echo -e "  ${BOLD}Пользовательские URL Telegram${NC}"
                echo -e "  ${DIM}Для регионов где core.telegram.org заблокирован${NC}"
                echo ""
                echo -e "  proxy_secret_url:    ${PROXY_SECRET_URL:-${DIM}(по умолчанию)${NC}}"
                echo -e "  proxy_config_v4_url: ${PROXY_CONFIG_V4_URL:-${DIM}(по умолчанию)${NC}}"
                echo -e "  proxy_config_v6_url: ${PROXY_CONFIG_V6_URL:-${DIM}(по умолчанию)${NC}}"
                echo ""
                echo -e "  ${DIM}[1] Установить  [2] Очистить все  [0] Назад${NC}"
                local uc; uc=$(read_choice "выбор" "0")
                case "$uc" in
                    1)
                        echo -e "  ${DIM}[1] secret  [2] config-v4  [3] config-v6${NC}"
                        local uf; uf=$(read_choice "выбор" "1")
                        echo -en "  ${BOLD}URL:${NC} "; local uv; read_line uv
                        if [ -n "$uv" ] && [[ "$uv" =~ ^https?:// ]]; then
                            case "$uf" in
                                1) PROXY_SECRET_URL="$uv" ;;
                                2) PROXY_CONFIG_V4_URL="$uv" ;;
                                3) PROXY_CONFIG_V6_URL="$uv" ;;
                            esac
                            save_settings; log_success "URL установлен"
                            is_proxy_running && { load_secrets; restart_proxy_container || true; }
                        elif [ -n "$uv" ]; then log_error "URL должен начинаться с http:// или https://"; fi ;;
                    2) PROXY_SECRET_URL=""; PROXY_CONFIG_V4_URL=""; PROXY_CONFIG_V6_URL=""
                       save_settings; log_success "URL сброшены"
                       is_proxy_running && { load_secrets; restart_proxy_container || true; } ;;
                esac
                press_any_key ;;
            back) return ;;
        esac
    done
}


_tui_protocol_apply() {
    PROXY_PROTOCOL=$1
    PROXY_PROTOCOL_TRUSTED_CIDRS=$2
    save_settings || return 1
    if is_proxy_running; then _change_restart || return 1; fi
    log_success "PROXY protocol: $PROXY_PROTOCOL"
}
