#!/bin/bash
# MTProxyL — подменю: selfmask 

tui_https_headers_menu() {
    while true; do
        clear_screen
        draw_header "HTTPS-ЗАГОЛОВКИ ($(front_title | tr '[:lower:]' '[:upper:]'))"
        echo ""
        echo -e "  ${DIM}Общие HTTPS-настройки Selfmask и WEB. Свой конфиг и внешний${NC}"
        echo -e "  ${DIM}HAProxy настраиваются вручную.${NC}"
        echo ""
        tui_section "Параметры"
        echo -e "  ${CYAN}[1]${NC}  HSTS                       ${DIM}(${HTTPS_HSTS_ENABLED:-true}; кроме самоподписанных)${NC}"
        echo -e "  ${CYAN}[2]${NC}  Permissions-Policy         ${DIM}(${HTTPS_PERMISSIONS_ENABLED:-true})${NC}"
        front_is nginx && echo -e "  ${CYAN}[3]${NC}  Журнал запросов nginx      ${DIM}(${NGINX_ACCESS_LOG:-false}; /var/log/mtproxyl-nginx/access.log)${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local _c _key _v; _c=$(read_choice "выбор" "0")
        case "$_c" in
            1) _key=HTTPS_HSTS_ENABLED ;;
            2) _key=HTTPS_PERMISSIONS_ENABLED ;;
            3) front_is nginx || return 0; _key=NGINX_ACCESS_LOG ;;
            *) return 0 ;;
        esac
        _v=true; [ "${!_key}" = true ] && _v=false
        settings_set_param "$_key" "$_v"
        press_any_key
    done
}

tui_selfmask_menu() {
    while true; do
        clear_screen
        if [ "${SELFMASK_CERT_MODE:-letsencrypt}" = "selfsigned" ]; then
            draw_header "SELFMASK ($(front_title | tr '[:lower:]' '[:upper:]') + САМОПОДПИСАННЫЙ CERT)"
        else
            draw_header "SELFMASK ($(front_title | tr '[:lower:]' '[:upper:]') + LET'S ENCRYPT)"
        fi
        echo ""

        load_nft_settings 2>/dev/null

        echo -e "  ${BOLD}Статус:${NC}    $(selfmask_status_line 2>/dev/null || echo "${DIM}неизвестно${NC}")"
        echo -e "  ${BOLD}Домен:${NC}     ${SELFMASK_DOMAIN:-${DIM}не задан${NC}}"
        echo -e "  ${BOLD}Тип cert:${NC}  ${SELFMASK_CERT_MODE:-letsencrypt}"
        echo -e "  ${BOLD}Backend:${NC}   127.0.0.1:${SELFMASK_NGINX_BACKEND_PORT:-8444}"
        echo -e "  ${BOLD}TLS:${NC}       $(_selfmask_get_tls_info)"
        echo -e "  ${BOLD}Держатель:${NC} $(front_title) — $(front_source 2>/dev/null)"
        echo -e "  ${BOLD}Свой conf:${NC}  $(nginx_custom_status_line)"

        if [ -n "${SELFMASK_DOMAIN:-}" ] && [ -f "$(_selfmask_cert_dir)/fullchain.pem" ]; then
            echo -e "  ${BOLD}Сертификат:${NC} ${GREEN}найден${NC}"
        else
            echo -e "  ${BOLD}Сертификат:${NC} ${DIM}не найден${NC}"
        fi

        if systemctl is-active "$(front_service)" &>/dev/null; then
            echo -e "  ${BOLD}Служба:${NC}    ${GREEN}активна${NC}"
        else
            echo -e "  ${BOLD}Служба:${NC}    ${DIM}не запущена${NC}"
        fi

        echo ""
        if [ "${SELFMASK_ENABLED:-false}" = "true" ]; then
            echo -e "  ${DIM}Заглушку поднял MTProxyL — поддержка PQ hybrid${NC}"
            echo -e "  ${DIM}(X25519MLKEM768) обеспечена самим backend'ом.${NC}"
        else
            echo -e "  ${DIM}Заглушку поднимает сам MTProxyL, поэтому PQ hybrid${NC}"
            echo -e "  ${DIM}(X25519MLKEM768) поддерживается гарантированно.${NC}"
        fi
        echo -e "  ${DIM}Чужой домен для FakeTLS можно проверить на PQ:${NC}"
        echo -e "  ${DIM}меню ${BOLD}Дополнения${NC}${DIM} → проверка домена, либо ${CYAN}@Sni_checker_bot${NC}${DIM}.${NC}"
        echo ""

        local -a _m=(back)
        tui_section "Управление"
        tui_menu_item _m setup   "$GREEN"  "Настроить / переустановить selfmask"
        tui_menu_item _m disable "$YELLOW" "Отключить selfmask"
        tui_menu_item _m front   "$CYAN"   "Держатель заглушки         ${DIM}($(front_title))${NC}"
        echo ""
        tui_section "Конфигурация и заголовки"
        tui_menu_item _m show_conf "$CYAN" "Показать конфиг $(front_title)"
        tui_menu_item _m custom    "$CYAN" "Свой конфиг $(front_title)"
        tui_menu_item _m headers   "$CYAN" "HTTPS-заголовки$(front_is nginx && echo " и журнал nginx")"
        echo ""
        tui_section "Диагностика и удаление"
        tui_menu_item _m status "$CYAN" "Подробный статус и требования"
        tui_menu_item _m verify "$CYAN" "Проверка selfmask (verify)"
        tui_menu_item _m remove "$RED"  "Полностью удалить сборку PQ nginx"
        if mtdd_mgr_active && mtdd_supports own_tls; then
            tui_menu_item _m own_tls "$CYAN" "Свой TLS mtdd ($(mtdd_own_tls_command status))"
        fi
        tui_menu_item _m certs "$CYAN" "Обслуживание сертификатов (сроки, продление, хук)"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        declare -F tui_show_notice >/dev/null && tui_show_notice
        local choice _act; choice=$(read_choice "выбор" "0")
        if ! _act=$(tui_menu_action _m "$choice"); then
            declare -F tui_set_notice >/dev/null && tui_set_notice "Неверный выбор: ${choice}"
            continue
        fi
        case "$_act" in
            setup) selfmask_setup; press_any_key ;;
            disable) selfmask_disable; press_any_key ;;
            front) tui_front_menu ;;
            show_conf)
                local _conf="$(_selfmask_pq_conf)"
                if [ -f "$_conf" ]; then
                    echo ""
                    draw_header "КОНФИГ $(front_title | tr '[:lower:]' '[:upper:]')"
                    echo ""
                    sed 's/^/  /' "$_conf"
                else
                    log_warn "Конфиг не найден: ${_conf}"
                fi
                press_any_key
                ;;
            custom) tui_nginx_custom_menu ;;
            headers) tui_https_headers_menu ;;
            status) selfmask_show_status; press_any_key ;;
            verify) selfmask_verify; press_any_key ;;
            remove) selfmask_remove_pq_nginx; press_any_key ;;
            own_tls) if mtdd_own_tls_active; then mtdd_own_tls_command off; else mtdd_own_tls_command on; fi
                press_any_key ;;
            certs) tui_certs_menu ;;
            back) return ;;
        esac
    done
}

