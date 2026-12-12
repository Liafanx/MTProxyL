#!/bin/bash

# MTProxyL — меню WEB Proxy

_tui_web_layout_menu() {
    echo ""
    echo -e "  ${BOLD}Раскладка портов${NC}"
    echo ""
    echo -e "  ${CYAN}[1]${NC}  shared — WEB и обычный прокси на одном порту"
    echo -e "       ${DIM}$(web_frontend_has_haproxy && echo 'HAProxy' || front_title) разбирает SNI. Домен WEB должен отличаться от домена${NC}"
    echo -e "       ${DIM}маскировки.${NC}"
    echo ""
    echo -e "  ${CYAN}[2]${NC}  split — у WEB свой порт"
    echo -e "       ${DIM}Движок остаётся на своём порту напрямую. stream не нужен,${NC}"
    echo -e "       ${DIM}домены могут совпадать, zapret2 и лимитер WEB не задевают.${NC}"
    echo ""
    echo -e "  ${DIM}[0]${NC}  Отмена"
    echo ""
    local _c; _c=$(read_choice "выбор" "0")
    case "$_c" in
        1) web_set_param WEB_LAYOUT shared ;;
        2)
            web_set_param WEB_LAYOUT split || return 0
            echo ""
            if web_uses_managed_nginx; then
                local _p; read_line _p "  ${BOLD}Публичный порт WEB [${WEB_PUBLIC_PORT:-443}]:${NC} "
                [ -n "$_p" ] && web_set_param WEB_PUBLIC_PORT "$_p"
            fi
            # Порт прокси менять здесь нельзя: за ним тянутся ссылки, гео и фиксы.
            if [ "${PROXY_PORT:-443}" = "$(web_public_port)" ]; then
                echo ""
                log_warn "У прокси и WEB сейчас один порт ${PROXY_PORT}"
                log_info "Переведите прокси на другой: mtproxyl settings set PROXY_PORT <порт>"
            fi ;;
        *) return 0 ;;
    esac
}

_tui_web_frontend_menu() {
    echo ""
    if mtdd_web_direct_requested; then
        echo -e "  ${BOLD}Сервер заглушки mtdd${NC}"
    else
        echo -e "  ${BOLD}Frontend WEB Proxy${NC}"
    fi
    echo ""
    echo -e "  ${CYAN}[1]${NC}  nginx MTProxyL"
    echo -e "  ${CYAN}[2]${NC}  Caddy MTProxyL"
    echo -e "  ${CYAN}[3]${NC}  HAProxy MTProxyL"
    if ! mtdd_web_direct_requested; then
        echo -e "  ${CYAN}[4]${NC}  внешний HAProxy"
        echo -e "  ${CYAN}[5]${NC}  внешний HAProxy → nginx MTProxyL"
    fi
    echo ""
    echo -e "  ${DIM}[0]${NC}  Отмена"
    echo ""
    local _cur=1
    front_is caddy && _cur=2
    front_is haproxy && _cur=3
    web_frontend_is_haproxy && _cur=4
    web_frontend_is_haproxy_nginx && _cur=5
    local _c; _c=$(read_choice "выбор" "$_cur")
    case "$_c" in
        1) web_set_frontend nginx ;;
        2) web_set_frontend caddy ;;
        3) web_set_frontend haproxy ;;
        5) web_set_frontend external-nginx ;;
        4)
            local _cert; read_line _cert "  ${BOLD}PEM сертификат + ключ [$(web_haproxy_cert)]:${NC} "
            web_set_frontend external "$_cert"
            ;;
        *) return 0 ;;
    esac
}

_tui_web_carrier_title() {
    case "$1" in
        websocket)       echo "один сокет на все потоки, стабильный" ;;
        websocket-lanes) echo "отдельный сокет на каждый поток" ;;
        https-lanes)     echo "потоки не блокируют друг друга, нужен HTTP/2" ;;
        https)           echo "максимальная совместимость, единственный у iOS" ;;
    esac
}

_tui_web_carrier_main_menu() {
    local WEB_CARRIER_ALL="$WEB_CARRIER_ALL"
    web_is_mtdd && WEB_CARRIER_ALL="websocket https"
    echo ""
    echo -e "  ${BOLD}Основной carrier${NC}"
    echo -e "  ${DIM}Клиент пробует его первым. При выключенном переборе работает только он.${NC}"
    echo ""
    local _i=1 _c
    for _c in $WEB_CARRIER_ALL; do
        echo -e "  ${CYAN}[${_i}]${NC}  ${_c}  ${DIM}$(_tui_web_carrier_title "$_c")${NC}"
        _i=$((_i + 1))
    done
    echo ""
    echo -e "  ${DIM}[0]${NC}  Отмена"
    echo ""
    local _n; _n=$(read_choice "выбор" "0")
    case "$_n" in
        1|2|3|4) web_set_param WEB_CARRIER "$(echo $WEB_CARRIER_ALL | cut -d' ' -f"$_n")" ;;
    esac
}

# Пункт перебора включается в конец очереди и выключается с места: порядок
# перебора — порядок включения. Точная перестановка — в панели или web set.
_tui_web_carrier_menu() {
    if web_is_mtdd; then
        if ! mtdd_supports carriers; then _tui_web_carrier_main_menu; return; fi
        local order
        read_line order "  Порядок (websocket,https или https,websocket): " "$(web_carriers_saved)"
        web_set_param WEB_CARRIERS "$order"
        press_any_key
        return
    fi
    while true; do
        clear_screen
        draw_header "ТРАНСПОРТ CARRIER"
        echo ""
        echo -e "  Основной   ${BOLD}${WEB_CARRIER:-websocket}${NC}"
        echo -e "  Порядок    $(web_carriers_chain)"
        web_engine_supports_carriers || echo -e "  ${YELLOW}Перебор работает с telemt ${WEB_CARRIERS_MIN_ENGINE_VERSION}+, сейчас $(web_engine_version)${NC}"
        echo ""
        echo -e "  ${DIM}Клиент с перебором пробует сначала основной, затем запасные по порядку.${NC}"
        echo -e "  ${DIM}Клиенты без перебора (и iOS) берут последний в цепочке (лучше ставить https в конец).${NC}"
        echo ""
        local _i=1 _c _on _pos _list
        _list=$(web_carriers_effective)
        for _c in $WEB_CARRIER_ALL; do
            if [ "$_c" = "${WEB_CARRIER:-websocket}" ]; then
                _on="${DIM}основной (#1)${NC}"
            else
                _pos=$(tr ',' '\n' <<< "$_list" | grep -nx -- "$_c" | cut -d: -f1)
                [ -n "$_pos" ] && _on="${GREEN}запасной (#$(( _pos + 1 )))${NC}" || _on="${DIM}выключен${NC}"
            fi
            echo -e "  ${CYAN}[${_i}]${NC}  $(printf '%-16s' "$_c") ${_on}"
            _i=$((_i + 1))
        done
        echo ""
        echo -e "  ${CYAN}[5]${NC}  Сменить основной"
        echo -e "  ${CYAN}[6]${NC}  Выключить перебор"
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local _n; _n=$(read_choice "выбор" "0")
        case "$_n" in
            1|2|3|4)
                _c=$(echo $WEB_CARRIER_ALL | cut -d' ' -f"$_n")
                [ "$_c" = "${WEB_CARRIER:-websocket}" ] && continue
                if tr ',' '\n' <<< "$_list" | grep -qx -- "$_c"; then
                    _list=$(tr ',' '\n' <<< "$_list" | grep -vx -- "$_c" | paste -sd, -)
                else
                    _list="${_list:+${_list},}${_c}"
                fi
                web_set_param WEB_CARRIERS "${_list:-none}" >/dev/null ;;
            5) _tui_web_carrier_main_menu; press_any_key ;;
            6) web_set_param WEB_CARRIERS none >/dev/null ;;
            *) web_is_enabled && log_info "Примените заново в меню WEB"; return 0 ;;
        esac
    done
}