tui_nginx_custom_menu() {
    while true; do
        clear_screen
        draw_header "СВОЙ КОНФИГ $(front_title | tr '[:lower:]' '[:upper:]')"
        echo ""
        echo -e "  ${BOLD}Статус:${NC} $(nginx_custom_status_line)"
        echo -e "  ${BOLD}Файл:${NC}   $(front_custom_file)"
        echo ""
        echo -e "  ${DIM}При включённом режиме MTProxyL не перезаписывает этот файл.${NC}"
        echo -e "  ${DIM}Изменения настроек нужно переносить в него вручную или${NC}"
        echo -e "  ${DIM}переписать его актуальным конфигом — пункт [5].${NC}"
        echo ""
        tui_section "Управление"
        if nginx_custom_active; then
            echo -e "  ${YELLOW}[1]${NC}  Выключить режим"
        else
            echo -e "  ${GREEN}[1]${NC}  Включить режим"
        fi
        echo -e "  ${CYAN}[2]${NC}  Редактировать"
        echo -e "  ${CYAN}[3]${NC}  Показать конфиг"
        echo -e "  ${CYAN}[4]${NC}  Проверить конфиг"
        echo -e "  ${YELLOW}[5]${NC}  Переписать актуальным      ${DIM}(из настроек MTProxyL, копия в .bak)${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""

        local _choice; _choice=$(read_choice "выбор" "0")
        case "$_choice" in
            1)
                if nginx_custom_active; then
                    nginx_custom_disable
                else
                    nginx_custom_enable
                fi
                press_any_key
                ;;
            2) nginx_custom_edit; press_any_key ;;
            3)
                echo ""
                draw_header "СВОЙ КОНФИГ"
                echo ""
                nginx_custom_show | sed 's/^/  /'
                press_any_key
                ;;
            4) nginx_custom_test; press_any_key ;;
            5) nginx_custom_reset; press_any_key ;;
            0|"") return ;;
        esac
    done
}

tui_front_menu() {
    clear_screen
    draw_header "ДЕРЖАТЕЛЬ ЗАГЛУШКИ"
    front_show_status
    echo -e "  ${DIM}Держит сайт Selfmask, публичный TLS WEB Proxy и порт 80 для сертификата.${NC}"
    echo ""
    tui_section "Выбор держателя"
    echo -e "  ${CYAN}[1]${NC}  nginx                      ${DIM}(OpenSSL ${SELFMASK_PQ_OPENSSL_VERSION})${NC}"
    echo -e "  ${CYAN}[2]${NC}  Caddy                      ${DIM}(с модулем layer4)${NC}"
    echo -e "  ${CYAN}[3]${NC}  HAProxy                    ${DIM}(OpenSSL 3.5.7 + mtproxyl-static)${NC}"
    echo ""
    tui_section "Обслуживание"
    echo -e "  ${GREEN}[4]${NC}  Переустановить сборку $(front_title)"
    echo ""
    echo -e "  ${DIM}[0]${NC}  Назад"
    echo ""
    local _c; _c=$(read_choice "выбор" "0")
    case "$_c" in
        1) front_switch nginx ;;
        2) front_switch caddy ;;
        3) front_switch haproxy ;;
        4) front_update ;;
        *) return 0 ;;
    esac
    press_any_key
}