_tui_web_decoy_menu() {
    echo ""
    echo -e "  ${BOLD}Сайт-заглушка WEB${NC}"
    echo ""
    echo -e "  ${CYAN}[1]${NC}  Выключить ${DIM}— пустой ответ, по умолчанию${NC}"
    echo -e "  ${CYAN}[2]${NC}  Статический сайт или шаблон"
    echo -e "  ${CYAN}[3]${NC}  Приватный HTTP-origin"
    echo ""
    echo -e "  ${DIM}[0]${NC}  Отмена"
    local _c; _c=$(read_choice "выбор" "0")
    case "$_c" in
        1) web_set_param WEB_DECOY_MODE empty ;;
        2)
            web_set_param WEB_DECOY_MODE static_directory || return 0
            installer_pick_web_site || return 0
            web_set_param WEB_DECOY_SOURCE "$SELFMASK_SITE_SOURCE"
            ;;
        3)
            local _upstream; read_line _upstream "  ${BOLD}HTTP-origin [${WEB_DECOY_UPSTREAM:-http://127.0.0.1:18081}]:${NC} "
            [ -z "$_upstream" ] && _upstream="${WEB_DECOY_UPSTREAM:-http://127.0.0.1:18081}"
            web_set_param WEB_DECOY_UPSTREAM "$_upstream" || return 0
            web_set_param WEB_DECOY_MODE http_upstream
            ;;
    esac
}

_tui_web_base_path_menu() {
    echo ""
    echo -e "  ${DIM}Путь прячет WEB-эндпоинты: корень домена отдаёт заглушку, а WEB работает${NC}"
    echo -e "  ${DIM}только под /путь/. Нужен telemt ${WEB_PATH_MIN_ENGINE_VERSION}+. После смены все ссылки tg://webproxy${NC}"
    echo -e "  ${DIM}меняются — их нужно раздать заново. «-» — вернуть WEB в корень.${NC}"
    echo ""
    local _p; read_line _p "  ${BOLD}Путь, например app/sync [${WEB_BASE_PATH:-корень}]:${NC} "
    _p="${_p#/}"; _p="${_p%/}"
    case "$_p" in
        "") return 0 ;;
        -) _p="" ;;
    esac
    web_set_param WEB_BASE_PATH "$_p"
}

tui_web_menu() {
    while true; do
        clear_screen
        draw_header "WEB PROXY"
        load_secrets 2>/dev/null || true
        web_status_print

        if _web_target_foreign_shown; then
            echo -e "  ${CYAN}[1]${NC}  Ссылки tg://webproxy"
            echo -e "  ${CYAN}[2]${NC}  Синхронизировать профили пользователей в конфиг цели"
            echo ""
            echo -e "  ${DIM}[0]${NC}  Назад"
            echo ""
            local _fc; _fc=$(read_choice "выбор" "0")
            case "$_fc" in
                1) web_links_print; press_any_key ;;
                2) web_sync_profiles; press_any_key ;;
                0|"") return 0 ;;
            esac
            continue
        fi

        local _rean=false
        web_is_reanimator && _rean=true

        tui_section "Управление"
        if web_is_enabled && ! web_can_disable; then
            echo -e "  ${CYAN}[1]${NC}  Применить заново"
        elif web_is_enabled; then
            echo -e "  ${YELLOW}[1]${NC}  Выключить"
        else
            echo -e "  ${GREEN}[1]${NC}  Включить"
        fi
        web_is_enabled && web_can_disable && echo -e "  ${CYAN}[2]${NC}  Применить заново           ${DIM}(пересобрать конфиги без выключения)${NC}"
        echo -e "  ${CYAN}[3]${NC}  Ссылки tg://webproxy"
        echo ""
        tui_section "Транспорт, домены и frontend"
        if [ "$_rean" = false ]; then
            echo -e "  ${CYAN}[4]${NC}  Режим                      ${DIM}($(proxy_transport_mode_title))${NC}"
            if mtproto_is_enabled; then
                echo -e "  ${CYAN}[5]${NC}  Раскладка портов           ${DIM}(${WEB_LAYOUT:-shared})${NC}"
            else
                echo -e "  ${DIM}[5]  Раскладка не нужна без обычного MTProto${NC}"
            fi
        fi
        echo -e "  ${CYAN}[6]${NC}  Транспорт carrier          ${DIM}($(web_carriers_chain))${NC}"
        [ "$_rean" = false ] && echo -e "  ${CYAN}[7]${NC}  Frontend                   ${DIM}($(web_frontend_title))${NC}"
        echo -e "  ${CYAN}[8]${NC}  Домен                      ${DIM}($(web_domain 2>/dev/null || echo '—'))${NC}"
        echo -e "  ${CYAN}[9]${NC}  Дополнительные WEB-домены  ${DIM}(${WEB_HOSTS:-нет})${NC}"
        echo -e "  ${CYAN}[10]${NC} Путь WEB                   ${DIM}($([ -n "${WEB_BASE_PATH:-}" ] && echo "/${WEB_BASE_PATH}/" || echo "корень /"))${NC}"
        [ "$_rean" = false ] && echo -e "  ${CYAN}[11]${NC} Проверка A-записи домена   ${DIM}($(web_dns_check_disabled && echo "выключена" || echo "включена"))${NC}"
        echo ""
        tui_section "Заглушка, конфиг и диагностика"
        local _decoy_label="выключена"
        case "${WEB_DECOY_MODE:-empty}" in
            static_directory) _decoy_label=$(_selfmask_template_label "${SELFMASK_SITE_SOURCE:-stub}") ;;
            http_upstream) _decoy_label="HTTP-origin" ;;
        esac
        echo -e "  ${CYAN}[12]${NC} Заглушка                   ${DIM}(${_decoy_label})${NC}"
        if web_frontend_has_haproxy; then
            echo -e "  ${CYAN}[13]${NC} Конфигурация HAProxy"
        else
            echo -e "  ${CYAN}[13]${NC} Свой конфиг $(front_title)         ${DIM}($(nginx_custom_status_line))${NC}"
        fi
        echo -e "  ${CYAN}[14]${NC} HTTPS-заголовки$(front_is nginx && echo " и журнал nginx")"
        if web_is_mtdd; then
            echo -e "  ${CYAN}[15]${NC} Экспертные параметры WEB mtdd"
            echo -e "  ${CYAN}[16]${NC} Встроенный TLS mtdd        ${DIM}(PEM-файлы)${NC}"
            if mtdd_mgr_active; then
                echo -e "  ${CYAN}[17]${NC} Прямой WEB/TLS на mtdd     ${DIM}($(mtdd_web_direct_requested && echo 'включён' || echo 'выключен'))${NC}"
            fi
            mtdd_supports http2 && echo -e "  ${CYAN}[18]${NC} HTTP/2 на своём TLS (${WEB_MTDD_HTTP2:-auto})"
            mtdd_supports webrtc && echo -e "  ${CYAN}[19]${NC} WebRTC для Android (${WEB_MTDD_RTC:-auto})"
        else
            echo -e "  ${CYAN}[15]${NC} Диагностика /web-status    ${DIM}($([ "${WEB_DEBUG:-false}" = "true" ] && echo "включена" || echo "выключена"))${NC}"
            echo -e "  ${CYAN}[16]${NC} Отчёты bridge в /web-status ${DIM}($([ "${WEB_DEBUG_SIDEBAND:-false}" = "true" ] && echo "включены" || echo "выключены"))${NC}"
        fi
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local _c; _c=$(read_choice "выбор" "0")

        case "$_c" in
            1)
                if web_is_enabled && ! web_can_disable; then web_enable
                elif web_is_enabled; then web_disable
                else
                    [ "$_rean" = false ] && ! web_frontend_has_haproxy && front_pick_tui
                    web_enable
                fi
                press_any_key ;;
            2) web_is_enabled && web_enable; press_any_key ;;
            3) web_links_print; press_any_key ;;
            4)
                [ "$_rean" = false ] || continue
                echo ""
                echo -e "  ${CYAN}[1]${NC} Только WEB"
                echo -e "  ${CYAN}[2]${NC} MTProto + WEB"
                local _m; _m=$(read_choice "выбор" "$([ "${PROXY_MODE:-mtproto}" = web ] && echo 1 || echo 2)")
                case "$_m" in 1) web_set_proxy_mode web ;; 2) web_set_proxy_mode combined ;; esac
                press_any_key ;;
            5) [ "$_rean" = false ] || continue; mtproto_is_enabled && _tui_web_layout_menu; press_any_key ;;
            6) _tui_web_carrier_menu; press_any_key ;;
            7) [ "$_rean" = false ] || continue; _tui_web_frontend_menu; press_any_key ;;
            8)
                echo ""
                if [ "${SELFMASK_ENABLED:-false}" = "true" ]; then
                    echo -e "  ${DIM}Пусто — взять поддомен web.<домен Selfmask>${NC}"
                else
                    echo -e "  ${DIM}Без Selfmask нужен собственный домен с A-записью на сервер.${NC}"
                fi
                local _d; read_line _d "  ${BOLD}Домен WEB [$(web_domain 2>/dev/null)]:${NC} "
                web_set_param WEB_DOMAIN "$_d"
                press_any_key ;;
            9)
                local _hosts
                read_line _hosts "  ${BOLD}Домены через запятую, пусто — убрать дополнительные:${NC} "
                web_set_param WEB_HOSTS "$_hosts"
                press_any_key ;;
            10) _tui_web_base_path_menu; press_any_key ;;
            11)
                [ "$_rean" = false ] || continue
                if web_dns_check_disabled; then
                    web_set_param WEB_DNS_CHECK true
                else
                    echo -e "  ${DIM}Для домена за CDN или балансировщиком: A-запись ведёт на них, а не на этот сервер.${NC}"
                    echo -e "  ${DIM}Они должны пропускать HTTPS (и для сертификата — HTTP :80) на этот сервер.${NC}"
                    web_set_param WEB_DNS_CHECK false
                fi
                press_any_key ;;
            12) _tui_web_decoy_menu; press_any_key ;;
            13)
                if web_frontend_has_haproxy; then
                    echo ""
                    web_haproxy_config
                    press_any_key
                else
                    tui_nginx_custom_menu
                fi ;;
            14) tui_https_headers_menu ;;
            15)
                if web_is_mtdd; then
                    tui_mtdd_expert_menu web
                else
                    if [ "${WEB_DEBUG:-false}" = "true" ]; then
                        web_set_param WEB_DEBUG false
                    else
                        web_set_param WEB_DEBUG true
                        echo ""
                        log_info "Страница: http://127.0.0.1:${PROXY_API_PORT:-9091}/web-status"
                        log_info "Нужен заголовок Authorization из [server.api] конфига движка"
                    fi
                    press_any_key
                fi ;;
            16)
                if web_is_mtdd; then
                    local _cert _key
                    read_line _cert "  PEM-сертификат (off — отключить TLS mtdd): "
                    if [ "$_cert" = off ]; then mtdd_web_tls off
                    elif [ -n "$_cert" ]; then
                        read_line _key "  PEM-ключ: "
                        mtdd_web_tls "$_cert" "$_key"
                    fi
                    press_any_key
                else
                    if [ "${WEB_DEBUG_SIDEBAND:-false}" = "true" ]; then
                        web_set_param WEB_DEBUG_SIDEBAND false
                    else
                        web_set_param WEB_DEBUG_SIDEBAND true
                    fi
                    press_any_key
                fi ;;
            18)
                web_is_mtdd && mtdd_supports http2 || continue
                if [ "${WEB_MTDD_HTTP2:-auto}" = true ]; then mtdd_transport_command http2 off; else mtdd_transport_command http2 on; fi
                press_any_key ;;
            19)
                web_is_mtdd && mtdd_supports webrtc || continue
                local rtc order
                read_line rtc "  Внешний IPv4@0.0.0.0:443[,0.0.0.0:3478] или off: "
                if [ "$rtc" = off ]; then mtdd_transport_command webrtc off
                elif [ -n "$rtc" ]; then
                    read_line order "  Носители по порядку: " "websocket,webrtc,https"
                    mtdd_transport_command webrtc on "$rtc" "$order"
                fi
                press_any_key ;;
            17)
                mtdd_mgr_active || continue
                if mtdd_web_direct_requested; then mtdd_web_direct_command off; else mtdd_web_direct_command on; fi
                press_any_key ;;
            0|"") return 0 ;;
        esac
    done
}
