#!/bin/bash

# MTProxyL — WEB Proxy (движок telemt 3.5.1+)
# Движок TLS не терминирует: nginx MTProxyL либо внешний HAProxy отдаёт
# обычный HTTP/1.1 на приватный listener transport = "web".

web_is_mtdd() { declare -F engine_is_mtdd >/dev/null && engine_is_mtdd; }
WEB_MIN_ENGINE_VERSION="3.5.1"
WEB_SITE_REDEPLOY_MARKER="${INSTALL_DIR}/.web-site-redeploy"
source "${BASH_SOURCE[0]%/*}/web_hosts.sh"

# В реаниматоре WEB цели ведёт отдельный флаг: WEB_ENABLED остаётся от
# менеджера и к цели не относится. Раскладка там выбирается сама: только
# nginx MTProxyL, обычный MTProto остаётся всегда.
web_is_enabled() {
    if web_is_reanimator; then [ "${WEB_TARGET_ENABLED:-false}" = "true" ]; return; fi
    [ "${WEB_ENABLED:-false}" = "true" ]
}
mtproto_is_enabled() { web_is_reanimator || [ "${PROXY_MODE:-mtproto}" != "web" ]; }
web_is_only_mode() { ! web_is_reanimator && [ "${PROXY_MODE:-mtproto}" = "web" ]; }
web_frontend_is_haproxy() { ! web_is_reanimator && front_is nginx && [ "${WEB_FRONTEND:-nginx}" = "haproxy" ]; }
# HAProxy держит публичный порт, но TLS и заглушку по-прежнему обслуживает
# nginx MTProxyL: клиент приходит в него по PROXY protocol с приватного порта.
web_frontend_is_haproxy_nginx() { ! web_is_reanimator && front_is nginx && [ "${WEB_FRONTEND:-nginx}" = "haproxy-nginx" ]; }
web_frontend_has_haproxy() { web_frontend_is_haproxy || web_frontend_is_haproxy_nginx; }
# При direct HAProxy на другом узле публичный DNS закономерно указывает на него,
# а не на сервер MTProxyL. Нелокальный bind — явный признак такой схемы.
web_dns_must_point_to_this_server() {
    web_dns_check_disabled && return 1
    web_frontend_is_haproxy && [ "${WEB_LISTEN_ADDR:-127.0.0.1}" != "127.0.0.1" ] && return 1
    return 0
}
# A-запись WEB-домена не сверяем: перед сервером CDN или балансировщик.
web_dns_check_disabled() { [ "${WEB_DNS_CHECK:-true}" = "false" ]; }

web_frontend_title() {
    if web_frontend_is_haproxy; then echo "внешний HAProxy"
    elif web_frontend_is_haproxy_nginx; then echo "внешний HAProxy → nginx MTProxyL"
    else echo "$(front_title) MTProxyL"; fi
}
web_uses_managed_nginx() { ! web_frontend_is_haproxy; }
web_can_disable() { mtproto_is_enabled && { web_uses_managed_nginx || web_layout_is_split; }; }

proxy_transport_mode_title() {
    if web_is_reanimator; then web_is_enabled && echo "MTProto + WEB" || echo "Только MTProto"; return; fi
    case "${PROXY_MODE:-mtproto}" in
        web) echo "Только WEB" ;;
        combined) echo "MTProto + WEB" ;;
        *) echo "Только MTProto" ;;
    esac
}

# shared — один публичный порт на двоих, nginx разводит по SNI.
# split — у WEB свой порт, движок остаётся на PROXY_PORT напрямую.
# У цели не на 443 обычный MTProto остаётся на своём порту — это split.
web_layout_is_split() {
    if web_is_reanimator; then [ "$(web_target_public_port)" != "443" ]; return; fi
    [ "${WEB_LAYOUT:-shared}" = "split" ]
}
# Публичный порт слушает nginx сам. За HAProxy он всегда сидит на приватном,
# поэтому «прямой» раскладки там нет ни в split, ни в WEB-only.
web_frontend_is_direct() {
    if web_is_mtdd && declare -F web_mtdd_native_tls >/dev/null && web_mtdd_native_tls; then return 1; fi
    web_frontend_is_haproxy_nginx && return 1
    web_is_only_mode || web_layout_is_split
}

# Порт, на который приходит клиент WEB. В ссылку он не пишется, но именно
# он идёт в public_addr.
web_public_port() {
    if mtdd_web_direct_active 2>/dev/null && web_is_only_mode; then echo "${WEB_PUBLIC_PORT:-443}"; return; fi
    if web_is_mtdd && web_mtdd_native_tls && web_layout_is_split; then echo "${WEB_PUBLIC_PORT:-443}"; return; fi
    web_is_reanimator && { echo 443; return 0; }
    web_frontend_has_haproxy && { echo 443; return 0; }
    if web_frontend_is_direct; then echo "${WEB_PUBLIC_PORT:-443}"; else echo "${PROXY_PORT:-443}"; fi
}

web_haproxy_cert() {
    if [ -n "${WEB_HAPROXY_CERT:-}" ]; then
        echo "$WEB_HAPROXY_CERT"
        return 0
    fi
    local _domain; _domain=$(web_domain 2>/dev/null)
    echo "/etc/haproxy/certs/${_domain:-web-proxy}.pem"
}

# В shared имя WEB обязано отличаться от домена маскировки: FakeTLS-клиент шлёт
# в SNI именно tls_domain, и ssl_preread отправил бы его в nginx вместо движка.
# В split порты разные, и совпадение безобидно. Поддомен берём по умолчанию в
# обоих режимах — так переключение раскладки не меняет ссылки.
web_domain() {
    if [ -n "${WEB_DOMAIN:-}" ]; then echo "${WEB_DOMAIN,,}"; return 0; fi
    local _base="${SELFMASK_DOMAIN:-}"
    [ -n "$_base" ] || return 1
    echo "web.${_base,,}"
}

web_mekodoom_dir() {
    if web_is_reanimator; then echo /var/lib/mtproxyl-web/mekodoom
    else echo "$INSTALL_DIR/web-mekodoom"; fi
}
web_decoy_dir() {
    if [ "${WEB_DECOY_MODE:-}" = mekodoom ]; then web_mekodoom_dir
    else echo "${WEB_DECOY_DIR:-${SELFMASK_SITE_DIR:-/var/www/mtproxyl-selfmask}}"; fi
}
web_decoy_source() {
    if [ "${WEB_DECOY_MODE:-}" = mekodoom ]; then echo mekodoom
    else echo "${SELFMASK_SITE_SOURCE:-stub}"; fi
}
web_decoy_static() {
    case "${WEB_DECOY_MODE:-}" in static_directory|mekodoom) return 0 ;; *) return 1 ;; esac
}

# Цель может работать не от root, а каталог MTProxyL закрыт: пустую заглушку
# для неё держим в общедоступном месте.
web_empty_decoy_dir() {
    if web_is_reanimator; then echo "/var/lib/mtproxyl-web/empty"; else echo "${INSTALL_DIR}/web-empty"; fi
}
web_effective_decoy_dir() {
    [ "${WEB_DECOY_MODE:-empty}" = "empty" ] && web_empty_decoy_dir || web_decoy_dir
}

_web_prepare_empty_decoy() {
    local _dir; _dir=$(web_empty_decoy_dir)
    mkdir -p "$_dir"
    web_is_reanimator && chmod 755 "$(dirname "$_dir")" "$_dir"
    find "$_dir" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
    install -m 0644 /dev/null "${_dir}/index.html"
    install -m 0644 /dev/null "${_dir}/404.html"
}

# Своя страница 404 приходит вместе с сайтом; пустой файл нужен, только
# если её нет — иначе неизвестный путь отдавал бы чужой ответ.
_web_ensure_404() {
    local _file="$(web_decoy_dir)/404.html"
    [ -e "$_file" ] || install -m 0644 /dev/null "$_file"
}

# Домен маскировки FakeTLS — с ним WEB совпасть не может.
web_faketls_domain() {
    if web_is_reanimator; then _target_tls_domain 2>/dev/null; return 0; fi
    echo "${PROXY_DOMAIN:-${SELFMASK_DOMAIN:-}}"
}

# Адрес 0.0.0.0 годится только для bind. Локальные nginx/HAProxy и проверки
# должны подключаться к loopback; при конкретном частном адресе используют его.
web_listener_connect_addr() {
    [ "${WEB_LISTEN_ADDR:-127.0.0.1}" = "0.0.0.0" ] \
        && echo "127.0.0.1" || echo "${WEB_LISTEN_ADDR:-127.0.0.1}"
}

# settings.conf хранит список без TOML-скобок и кавычек. Валидатор не допускает
# кавычек и пробелов внутри элемента, поэтому здесь достаточно безопасно
# разложить CSV в строковый массив.
web_trusted_proxy_cidrs_toml() {
    local _raw="${1:-${WEB_TRUSTED_PROXY_CIDRS:-127.0.0.1/32}}" _item _out=""
    local -a _items=()
    local _old_ifs="$IFS"
    IFS=',' read -ra _items <<< "$_raw"
    IFS="$_old_ifs"
    for _item in "${_items[@]}"; do
        _item="${_item//[[:space:]]/}"
        [ -n "$_out" ] && _out+=", "
        _out+="\"${_item}\""
    done
    printf '[%s]' "$_out"
}

# В shared обычный MTProxy-listener тоже принимает PROXY protocol от того же
# frontend. Явный trust list закрывает подмену клиентского IP, особенно когда
# HAProxy находится не на этой машине. Отдельная общая настройка имеет приоритет.
web_proxy_protocol_trusted_toml() {
    mtproto_is_enabled && ! web_layout_is_split || return 0
    local _cidrs="${PROXY_PROTOCOL_TRUSTED_CIDRS:-${WEB_TRUSTED_PROXY_CIDRS:-127.0.0.1/32}}"
    printf 'proxy_protocol_trusted_cidrs = %s\n' "$(web_trusted_proxy_cidrs_toml "$_cidrs")"
}

# Каталог отдельного сертификата WEB. Он появляется, только если общий с
# Selfmask выпустить не удалось: тогда имена развязываются, и проблема с одним
# доменом перестаёт блокировать второй.
web_own_cert_dir() {
    local _d; _d=$(web_domain 2>/dev/null) || return 1
    [ -n "$_d" ] || return 1
    echo "/etc/letsencrypt/live/${_d}"
}

web_has_own_cert() {
    local _dir; _dir=$(web_own_cert_dir) || return 1
    [ -f "${_dir}/fullchain.pem" ] && [ -f "${_dir}/privkey.pem" ]
}

web_needs_separate_cert() {
    if [ "${SELFMASK_CERT_MODE:-}" = external ]; then web_uses_managed_nginx; return; fi
    [ "${SELFMASK_CERT_MODE:-letsencrypt}" = selfsigned ] && mtdd_mgr_active && web_uses_managed_nginx
}

web_cert_dir() {
    if web_needs_separate_cert || web_has_own_cert; then web_own_cert_dir; else _selfmask_cert_dir; fi
}

# Клиент приходит снаружи, поэтому адресом сервера может быть только
# маршрутизируемый IP. Loopback и частные сети сюда попадали через /etc/hosts:
# домен прокси разрешался в 127.0.0.1, и проверка домена сравнивала A-запись
# с локальной заглушкой.
_web_ip_is_routable() {
    local _ip="$1"
    validate_ip_literal "$_ip" 2>/dev/null || return 1
    case "$_ip" in
        127.*|0.*|10.*|192.168.*|169.254.*|100.6[4-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*) return 1 ;;
        172.1[6-9].*|172.2[0-9].*|172.3[01].*) return 1 ;;
    esac
    return 0
}

# Адрес самого сервера, определяемый мимо WEB-домена. Нужен именно так: сверять
# A-запись домена с ней же — тавтология, которая никогда не срабатывает.
web_server_ip() {
    local _ip
    [ -n "${PROXY_BIND_IP:-}" ] && { echo "$PROXY_BIND_IP"; return 0; }
    _ip="${CUSTOM_IP:-}"
    _web_ip_is_routable "$_ip" && { echo "$_ip"; return 0; }
    # CUSTOM_IP бывает доменом прокси — он указывает на этот же сервер.
    if [ -n "$_ip" ]; then
        local _r; _r=$(getent ahostsv4 "$_ip" 2>/dev/null | awk '{print $1; exit}')
        _web_ip_is_routable "$_r" && { echo "$_r"; return 0; }
    fi
    _ip=$(CUSTOM_IP="" get_public_ip 2>/dev/null)
    _web_ip_is_routable "$_ip" && { echo "$_ip"; return 0; }
    _ip=$(ip -4 -o addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 \
        | while read -r _a; do _web_ip_is_routable "$_a" && { echo "$_a"; break; }; done)
    validate_ip_literal "$_ip" 2>/dev/null && { echo "$_ip"; return 0; }
    return 1
}

# Публичный DNS спрашиваем по HTTPS: локальный split-DNS может намеренно
# возвращать частный адрес, которого внешние клиенты и Let's Encrypt не видят.
_web_doh_ipv4() {
    local _d="$1" _json _endpoint _answered="false"
    for _endpoint in "https://dns.google/resolve" "https://cloudflare-dns.com/dns-query"; do
        _json=$(curl -fsSL --connect-timeout 2 --max-time 3 -G -H 'accept: application/dns-json' \
            --data-urlencode "name=${_d}" --data-urlencode 'type=A' "$_endpoint" 2>/dev/null) || continue
        grep -q '"Status"' <<< "$_json" || continue
        _answered="true"
        grep -Eq '"Status"[[:space:]]*:[[:space:]]*0' <<< "$_json" || continue
        grep -oE '"data"[[:space:]]*:[[:space:]]*"[0-9]{1,3}(\.[0-9]{1,3}){3}"' <<< "$_json" \
            | grep -oE '[0-9]{1,3}(\.[0-9]{1,3}){3}' | sort -u
        return 0
    done
    [ "$_answered" = "true" ] && return 0
    return 1
}

web_domain_ips() {
    if [ "${PROXY_IPV6:-auto}" = true ]; then
        local _host; _host=$(web_domain) || return 1
        { _web_domain_ipv4 || :; getent ahostsv6 "$_host" 2>/dev/null | awk '$1 ~ /:/ && $1 !~ /[.]/ {print $1}'; } | awk 'NF && !seen[$0]++'
    else
        _web_domain_ipv4
    fi
}

_web_domain_ipv4() {
    local _d _ips _resolver; _d=$(web_domain) || return 1
    [ -n "$_d" ] || return 1
    if command -v curl >/dev/null 2>&1 && _ips=$(_web_doh_ipv4 "$_d"); then
        printf '%s\n' "$_ips" | sed '/^$/d'
        return 0
    fi
    if command -v dig >/dev/null 2>&1; then
        for _resolver in 1.1.1.1 8.8.8.8; do
            if _ips=$(dig @"$_resolver" +short +time=3 +tries=1 A "$_d" 2>/dev/null); then
                printf '%s\n' "$_ips" | grep -E '^[0-9.]+$' | sort -u
                return 0
            fi
        done
    fi
    getent ahostsv4 "$_d" 2>/dev/null | awk '{print $1}' | sort -u
}

web_domain_ip() {
    web_domain_ips | sed -n '1p'
}

# public_addr движок принимает только IP-литералом. Берём A-запись домена — она
# и есть тот публичный адрес, на который придёт клиент; если её нет, отдаём
# адрес сервера, чтобы конфиг хотя бы собрался.
_WEB_CACHE_ACTIVE=0
_WEB_CACHE_SERVER_IP=""
_WEB_CACHE_DOMAIN_IPS=""

# Прогрев DNS/IP на один рендер статуса или сессию TUI WEB без повторных DoH-запросов.
_web_cache_prime() {
    _WEB_CACHE_ACTIVE=0
    _WEB_CACHE_SERVER_IP=$(web_server_ip 2>/dev/null || true)
    if ! web_dns_check_disabled; then
        _WEB_CACHE_DOMAIN_IPS=$(web_domain_ips 2>/dev/null || true)
    else
        _WEB_CACHE_DOMAIN_IPS=""
    fi
    _WEB_CACHE_ACTIVE=1
}

_web_cache_clear() {
    _WEB_CACHE_ACTIVE=0
    _WEB_CACHE_SERVER_IP=""
    _WEB_CACHE_DOMAIN_IPS=""
}

web_public_ip() {
    local _ip _ips _server
    if [ "${_WEB_CACHE_ACTIVE:-0}" = 1 ]; then
        _server="$_WEB_CACHE_SERVER_IP"
    else
        _server=$(web_server_ip 2>/dev/null)
    fi
    # За CDN адреса домена меняются, а public_addr входит в identity профиля:
    # берём стабильный адрес самого сервера.
    if web_dns_check_disabled && [ -n "$_server" ]; then
        echo "$_server"
        return 0
    fi
    if [ "${_WEB_CACHE_ACTIVE:-0}" = 1 ]; then
        _ips="$_WEB_CACHE_DOMAIN_IPS"
    else
        _ips=$(web_domain_ips 2>/dev/null)
    fi
    if [ -n "$_server" ] && grep -Fxq "$_server" <<< "$_ips"; then
        echo "$_server"
        return 0
    fi
    # Домен на другом выбранном адресе сервера (SERVER_IPS) — он и есть public_addr.
    _ip=$(grep -Fx -f <(server_ips) <<< "$_ips" 2>/dev/null | sed -n '1p')
    [ -n "$_ip" ] && { echo "$_ip"; return 0; }
    _ip=$(sed -n '1p' <<< "$_ips")
    validate_ip_literal "$_ip" 2>/dev/null && { echo "$_ip"; return 0; }
    [ -n "$_server" ] && { echo "$_server"; return 0; }
    return 1
}

web_public_addr() {
    local _ip; _ip=$(web_public_ip_cached) || return 1
    [[ $_ip != *:* ]] || _ip="[$_ip]"
    printf '%s:%s\n' "$_ip" "$(web_public_port)"
}

# Для сборки конфига: адрес держим 10 минут. Каждая правка пользователя
# пересобирает конфиг, а web_public_ip ходит в DoH и внешние сервисы IP —
# на медленной сети это секунды на каждое действие API.
_WEB_IP_CACHE="${INSTALL_DIR}/.web-public-ip"
web_public_ip_cached() {
    local _key _t _k _ip
    _key="${PROXY_IPV6:-auto}|$(web_domain 2>/dev/null)|${CUSTOM_IP:-}|${WEB_DNS_CHECK:-}|${SERVER_IPS:-}|${PROXY_BIND_IP:-}"
    if IFS=' ' read -r _t _k _ip 2>/dev/null < "$_WEB_IP_CACHE" \
       && [ "$_k" = "$_key" ] && [[ "$_t" =~ ^[0-9]+$ ]] \
       && [ $(( ${EPOCHSECONDS:-0} - _t )) -ge 0 ] && [ $(( ${EPOCHSECONDS:-0} - _t )) -lt 600 ] \
       && validate_ip_literal "$_ip" 2>/dev/null; then
        echo "$_ip"; return 0
    fi
    _ip=$(web_public_ip) || return 1
    [ "${EUID:-1}" -eq 0 ] && printf '%s %s %s\n' "${EPOCHSECONDS:-0}" "$_key" "$_ip" 2>/dev/null > "$_WEB_IP_CACHE"
    echo "$_ip"
}

# Клиент ходит в WEB только на 443 и порт в ссылку не пишет.
web_port_is_443() { [ "$(web_public_port)" = "443" ]; }

# В shared движок слушает MTProxy на приватном адресе и в свои tg://-ссылки пишет
# именно этот приватный порт. Публичный держит nginx — его и подставляем через
# [general.links] public_port. В split движок и так стоит на публичном порту.
web_link_public_port() {
    web_is_enabled && mtproto_is_enabled || return 1
    web_layout_is_split && return 1
    echo "${PROXY_PORT:-443}"
}

web_carrier_needs_http2() {
    [ "${WEB_CARRIER:-websocket}" = "https-lanes" ]
}

# Zapret2 зажимает окно в SYN+ACK и на пустых ACK, то есть до того, как придёт
# ClientHello и станет известен SNI. Исключить по домену это нельзя в принципе,
# и https-carrier'ы от такого зажима заметно теряют в скорости.
#
# WebSocket-carrier'ы переживают его нормально: после Upgrade остаются долгие
# сокеты, и зажим окна на рукопожатии окупается за первые же секунды. В split
# фильтр идёт по порту прокси, и WEB не задевается вовсе.
web_carrier_survives_zapret2() {
    case "${WEB_CARRIER:-websocket}" in
        websocket-lanes|websocket) return 0 ;;
        *) return 1 ;;
    esac
}

web_zapret2_hurts() {
    web_carrier_survives_zapret2 && return 1
    local _port _file _profile _ports
    _port=$(web_public_port)
    if [ "${ZAPRET2_PROFILE:-}" != v5 ] && [ "${ZAPRET2_PROFILE:-}" != v6 ] && zapret2_in_effect 2>/dev/null; then
        _ports=$(zapret2_public_ports)
        if nft_overlapping_port "$_port" "$_ports" >/dev/null; then return 0; fi
    fi
    _file="$(zapret2_instances_dir)/$_port/profile"
    [ -r "$_file" ] && read -r _profile < "$_file" && [ "$_profile" != v5 ] && [ "$_profile" != v6 ] &&
        zapret2_instance_active_or_enabled "$_port"
}

web_warn_zapret2() {
    web_zapret2_hurts || return 0
    log_warn "Zapret2 активен и режет скорость WEB Proxy на carrier ${WEB_CARRIER}"
    log_info "Зажим TCP-окна ставится в SYN+ACK, когда SNI ещё неизвестен — по домену его не обойти"
    log_info "Для WEB можно выбрать Zapret2 v6 или v5, carrier websocket,"
    log_info "раскладка split либо SYN-лимитер вместо zapret2"
}

# ── Куски конфига движка ──────────────────────────────────────

# Явные listener'ы отменяют legacy-поля [server] целиком, поэтому MTProxy
# перечисляем вместе с WEB — иначе FakeTLS просто не поднимется.
web_listeners_toml() {
    if ! mtproto_is_enabled; then
        :
    elif web_layout_is_split; then
        # Порт у прокси свой, движок остаётся публичным: ни PROXY-заголовка,
        # ни переезда на loopback не нужно.
        cat << TOML

[[server.listeners]]
ip = "${PROXY_BIND_IP:-0.0.0.0}"
port = ${PROXY_PORT:-443}
transport = "mtproxy"
proxy_protocol = ${PROXY_PROTOCOL:-false}
TOML
    else
        cat << TOML

[[server.listeners]]
ip = "${WEB_LISTEN_ADDR:-127.0.0.1}"
port = ${WEB_MTPROXY_PORT:-15443}
transport = "mtproxy"
proxy_protocol = true
TOML
    fi
    cat << TOML

[[server.listeners]]
ip = "${WEB_LISTEN_ADDR:-127.0.0.1}"
port = ${WEB_LISTEN_PORT:-15080}
transport = "web"
proxy_protocol = false
reuse_allow = false
web_client_ip_source = "x_forwarded_for"
web_trusted_proxy_cidrs = $(web_trusted_proxy_cidrs_toml)
TOML
}

_web_decoy_toml() {
    if [ "${WEB_DECOY_MODE:-empty}" = "http_upstream" ]; then
        printf 'mode = "http_upstream"\nupstream = "%s"\n' "${WEB_DECOY_UPSTREAM}"
        [ "${WEB_DECOY_RESOLVE:-never}" != startup ] || printf 'resolve = "startup"\n'
    else
        printf 'mode = "static_directory"\ndirectory = "%s"\nindex = "index.html"\n' "$(web_effective_decoy_dir)"
    fi
}

# Профиль на каждого включённого пользователя: у кого есть FakeTLS-ссылка,
# у того будет и WEB-ссылка. Секрет при одном secret_mode задаёт client
# capability целиком, поэтому пользователей с общим секретом движок отвергает —
# берём первого и пропускаем остальных.
_web_profiles_toml() {
    local i _n=0 _seen=" "
    if web_is_reanimator; then
        local _lb _mode="${WEB_SECRET_MODE:-dd}"
        while IFS= read -r _lb; do
            [ -n "$_lb" ] || continue
            printf '\n[[web.vhosts.profiles]]\nuser = "%s"\nsecret_mode = "%s"\n' "$_lb" "$_mode"
            _n=$((_n + 1))
        done < <(_web_target_users)
        [ "$_n" -gt 0 ]
        return
    fi
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_ENABLED[$i]}" = "true" ] || continue
        case "$_seen" in
            *" ${SECRETS_KEYS[$i]} "*)
                log_warn "WEB: у '${SECRETS_LABELS[$i]}' секрет совпадает с другим пользователем — профиль пропущен" >&2
                continue ;;
        esac
        _seen+="${SECRETS_KEYS[$i]} "
        printf '\n[[web.vhosts.profiles]]\nuser = "%s"\nsecret_mode = "%s"\n' \
            "${SECRETS_LABELS[$i]}" "${WEB_SECRET_MODE:-dd}"
        _n=$((_n + 1))
    done
    [ "$_n" -gt 0 ]
}

# Сколько профилей уйдёт в конфиг: столько же, сколько пользователей с
# уникальным секретом.
web_profile_count() {
    local i _n=0 _seen=" "
    if web_is_reanimator; then
        _n=$(_web_target_users | grep -c .) || _n=0
    else
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_ENABLED[$i]}" = "true" ] || continue
        case "$_seen" in *" ${SECRETS_KEYS[$i]} "*) continue ;; esac
        _seen+="${SECRETS_KEYS[$i]} "
        _n=$((_n + 1))
    done
    fi
    local _hosts=1
    if [ -n "${WEB_HOSTS:-}" ]; then
        _hosts=$(web_exact_hostnames | wc -l)
        web_has_wildcard_hosts && _hosts=$((_hosts + 1))
    fi
    echo $((_n * _hosts))
}

# Движок отказывается стартовать, если профилей больше max_profiles, а по
# умолчанию их разрешено 32. Округляем вверх до кратного 32: следующий
# пользователь тогда не потребует ещё одного перезапуска.
WEB_PROFILES_STEP=32

web_profiles_limit() {
    local _n; _n=$(web_profile_count)
    [ "${_n:-0}" -le "$WEB_PROFILES_STEP" ] && { echo "$WEB_PROFILES_STEP"; return 0; }
    echo $(( ( (_n + WEB_PROFILES_STEP - 1) / WEB_PROFILES_STEP ) * WEB_PROFILES_STEP ))
}

# Слепок таблицы [web.limits] из конфига движка. Она process-owned: если
# слепок изменился, SIGHUP её не применит и нужен полный перезапуск.
web_limits_fingerprint() {
    local _f; _f=$(engine_config_path 2>/dev/null) || return 0
    [ -f "$_f" ] || return 0
    awk '
        /^[[:space:]]*\[web\.limits\][[:space:]]*$/ { inl=1; next }
        /^[[:space:]]*\[/ { inl=0 }
        inl && NF { gsub(/[[:space:]]/, ""); print }
    ' "$_f" | sort | tr '\n' ';'
}

# Пользователи, чей профиль не попадёт в vhost из-за общего секрета.
web_duplicate_secret_labels() {
    local i _seen=" " _dup=""
    web_is_reanimator && return 0
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_ENABLED[$i]}" = "true" ] || continue
        case "$_seen" in
            *" ${SECRETS_KEYS[$i]} "*) _dup+="${SECRETS_LABELS[$i]} "; continue ;;
        esac
        _seen+="${SECRETS_KEYS[$i]} "
    done
    printf '%s' "${_dup% }"
}

web_sections_toml() {
    local _domain _addr
    local _problems
    _problems=$(web_hosts_problems; web_new_settings_problems)
    [ -z "$_problems" ] || { log_error "$_problems" >&2; return 1; }
    if ! web_is_mtdd && [ "${WEB_DECOY_RESOLVE:-never}" = startup ] && ! web_engine_at_least 3.5.14; then
        log_error 'DNS origin требует telemt 3.5.14+' >&2; return 1
    fi
    _domain=$(web_domain)
    _addr=$(web_public_addr) || return 1
    [ -n "$_domain" ] || return 1

    printf '\n[web]\nenabled = true\ncarrier = "%s"\n' "$(web_carrier_toml_value)"
    web_carriers_toml
    printf '\n[web.debug]\nenabled = %s\n' "$([ "${WEB_DEBUG:-false}" = "true" ] && echo true || echo false)"
    web_engine_supports_path && printf 'sideband = %s\n' "$(web_sideband_enabled && echo true || echo false)"
    printf '\n[[web.vhosts]]\n'
    web_hosts_toml
    printf 'public_addr = "%s"\n' "$_addr"
    local _base; _base=$(web_base_path)
    [ -z "$_base" ] || printf 'base_path = "%s"\n' "$_base"
    printf '\n[web.vhosts.decoy]\n'
    _web_decoy_toml
    # vhost без профилей движок не примет, и он не стартует вовсе — сказать
    # об этом надо здесь, а не в логах падения.
    _web_profiles_toml || log_warn "WEB: нет включённых пользователей — движок не примет vhost без профилей" >&2
    # Профилей больше, чем движок разрешает по умолчанию, — поднимаем лимит
    # сами, иначе он откажется стартовать с «WEB profiles exceed».
    if web_is_reanimator; then
        _web_target_tuning_toml || return 1
        return 0
    fi
    local _lim; _lim=$(web_profiles_limit)
    [ "${_lim:-32}" -gt "$WEB_PROFILES_STEP" ] && printf '\n[web.limits]\nmax_profiles = %s\n' "$_lim"
    return 0
}

# ── Куски конфига nginx ───────────────────────────────────────

# Демультиплексор на публичном порту: по SNI отправляет наше имя в TLS-сервер
# WEB, а всё остальное — движку. proxy_protocol нужен обеим веткам, иначе
# бэкенды увидят вместо клиента loopback.
web_nginx_ipv6_available() {
    [ "${PROXY_IPV6:-auto}" != false ] || return 1
    # procfs сообщает размер 0 даже при наличии адресов.
    [ -r /proc/net/if_inet6 ] && grep -q '[[:xdigit:]]' /proc/net/if_inet6
}

web_nginx_public_listen() {
    local _port="$1" _suffix="${2:+ $2}"
    printf 'listen %s%s;\n' "$(proxy_listen_endpoint "$_port")" "$_suffix"
    if { [ -z "${PROXY_BIND_IP:-}" ] || [ "${PROXY_IPV6:-auto}" = true ]; } && web_nginx_ipv6_available; then
        printf '        listen [::]:%s%s;\n' "$_port" "$_suffix"
    fi
}

web_nginx_stream_block() {
    web_uses_managed_nginx || return 0
    # В split разводить нечего: у WEB свой порт, nginx слушает его напрямую.
    web_frontend_is_direct && return 0
    # За HAProxy по SNI разводит он сам — nginx получает уже свою ветку.
    web_frontend_is_haproxy_nginx && return 0
    local _domain _port _connect
    _domain=$(web_domain) || return 1
    _port="${PROXY_PORT:-443}"
    if web_is_mtdd && web_mtdd_native_tls; then _port=$(web_public_port); fi
    _connect=$(web_listener_connect_addr)
    local _mtproto_port="${WEB_MTPROXY_PORT:-15443}" _pp=on
    if web_is_mtdd && web_mtdd_native_tls; then
        _mtproto_port=$(mtdd_web_tls_port)
        web_layout_is_split && ! web_is_only_mode && [ "${PROXY_PROTOCOL:-false}" != true ] && _pp=off
    fi
    local _web_tls_port="${WEB_TLS_PORT:-15444}" _tls_host=127.0.0.1
    if web_is_mtdd && web_mtdd_native_tls; then _tls_host=$(mtdd_web_tls_host); _connect="$_tls_host"; fi
    web_is_mtdd && web_mtdd_native_tls && _web_tls_port="$(mtdd_web_tls_port)"
    cat << NGX
stream {
    map_hash_bucket_size 128;
    map \$ssl_preread_server_name \$mtproxyl_upstream {
$(web_hostnames | sed 's/$/ mtproxyl_web;/')
        default     mtproxyl_faketls;
    }

    upstream mtproxyl_web     { server ${_tls_host}:${_web_tls_port}; }
    upstream mtproxyl_faketls { server ${_connect}:${_mtproto_port}; }

    server {
        $(web_nginx_public_listen "$_port")
        ssl_preread on;
        proxy_pass \$mtproxyl_upstream;
        proxy_protocol ${_pp};
        proxy_connect_timeout 5s;
        proxy_timeout 300s;
    }
}
NGX
}

# Своя строка на установку: по ней собираются заголовки заглушки, чтобы
# одинаковый отпечаток не выдавал все инсталляции разом.
web_fp_seed() {
    if [ -z "${WEB_FP_SEED:-}" ]; then
        WEB_FP_SEED=$(head -c 8 /dev/urandom 2>/dev/null | od -An -tx1 | tr -d ' \n')
        [ -n "$WEB_FP_SEED" ] || WEB_FP_SEED=$(date +%s%N)
        save_settings >/dev/null 2>&1 || true
    fi
    printf '%s' "$WEB_FP_SEED"
}

# CSP движка совпадает с примером из его README — по этой строке прокси
# узнаётся массово. Встроенные одностраничные заглушки используют inline CSS/JS,
# Google Fonts, Tailwind CDN и Lucide; разрешения для них обязательны. Порядок и
# безопасно варьируемые директивы по-прежнему выводим из своего seed.
web_csp_policy() {
    local _hex _i _n _tmp _parts=() _out=""
    local -a _d=()
    _hex=$(printf 'csp%s' "$(web_fp_seed)" | md5sum 2>/dev/null | cut -c1-32)
    [ ${#_hex} -eq 32 ] || _hex="0123456789abcdef0123456789abcdef"
    for (( _i = 0; _i < 32; _i++ )); do _d+=( $(( 16#${_hex:$_i:1} )) ); done

    _parts=(
        "default-src 'self'"
        "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com"
        "script-src 'self' 'unsafe-inline' https://cdn.tailwindcss.com https://unpkg.com"
        "font-src 'self' data: https://fonts.gstatic.com"
    )
    if web_decoy_static && [ "$(web_decoy_source)" = mekodoom ]; then
        _parts[2]="script-src 'self' 'wasm-unsafe-eval'"
    fi
    if [ $(( _d[0] % 2 )) -eq 0 ]; then _parts+=( "img-src 'self' data:" ); else _parts+=( "img-src 'self'" ); fi
    if [ $(( _d[4] % 2 )) -eq 0 ]; then _parts+=( "frame-ancestors 'none'" ); else _parts+=( "frame-ancestors 'self'" ); fi
    [ $(( _d[5] % 2 )) -eq 0 ] && _parts+=( "base-uri 'self'" )
    [ $(( _d[6] % 2 )) -eq 0 ] && _parts+=( "form-action 'self'" )

    for (( _i = ${#_parts[@]} - 1; _i > 0; _i-- )); do
        _n=$(( _d[(7 + _i) % 32] % (_i + 1) ))
        _tmp="${_parts[$_i]}"; _parts[$_i]="${_parts[$_n]}"; _parts[$_n]="$_tmp"
    done
    for _i in "${!_parts[@]}"; do
        [ -z "$_out" ] && _out="${_parts[$_i]}" || _out="${_out}; ${_parts[$_i]}"
    done
    printf '%s' "$_out"
}

# Таймауты выше long_poll_secs (25 с) и удвоенного liveness WebSocket —
# иначе фронт рвал бы carrier сам.
https_nginx_headers() {
    local _age=0
    if [ "${HTTPS_HSTS_ENABLED:-true}" = "true" ] && [ "${1:-letsencrypt}" != "selfsigned" ]; then
        _age=15552000
    fi
    [ "${1:-letsencrypt}" = "selfsigned" ] || printf 'add_header Strict-Transport-Security "max-age=%s" always;\n' "$_age"
    if [ "${HTTPS_PERMISSIONS_ENABLED:-true}" = "true" ]; then
        echo 'add_header Permissions-Policy "camera=(), microphone=(), geolocation=()" always;'
    fi
    return 0
}

https_haproxy_headers() {
    local _age=0
    [ "${HTTPS_HSTS_ENABLED:-true}" = "true" ] && _age=15552000
    printf 'http-response set-header Strict-Transport-Security "max-age=%s"\n' "$_age"
    if [ "${HTTPS_PERMISSIONS_ENABLED:-true}" = "true" ]; then
        echo 'http-response set-header Permissions-Policy "camera=(), microphone=(), geolocation=()"'
    else
        echo 'http-response del-header Permissions-Policy'
    fi
}

_web_panel_proxy_block() {
    declare -F _selfmask_panel_proxy_block >/dev/null || return 0
    _selfmask_panel_proxy_block
}

web_nginx_http_server() {
    web_uses_managed_nginx || return 0
    local _domain _cert_dir _listen _realip="" _web_connect
    _domain=$(web_domain) || return 1
    _web_connect=$(web_listener_connect_addr)
    # Общий каталог приходит аргументом, но у WEB может быть свой сертификат.
    _cert_dir=$(web_cert_dir 2>/dev/null)
    [ -n "$_cert_dir" ] || _cert_dir="$1"
    if web_frontend_is_direct; then
        # Клиент приходит прямо в nginx, адрес виден и без PROXY-заголовка.
        _listen=$(web_nginx_public_listen "${WEB_PUBLIC_PORT:-443}" ssl)
    else
        _listen="listen 127.0.0.1:${WEB_TLS_PORT:-15444} ssl proxy_protocol;"
        _realip="set_real_ip_from 127.0.0.1;
        real_ip_header proxy_protocol;
"
    fi
    # Браузер переиспользует HTTP/2-соединение для другого имени с тем же
    # сертификатом: запросы к домену маскировки приходили в WEB-сервер и
    # получали «Not Found» движка. 421 заставляет открыть своё соединение.
    local _listen_default; _listen_default=${_listen//;/ default_server;}
    cat << NGX

    server {
        ${_listen_default}
        http2 on;
        server_name _;
        server_tokens off;

        ${_realip}
        ssl_certificate     ${_cert_dir}/fullchain.pem;
        ssl_certificate_key ${_cert_dir}/privkey.pem;

        return 421;
    }

    server {
        ${_listen}
        http2 on;
        server_name $(web_hostnames_space);
        server_tokens off;

        ${_realip}
        ssl_certificate     ${_cert_dir}/fullchain.pem;
        ssl_certificate_key ${_cert_dir}/privkey.pem;

        client_max_body_size 2m;

        $(_web_panel_proxy_block)

        location / {
            proxy_pass http://${_web_connect}:${WEB_LISTEN_PORT:-15080};
            proxy_http_version 1.1;
            proxy_set_header Host \$host;
            proxy_set_header X-Forwarded-For \$remote_addr;
            proxy_set_header If-None-Match "";
            proxy_set_header Upgrade \$http_upgrade;
            proxy_set_header Connection \$mtproxyl_connection_upgrade;
            proxy_hide_header ETag;
            proxy_hide_header Last-Modified;
            proxy_hide_header Content-Security-Policy;
            proxy_hide_header X-Frame-Options;
            proxy_hide_header Referrer-Policy;
            proxy_hide_header X-Content-Type-Options;
            proxy_hide_header Strict-Transport-Security;
            proxy_hide_header Permissions-Policy;
            $(https_nginx_headers "${SELFMASK_CERT_MODE:-letsencrypt}")
            add_header Content-Security-Policy \$mtproxyl_csp always;
            add_header X-Content-Type-Options nosniff always;
            add_header X-Frame-Options \$mtproxyl_xfo always;
            add_header Referrer-Policy \$mtproxyl_refpol always;
            proxy_connect_timeout 5s;
            proxy_send_timeout 65s;
            proxy_read_timeout 65s;
            proxy_request_buffering off;
            proxy_buffering off;
            proxy_next_upstream off;
        }
    }
NGX
}

# map для Upgrade живёт в http-контексте и нужен только при включённом WEB.
# Здесь же карты заголовков: свои значения подставляем только тем ответам,
# чья политика не разрешает скрипты — то есть заглушке. У bridge-страницы
# движка политика своя, и подмена её ломала запуск WEB-клиента.
web_nginx_upgrade_map() {
    web_uses_managed_nginx || return 0
    local _csp; _csp=$(web_csp_policy)
    cat << NGX
    map \$http_upgrade \$mtproxyl_connection_upgrade {
        default upgrade;
        ''      '';
    }

    map \$upstream_http_content_security_policy \$mtproxyl_csp {
        default        "${_csp}";
        ''             '';
        '~nonce-'      \$upstream_http_content_security_policy;
        '~unsafe-'     \$upstream_http_content_security_policy;
        '~script-src'  \$upstream_http_content_security_policy;
    }

    map \$upstream_http_content_security_policy \$mtproxyl_xfo {
        default        'SAMEORIGIN';
        ''             \$upstream_http_x_frame_options;
        '~nonce-'      \$upstream_http_x_frame_options;
        '~unsafe-'     \$upstream_http_x_frame_options;
        '~script-src'  \$upstream_http_x_frame_options;
    }

    map \$upstream_http_content_security_policy \$mtproxyl_refpol {
        default        'no-referrer';
        ''             \$upstream_http_referrer_policy;
        '~nonce-'      \$upstream_http_referrer_policy;
        '~unsafe-'     \$upstream_http_referrer_policy;
        '~script-src'  \$upstream_http_referrer_policy;
    }
NGX
}

# HAProxy держит только публичный порт и отдаёт соединение как есть: TLS,
# заглушку и разбор WEB по-прежнему делает nginx MTProxyL, поэтому сертификат
# остаётся под нашим управлением, а HAProxy не нужен ни один crt.
_web_haproxy_nginx_config() {
    local _domain="$1"
    local _web_backend="server mtproxyl_web_nginx_1 127.0.0.1:${WEB_TLS_PORT:-15444} send-proxy"
    local _mtproto_backend="server mtproxyl_mtproto_1 127.0.0.1:${WEB_MTPROXY_PORT:-15443} send-proxy"

    if mtproto_is_enabled && ! web_layout_is_split; then
        cat <<HAP
# Общий порт: HAProxy разводит по SNI, дальше всё делает nginx MTProxyL.
# Если frontend :443 уже существует, перенесите в него ACL/use_backend,
# а backend'ы добавьте целиком.
frontend mtproxyl_public
    bind ${PROXY_BIND_IP:-}:443
    mode tcp
    no log
    timeout client 65s
    tcp-request inspect-delay 5s
    tcp-request content accept if { req.ssl_hello_type 1 }
    acl mtproxyl_web_sni $(web_haproxy_host_acl req.ssl_sni)
    use_backend mtproxyl_web_nginx if mtproxyl_web_sni
    default_backend mtproxyl_mtproto

backend mtproxyl_web_nginx
    mode tcp
    retries 0
    timeout connect 5s
    timeout server 65s
    ${_web_backend}

backend mtproxyl_mtproto
    mode tcp
    retries 0
    timeout connect 5s
    timeout server 300s
    ${_mtproto_backend}
HAP
        return 0
    fi

    cat <<HAP
# WEB приходит на публичный :443 и уходит в nginx MTProxyL как есть.
frontend mtproxyl_web_public
    bind ${PROXY_BIND_IP:-}:443
    mode tcp
    no log
    timeout client 65s
    default_backend mtproxyl_web_nginx

backend mtproxyl_web_nginx
    mode tcp
    retries 0
    timeout connect 5s
    timeout server 65s
    ${_web_backend}
HAP

    if mtproto_is_enabled && web_layout_is_split; then
        cat <<HAP

# MTProto в раскладке split ходит своим портом — движок ждёт его от HAProxy.
frontend mtproxyl_mtproto_public
    bind ${PROXY_BIND_IP:-}:${PROXY_PORT:-443}
    mode tcp
    no log
    timeout client 65s
    default_backend mtproxyl_mtproto

backend mtproxyl_mtproto
    mode tcp
    retries 0
    timeout connect 5s
    timeout server 300s
    ${_mtproto_backend}
HAP
    fi
}

web_haproxy_config() {
    if web_is_mtdd && web_mtdd_native_tls; then mtdd_web_tls_haproxy_config; return; fi
    local _domain _cert _csp _web_connect
    _domain=$(web_domain 2>/dev/null) || return 1
    [ -n "$_domain" ] || { log_error "Сначала задайте WEB_DOMAIN"; return 1; }
    _cert=$(web_haproxy_cert)
    _csp=$(web_csp_policy)
    _web_connect=$(web_listener_connect_addr)

    if web_frontend_is_haproxy_nginx; then
        _web_haproxy_nginx_config "$_domain"
        return $?
    fi

    if mtproto_is_enabled && ! web_layout_is_split; then
        cat <<HAP
# Если TCP frontend :443 уже существует, перенесите в него ACL/use_backend,
# а backend и внутренний TLS frontend добавьте целиком.
frontend mtproxyl_public
    bind ${PROXY_BIND_IP:-}:443
    mode tcp
    timeout client 65s
    tcp-request inspect-delay 5s
    tcp-request content accept if { req.ssl_hello_type 1 }
    acl mtproxyl_web_sni req.ssl_sni -i ${_domain}
    use_backend mtproxyl_web_tls if mtproxyl_web_sni
    default_backend mtproxyl_mtproto

backend mtproxyl_web_tls
    mode tcp
    retries 0
    timeout connect 5s
    timeout server 65s
    server mtproxyl_web_tls_1 127.0.0.1:${WEB_TLS_PORT:-15444} send-proxy

backend mtproxyl_mtproto
    mode tcp
    retries 0
    timeout connect 5s
    timeout server 300s
    server mtproxyl_mtproto_1 ${_web_connect}:${WEB_MTPROXY_PORT:-15443} send-proxy

frontend mtproxyl_web_https
    bind 127.0.0.1:${WEB_TLS_PORT:-15444} accept-proxy ssl crt ${_cert} alpn h2,http/1.1
    mode http
    no log
    timeout client 65s
    default_backend mtproxyl_web

backend mtproxyl_web
    mode http
    option http-keep-alive
    retries 0
    timeout connect 5s
    timeout server 65s
    timeout tunnel 65s
    http-request return status 421 if !{ $(web_haproxy_host_acl 'hdr(host),lower,field(1,:)') }
    http-request del-header X-Forwarded-For
    http-request set-header X-Forwarded-For %[src]
    http-request del-header If-None-Match
    http-response del-header ETag
    http-response del-header Last-Modified
    http-response set-header Content-Security-Policy "${_csp}"
    http-response set-header X-Content-Type-Options nosniff
    http-response set-header X-Frame-Options SAMEORIGIN
    http-response set-header Referrer-Policy no-referrer
    $(https_haproxy_headers)
    server mtproxyl_web_1 ${_web_connect}:${WEB_LISTEN_PORT:-15080} check
HAP
        return 0
    fi

    cat <<HAP
# Если frontend :443 уже существует, перенесите в него ACL/use_backend,
# а секцию backend добавьте целиком.
frontend mtproxyl_web_public
    bind ${PROXY_BIND_IP:-}:443 ssl crt ${_cert} alpn h2,http/1.1
    mode http
    no log
    timeout client 65s
    acl mtproxyl_web_host $(web_haproxy_host_acl 'hdr(host),lower,field(1,:)')
    use_backend mtproxyl_web if mtproxyl_web_host

backend mtproxyl_web
    mode http
    option http-keep-alive
    retries 0
    timeout connect 5s
    timeout server 65s
    timeout tunnel 65s
    http-request return status 421 if !{ $(web_haproxy_host_acl 'hdr(host),lower,field(1,:)') }
    http-request del-header X-Forwarded-For
    http-request set-header X-Forwarded-For %[src]
    http-request del-header If-None-Match
    http-response del-header ETag
    http-response del-header Last-Modified
    http-response set-header Content-Security-Policy "${_csp}"
    http-response set-header X-Content-Type-Options nosniff
    http-response set-header X-Frame-Options SAMEORIGIN
    http-response set-header Referrer-Policy no-referrer
    $(https_haproxy_headers)
    server mtproxyl_web_1 ${_web_connect}:${WEB_LISTEN_PORT:-15080} check
HAP
}

web_haproxy_port_owned() {
    local _port="$1" _who
    _who=$(ss -lntp "sport = :${_port}" 2>/dev/null | grep LISTEN)
    [[ "$_who" == *haproxy* || "$_who" == *docker-proxy* ]]
}

# ── Ссылки ────────────────────────────────────────────────────

# base_path и sideband появились в telemt 3.5.8. Старый движок этих ключей не
# знает, поэтому на нём WEB остаётся в корне и ссылки прежние.
WEB_PATH_MIN_ENGINE_VERSION="3.5.8"

# Версия движка, к которому относится WEB: в реаниматоре — цели.
web_engine_version() {
    if web_is_reanimator; then
        target_engine_version 2>/dev/null || echo "unknown"
        return 0
    fi
    engine_current_version 2>/dev/null
}

# Версию цели в Docker не узнать — считаем её свежей: если ключ движку
# незнаком, он не стартует, и включение откатится.
_web_engine_at_least() {
    local _v; _v=$(web_engine_version | tr -d ' \t\r\n')
    _v="${_v#v}"; _v="${_v%%-*}"
    if [ -z "$_v" ] || [ "$_v" = "unknown" ]; then web_is_reanimator; return; fi
    _version_ge "$_v" "$1"
}

web_engine_supports_path() { web_is_mtdd || _web_engine_at_least "$WEB_PATH_MIN_ENGINE_VERSION"; }

WEB_CARRIERS_MIN_ENGINE_VERSION="3.5.4"
WEB_CARRIER_ALL="websocket websocket-lanes https-lanes https"

web_engine_supports_carriers() { if web_is_mtdd; then mtdd_supports carriers; else _web_engine_at_least "$WEB_CARRIERS_MIN_ENGINE_VERSION"; fi; }

# Запасные carrier после основного (без дубликата основного).
web_carriers_effective() {
    local _c _out="" _all
    _all=$(web_carriers_saved)
    for _c in ${_all//,/ }; do
        [ "$_c" = "${WEB_CARRIER:-websocket}" ] || _out+="${_out:+,}${_c}"
    done
    printf '%s' "$_out"
}

# Порядок перебора для подписи: «основной → запасной1 → запасной2».
web_carriers_chain() {
    if web_is_mtdd; then _mtdd_web_transport | jq -r '.carriers // [.carrier] | join(" → ")'; return; fi
    local _e; _e=$(web_carriers_effective)
    [ -n "$_e" ] && web_engine_supports_carriers || { printf '%s' "${WEB_CARRIER:-websocket}"; return 0; }
    printf '%s → %s' "${WEB_CARRIER:-websocket}" "${_e//,/ → }"
}

# Значение поля [web] carrier в telemt.toml: при активном переборе движок ставит
# carrier последним fallback'ом, поэтому туда уходит последний элемент цепочки.
web_carrier_toml_value() {
    local _e; _e=$(web_carriers_effective)
    if [ -n "$_e" ] && web_engine_supports_carriers; then
        printf '%s' "${_e##*,}"
        return 0
    fi
    printf '%s' "${WEB_CARRIER:-websocket}"
}

# Сохранённый перебор; до 1.6.37 он жил только экспертным web.carriers.
web_carriers_saved() {
    if web_is_mtdd; then _mtdd_web_transport | jq -r '(.carriers // [])|join(",")'; return; fi
    local _o
    if [ -z "${WEB_CARRIERS:-}" ] && ! web_is_reanimator && declare -F get_expert_override_value >/dev/null; then
        _o=$(get_expert_override_value web carriers 2>/dev/null | tr -d ' []"')
        [ "$_o" = "false" ] || { printf '%s' "$_o"; return 0; }
    fi
    printf '%s' "${WEB_CARRIERS:-}"
}

# В telemt.toml массив carriers пробуется до carrier: кладём основной и все
# запасные кроме последнего (последний уходит в web_carrier_toml_value).
web_carriers_toml() {
    local _e _c _arr="" _i _last
    local -a _items=()
    _e=$(web_carriers_effective)
    [ -n "$_e" ] && web_engine_supports_carriers || return 0
    _items=("${WEB_CARRIER:-websocket}")
    for _c in ${_e//,/ }; do _items+=("$_c"); done
    _last=$(( ${#_items[@]} - 1 ))
    for ((_i = 0; _i < _last; _i++)); do
        _arr+="${_arr:+, }\"${_items[$_i]}\""
    done
    printf 'carriers = [%s]\n' "$_arr"
}

# Путь, который действительно уходит в конфиг движка.
web_base_path() {
    [ -n "${WEB_BASE_PATH:-}" ] && web_engine_supports_path || return 0
    printf '%s' "$WEB_BASE_PATH"
}

# Движок включает отчёты bridge только при enabled + sideband + capture_lifecycle.
web_sideband_enabled() {
    [ "${WEB_DEBUG:-false}" = "true" ] && [ "${WEB_DEBUG_SIDEBAND:-false}" = "true" ]
}

_web_base_path_valid() {
    local _v="$1"
    [ -z "$_v" ] && return 0
    [ "${#_v}" -le 128 ] && [[ "$_v" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*(/[A-Za-z0-9][A-Za-z0-9_-]*)*$ ]]
}

# Ссылка в формате движка. В корне — hex-секрет с префиксом dd. Под путём
# Telegram Desktop ждёт server=host%2Fpath и секрет base64url от 0x70
# (плюс 0xdd для dd) и сырых байтов секрета.
web_format_link() {
    local _host="$1" _base="$2" _mode="$3" _raw="$4"
    [ -n "$_host" ] && [[ "$_raw" =~ ^[0-9a-fA-F]{32}$ ]] || return 1
    if [ -z "$_base" ]; then
        printf 'tg://webproxy?server=%s&secret=%s%s\n' "$_host" "$([ "$_mode" = "dd" ] && echo dd)" "$_raw"
        return 0
    fi
    local _hex="70" _b64
    [ "$_mode" = "dd" ] && _hex+="dd"
    _hex+="$_raw"
    # shellcheck disable=SC2059
    _b64=$(printf "$(sed 's/../\\x&/g' <<< "$_hex")" | base64 -w0 | tr '+/' '-_' | tr -d '=')
    [ -n "$_b64" ] || return 1
    printf 'tg://webproxy?server=%s&secret=%s\n' "${_host}%2F${_base//\//%2F}" "$_b64"
}

# base64url без «=» из hex — без форков, для списков из десятков ссылок.
_hex_b64url() {
    local _h="$1" _a="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    local _o="" _n _i _l=${#1}
    for ((_i = 0; _i + 6 <= _l; _i += 6)); do
        _n=$((16#${_h:_i:6}))
        _o+="${_a:$(((_n >> 18) & 63)):1}${_a:$(((_n >> 12) & 63)):1}${_a:$(((_n >> 6) & 63)):1}${_a:$((_n & 63)):1}"
    done
    case $((_l - _i)) in
        2) _n=$((16#${_h:_i:2} << 16)); _o+="${_a:$(((_n >> 18) & 63)):1}${_a:$(((_n >> 12) & 63)):1}" ;;
        4) _n=$((16#${_h:_i:4} << 8)); _o+="${_a:$(((_n >> 18) & 63)):1}${_a:$(((_n >> 12) & 63)):1}${_a:$(((_n >> 6) & 63)):1}" ;;
    esac
    _B64_OUT="$_o"
}

# То же, что web_format_link, но в _WEB_LINK_OUT и без форков.
_web_format_link_fast() {
    local _host="$1" _base="$2" _mode="$3" _raw="$4" _dd=""
    _WEB_LINK_OUT=""
    [ -n "$_host" ] && [[ "$_raw" =~ ^[0-9a-fA-F]{32}$ ]] || return 1
    [ "$_mode" = "dd" ] && _dd="dd"
    if [ -z "$_base" ]; then
        _WEB_LINK_OUT="tg://webproxy?server=${_host}&secret=${_dd}${_raw}"
        return 0
    fi
    _hex_b64url "70${_dd}${_raw}"
    _WEB_LINK_OUT="tg://webproxy?server=${_host}%2F${_base//\//%2F}&secret=${_B64_OUT}"
}

# API движка WEB-ссылки не отдаёт: в /v1/users есть только classic, secure,
# tls и tls_domains. Поэтому собираем сами.
web_link_for_secret() {
    local _raw="$1" _domain
    _domain=$(web_domain) || return 1
    [ -n "$_domain" ] && [ -n "$_raw" ] || return 1
    web_format_link "$_domain" "$(web_base_path)" "${WEB_SECRET_MODE:-dd}" "$_raw"
}

web_link_for_label() {
    if web_is_mtdd; then mtdd_web_links "$1"; return; fi
    local _label="$1" i
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_LABELS[$i]}" = "$_label" ] || continue
        [ "${SECRETS_ENABLED[$i]}" = "true" ] || return 1
        web_link_for_secret "${SECRETS_KEYS[$i]}"
        return $?
    done
    return 1
}

_web_static_probe_paths() {
    local _dir _file _rel _files
    _dir=$(web_decoy_dir)
    printf '/\n'
    [ -d "$_dir" ] || return 0
    if [ "$(web_decoy_source)" = mekodoom ]; then printf '/meko-v1/part00\n/meko-v1/part15\n'; fi
    _files=$(find "$_dir" -type f \( -iname '*.css' -o -iname '*.js' \) 2>/dev/null \
        | sort | sed -n '1,64p')
    while IFS= read -r _file; do
        [ -n "$_file" ] || continue
        _rel="${_file#${_dir%/}/}"
        case "$_rel" in *[[:space:]]*) continue ;; esac
        printf '/%s\n' "$_rel"
    done <<< "$_files"
}

_web_static_snapshot_ready() {
    web_decoy_static || return 0
    web_is_reanimator && return 0
    local _domain _path _code _paths
    _domain=$(web_domain 2>/dev/null) || return 1
    _paths=$(_web_static_probe_paths)
    WEB_STATIC_SNAPSHOT_FAILURE=""
    while IFS= read -r _path; do
        [ -n "$_path" ] || continue
        _code=$(curl -sS --noproxy '*' --connect-timeout 1 --max-time 2 --head -o /dev/null \
            -w '%{http_code}' -H "Host: ${_domain}" \
            -H 'X-Forwarded-For: 198.51.100.10' \
            "http://$(web_listener_connect_addr):${WEB_LISTEN_PORT:-15080}${_path}" 2>/dev/null) || _code="000"
        if [ "$_code" != "200" ]; then
            WEB_STATIC_SNAPSHOT_FAILURE="${_path} (HTTP ${_code})"
            return 1
        fi
    done <<< "$_paths"
    return 0
}

_web_listener_ready() {
    ss -lnt "sport = :${WEB_LISTEN_PORT:-15080}" 2>/dev/null | grep -q LISTEN
}

# На чистом хосте движок открывает listener не сразу: сначала тянет
# proxy-secret и конфиг ME. Пока порт закрыт, любой запрос даёт HTTP 000,
# и раньше это принимали за сломанный snapshot.
_web_wait_listener() {
    local _i _limit="${WEB_LISTENER_WAIT_SECS:-60}"
    for (( _i = 0; _i < _limit; _i++ )); do
        _web_listener_ready && return 0
        is_proxy_running || return 1
        sleep 1
    done
    return 1
}

_web_engine_hint() {
    if web_is_mtdd; then
        local _unit="${MTDD_MGR_SERVICE:-${MTDD_UNIT:-mtdd.service}}"
        log_info "Логи движка: journalctl -u ${_unit} -n 50"
        journalctl -u "$_unit" -n 10 --no-pager 2>/dev/null | sed 's/^/    /'
        return
    fi
    log_info "Логи движка: $(engine_is_binary && echo "journalctl -u ${ENGINE_SERVICE} -n 50" \
        || echo "docker logs --tail 50 ${CONTAINER_NAME}")"
    if engine_is_binary; then
        journalctl -u "$ENGINE_SERVICE" -n 10 --no-pager 2>/dev/null | sed 's/^/    /'
    else
        docker logs --tail 10 "$CONTAINER_NAME" 2>&1 | sed 's/^/    /'
    fi
}

_web_wait_static_snapshot() {
    _web_wait_listener || return 2
    local _attempt
    for _attempt in 1 2 3 4 5; do
        _web_static_snapshot_ready && return 0
        [ "$_attempt" -eq 5 ] || sleep 1
    done
    return 1
}

_web_ensure_static_snapshot() {
    web_is_mtdd && return 0
    web_decoy_static || return 0
    web_is_reanimator && return 0
    local _rc
    _web_wait_static_snapshot; _rc=$?
    [ "$_rc" -eq 0 ] && return 0
    if [ "$_rc" -eq 2 ]; then
        log_error "Движок не открыл приватный WEB-порт ${WEB_LISTEN_PORT:-15080} за ${WEB_LISTENER_WAIT_SECS:-60} с"
        _web_engine_hint
        return 1
    fi
    log_warn "WEB snapshot не отдаёт ${WEB_STATIC_SNAPSHOT_FAILURE:-статические файлы} — перезапускаем движок"
    MTPROXYL_QUIET_LINKS="true" restart_proxy_container >/dev/null 2>&1 || return 1
    _web_wait_static_snapshot || {
        log_error "WEB snapshot по-прежнему не отдаёт ${WEB_STATIC_SNAPSHOT_FAILURE:-статические файлы}"
        _web_engine_hint
        return 1
    }
    log_success "WEB snapshot статических файлов перестроен"
}

# ── Включение и выключение ────────────────────────────────────

_web_prepare_mekodoom() {
    local SELFMASK_SITE_DIR SELFMASK_SITE_SOURCE=mekodoom _stamp _key
    SELFMASK_SITE_DIR=$(web_mekodoom_dir) || return 1
    if [ -L "$SELFMASK_SITE_DIR" ] || { [ -e "$SELFMASK_SITE_DIR/index.html" ] &&
        ! _selfmask_mekodoom_managed "$SELFMASK_SITE_DIR/meko-v1"; }; then
        log_error "Каталог MEKODOOM для WEB занят"
        return 1
    fi
    # При повторном применении WEB сохраняем проверенный пакет до смены сборки.
    _stamp="$INSTALL_DIR/.web-mekodoom.sha256"
    _key=$(declare -f _selfmask_fetch_mekodoom | sha256sum) || return 1
    if ! { [ -f "$_stamp" ] && head -1 "$_stamp" | grep -qxF "# $_key" &&
           (cd "$SELFMASK_SITE_DIR" && sha256sum --status -c "$_stamp"); } 2>/dev/null; then
        mkdir -p -m 755 "$SELFMASK_SITE_DIR" || return 1
        _selfmask_deploy_mekodoom "${GITHUB_RAW}/templates_html" || return 1
        (cd "$SELFMASK_SITE_DIR" && echo "# $_key" && sha256sum index.html meko-v1/*) > "$_stamp" || return 1
    fi
    _selfmask_deploy_site_extras "$SELFMASK_SITE_DIR"
    _web_ensure_404
}

_web_prepare_frontend() {
    local _domain
    _domain=$(web_domain 2>/dev/null) || return 1
    [ -n "$_domain" ] || { log_error "WEB: домен не задан"; return 1; }

    if [ "${SELFMASK_ENABLED:-false}" != "true" ]; then
        SELFMASK_CERT_MODE="letsencrypt"
    fi
    WEB_DECOY_DIR="${WEB_DECOY_DIR:-${SELFMASK_SITE_DIR}}"
    if [ "${SELFMASK_ENABLED:-false}" != "true" ] && [ "${WEB_DECOY_MODE:-}" != mekodoom ]; then
        SELFMASK_SITE_DIR="$WEB_DECOY_DIR"
    fi

    if web_is_reanimator; then
        :
    elif web_is_mtdd; then
        mtdd_mgr_ensure_installed || return 1
    elif engine_is_binary; then
        binengine_ensure_installed || return 1
    else
        build_telemt_image || return 1
    fi

    if web_uses_managed_nginx; then
        _selfmask_install_deps || return 1
        _selfmask_install_pq_nginx || return 1
        if ! mtdd_web_direct_active 2>/dev/null && ! web_frontend_is_direct && ! web_frontend_is_haproxy_nginx && ! web_nginx_has_stream; then
            log_info "Для общей раскладки нужен nginx со stream — устанавливаем сборку MTProxyL..."
            _selfmask_install_pq_nginx nginx force || return 1
            web_nginx_has_stream || { log_error "Установленный nginx не поддерживает stream"; return 1; }
        fi
    fi
    case "${WEB_DECOY_MODE:-empty}" in
        empty) _web_prepare_empty_decoy || return 1 ;;
        mekodoom) _web_prepare_mekodoom || return 1 ;;
        static_directory)
            if [ ! -f "$(web_decoy_dir)/index.html" ] || [ -f "$WEB_SITE_REDEPLOY_MARKER" ]; then
                _selfmask_deploy_site || return 1
                rm -f "$WEB_SITE_REDEPLOY_MARKER"
            fi
            # Готовый сайт заново не разворачиваем, но недостающие файлы
            # дописываем: иначе после обновления заглушка остаётся без
            # robots.txt, favicon.ico и своей страницы 404.
            _selfmask_deploy_site_extras "$(web_decoy_dir)" 2>/dev/null || true
            _web_ensure_404 || return 1
            ;;
    esac
    if web_is_mtdd; then mtdd_web_prepare_decoy || return 1; fi
    return 0
}

_web_restore_runtime() {
    local _mode="$1" _enabled="$2" _was_running="${3:-true}"
    PROXY_MODE="$_mode"
    WEB_ENABLED="$_enabled"
    MTDD_WEB_DIRECT="${4:-${MTDD_WEB_DIRECT:-false}}"
    save_settings || true
    local _direct=false
    if mtdd_web_direct_active 2>/dev/null; then
        _direct=true
        _selfmask_configure_nginx >/dev/null 2>&1 || true
    fi
    load_secrets
    if declare -F load_upstreams >/dev/null; then load_upstreams; fi
    generate_telemt_config >/dev/null 2>&1 || true
    if [ "$_was_running" = "true" ]; then
        MTPROXYL_QUIET_LINKS="true" restart_proxy_container >/dev/null 2>&1 || true
    else
        stop_proxy_container >/dev/null 2>&1 || true
    fi
    if [ "$_direct" = true ]; then
        return 0
    fi
    if [ "${SELFMASK_ENABLED:-false}" = "true" ] \
       || { web_is_enabled && web_uses_managed_nginx; }; then
        _selfmask_configure_nginx >/dev/null 2>&1 || true
    else
        front_stop
    fi
}

_web_suspend_mtproto_fixes() {
    load_nft_settings 2>/dev/null || true
    if [ -z "${NFT_PORT:-}" ] && nft list table inet "${NFT_TABLE:-mtproxyl_limit}" &>/dev/null; then
        WEB_ONLY_PREV_NFT="true"
        systemctl disable --now "${NFT_SYSTEMD_UNIT}" >/dev/null 2>&1 || true
        remove_nft_rules >/dev/null 2>&1 || true
    fi
    if [ -z "${ZAPRET2_PORT:-}" ] && zapret2_in_effect 2>/dev/null; then
        WEB_ONLY_PREV_ZAPRET2="true"
        zapret2_stop >/dev/null 2>&1 || true
    fi
    save_settings || true
}

_web_resume_mtproto_fixes() {
    load_nft_settings 2>/dev/null || true
    # Ручной выбор в WEB-only важнее защиты, снятой при переходе в этот режим.
    if nft list table inet "${NFT_TABLE:-mtproxyl_limit}" &>/dev/null; then
        WEB_ONLY_PREV_NFT="true"
        if nft_overlapping_port "$(nft_limiter_ports)" "$(zapret2_public_ports)" >/dev/null; then
            WEB_ONLY_PREV_ZAPRET2="false"
        fi
    elif zapret2_is_running; then
        WEB_ONLY_PREV_ZAPRET2="true"
        if nft_overlapping_port "$(nft_limiter_ports)" "$(zapret2_public_ports)" >/dev/null; then
            WEB_ONLY_PREV_NFT="false"
        fi
    fi
    if [ "${WEB_ONLY_PREV_NFT:-false}" = "true" ]; then
        apply_nft_rules >/dev/null 2>&1 && install_nft_service >/dev/null 2>&1 || \
            log_warn "SYN-лимитер не удалось вернуть автоматически"
    fi
    if [ "${WEB_ONLY_PREV_ZAPRET2:-false}" = "true" ]; then
        zapret2_start_existing >/dev/null 2>&1 || log_warn "Zapret2 не удалось вернуть автоматически"
    fi
    WEB_ONLY_PREV_NFT="false"
    WEB_ONLY_PREV_ZAPRET2="false"
    save_settings || true
}

# Порядок важен: пока движок держит публичный порт, nginx на него не сядет.
_web_obtain_cert() {
    if web_needs_separate_cert; then
        local SELFMASK_DOMAIN SELFMASK_CERT_MODE=letsencrypt
        SELFMASK_DOMAIN=$(web_domain) || return 1
        _selfmask_obtain_cert
        return $?
    fi
    if [ -n "${WEB_HOSTS:-}" ] && web_has_own_cert && [ "$(web_domain)" != "${SELFMASK_DOMAIN:-}" ]; then
        _selfmask_obtain_web_cert
        return $?
    fi
    # Переиспользуем выпуск сертификата, но не сохраняем WEB-домен в Selfmask.
    local SELFMASK_DOMAIN="${SELFMASK_DOMAIN:-}"
    if [ "${SELFMASK_ENABLED:-false}" != true ]; then
        SELFMASK_DOMAIN=$(web_domain) || return 1
    fi
    _selfmask_obtain_cert
}

# Поэтому сначала уводим движок на loopback и только потом поднимаем nginx.
web_enable() {
    web_is_reanimator && { web_target_enable; return; }
    if _superexpert_active; then
        log_error "В режиме супер эксперта transport задаётся в пользовательском конфиге"
        return 1
    fi
    local _old_mode="${1:-${PROXY_MODE:-mtproto}}" _old_enabled="${2:-${WEB_ENABLED:-false}}"
    local _old_running="${3:-}" _old_direct="${MTDD_WEB_DIRECT_PREVIOUS:-${MTDD_WEB_DIRECT:-false}}"
    [ -n "$_old_running" ] || { is_proxy_running && _old_running="true" || _old_running="false"; }
    if [ "$_old_enabled" != "true" ] && [ "$_old_mode" != "mtproto" ]; then
        _old_mode="mtproto"
    fi
    [ "${PROXY_MODE:-mtproto}" = "mtproto" ] && PROXY_MODE="combined"
    WEB_ENABLED="true"

    local _direct=false
    if mtdd_web_direct_active; then
        _direct=true
        if ! mtdd_web_direct_validate; then
            PROXY_MODE=$_old_mode WEB_ENABLED=$_old_enabled MTDD_WEB_DIRECT=$_old_direct
            return 1
        fi
    fi
    if web_is_mtdd && ! mtdd_web_prepare_tls; then
        PROXY_MODE=$_old_mode WEB_ENABLED=$_old_enabled MTDD_WEB_DIRECT=$_old_direct
        return 1
    fi
    _web_prepare_frontend || {
        log_error "Не удалось подготовить $(front_title) для WEB"
        _web_restore_runtime "$_old_mode" "$_old_enabled" "$_old_running" "$_old_direct"
        return 1
    }

    load_secrets
    if declare -F load_upstreams >/dev/null; then load_upstreams; fi
    local _problems
    _problems=$(web_preflight_problems "$_old_enabled")
    if [ -n "$_problems" ]; then
        log_error "WEB Proxy включить нельзя:"
        printf '%s' "$_problems" | sed 's/^/    • /'
        _web_restore_runtime "$_old_mode" "$_old_enabled" "$_old_running" "$_old_direct"
        return 1
    fi

    web_dns_check_disabled && log_warn "A-запись $(web_domain) не сверяется (WEB_DNS_CHECK=false): домен должен вести на CDN или балансировщик, который шлёт трафик на этот сервер :443"
    web_warn_zapret2

    if ! save_settings; then
        PROXY_MODE=$_old_mode WEB_ENABLED=$_old_enabled MTDD_WEB_DIRECT=$_old_direct
        log_error "Не удалось записать настройки WEB в settings.conf"
        return 1
    fi

    if web_uses_managed_nginx; then
        log_info "Выпуск сертификата с WEB-доменом $(web_domain)..."
        _web_obtain_cert || {
            log_error "Не удалось получить сертификат WEB для $(web_domain)"
            _web_restore_runtime "$_old_mode" "$_old_enabled" "$_old_running" "$_old_direct"
            return 1
        }
        front_needs_http80 && _selfmask_setup_renewal || true
    elif [ "${SELFMASK_ENABLED:-false}" != "true" ]; then
        front_stop
    fi

    if [ "$_direct" = true ]; then
        if ! mtdd_web_direct_sync_cert; then
            log_error "Не удалось подготовить PEM-файлы для службы mtdd"
            _web_restore_runtime "$_old_mode" "$_old_enabled" "$_old_running" "$_old_direct"
            return 1
        fi
        if ! mtdd_web_persist_ktls; then
            log_error "Не удалось сохранить настройку kTLS в /etc/modules-load.d"
            _web_restore_runtime "$_old_mode" "$_old_enabled" "$_old_running" "$_old_direct"
            return 1
        fi
        log_info "mtdd займёт публичный :443, $(front_title) обслуживает TLS-заглушку на loopback"
    elif web_is_only_mode; then
        log_info "WEB listener запускается на ${WEB_LISTEN_ADDR:-127.0.0.1}, $(web_frontend_title) принимает публичный :443..."
    elif web_layout_is_split; then
        log_info "Прокси остаётся на порту ${PROXY_PORT:-443}, WEB принимает $(web_frontend_title) на :443..."
    else
        log_info "Движок уходит с порта ${PROXY_PORT:-443} на ${WEB_LISTEN_ADDR:-127.0.0.1}..."
    fi
    generate_telemt_config || {
        log_error "Не удалось собрать или проверить конфигурацию движка для WEB"
        _web_restore_runtime "$_old_mode" "$_old_enabled" "$_old_running" "$_old_direct"
        return 1
    }
    if [ "$_direct" = true ] && ! _selfmask_configure_nginx; then
        log_error "Не удалось настроить локальную заглушку $(front_title) для прямого WEB"
        _web_restore_runtime "$_old_mode" "$_old_enabled" "$_old_running" "$_old_direct"
        return 1
    fi
    local _restart_rc=0
    MTPROXYL_QUIET_LINKS="true" restart_proxy_container || _restart_rc=$?
    if { [ "$_direct" = true ] && [ "$_restart_rc" -ne 0 ]; } || ! is_proxy_running; then
        log_error "Движок не поднялся с WEB-конфигом — откатываем"
        _web_restore_runtime "$_old_mode" "$_old_enabled" "$_old_running" "$_old_direct"
        return 1
    fi

    if ! _web_ensure_static_snapshot; then
        log_error "Статическая заглушка WEB не загрузилась — откатываем"
        _web_restore_runtime "$_old_mode" "$_old_enabled" "$_old_running" "$_old_direct"
        return 1
    fi

    if [ "$_direct" = true ]; then
        log_success "mtdd принимает WEB на :443, $(front_title) слушает TLS-заглушку на :${WEB_TLS_PORT:-15444}"
    elif web_uses_managed_nginx; then
        log_info "Настройка $(front_title) на публичном порту..."
        if ! _selfmask_configure_nginx || ! systemctl restart "$(front_service)" &>/dev/null; then
            log_error "$(front_title) не поднялся — возвращаем прежний режим"
            _web_restore_runtime "$_old_mode" "$_old_enabled" "$_old_running" "$_old_direct"
            return 1
        fi
    else
        log_success "Приватные listener'ы для HAProxy готовы"
        if ! web_haproxy_ready; then
            log_warn "HAProxy ещё не слушает все ожидаемые порты"
            log_info "Конфигурация: mtproxyl web haproxy-config"
            log_info "После её применения проверьте: mtproxyl web status"
        fi
    fi

    _web_reapply_geoblock
    if web_is_mtdd; then mtdd_rtc_nft_refresh || log_warn "Проверьте правила UDP WebRTC"; fi
    log_success "WEB Proxy включён: $(web_domain), carrier $(web_carriers_chain)"
    if [ "${MTPROXYL_QUIET_LINKS:-false}" != true ]; then _web_enable_links_tail; fi
}

# Итог включения — именно WEB-ссылки: обычные не менялись, а показывать их
# вместо новых значит не показать результат операции вовсе.
_web_enable_links_tail() {
    echo ""
    draw_header "ССЫЛКИ WEB PROXY (${WEB_SECRET_MODE:-dd})"
    web_links_print || return 0
    echo -e "  ${DIM}Порта в ссылке нет: клиент WEB ходит только на 443.${NC}"
    if web_is_only_mode; then
        echo -e "  ${DIM}Обычный MTProto отключён; работают только ссылки WEB.${NC}"
    elif web_layout_is_split; then
        echo -e "  ${DIM}Обычные ссылки не изменились, прокси остался на порту ${PROXY_PORT:-443}:${NC}"
    else
        echo -e "  ${DIM}Обычные ссылки не изменились, порт ${PROXY_PORT:-443} у них общий с WEB:${NC}"
    fi
    echo -e "  ${DIM}mtproxyl secret link${NC}"
    echo ""
}

# Обратный порядок: сначала снимаем nginx с публичного порта, иначе движок
# не сможет его занять обратно.
web_disable() {
    web_is_reanimator && { web_target_disable; return; }
    web_is_enabled || { log_info "WEB Proxy и так выключен"; return 0; }
    if web_is_only_mode; then
        log_error "WEB нельзя выключить в режиме «Только WEB»: движок останется без транспорта"
        log_info "Сначала переключите режим: mtproxyl web mode combined"
        return 1
    fi
    if ! web_can_disable; then
        log_error "WEB нельзя выключить, пока HAProxy держит общий :443"
        log_info "Сначала выберите split и отдельный PROXY_PORT либо верните frontend nginx"
        return 1
    fi

    # Если WEB был единственной внешней точкой панели, сначала возвращаем её
    # прежний listen/base_path. Иначе после остановки nginx останется только
    # недоступный снаружи loopback backend.
    if [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ] &&
       [ "${SELFMASK_ENABLED:-false}" != "true" ] &&
       declare -F panel_selfmask_disable >/dev/null; then
        panel_selfmask_disable || {
            log_error "Не удалось снять общий путь панели — отключение WEB отменено"
            return 1
        }
    fi

    PROXY_MODE="mtproto"
    WEB_ENABLED="false"
    save_settings || return 1

    if web_uses_managed_nginx; then
        log_info "Снятие $(front_title) с порта $(web_public_port)..."
        if [ "${SELFMASK_ENABLED:-false}" = "true" ]; then
            _selfmask_configure_nginx || return 1
        else
            front_stop
        fi
    else
        log_info "HAProxy остаётся без изменений — удалите его WEB-маршрут самостоятельно"
    fi

    log_info "Перестройка конфига движка..."
    generate_telemt_config || return 1
    # Безусловно: движок мог упасть в цикл рестарта и is_proxy_running врёт.
    load_secrets
    restart_proxy_container || true

    if web_is_mtdd; then systemctl disable --now mtproxyl-web-decoy.service >/dev/null 2>&1 || true; fi
    _web_reapply_geoblock
    if web_is_mtdd; then mtdd_rtc_nft_refresh || log_warn "Проверьте правила UDP WebRTC"; fi
    log_success "WEB Proxy выключен"
}

web_set_proxy_mode() {
    web_is_reanimator && { log_error "У цели обычный MTProto остаётся всегда: режим «Только WEB» — в менеджере"; return 1; }
    _superexpert_active && {
        log_error "В режиме супер эксперта transport задаётся в пользовательском конфиге"
        return 1
    }
    local _new="$1"
    case "$_new" in
        web|combined) ;;
        *) log_error "Режим: web или combined"; return 1 ;;
    esac
    [ "${PROXY_MODE:-mtproto}" = "$_new" ] && web_is_enabled && {
        log_info "Уже выбран режим: $(proxy_transport_mode_title)"; return 0; }

    local _old_mode="${PROXY_MODE:-mtproto}" _old_enabled="${WEB_ENABLED:-false}" _old_running="false"
    is_proxy_running && _old_running="true"
    PROXY_MODE="$_new"
    WEB_ENABLED="true"
    if web_enable "$_old_mode" "$_old_enabled" "$_old_running"; then
        if [ "$_new" = "web" ]; then
            _web_suspend_mtproto_fixes
        else
            _web_resume_mtproto_fixes
        fi
        log_success "Режим переключён: $(proxy_transport_mode_title)"
        return 0
    fi
    return 1
}

_web_reapply_geoblock() {
    [ -n "${BLOCKLIST_COUNTRIES:-}" ] || return 0
    geoblock_remove_all >/dev/null 2>&1 || true
    if geoblock_reapply_all >/dev/null 2>&1; then
        log_success "Гео-блокировка переприменена на порты: $(geoblock_ports_label)"
    else
        log_warn "Гео-блокировку переприменить не удалось: mtproxyl geoblock reapply"
    fi
}

# В реаниматоре WEB живёт в конфиге цели, и наши WEB_* к нему не относятся:
# панель и бот, читая их, показывали WEB выключенным при работающем WEB у цели
# и наоборот. Отдаём то, что в конфиге цели, а раскладка портов там не наша.
_web_status_json_target() {
    if web_is_mtdd; then mtdd_web_target_status; return; fi
    local _en="false" _host="" _mode="" _carrier=""
    if web_target_enabled 2>/dev/null; then
        _en="true"
        _host=$(web_target_host 2>/dev/null)
        _mode=$(_web_target_secret_mode 2>/dev/null)
        _carrier=$(web_target_carrier 2>/dev/null)
    fi
    printf '{"enabled":%s,"proxy_mode":"target","mtproto_enabled":true,"frontend":"target","haproxy_ready":false,"haproxy_cert":"","layout":"target","public_port":%s,"proxy_port":%s,"domain":"%s","carrier":"%s","secret_mode":"%s","public_addr":"","listen_port":0,"tls_port":0,"mtproxy_port":0,"decoy_mode":"","decoy_dir":"","debug":false,"sideband":false,"base_path":"%s","base_path_saved":"","path_supported":false,"problems":"","owner":"target","reanimator":true,"hosts":%s}\n' \
        "$_en" "${DETECTED_PORT:-443}" "${DETECTED_PORT:-443}" "$(json_escape "$_host")" "$(json_escape "$_carrier")" "$(json_escape "$_mode")" \
        "$(json_escape "$(web_target_base_path 2>/dev/null)")" \
        "$(web_target_hosts | jq -Rsc 'split("\n") | map(select(length > 0))')"
}

# В менеджере профили пересобираются вместе со всем конфигом, у цели правим
# только их: остальное в чужом файле не наше.
web_sync_profiles() {
    if web_is_reanimator; then
        web_target_sync_profiles || return 1
        # Цель чужая, и перезапускать её из-за профилей мы не спрашиваем и не
        # делаем: панель зовёт эту команду на создание пользователя, а рвать
        # всем соединения по такому поводу нельзя. Если движок не подхватит
        # сам — скажем, что нужен перезапуск, и решать будет хозяин.
        if is_proxy_running 2>/dev/null && ! _target_users_hot_applied 2>/dev/null; then
            log_info "Цель не применила профили на ходу — нужен её перезапуск: mtproxyl restart"
        fi
        return 0
    fi
    web_is_enabled || { log_info "WEB Proxy выключен — синхронизировать нечего"; return 0; }
    reload_proxy_config || return 1
    _web_ensure_static_snapshot || return 1
    log_success "Профили WEB пересобраны: $(web_profile_count) шт."
}

# Чужой WEB у цели показываем как есть; свой или ещё не включённый — так же,
# как в менеджере, плюс owner, чтобы панель знала, что им можно управлять.
_web_target_foreign_shown() { web_is_reanimator && ! web_target_managed && web_target_enabled 2>/dev/null; }

web_sync_managed_cert() {
    if mtdd_own_tls_active; then mtdd_web_direct_sync_cert "${1:-}" own || return 1; fi
    if mtdd_web_direct_active; then mtdd_web_direct_sync_cert "${1:-}"; return; fi
    [ -n "${1:-}" ] && web_is_enabled && web_uses_managed_nginx && web_has_own_cert || return 0
    [ "$(readlink -f -- "$1")" = "$(readlink -f -- "$(web_own_cert_dir)")" ] || return 0
    if front_is_active; then systemctl reload "$(front_service)"; fi
}

web_status_json() {
    _web_target_foreign_shown && { _web_status_json_target; return 0; }
    local _d _addr _problems _carrier="${WEB_CARRIER:-}" _carriers
    _carriers=$(web_carriers_saved)
    if web_is_mtdd; then
        local _cfg="${DETECTED_CONFIG_PATH:-}"
        mtdd_mgr_active && _cfg="$MTDD_MGR_CONFIG"
        if web_is_enabled && [ -s "$_cfg" ]; then
            _carriers=$(jq -r '(.web.carriers//[])|join(",")' "$_cfg")
            _carrier=$(jq -r '.web.carriers[0]//.web.carrier//"websocket"' "$_cfg")
        fi
    fi
    _d=$(web_domain 2>/dev/null)
    _addr=$(web_public_addr 2>/dev/null)
    _problems=$( { web_is_reanimator && web_target_problems; web_preflight_problems; } 2>/dev/null | tr '\n' ';')
    printf '{"enabled":%s,"proxy_mode":"%s","mtproto_enabled":%s,"frontend":"%s","haproxy_ready":%s,"haproxy_cert":"%s","layout":"%s","public_port":%s,"proxy_port":%s,"domain":"%s","carrier":"%s","carriers":"%s","carriers_supported":%s,"secret_mode":"%s","public_addr":"%s","listen_port":%s,"tls_port":%s,"mtproxy_port":%s,"decoy_mode":"%s","decoy_source":"%s","decoy_dir":"%s","debug":%s,"sideband":%s,"base_path":"%s","base_path_saved":"%s","path_supported":%s,"problems":"%s","owner":"mtproxyl","reanimator":%s,"engine_version":"%s","front":"%s","front_title":"%s","hosts":%s,"hosts_supported":%s,"decoy_resolve":"%s","mtdd_direct_supported":%s,"mtdd_direct_enabled":%s,"mtdd_direct_active":%s}\n' \
        "$(web_is_enabled && echo true || echo false)" \
        "$(json_escape "$(if web_is_reanimator; then web_is_enabled && echo combined || echo mtproto; else echo "${PROXY_MODE:-mtproto}"; fi)")" \
        "$(mtproto_is_enabled && echo true || echo false)" \
        "$(json_escape "$(web_is_reanimator && echo nginx || echo "${WEB_FRONTEND:-nginx}")")" "$(web_haproxy_ready && echo true || echo false)" \
        "$(json_escape "$(web_haproxy_cert)")" \
        "$(if web_is_only_mode; then echo web; elif web_layout_is_split; then echo split; else echo shared; fi)" \
        "$(web_public_port)" "$(web_is_reanimator && web_target_public_port || echo "${PROXY_PORT:-443}")" \
        "$(json_escape "$_d")" "$(json_escape "$_carrier")" \
        "$(json_escape "$_carriers")" "$(web_engine_supports_carriers && echo true || echo false)" \
        "$(json_escape "${WEB_SECRET_MODE:-}")" "$(json_escape "$_addr")" \
        "${WEB_LISTEN_PORT:-15080}" "${WEB_TLS_PORT:-15444}" "${WEB_MTPROXY_PORT:-15443}" \
        "$(json_escape "${WEB_DECOY_MODE:-empty}")" "$(json_escape "$(web_decoy_source)")" \
        "$(json_escape "$(web_effective_decoy_dir)")" \
        "$([ "${WEB_DEBUG:-false}" = "true" ] && echo true || echo false)" \
        "$(web_sideband_enabled && echo true || echo false)" \
        "$(json_escape "$(web_base_path)")" "$(json_escape "${WEB_BASE_PATH:-}")" \
        "$(web_engine_supports_path && echo true || echo false)" \
        "$(json_escape "$_problems")" "$(web_is_reanimator && echo true || echo false)" \
        "$(json_escape "$(web_engine_version)")" "$(front_server)" "$(front_title)" \
        "$(web_hostnames | jq -Rsc 'split("\n") | map(select(length > 0))')" \
        "$( { web_is_mtdd || web_engine_at_least 3.5.15; } && echo true || echo false)" "${WEB_DECOY_RESOLVE:-never}" \
        "$(mtdd_mgr_active && echo true || echo false)" \
        "$(mtdd_web_direct_requested && echo true || echo false)" \
        "$(mtdd_web_direct_active && echo true || echo false)"
}

# ── Проверка предусловий ──────────────────────────────────────

# Первая символическая ссылка в цепочке каталогов пути.
_web_path_symlink() {
    local _p="$1"
    while [ -n "$_p" ] && [ "$_p" != "/" ] && [ "$_p" != "." ]; do
        [ -L "$_p" ] && { printf '%s' "$_p"; return 0; }
        _p=$(dirname "$_p")
    done
    return 1
}

# Возвращает список причин, по которым WEB включать нельзя. Пусто — можно.
web_preflight_problems() {
    local _p="" _d _ft _already="${1:-${WEB_ENABLED:-false}}"
    _d=$(web_domain 2>/dev/null)
    if web_is_mtdd; then
        local _mv; _mv=$(web_engine_version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1)
        if [ -n "$_mv" ] && ! _version_ge "$_mv" 1.0.1; then
            _p+="WEB требует mtdd 1.0.1+: mtproxyl engine update main"$'\n'
        fi
        case "${WEB_CARRIER:-websocket}" in https|websocket) ;; *) _p+="mtdd поддерживает carrier https или websocket"$'\n' ;; esac
        [ "${WEB_LISTEN_ADDR:-127.0.0.1}" = 127.0.0.1 ] || _p+="WEB listener mtdd должен быть на loopback"$'\n'
        [ "${WEB_SECRET_MODE:-dd}" = dd ] || _p+="WEB mtdd использует секрет dd"$'\n'
    fi
    _ft=$(web_faketls_domain 2>/dev/null)
    local _hosts_problems; _hosts_problems=$(web_hosts_problems)
    [ -z "$_hosts_problems" ] || _p+="${_hosts_problems}"$'\n'
    _hosts_problems=$(web_is_mtdd || web_new_settings_problems)
    [ -z "$_hosts_problems" ] || _p+="${_hosts_problems}"$'\n'
    if ! web_is_mtdd && [ "${WEB_DECOY_RESOLVE:-never}" = startup ] && ! web_engine_at_least 3.5.14; then
        _p+="DNS origin требует telemt 3.5.14+"$'\n'
    fi
    [ -n "$_d" ] || _p+="не задан домен: нужен свой FQDN с сертификатом"$'\n'
    if web_uses_managed_nginx && [ "${SELFMASK_ENABLED:-false}" = "true" ] \
       && [ "${SELFMASK_CERT_MODE:-letsencrypt}" = "selfsigned" ] && ! web_needs_separate_cert; then
        _p+="WEB требует доверенный сертификат — переключите Selfmask на Let's Encrypt либо отключите его"$'\n'
    fi
    if web_frontend_is_haproxy && [ "${SELFMASK_ENABLED:-false}" = "true" ]; then
        _p+="внешний HAProxy не может делить :443 с активным Selfmask — сначала отключите Selfmask"$'\n'
    fi
    # В shared совпадение имён увело бы FakeTLS-клиентов в nginx: по SNI они
    # неотличимы. В split порты разные, и совпадение никому не мешает.
    if mtproto_is_enabled && ! web_layout_is_split && [ -n "$_d" ] && [ "$_d" = "$_ft" ]; then
        _p+="домен WEB совпадает с доменом маскировки ${_ft} — в раскладке shared нужны разные имена"$'\n'
    fi
    # Для нашего nginx и локального HAProxy DNS обязан вести на этот сервер.
    # При HAProxy на отдельном узле он закономерно ведёт на frontend, а не на
    # backend MTProxyL: там проверяем только наличие публичной A-записи.
    if [ -n "$_d" ] && ! web_dns_check_disabled; then
        local _dips _dip_label _sip _sips
        if [ "${_WEB_CACHE_ACTIVE:-0}" = 1 ]; then
            _dips="$_WEB_CACHE_DOMAIN_IPS"
            _sip="$_WEB_CACHE_SERVER_IP"
        else
            _dips=$(web_domain_ips 2>/dev/null)
            _sip=$(web_server_ip 2>/dev/null)
        fi
        # Любой из выбранных адресов сервера годится.
        _sips=$( { printf '%s\n' "$_sip"; server_ips; } | sed '/^$/d' | awk '!s[$0]++')
        [ -n "${PROXY_BIND_IP:-}" ] && _sips="$PROXY_BIND_IP"
        if [ "${PROXY_IPV6:-auto}" = true ]; then
            _sips=$( { printf '%s\n' "$_sips"; proxy_ipv6_addresses; } | sed '/^$/d')
        fi
        if [ -z "$_dips" ]; then
            if web_dns_must_point_to_this_server; then
                _p+="у домена ${_d} нет подходящей записи DNS — заведите её у регистратора на ${_sip:-IP этого сервера}"$'\n'
            else
                _p+="у домена ${_d} нет подходящей записи DNS — заведите её на публичный адрес HAProxy"$'\n'
            fi
        elif web_dns_must_point_to_this_server && [ -z "$_sips" ]; then
            _p+="не удалось определить публичный адрес сервера — задайте его: mtproxyl ip set <IP>"$'\n'
        elif web_dns_must_point_to_this_server && ! grep -Fxq -f <(printf '%s\n' "$_sips") <<< "$_dips"; then
            _dip_label=$(paste -sd, <<< "$_dips")
            _sip=$(paste -sd, <<< "$_sips" | sed 's/,/, /g')
            _p+="публичная запись DNS ${_d} ведёт на ${_dip_label}, а сервер — ${_sip}: исправьте её у регистратора на адрес сервера (если домен за прокси CDN, отключите проксирование)"$'\n'
        fi
    fi
    case "${WEB_DECOY_MODE:-empty}" in
        http_upstream)
            [ -n "${WEB_DECOY_UPSTREAM:-}" ] || _p+="не задан upstream для заглушки"$'\n'
            if [ "${WEB_DECOY_RESOLVE:-never}" != startup ] && [[ "${WEB_DECOY_UPSTREAM:-}" =~ ^http://[a-zA-Z] ]]; then
                _p+="DNS origin требует WEB_DECOY_RESOLVE=startup; все ответы DNS должны быть частными"$'\n'
            fi ;;
        static_directory|mekodoom)
            [ -d "$(web_decoy_dir)" ] || _p+="каталог сайта-заглушки не найден: $(web_decoy_dir)"$'\n' ;;
    esac
    # С 3.5.8 движок открывает корень заглушки и её файлы без перехода по
    # символическим ссылкам — с ними он не стартует.
    if [ "${WEB_DECOY_MODE:-empty}" != "http_upstream" ] && web_engine_supports_path; then
        local _root _link
        _root=$(web_effective_decoy_dir 2>/dev/null)
        if _link=$(_web_path_symlink "$_root"); then
            _p+="в пути к заглушке есть символическая ссылка ${_link} — telemt ${WEB_PATH_MIN_ENGINE_VERSION}+ её не примет; укажите реальный каталог: mtproxyl web set WEB_DECOY_DIR $(readlink -f "$_root" 2>/dev/null)"$'\n'
        elif [ -d "$_root" ] && _link=$(find "$_root" -type l -print -quit 2>/dev/null) && [ -n "$_link" ]; then
            _p+="в заглушке есть символическая ссылка ${_link} — telemt ${WEB_PATH_MIN_ENGINE_VERSION}+ её не примет; замените ссылку файлом"$'\n'
        fi
    fi
    web_port_is_443 || _p+="публичный порт WEB $(web_public_port), а клиент ходит туда только на 443"$'\n'
    web_public_addr >/dev/null 2>&1 || _p+="не определён публичный IP"$'\n'
    if web_uses_managed_nginx && [ "$_already" = "true" ] \
       && ! mtdd_web_direct_active 2>/dev/null && ! web_frontend_is_direct && ! web_frontend_is_haproxy_nginx && ! web_nginx_has_stream; then
        _p+="nginx активного WEB не поддерживает stream — примените WEB заново: mtproxyl web enable"$'\n'
    fi
    if web_uses_managed_nginx && front_is nginx && nginx_custom_active 2>/dev/null \
       && [ "${WEB_DECOY_MODE:-empty}" != "http_upstream" ]; then
        grep -Eq 'proxy_hide_header[[:space:]]+ETag' "$NGINX_CUSTOM_FILE" 2>/dev/null \
            || _p+="пользовательский nginx.conf не скрывает ETag: добавьте proxy_hide_header ETag"$'\n'
        grep -Eq 'proxy_set_header[[:space:]]+If-None-Match[[:space:]]+""' "$NGINX_CUSTOM_FILE" 2>/dev/null \
            || _p+="пользовательский nginx.conf передаёт If-None-Match: добавьте proxy_set_header If-None-Match \"\""$'\n'
    fi
    if mtproto_is_enabled && web_layout_is_split && [ "${PROXY_PORT:-443}" = "$(web_public_port)" ]; then
        _p+="в раскладке split у прокси и WEB должны быть разные порты, сейчас оба ${PROXY_PORT}"$'\n'
    fi
    if web_frontend_has_haproxy && mtproto_is_enabled && ! web_layout_is_split \
       && [ "${PROXY_PORT:-443}" != "443" ]; then
        _p+="для shared через HAProxy обычный MTProto тоже выходит на :443 — установите PROXY_PORT = 443"$'\n'
    fi
    # Сертификат остаётся у нас, значит и ACME-порт нужен нам.
    if web_frontend_is_haproxy_nginx && [ "${SELFMASK_CERT_MODE:-letsencrypt}" != "selfsigned" ] \
       && web_haproxy_port_owned 80; then
        _p+="порт 80 занят HAProxy, а через него nginx MTProxyL выпускает сертификат — освободите :80"$'\n'
    fi
    web_engine_supports || _p+="движок $(web_engine_version) не умеет WEB, нужен ${WEB_MIN_ENGINE_VERSION} или новее"$'\n'
    # У каждого vhost должен быть хотя бы один профиль, а профиль — это
    # включённый пользователь с уникальным секретом.
    local _pn; _pn=$(web_profile_count 2>/dev/null)
    if [ "${_pn:-0}" -eq 0 ]; then
        _p+="нет включённых пользователей — vhost без профилей движок не примет"$'\n'
    else
        # Свой лимит мы поднимаем сами, но экспертный оверрайд главнее, и
        # заниженное значение роняет движок на старте.
        local _pl=""
        web_is_reanimator || _pl=$(get_expert_override_value web.limits max_profiles 2>/dev/null)
        if [ -n "$_pl" ] && [ "$_pn" -gt "$_pl" ]; then
            _p+="пользователей ${_pn}, а web.limits.max_profiles = ${_pl} — движок откажется стартовать"$'\n'
        fi
    fi
    local _lp; _lp=$(web_is_mtdd || web_limits_check 2>/dev/null)
    [ -z "$_lp" ] || _p+="${_lp}"$'\n'
    # Свои процессы web_busy_ports пропускает. Чужой HAProxy при возврате к
    # nginx надо заметить и на повторном применении, пока мы ничего не сломали.
    local _busy; _busy=$(web_busy_ports)
    [ -z "$_busy" ] || _p+="порты уже заняты: ${_busy} — смените их через mtproxyl web set"$'\n'
    printf '%s' "$_p"
}

# До 3.5.1 движок ключей WEB не знает: он их молча игнорирует, и listener
# с transport = "web" превращается во второй MTProxy-порт.
web_engine_supports() {
    web_is_mtdd && return 0
    web_is_reanimator && { _web_engine_at_least "$WEB_MIN_ENGINE_VERSION"; return; }
    local _v; _v=$(engine_current_version 2>/dev/null | tr -d ' \t\r\n')
    _v="${_v#v}"; _v="${_v%%-*}"
    [ -n "$_v" ] || return 1
    _version_ge "$_v" "$WEB_MIN_ENGINE_VERSION"
}

# Движок-бинарник со случайным именем службы по имени процесса не узнать:
# сверяем имя (comm обрезан до 15 символов) и путь бинарника.
_web_listener_is_engine() {
    local _who="$1" _pid _exe
    [ -n "${ENGINE_BIN_NAME:-}" ] && [[ "$_who" == *"((\"${ENGINE_BIN_NAME:0:15}\","* ]] && return 0
    for _pid in $(grep -o 'pid=[0-9]*' <<< "$_who" | cut -d= -f2); do
        _exe=$(readlink "/proc/${_pid}/exe" 2>/dev/null) || continue
        [[ "${_exe% (deleted)}" == "${ENGINE_BIN_DIR:-/nonexistent}/"* ]] && return 0
        if web_is_mtdd; then
            [[ "${_exe% (deleted)}" == "${MTDD_MGR_BIN:-/nonexistent}" || "${_exe% (deleted)}" == "${MTDD_BIN_DEFAULT:-/nonexistent}" ]] && return 0
        fi
    done
    return 1
}

# Порты движка и nginx должны быть свободны до того, как мы уведём движок
# с публичного порта: иначе он не поднимется, а 443 останется без хозяина.
web_busy_ports() {
    local _p _busy="" _ports
    if web_frontend_is_haproxy; then
        _ports="${WEB_LISTEN_PORT:-15080}"
        mtproto_is_enabled && ! web_layout_is_split \
            && _ports="${_ports} ${WEB_MTPROXY_PORT:-15443}"
    elif web_frontend_is_haproxy_nginx; then
        # Публичный порт занимает HAProxy — нам нужны только приватные.
        _ports="${WEB_LISTEN_PORT:-15080} ${WEB_TLS_PORT:-15444} ${WEB_MTPROXY_PORT:-15443}"
    elif web_frontend_is_direct; then
        _ports="${WEB_LISTEN_PORT:-15080} $(web_public_port)"
    else
        _ports="${WEB_MTPROXY_PORT:-15443} ${WEB_LISTEN_PORT:-15080} ${WEB_TLS_PORT:-15444}"
    fi
    if mtdd_web_direct_active 2>/dev/null; then
        _ports="$(web_public_port) ${WEB_LISTEN_PORT:-15080} ${WEB_TLS_PORT:-15444} $(mtdd_web_direct_decoy_port)"
    elif web_is_mtdd && web_mtdd_native_tls; then
        _ports="$(mtdd_web_tls_port) ${WEB_LISTEN_PORT:-15080} $(web_public_port)"
    fi
    for _p in $_ports; do
        local _who _addr="${WEB_LISTEN_ADDR:-127.0.0.1}"
        if { web_frontend_is_direct || { web_is_mtdd && web_mtdd_native_tls; }; } && [ "$_p" = "$(web_public_port)" ]; then _addr="${PROXY_BIND_IP:-}"; fi
        if mtdd_web_direct_active 2>/dev/null; then
            case "$_p" in "${WEB_TLS_PORT:-15444}"|"$(mtdd_web_direct_decoy_port)") _addr=127.0.0.1 ;; esac
        elif web_is_mtdd && web_mtdd_native_tls && [ "$_p" = "$(mtdd_web_tls_port)" ]; then
            _addr=$(mtdd_web_tls_host)
        fi
        if [ -n "$_addr" ] && is_port_available "$_p" "$_addr"; then continue; fi
        _who=$(proxy_port_listeners "$_p" "$_addr")
        [ -n "$_who" ] || continue
        # Свои же процессы помехой не считаем: после неудачного включения
        # nginx или движок могли остаться на приватном порту, и порт числился
        # занятым навсегда — кнопка «Включить» больше не срабатывала.
        _web_listener_is_engine "$_who" && continue
        case "$_who" in
            *nginx*|*telemt*|*mtproxyl*) continue ;;
            *caddy*) front_is caddy && continue ;;
            *haproxy*) front_is haproxy && systemctl is-active --quiet "$FRONT_HAPROXY_SERVICE" && continue ;;
        esac
        _busy+="${_p} "
    done
    printf '%s' "${_busy% }"
}

# Без stream и ssl_preread разводить по SNI нечем. Проверяем до того, как
# движок уйдёт с публичного порта, иначе он останется мёртвым.
web_nginx_has_stream() {
    web_uses_managed_nginx || return 0
    front_is nginx || return 0
    local _bin
    _bin=$(_selfmask_nginx_bin 2>/dev/null) || return 1
    [ -x "$_bin" ] || return 1
    _nginx_bin_has_static_stream "$_bin"
}

web_haproxy_ready() {
    web_frontend_has_haproxy || return 1
    web_haproxy_port_owned 443 || return 1
    if web_frontend_is_haproxy_nginx; then
        # 15444 держит наш nginx, у HAProxy проверяем только публичные порты.
        if mtproto_is_enabled && web_layout_is_split; then
            web_haproxy_port_owned "${PROXY_PORT:-443}" || return 1
        fi
        return 0
    fi
    if mtproto_is_enabled && ! web_layout_is_split; then
        web_haproxy_port_owned "${WEB_TLS_PORT:-15444}" || return 1
    fi
    return 0
}

# Применены ли правки против отпечатка заглушки. Спрашивают об этом часто:
# без переприменения WEB конфиг nginx остаётся прежним, а с чужим frontend
# или своим nginx.conf заголовки задаёт владелец конфигурации.
web_fingerprint_state() {
    if declare -F mtdd_web_direct_active >/dev/null && mtdd_web_direct_active; then
        echo "прямой WEB mtdd (TLS/kTLS на :443, заголовки заглушки — локальный сервер)"
        return 0
    fi
    if web_frontend_is_haproxy; then
        echo "заголовки задаёт HAProxy — возьмите фрагмент: mtproxyl web haproxy-config"
        return 0
    fi
    if [ "${NGINX_CUSTOM_ENABLED:-false}" = "true" ]; then
        echo "свой конфиг $(front_title) — заголовки не подставляются"
        return 0
    fi
    if ! front_is nginx; then
        grep -q 'Content-Security-Policy' "$(front_generated_conf)" 2>/dev/null \
            && { echo "свои заголовки ($(front_title))"; return 0; }
        echo "конфиг $(front_title) без WEB — переприменить: mtproxyl web enable"
        return 0
    fi
    local _conf; _conf=$(_selfmask_generated_pq_conf 2>/dev/null)
    if [ -f "$_conf" ] && grep -q 'mtproxyl_csp' "$_conf" 2>/dev/null; then
        echo "свои заголовки и server_tokens off"
        return 0
    fi
    echo "старый конфиг $(front_title) — переприменить: mtproxyl web enable"
}

# ── Команда CLI ───────────────────────────────────────────────

# В реаниматоре конфигом владеет цель: мы ничего не настраиваем, только
# показываем, что там поднято, и отдаём ссылки.
web_is_reanimator() { [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; }

_web_status_print_target() {
    echo ""
    echo -e "  ${BOLD}🌐 WEB Proxy у цели${NC}"
    echo -e "  ──────────────────────────────────────────────"
    if web_target_enabled; then
        local _th _tc _tp
        _th=$(web_target_host 2>/dev/null)
        _tc=$(web_target_carrier 2>/dev/null)
        _tp=$(web_target_base_path 2>/dev/null)
        echo -e "   🟢 Состояние        ${GREEN}включён в конфиге цели${NC}"
        echo -e "   🔗 Домен            ${_th:-—}"
        [ -n "$_tc" ] && echo -e "   🚚 Carrier          ${_tc}"
        echo -e "   🛣  Путь WEB         $([ -n "$_tp" ] && echo "/${_tp#/}/" || echo "корень /")"
        local _u _m _n=0
        while IFS='|' read -r _u _m; do
            [ -n "$_u" ] || continue
            [ "$_n" -eq 0 ] && echo -e "   👤 Профили:"
            echo -e "      ${_u} ${DIM}(${_m})${NC}"
            _n=$((_n + 1))
        done <<< "$(web_target_profiles)"
        [ "$_n" -gt 0 ] || echo -e "   ${YELLOW}профилей нет — ссылки не построить${NC}"
    else
        echo -e "   🔴 Состояние        ${DIM}в конфиге цели не включён${NC}"
    fi
    echo ""
    echo -e "  ${DIM}Конфигом владеет цель (${DETECTED_CONFIG_PATH:-неизвестно}): включает и настраивает WEB её хозяин.${NC}"
    echo -e "  ${DIM}MTProxyL показывает состояние и собирает ссылки: mtproxyl web links${NC}"
    echo ""
}

web_status_print() {
    _web_target_foreign_shown && { _web_status_print_target; return 0; }
    local _own_cache=0
    if [ "${_WEB_CACHE_ACTIVE:-0}" != 1 ]; then
        _web_cache_prime
        _own_cache=1
    fi
    echo ""
    echo -e "  ${BOLD}🌐 WEB Proxy${NC}"
    echo -e "  ──────────────────────────────────────────────"
    if web_is_enabled; then
        echo -e "   🟢 Состояние        ${GREEN}включён${NC}"
    else
        echo -e "   🔴 Состояние        ${DIM}выключен${NC}"
    fi
    echo -e "   🧩 Режим            $(proxy_transport_mode_title)"
    if web_is_reanimator; then
        echo -e "   🎯 Цель             порт $(web_target_public_port), telemt $(web_engine_version)"
    fi
    echo -e "   🚪 Frontend         $(web_frontend_title)"
    echo -e "   🔗 Домены           $(web_hostnames_space 2>/dev/null || echo '—')"
    if mtproto_is_enabled; then
        echo -e "   🎭 Домен маскировки $(web_faketls_domain 2>/dev/null || echo '—')"
    fi
    echo -e "   🚚 Carrier          $(web_carriers_chain)"
    echo -e "   🔑 Режим секрета    ${WEB_SECRET_MODE:-—}"
    echo -e "   📍 public_addr      $(web_public_addr 2>/dev/null || echo '—')"
    web_dns_check_disabled && echo -e "   🛰  A-запись       ${YELLOW}не сверяется${NC} ${DIM}(CDN/балансировщик, WEB_DNS_CHECK=false)${NC}"
    if [ -n "${WEB_BASE_PATH:-}" ]; then
        if web_engine_supports_path; then
            echo -e "   🛣  Путь WEB         /${WEB_BASE_PATH}/"
        else
            echo -e "   🛣  Путь WEB         ${YELLOW}/${WEB_BASE_PATH}/ не действует${NC} — нужен telemt ${WEB_PATH_MIN_ENGINE_VERSION}+"
        fi
    fi
    if [ "${WEB_DEBUG:-false}" = "true" ]; then
        echo -e "   🩺 Диагностика      /web-status$(web_sideband_enabled && web_engine_supports_path && echo ', отчёты bridge включены')"
    fi
    if mtdd_web_direct_active; then
        echo -e "   🪟 Порты            mtdd :443 (WEB TLS/kTLS), TLS-заглушка $(front_title) 127.0.0.1:${WEB_TLS_PORT:-15444}"
    elif web_frontend_is_haproxy_nginx && web_is_only_mode; then
        echo -e "   🧭 Раскладка        ${BOLD}WEB-only${NC} — без обычного MTProto"
        echo -e "   🪟 Порты            HAProxy :443 → nginx :${WEB_TLS_PORT:-15444} → WEB :${WEB_LISTEN_PORT:-15080}"
    elif web_frontend_is_haproxy_nginx && web_layout_is_split; then
        echo -e "   🧭 Раскладка        ${BOLD}split${NC} — свой порт у WEB"
        echo -e "   🪟 Порты            HAProxy :443 → nginx :${WEB_TLS_PORT:-15444} → WEB :${WEB_LISTEN_PORT:-15080}, MTProto HAProxy :${PROXY_PORT:-443} → движок :${WEB_MTPROXY_PORT:-15443}"
    elif web_frontend_is_haproxy_nginx; then
        echo -e "   🧭 Раскладка        ${BOLD}shared${NC} — HAProxy разбирает SNI"
        echo -e "   🪟 Порты            HAProxy :443 → nginx :${WEB_TLS_PORT:-15444} → WEB :${WEB_LISTEN_PORT:-15080}; MTProto → движок :${WEB_MTPROXY_PORT:-15443}"
    elif web_frontend_is_haproxy && web_is_only_mode; then
        echo -e "   🧭 Раскладка        ${BOLD}WEB-only${NC} — без обычного MTProto"
        echo -e "   🪟 Порты            HAProxy :443 → WEB :${WEB_LISTEN_PORT:-15080}"
    elif web_frontend_is_haproxy && web_layout_is_split; then
        echo -e "   🧭 Раскладка        ${BOLD}split${NC} — свой порт у WEB"
        echo -e "   🪟 Порты            HAProxy :443 → WEB :${WEB_LISTEN_PORT:-15080}, прокси :${PROXY_PORT:-443} напрямую"
    elif web_frontend_is_haproxy; then
        echo -e "   🧭 Раскладка        ${BOLD}shared${NC} — HAProxy разбирает SNI"
        echo -e "   🪟 Порты            HAProxy :443 → MTProto :${WEB_MTPROXY_PORT:-15443}, TLS :${WEB_TLS_PORT:-15444} → WEB :${WEB_LISTEN_PORT:-15080}"
    elif web_is_only_mode; then
        echo -e "   🧭 Раскладка        ${BOLD}WEB-only${NC} — без обычного MTProto"
        echo -e "   🪟 Порты            $(front_title) :$(web_public_port) → WEB :${WEB_LISTEN_PORT:-15080}"
    elif web_layout_is_split; then
        echo -e "   🧭 Раскладка        ${BOLD}split${NC} — свой порт у WEB"
        echo -e "   🪟 Порты            $(front_title) :$(web_public_port) → WEB :${WEB_LISTEN_PORT:-15080}, прокси :${PROXY_PORT:-443} напрямую"
    else
        echo -e "   🧭 Раскладка        ${BOLD}shared${NC} — один порт, разбор по SNI"
        echo -e "   🪟 Порты            $(front_title) :${PROXY_PORT:-443} → движок :${WEB_MTPROXY_PORT:-15443}, WEB :${WEB_LISTEN_PORT:-15080}"
    fi
    if web_frontend_has_haproxy; then
        local _haproxy_state
        if web_haproxy_ready; then
            _haproxy_state="${GREEN}слушает ожидаемые порты${NC}"
        else
            _haproxy_state="${YELLOW}нужно применить конфигурацию${NC}"
        fi
        echo -e "   ⚙️  HAProxy          ${_haproxy_state}"
        if web_frontend_is_haproxy_nginx; then
            echo -e "   📄 Сертификат       у $(front_title) MTProxyL: $(web_cert_dir 2>/dev/null || echo '—')"
        else
            echo -e "   📄 PEM              $(web_haproxy_cert)"
        fi
    fi
    if [ "${WEB_DECOY_MODE:-empty}" = "empty" ]; then
        echo -e "   🕸  Заглушка         ${DIM}выключена — пустой ответ${NC}"
    else
        echo -e "   🕸  Заглушка         $(web_decoy_dir)"
        echo -e "   🎯 Отпечаток        $(web_fingerprint_state)"
    fi
    if web_zapret2_hurts 2>/dev/null; then
        echo -e "   ⚠️  Zapret2          ${YELLOW}режет скорость на ${WEB_CARRIER}${NC} — возьмите websocket"
    fi
    local _dup; _dup=$(web_duplicate_secret_labels 2>/dev/null)
    [ -n "$_dup" ] && echo -e "   ⚠️  Общий секрет     ${YELLOW}${_dup}${NC} — без профиля WEB"
    local _p; _p=$( { web_is_reanimator && web_target_problems; web_preflight_problems; } 2>/dev/null)
    if [ -n "$_p" ]; then
        echo ""
        echo -e "  ${YELLOW}Мешает включению:${NC}"
        printf '%s' "$_p" | sed 's/^/    • /'
    fi
    echo ""
    [ "$_own_cache" = 1 ] && _web_cache_clear
    return 0
}

web_links_print() {
    if web_is_mtdd; then mtdd_web_links; return; fi
    if web_is_reanimator; then
        web_target_enabled || { log_warn "У цели WEB Proxy не включён"; return 1; }
        local _u _m _l _host _k=0
        echo ""
        while IFS='|' read -r _u _m; do
            [ -n "$_u" ] || continue
            echo -e "  ${BOLD}${_u}${NC}"
            while IFS= read -r _host; do
                _l=$(web_target_link "$_u" "$_host") || continue
                echo -e "  ${CYAN}${_l}${NC}\n"
            done < <(web_target_hosts | awk 'index($0,"*")==0')
            _k=$((_k + 1))
        done <<< "$(web_target_profiles)"
        [ "$_k" -gt 0 ] || { log_warn "Не удалось собрать ни одной ссылки"; return 1; }
        return 0
    fi
    web_is_enabled || { log_warn "WEB Proxy выключен"; return 1; }
    local i _link _host _n=0 _seen=" "
    echo ""
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_ENABLED[$i]}" = "true" ] || continue
        # Профиля у дубля секрета нет — ссылка на него не работала бы.
        case "$_seen" in *" ${SECRETS_KEYS[$i]} "*) continue ;; esac
        _seen+="${SECRETS_KEYS[$i]} "
        echo -e "  ${BOLD}${SECRETS_LABELS[$i]}${NC}"
        while IFS= read -r _host; do
            _link=$(web_format_link "$_host" "$(web_base_path)" "${WEB_SECRET_MODE:-dd}" "${SECRETS_KEYS[$i]}") || continue
            echo -e "  ${CYAN}${_link}${NC}\n"
        done < <(web_exact_hostnames)
        _n=$((_n + 1))
    done
    [ "$_n" -gt 0 ] || { log_warn "Нет включённых пользователей"; return 1; }
}

handle_web_command() {
    local subcmd="${1:-status}"
    shift 2>/dev/null || true
    case "$subcmd" in
        http2|webrtc) check_root; mtdd_transport_command "$subcmd" "$@" ;;
        tls) check_root; mtdd_web_tls "$@" ;;
        direct) check_root; mtdd_web_direct_command "$@" ;;
        sync-direct-cert) check_root; web_sync_managed_cert "${1:-}" ;;
        status)  load_secrets 2>/dev/null; web_status_print ;;
        json)    load_secrets 2>/dev/null; web_status_json ;;
        enable)  check_root; load_secrets; web_enable ;;
        disable) check_root; load_secrets; web_disable ;;
        mode)    check_root; load_secrets; web_set_proxy_mode "${1:-}" ;;
        links)   load_secrets; web_links_print ;;
        sync)    check_root; load_secrets; web_sync_profiles ;;
        haproxy-config) web_haproxy_config ;;
        nginx-config) handle_nginx_custom_command "$@" ;;
        set)     check_root; web_set_param "${1:-}" "${2:-}" ;;
        frontend) check_root; load_secrets; web_set_frontend "${1:-}" "${2:-}" ;;
        settable) web_settable_json ;;
        *)
            echo -e "  ${BOLD}WEB Proxy:${NC}"
            echo -e "    ${GREEN}web status${NC}    Статус"
            echo -e "    ${GREEN}web direct${NC} on|off|status  Публичный WEB на mtdd"
            echo -e "    ${GREEN}web enable${NC}    Включить"
            echo -e "    ${GREEN}web disable${NC}   Выключить"
            echo -e "    ${GREEN}web mode${NC} web|combined  Переключить транспорт"
            echo -e "    ${GREEN}web links${NC}     Ссылки tg://webproxy"
            echo -e "    ${GREEN}web sync${NC}      Свести профили WEB со списком пользователей"
            echo -e "    ${GREEN}web haproxy-config${NC} Готовый фрагмент внешнего HAProxy"
            echo -e "    ${GREEN}web nginx-config${NC} Свой конфиг держателя (nginx/Caddy/HAProxy)"
            echo -e "    ${GREEN}web frontend${NC} nginx|caddy|haproxy|external|external-nginx  Кто принимает публичный WEB"
            echo -e "    ${GREEN}web set${NC} K V    Изменить параметр"
            echo -e "    ${GREEN}web json${NC}      Статус в JSON"
            ;;
    esac
}

# Формат как в каталогах NFT и Selfmask: КЛЮЧ|валидатор|описание.
_WEB_SETTABLE=(
    "WEB_FRONTEND|enum:nginx,haproxy,haproxy-nginx|Frontend публичного WEB: держатель MTProxyL (nginx, Caddy, HAProxy) или внешний HAProxy"
    "WEB_LAYOUT|enum:shared,split|shared — один порт с FakeTLS по SNI, split — свой порт"
    "WEB_PUBLIC_PORT|range:1:65535|Порт nginx WEB в раскладке split"
    "WEB_DOMAIN|custom:_validate_web_domain|Публичный домен WEB Proxy"
    "WEB_HOSTS|custom:_validate_web_hosts|Дополнительные WEB-домены через запятую, telemt 3.5.15+; общие пользователи и заглушка; пусто — только основной домен"
    "WEB_CARRIER|enum:https,https-lanes,websocket,websocket-lanes|Транспорт carrier"
    "WEB_MTDD_HTTP2|enum:auto,true,false|HTTP/2 на встроенном TLS mtdd (auto — из конфига)"
    "WEB_MTDD_RTC|custom:_mtdd_valid_rtc|WebRTC для Android выключен по умолчанию. Введите внешний IPv4@0.0.0.0:443 для включения или off для отключения"
    "WEB_CARRIERS|custom:_validate_web_carriers_setting|Запасные carrier после основного через запятую, по порядку; пусто — без перебора (telemt 3.5.4+)"
    "WEB_SECRET_MODE|enum:plain,dd|Представление секрета в ссылке"
    "WEB_LISTEN_ADDR|custom:_validate_web_listen_addr|IPv4-адрес WEB и приватного MTProxy-listener'а (127.0.0.1, частный адрес или 0.0.0.0)"
    "WEB_LISTEN_PORT|range:1:65535|Приватный порт listener'а движка"
    "WEB_TRUSTED_PROXY_CIDRS|custom:_validate_web_trusted_proxy_cidrs|Доверенные адреса nginx/HAProxy через запятую; /0 запрещён"
    "WEB_TLS_PORT|range:1:65535|Приватный TLS frontend для shared"
    "WEB_MTPROXY_PORT|range:1:65535|Порт приватного FakeTLS-listener'а движка"
    "WEB_HAPROXY_CERT|custom:_validate_web_haproxy_cert|PEM сертификат + ключ для фрагмента HAProxy"
    "WEB_DECOY_MODE|enum:empty,static_directory,mekodoom,http_upstream|Тип сайта-заглушки"
    "WEB_DECOY_SOURCE|custom:_validate_web_site_source|Шаблон, URL на index.html или папка с сайтом"
    "WEB_DECOY_DIR|custom:_validate_web_decoy_dir|Каталог сайта-заглушки"
    "WEB_DECOY_UPSTREAM|custom:_validate_web_upstream|HTTP-origin заглушки"
    "WEB_DECOY_RESOLVE|enum:never,startup|DNS для HTTP-origin: never — только частный IP, startup — разрешить имя при подготовке конфига (telemt 3.5.14+); все ответы должны быть частными"
    "WEB_DEBUG|enum:true,false|Страница диагностики /web-status"
    "WEB_DEBUG_SIDEBAND|enum:true,false|Отчёты bridge-страницы в /web-status (telemt 3.5.8+, вместе с WEB_DEBUG)"
    "WEB_DNS_CHECK|enum:true,false|Сверять A-запись WEB-домена с IP сервера; false — для CDN и балансировщика перед сервером"
    "WEB_BASE_PATH|custom:_validate_web_base_path|Путь WEB внутри домена, например app/sync; пусто — корень (telemt 3.5.8+)"
)

_validate_web_base_path() {
    local _v="$1" _panel="${PANEL_SELFMASK_PATH:-}"
    _web_base_path_valid "$_v" || {
        echo "до 128 символов: сегменты из латиницы, цифр, - и _ через /, без / в начале и конце" >&2
        return 1
    }
    [ -z "$_v" ] || [ -z "$_panel" ] || [ "${_v%%/*}" != "${_panel#/}" ] || {
        echo "совпадает с путём панели ${_panel} на WEB-домене" >&2
        return 1
    }
}

_validate_web_carriers_setting() {
    [ -z "$1" ] || [ "$1" = "none" ] && return 0
    if web_is_mtdd; then
        _mtdd_carriers_valid "$1" || { echo "Проверьте порядок и повторы носителей mtdd" >&2; return 1; }
        return 0
    fi
    _validate_web_carriers "$1" >&2
}

_validate_web_listen_addr() {
    _validate_ipv4 "$1" >/dev/null 2>&1 || {
        echo "нужен IPv4-адрес интерфейса, например 127.0.0.1, 10.0.0.2 или 0.0.0.0" >&2
        return 1
    }
}

_validate_web_trusted_proxy_cidrs() {
    local _v="$1" _item
    local -a _items=()
    [ -n "${_v//[[:space:]]/}" ] || {
        echo "нужен хотя бы один CIDR непосредственного nginx/HAProxy" >&2
        return 1
    }
    _validate_cidr_list "$_v" || return 1
    IFS=',' read -ra _items <<< "${_v//[[:space:]]/}"
    for _item in "${_items[@]}"; do
        [ "${_item##*/}" != "0" ] || {
            echo "сеть /0 запрещена telemt; укажите адрес или подсеть только своего frontend" >&2
            return 1
        }
    done
}

_validate_web_domain() {
    local _v="$1"
    if [ -z "$_v" ]; then
        [ "${SELFMASK_ENABLED:-false}" = "true" ] && [ -n "${SELFMASK_DOMAIN:-}" ] && return 0
        echo "без Selfmask домен WEB обязателен" >&2
        return 1
    fi
    [[ "$_v" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?)+$ ]] || {
        echo "не похоже на доменное имя" >&2; return 1; }
    web_is_only_mode || web_layout_is_split || [ "$_v" != "$(web_faketls_domain)" ] || {
        echo "совпадает с доменом маскировки, а в раскладке shared их различают по SNI" >&2; return 1; }
}

_validate_web_decoy_dir() {
    local _v="$1"
    [ -n "$_v" ] || return 0
    case "$_v" in
        /*) ;;
        *) echo "нужен абсолютный путь к каталогу" >&2; return 1 ;;
    esac
    case "$_v" in
        *..*|*"'"*|*[[:cntrl:]]*) echo "недопустимые символы в пути" >&2; return 1 ;;
    esac
    [ -d "$_v" ] || { echo "каталог не найден" >&2; return 1; }
    local _real; _real=$(readlink -f "$_v" 2>/dev/null || echo "$_v")
    case "$_real" in
        /|/etc|/etc/*|/root|/root/*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*|/boot|/boot/*|\
        /bin|/bin/*|/sbin|/sbin/*|/usr|/usr/*|/lib|/lib/*|/lib64|/lib64/*|\
        /opt/mtproxyl|/opt/mtproxyl/*|/var/lib/mtproxyl-panel|/var/lib/mtproxyl-panel/*)
            echo "системный или служебный каталог нельзя раздавать как заглушку" >&2; return 1 ;;
    esac
}

_validate_web_site_source() {
    local _saved_dir="${SELFMASK_SITE_DIR:-}" _rc
    SELFMASK_SITE_DIR="$(web_decoy_dir)"
    _validate_selfmask_template "$1"; _rc=$?
    SELFMASK_SITE_DIR="$_saved_dir"
    return "$_rc"
}

_validate_web_upstream() {
    local _v="$1"
    [ -n "$_v" ] || return 0
    if [[ "$_v" =~ ^http://([a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?)(:([0-9]+))?$ ]]; then
        local _host="${BASH_REMATCH[1]}" _port="${BASH_REMATCH[4]:-80}"
        [ "$_port" -ge 1 ] && [ "$_port" -le 65535 ] || { echo 'Порт origin: 1..65535' >&2; return 1; }
        if [[ "$_host" == *[!0-9.]* ]]; then
            [[ "$_host" != *..* ]] || { echo 'Некорректное DNS-имя origin' >&2; return 1; }
            return 0
        fi
        validate_ip_literal "$_host" >/dev/null 2>&1 || { echo 'Некорректный IPv4 origin' >&2; return 1; }
    fi
    [[ "$_v" =~ ^http://(127\.[0-9.]+|10\.[0-9.]+|172\.(1[6-9]|2[0-9]|3[01])\.[0-9.]+|192\.168\.[0-9.]+|169\.254\.[0-9.]+|\[::1\])(:[0-9]+)?$ ]] || {
        echo "Нужен http:// с частным IP либо DNS-именем без пути и учётных данных; DNS требует WEB_DECOY_RESOLVE=startup" >&2; return 1; }
}

_validate_web_haproxy_cert() {
    local _v="$1"
    [ -z "$_v" ] && return 0
    [[ "$_v" =~ ^/[A-Za-z0-9_./+-]+$ ]] || {
        echo "нужен безопасный абсолютный путь без пробелов" >&2
        return 1
    }
}

web_settable_json() {
    local _e _k _v _d _value _first=1
    local _JSON_ESCAPE_OUT _key_json _valid_json _desc_json
    printf '['
    for _e in "${_WEB_SETTABLE[@]}"; do
        IFS='|' read -r _k _v _d <<< "$_e"
        if web_is_mtdd; then
            case "$_k" in
                WEB_MTDD_HTTP2) mtdd_supports http2 || continue ;;
                WEB_MTDD_RTC) mtdd_supports webrtc || continue ;;
                WEB_CARRIERS) mtdd_supports carriers || continue; _d="Носители mtdd по порядку через запятую (websocket,https)" ;;
                WEB_SECRET_MODE|WEB_DEBUG|WEB_DEBUG_SIDEBAND|WEB_DECOY_RESOLVE) continue ;;
                WEB_CARRIER) mtdd_supports carriers && continue; _v="enum:websocket,https" ;;
                WEB_LISTEN_ADDR) _v="enum:127.0.0.1" ;;
            esac
        fi
        if [[ "$_k" == WEB_MTDD_* ]] && ! web_is_mtdd; then continue; fi
        web_is_reanimator && _web_target_key_fixed "$_k" && continue
        [ "$_first" -eq 1 ] || printf ','
        _first=0
        if [ "$_k" = "WEB_DECOY_SOURCE" ]; then
            _value="${SELFMASK_SITE_SOURCE:-stub}"
        elif [ "$_k" = "WEB_HAPROXY_CERT" ]; then
            _value=$(web_haproxy_cert)
        elif [ "$_k" = "WEB_CARRIERS" ]; then
            _value=$(web_carriers_saved)
        else
            _value="${!_k:-}"
        fi
        json_escape_fast "$_k"; _key_json="$_JSON_ESCAPE_OUT"
        json_escape_fast "$_v"; _valid_json="$_JSON_ESCAPE_OUT"
        json_escape_fast "$_d"; _desc_json="$_JSON_ESCAPE_OUT"
        json_escape_fast "$_value"
        printf '{"key":"%s","validator":"%s","desc":"%s","value":"%s"}' \
            "$_key_json" "$_valid_json" "$_desc_json" "$_JSON_ESCAPE_OUT"
    done
    printf ']\n'
}

# У цели frontend только наш nginx, раскладка следует из её порта.
_web_target_key_fixed() {
    case "$1" in WEB_FRONTEND|WEB_LAYOUT|WEB_PUBLIC_PORT|WEB_HAPROXY_CERT) return 0 ;; esac
    return 1
}

_web_find_settable() {
    local _k="$1" _e
    for _e in "${_WEB_SETTABLE[@]}"; do
        [ "${_e%%|*}" = "$_k" ] && { echo "$_e"; return 0; }
    done
    return 1
}

# Меняет только сохранённое значение. Конфиги перестраивает web enable.
# Frontend WEB одной командой: держатель MTProxyL (nginx, caddy, haproxy) или
# внешний HAProxy (external — сам держит TLS, external-nginx — перед нашим nginx).
web_set_frontend() {
    local _choice="${1:-}" _cert="${2:-}"
    if web_is_reanimator; then
        log_error "У цели frontend не выбирается: заглушку держит $(front_title) MTProxyL"
        return 1
    fi
    case "$_choice" in
        nginx|caddy|haproxy)
            web_frontend_has_haproxy && { web_set_param WEB_FRONTEND nginx || return 1; }
            if front_in_use; then
                front_switch "$_choice"
            else
                FRONT_SERVER="$_choice"
                save_settings
                log_success "Заглушку будет держать $(front_title)"
            fi
            ;;
        external|external-nginx)
            if mtdd_web_direct_requested 2>/dev/null; then
                log_error 'Перед подключением внешнего HAProxy выполните mtproxyl web direct off'
                return 1
            fi
            if ! front_is nginx; then
                if front_in_use; then front_switch nginx || return 1
                else FRONT_SERVER="nginx"; save_settings; fi
            fi
            if [ "$_choice" = "external-nginx" ]; then
                web_set_param WEB_FRONTEND haproxy-nginx || return 1
                log_info "HAProxy остаётся вашим: фрагмент — mtproxyl web haproxy-config"
                log_info "Сертификат выпускает и продлевает MTProxyL, PEM для HAProxy не нужен"
            else
                web_set_param WEB_FRONTEND haproxy || return 1
                [ -n "$_cert" ] && { web_set_param WEB_HAPROXY_CERT "$_cert" || return 1; }
                log_info "MTProxyL не меняет HAProxy. Фрагмент: mtproxyl web haproxy-config"
                [ "${SELFMASK_ENABLED:-false}" = "true" ] \
                    && log_warn "Перед включением внешнего HAProxy отключите Selfmask"
            fi
            ;;
        *)
            log_error "Использование: mtproxyl web frontend nginx|caddy|haproxy|external [PEM]|external-nginx"
            return 1
            ;;
    esac
}

web_set_param() {
    if mtdd_web_direct_requested 2>/dev/null; then
        case "${1:-}:${2:-}" in
            WEB_LAYOUT:shared|WEB_FRONTEND:nginx|WEB_PUBLIC_PORT:443) ;;
            WEB_LAYOUT:*|WEB_FRONTEND:*|WEB_PUBLIC_PORT:*)
                log_error 'Перед этой правкой выполните mtproxyl web direct off'
                return 1 ;;
        esac
    fi
    if web_is_mtdd && [[ "${1:-}" == web.* ]]; then mtdd_expert_set "$@"; return; fi
    if web_is_mtdd; then
        case "${1:-}:${2:-}" in
            WEB_CARRIER:https|WEB_CARRIER:websocket|WEB_SECRET_MODE:dd|WEB_CARRIERS:*|WEB_DEBUG:false|WEB_DEBUG_SIDEBAND:false) ;;
            WEB_CARRIER:*|WEB_SECRET_MODE:*|WEB_DEBUG:true|WEB_DEBUG_SIDEBAND:true)
                log_error "mtdd поддерживает carrier https/websocket и секрет dd; диагностику bridge задаёт движок"; return 1 ;;
        esac
        if [ "${1:-}" = WEB_LISTEN_ADDR ] && [ "${2:-}" != 127.0.0.1 ]; then
            log_error "WEB listener mtdd должен быть на loopback"; return 1
        fi
    fi
    case "$1" in
        WEB_MTDD_RTC)
            web_is_mtdd && { [ "${2:-}" = off ] || mtdd_supports webrtc; } || {
                log_error "Для WebRTC нужен mtdd с поддержкой этого транспорта"; return 1; } ;;
        WEB_MTDD_HTTP2) web_is_mtdd && mtdd_supports http2 || return 1 ;;
    esac
    local _key="$1" _val="$2" _entry
    if [ -z "$_key" ]; then
        log_error "Использование: mtproxyl web set <ключ> <значение>"
        return 1
    fi
    if web_is_reanimator && _web_target_key_fixed "$_key"; then
        log_error "${_key} у цели не настраивается: frontend — $(front_title) MTProxyL, раскладка следует из порта цели"
        return 1
    fi
    if ! _entry=$(_web_find_settable "$_key"); then
        log_error "Параметр '${_key}' недоступен для изменения"
        log_info "Список: mtproxyl web settable"
        return 1
    fi
    local _rest="${_entry#*|}"
    local _validator="${_rest%%|*}"

    local _err
    if ! _err=$(_expert_validate "$_validator" "$_val" 2>&1); then
        log_error "Недопустимое значение для ${_key}: ${_err}"
        return 1
    fi

    if [ "$_key" = "WEB_DECOY_SOURCE" ]; then
        SELFMASK_SITE_SOURCE="$_val"
        touch "$WEB_SITE_REDEPLOY_MARKER"
    elif [ "$_key" = "WEB_CARRIERS" ]; then
        [ "$_val" = "none" ] && _val=""
        WEB_CARRIERS="$_val"
        # Экспертный web.carriers перекрыл бы эту настройку — источник один.
        if web_is_mtdd; then
            local tcp="${_val#webrtc,}"
            [ -z "$tcp" ] || WEB_CARRIER="${tcp%%,*}"
        else
            delete_expert_override web carriers 2>/dev/null || true
        fi
    elif [ "$_key" = WEB_MTDD_RTC ]; then
        WEB_MTDD_RTC="$_val"
        if [[ "$_val" == *@* ]] && [[ "${WEB_CARRIERS:-}" != *webrtc* ]]; then
            WEB_CARRIERS=websocket,https,webrtc
            WEB_CARRIER=websocket
        elif [ "$_val" = off ]; then
            WEB_CARRIERS=$(tr ',' '\n' <<< "${WEB_CARRIERS:-}" | awk '$0!="webrtc" && NF' | paste -sd, -)
        fi
    elif [ "$_key" = WEB_HOSTS ]; then
        _val=$(printf '%s' "${_val,,}" | tr -d '[:space:]')
        WEB_HOSTS="$_val"
    else
        if [ "$_key" = WEB_CARRIER ] && web_is_mtdd; then WEB_CARRIERS="$_val"; fi
        printf -v "$_key" '%s' "$_val"
    fi
    save_settings
    log_success "${_key} = ${_val}"
    if [ "$_key" = "WEB_BASE_PATH" ]; then
        web_engine_supports_path \
            || log_warn "Движок $(web_engine_version) не знает base_path — WEB останется в корне до обновления до ${WEB_PATH_MIN_ENGINE_VERSION}"
        log_warn "Ссылки tg://webproxy изменятся: после применения раздайте новые (mtproxyl web links)"
    fi
    if [ "$_key" = "WEB_CARRIERS" ] && [ -n "$_val" ] && ! web_engine_supports_carriers; then
        log_warn "Движок $(web_engine_version) не поддерживает список носителей, пока работает только ${WEB_CARRIER:-websocket}"
    fi
    if [ "$_key" = "WEB_DEBUG_SIDEBAND" ] && [ "$_val" = "true" ] && [ "${WEB_DEBUG:-false}" != "true" ]; then
        log_info "Отчёты заработают вместе с диагностикой: mtproxyl web set WEB_DEBUG true"
    fi
    web_is_enabled && log_info "Примените заново: mtproxyl web enable"
    return 0
}

# Короткая строка для шапки главного меню.
web_status_line() {
    if _web_target_foreign_shown; then
        echo -e "${GREEN}у цели${NC} ($(web_target_host 2>/dev/null), настроил её хозяин)"
    elif web_is_enabled; then
        echo -e "${GREEN}включён${NC} ($(web_domain 2>/dev/null), $(proxy_transport_mode_title))"
    else
        echo -e "${DIM}выключен${NC}"
    fi
}

# ── Реаниматор: WEB в чужом конфиге ───────────────────────────
# Конфигом владеет пользователь, поэтому мы ничего не настраиваем — только
# читаем, что он поднял, и помогаем достать ссылку.

web_target_enabled() {
    local _f="${DETECTED_CONFIG_PATH:-}"
    [ -f "$_f" ] || return 1
    if _target_is_mtdd; then
        jq -e 'if has("modes") then (.modes | index("web") != null) else .web.enabled == true end' "$_f" >/dev/null
        return
    fi
    [ "$(_toml_get_string_in_section "web" "enabled" "$_f" 2>/dev/null)" = "true" ]
}

# Первый vhost: host лежит в [[web.vhosts]], до вложенных таблиц decoy/profiles.
web_target_hosts() {
    if web_is_mtdd; then jq -r '(.web.hosts // [.tls_domain])[]' "$DETECTED_CONFIG_PATH"; return; fi
    local _f="${DETECTED_CONFIG_PATH:-}"
    [ -f "$_f" ] || return 1
    awk '
        { sub(/\r$/, "") }
        /^[[:space:]]*\[\[web\.vhosts\]\][[:space:]]*(#.*)?$/ { if (seen++) exit; inv=1; next }
        /^[[:space:]]*\[/ { if (inv) inv=0 }
        inv && /^[[:space:]]*hosts?[[:space:]]*=/ { reading=1 }
        inv && reading {
            line=$0; sub(/^[^=]*=[[:space:]]*/, "", line)
            sub(/[[:space:]]*#.*/, "", line)
            while (match(line, /["\047][A-Za-z0-9.*_-]+["\047]/)) {
                print tolower(substr(line, RSTART+1, RLENGTH-2))
                line=substr(line,RSTART+RLENGTH)
            }
            if (line ~ /\]/ || $0 ~ /^[[:space:]]*host[[:space:]]*=/) exit
        }' "$_f"
}

web_target_host() { web_target_hosts | awk 'index($0,"*")==0 {print; exit}'; }

# Транспорт carrier / carriers из секции [web] чужого конфига.
web_target_carrier() {
    local _f="${DETECTED_CONFIG_PATH:-}"
    [ -f "$_f" ] || return 0
    if web_is_mtdd; then
        jq -r '.web.carrier // "websocket"' "$_f" 2>/dev/null
        return
    fi
    awk '
        { sub(/\r$/, "") }
        /^[[:space:]]*\[web\][[:space:]]*(#.*)?$/ { inw=1; next }
        /^[[:space:]]*\[/ { if (inw) exit; next }
        inw && /^[[:space:]]*carriers[[:space:]]*=/ {
            line=$0; sub(/^[^=]*=[[:space:]]*/, "", line); sub(/[[:space:]]*#.*$/, "", line)
            n=0; delete arr
            while (match(line, /["\047][A-Za-z0-9_-]+["\047]/)) {
                arr[++n]=tolower(substr(line, RSTART+1, RLENGTH-2))
                line=substr(line, RSTART+RLENGTH)
            }
            next
        }
        inw && /^[[:space:]]*carrier[[:space:]]*=/ {
            line=$0; sub(/^[^=]*=[[:space:]]*/, "", line); sub(/[[:space:]]*#.*$/, "", line)
            gsub(/^["\047]|["\047][[:space:]]*$/, "", line)
            if (line != "") carrier=tolower(line)
        }
        END {
            if (n > 0) {
                out=""
                for (i=1; i<=n; i++) {
                    if (carrier != "" && arr[i] == carrier) continue
                    out = (out == "" ? arr[i] : out " → " arr[i])
                }
                if (carrier != "") out = (out == "" ? carrier : out " → " carrier)
                print out
            } else if (carrier != "") {
                print carrier
            }
        }' "$_f"
}

# Пары «пользователь|secret_mode» из [[web.vhosts.profiles]].
web_target_profiles() {
    local _f="${DETECTED_CONFIG_PATH:-}"
    [ -f "$_f" ] || return 1
    awk '
        { sub(/\r$/, "") }
        /^[[:space:]]*\[\[web\.vhosts\.profiles\]\][[:space:]]*(#.*)?$/ {
            if (u != "") print u "|" (m == "" ? "dd" : m)
            inp=1; u=""; m=""; next
        }
        /^[[:space:]]*\[/ { if (inp) { if (u != "") print u "|" (m == "" ? "dd" : m); inp=0; u=""; m="" } }
        inp {
            line=$0; sub(/^[[:space:]]+/, "", line); sub(/[[:space:]]*#.*$/, "", line)
            if (line ~ /^user[[:space:]]*=/)        { sub(/^[^=]*=[[:space:]]*/, "", line); gsub(/^["\047]|["\047][[:space:]]*$/, "", line); u=line }
            if (line ~ /^secret_mode[[:space:]]*=/) { sub(/^[^=]*=[[:space:]]*/, "", line); gsub(/^["\047]|["\047][[:space:]]*$/, "", line); m=line }
        }
        END { if (u != "") print u "|" (m == "" ? "dd" : m) }' "$_f"
}

# Движок не заводит профиль WEB вместе с пользователем — ни через конфиг, ни
# через /v1/users. Без профиля у нового пользователя не будет WEB-ссылки, а
# профиль без пользователя делает конфиг невалидным: держим их в паре.

# secret_mode берём у уже заведённых профилей, чтобы не смешивать представления.
# base_path первого vhost цели: ссылка под путём кодируется иначе.
web_target_base_path() {
    if web_is_mtdd; then jq -r '.web.base_path // empty' "$DETECTED_CONFIG_PATH"; return; fi
    local _f="${DETECTED_CONFIG_PATH:-}"
    [ -f "$_f" ] || return 0
    awk '
        { sub(/\r$/, "") }
        /^[[:space:]]*\[\[web\.vhosts\]\][[:space:]]*(#.*)?$/ { n++; inv=(n==1); next }
        /^[[:space:]]*\[/ { inv=0 }
        inv && /^[[:space:]]*base_path[[:space:]]*=/ {
            line=$0; sub(/^[^=]*=[[:space:]]*/, "", line); sub(/[[:space:]]*#.*$/, "", line)
            gsub(/^["\047]|["\047][[:space:]]*$/, "", line); print line; exit
        }' "$_f"
}

_web_target_secret_mode() {
    local _u _m
    while IFS='|' read -r _u _m; do
        [ -n "$_m" ] && { printf '%s' "$_m"; return 0; }
    done <<< "$(web_target_profiles 2>/dev/null)"
    printf 'dd'
}

web_target_has_profile() {
    local _label="$1" _u _m
    while IFS='|' read -r _u _m; do
        [ "$_u" = "$_label" ] && return 0
    done <<< "$(web_target_profiles 2>/dev/null)"
    return 1
}

# Блок дописывается в конец файла: массив таблиц привязывается к последнему
# объявленному [[web.vhosts]], где бы он ни стоял выше.
web_target_add_profile() {
    local _label="$1" _f="${DETECTED_CONFIG_PATH:-}"
    web_target_enabled || return 0
    [ -n "$_label" ] && [ -f "$_f" ] || return 0
    web_target_has_profile "$_label" && return 0

    printf '\n[[web.vhosts.profiles]]\nuser = "%s"\nsecret_mode = "%s"\n' \
        "$_label" "$(_web_target_secret_mode)" >> "$_f" || {
        log_warn "Не удалось добавить WEB-профиль для '${_label}' — ссылки WEB у него не будет"
        return 1
    }
    log_success "WEB-профиль для '${_label}' добавлен в конфиг цели"

    # max_profiles применяется только перезапуском, и заниженный лимит роняет
    # движок на старте — сказать об этом надо здесь, а не в логах падения.
    local _n _lim
    _n=$(web_target_profiles 2>/dev/null | grep -c .)
    _lim=$(_web_target_max_profiles)
    [ -n "$_lim" ] || _lim=32
    if [ "${_n:-0}" -gt "${_lim:-32}" ] && web_target_managed; then
        # Блок наш — лимит поднимаем сами, но применится он только перезапуском.
        _web_target_write >/dev/null 2>&1 \
            && log_info "Лимит профилей WEB поднят — цель примет его после перезапуска: mtproxyl restart"
    elif [ "${_n:-0}" -gt "${_lim:-32}" ]; then
        log_warn "Профилей WEB ${_n}, а web.limits.max_profiles = ${_lim} — цель не стартует"
        log_info "Поднимите лимит в её конфиге: [web.limits] max_profiles = $(( ((_n + 31) / 32) * 32 ))"
    fi
}

# Профиль, ссылающийся на удалённого пользователя, движок конфигом не примет.
web_target_remove_profile() {
    local _label="$1" _f="${DETECTED_CONFIG_PATH:-}"
    [ -n "$_label" ] && [ -f "$_f" ] || return 0
    web_target_has_profile "$_label" || return 0

    local _tmp; _tmp=$(_mktemp "$(dirname "$_f")") || return 1
    awk -v u="$_label" '
        /^[[:space:]]*\[\[web\.vhosts\.profiles\]\][[:space:]]*$/ {
            if (n > 0 && !drop) for (i = 1; i <= n; i++) print buf[i]
            n = 1; buf[1] = $0; inp = 1; drop = 0; next
        }
        /^[[:space:]]*\[/ {
            if (inp) { if (!drop) for (i = 1; i <= n; i++) print buf[i]; inp = 0; n = 0 }
            print; next
        }
        inp {
            n++; buf[n] = $0
            line = $0; sub(/^[[:space:]]+/, "", line)
            if (line ~ /^user[[:space:]]*=/) {
                sub(/^[^=]*=[[:space:]]*/, "", line); gsub(/"/, "", line)
                if (line == u) drop = 1
            }
            next
        }
        { print }
        END { if (inp && !drop) for (i = 1; i <= n; i++) print buf[i] }
    ' "$_f" > "$_tmp" || { rm -f "$_tmp"; return 1; }

    cat "$_tmp" > "$_f" && rm -f "$_tmp" \
        && log_success "WEB-профиль '${_label}' убран из конфига цели"
}

# Переименование пользователя должно сохранить его secret_mode. Обычный sync
# удалил бы старый профиль и создал новый с режимом первого попавшегося
# пользователя, что меняет WEB-ссылку без предупреждения.
web_target_rename_profile() {
    local _from="$1" _to="$2" _f="${DETECTED_CONFIG_PATH:-}"
    [ -n "$_from" ] && [ -n "$_to" ] && [ -f "$_f" ] || return 0
    web_target_enabled || return 0
    web_target_has_profile "$_from" || return 0
    # Чужой конфиг уже мог содержать осиротевший профиль нового имени. В этом
    # случае оставляем его и только снимаем старый, не создавая дубль.
    if web_target_has_profile "$_to"; then
        web_target_remove_profile "$_from"
        return $?
    fi

    local _tmp; _tmp=$(_mktemp "$(dirname "$_f")") || return 1
    awk -v old="$_from" -v new="$_to" '
        /^[[:space:]]*\[\[web\.vhosts\.profiles\]\][[:space:]]*$/ { inp = 1; print; next }
        /^[[:space:]]*\[/ { inp = 0; print; next }
        inp && /^[[:space:]]*user[[:space:]]*=/ {
            line = $0
            eq = index(line, "=")
            rhs = substr(line, eq + 1)
            trimmed = rhs; sub(/^[[:space:]]+/, "", trimmed)
            lead = substr(rhs, 1, length(rhs) - length(trimmed))
            quote = substr(trimmed, 1, 1)
            if (quote == "\"" || quote == "\047") {
                rest = substr(trimmed, 2)
                end = index(rest, quote)
                if (end > 0 && substr(rest, 1, end - 1) == old) {
                    tail = substr(rest, end + 1)
                    print substr(line, 1, eq) lead quote new quote tail
                    next
                }
            }
        }
        { print }
    ' "$_f" > "$_tmp" || { rm -f "$_tmp"; return 1; }
    [ -s "$_tmp" ] || { rm -f "$_tmp"; return 1; }
    cat "$_tmp" > "$_f" || { rm -f "$_tmp"; return 1; }
    rm -f "$_tmp"
    log_success "WEB-профиль переименован: '${_from}' → '${_to}'"
}

# Приводит профили в соответствие со списком пользователей цели. Нужно, когда
# пользователя завели мимо нас — например панель в реаниматоре создаёт его
# через /v1/users движка, а тот профиль WEB не заводит.
web_target_sync_profiles() {
    web_is_mtdd && return 0
    web_target_enabled 2>/dev/null || { log_info "У цели WEB Proxy не включён — синхронизировать нечего"; return 0; }
    local _f="${DETECTED_CONFIG_PATH:-}"
    [ -f "$_f" ] || { log_error "Конфиг цели не найден"; return 1; }
    web_target_heal_tables || true
    backup_target_config "web-profiles" "true" || true

    local _added=0 _removed=0 _st _lb _u _m
    local _users=" "
    while IFS='|' read -r _st _lb _; do
        [ -n "$_lb" ] && [ "$_st" = "on" ] || continue
        _users+="${_lb} "
    done < <(_target_section_pairs "access.users" 2>/dev/null)

    while IFS='|' read -r _u _m; do
        [ -n "$_u" ] || continue
        case "$_users" in
            *" ${_u} "*) ;;
            *) web_target_remove_profile "$_u" >/dev/null 2>&1 && _removed=$((_removed + 1)) ;;
        esac
    done <<< "$(web_target_profiles 2>/dev/null)"

    for _lb in $_users; do
        web_target_has_profile "$_lb" && continue
        web_target_add_profile "$_lb" >/dev/null 2>&1 && _added=$((_added + 1))
    done

    log_success "Профили WEB у цели: добавлено ${_added}, снято ${_removed}"
}

# Ссылка для пользователя цели, если он заведён профилем WEB.
web_target_link() {
    local _label="$1" _host _u _m _raw
    web_target_enabled || return 1
    _host="${2:-$(web_target_host)}"
    [ -n "$_host" ] || return 1
    while IFS='|' read -r _u _m; do
        [ "$_u" = "$_label" ] || continue
        _raw=$(_target_user_secret "$_label" 2>/dev/null)
        [ -n "$_raw" ] || return 1
        web_format_link "$_host" "$(web_target_base_path)" "$_m" "$_raw"
        return $?
    done <<< "$(web_target_profiles)"
    return 1
}

# ── Реаниматор: WEB, который поднимает MTProxyL ───────────────
# Всё наше в конфиге цели лежит одним блоком между метками: включение пишет
# его заново, выключение снимает целиком. Профили, дописанные потом вместе с
# пользователями, живут вне блока и снимаются отдельно.

WEB_TARGET_BEGIN="# >>> mtproxyl-web: блок ведёт MTProxyL, ручные правки в нём пропадут"
WEB_TARGET_END="# <<< mtproxyl-web"

web_target_managed() { web_is_reanimator && [ "${WEB_TARGET_ENABLED:-false}" = "true" ]; }

# Публичный порт цели. На время WEB он сохранён: в shared сама цель уходит
# на приватный порт.
web_target_public_port() {
    if [ "${WEB_TARGET_ENABLED:-false}" = "true" ] && [ -n "${WEB_TARGET_PORT:-}" ]; then
        echo "$WEB_TARGET_PORT"
    else
        echo "${DETECTED_PORT:-${PROXY_PORT:-443}}"
    fi
}

_web_target_has_block() {
    if web_is_mtdd; then [ -f "$(mtdd_web_target_snapshot_path)" ]; return; fi
    [ -f "${DETECTED_CONFIG_PATH:-}" ] && grep -qF "$WEB_TARGET_BEGIN" "$DETECTED_CONFIG_PATH"
}

# Конфиг цели без нашего блока.
_web_target_outside_block() {
    [ -f "${DETECTED_CONFIG_PATH:-}" ] || return 0
    awk -v b="$WEB_TARGET_BEGIN" -v e="$WEB_TARGET_END" '
        index($0, b) == 1 { skip = 1; next }
        skip { if (index($0, e) == 1) skip = 0; next }
        { print }' "$DETECTED_CONFIG_PATH"
}

# WEB, который завёл хозяин цели: таблицы [web…] вне нашего блока. Профили
# пользователей при нашем WEB тоже лежат снаружи — их не считаем.
web_target_foreign_web() {
    if web_is_mtdd; then web_target_enabled && ! _web_target_has_block; return; fi
    _web_target_outside_block | awk '
        { t = $0; sub(/^[[:space:]]+/, "", t); sub(/[[:space:]]*#.*$/, "", t) }
        t ~ /^\[\[web\.vhosts\.profiles\]\]$/ { next }
        t ~ /^\[web\.(limits|timeouts)\]$/ { next }
        t ~ /^\[+web[].]/ { found = 1 }
        END { exit !found }'
}

_web_target_own_listeners() {
    _web_target_outside_block | grep -Eq '^[[:space:]]*\[\[server\.listeners\]\]'
}

# Значение ключа секции как есть — с кавычками и скобками массива.
_web_target_raw_get() {
    local _key="$1" _sect="$2"
    _web_target_outside_block | awk -v s="[${_sect}]" -v k="$_key" '
        { t = $0; sub(/^[[:space:]]+/, "", t) }
        t ~ /^\[/ { h = t; sub(/[[:space:]]*#.*$/, "", h); sub(/[[:space:]]+$/, "", h); ins = (h == s); next }
        ins && t ~ "^" k "[[:space:]]*=" {
            v = t; sub(/^[^=]*=[[:space:]]*/, "", v); sub(/[[:space:]]+#[^"\047]*$/, "", v)
            sub(/[[:space:]]+$/, "", v); print v; exit
        }'
}

_web_target_has_section() {
    _web_target_outside_block | awk -v s="[$1]" '
        { t = $0; sub(/^[[:space:]]+/, "", t); sub(/[[:space:]]*#.*$/, "", t); sub(/[[:space:]]+$/, "", t) }
        t == s { f = 1 } END { exit !f }'
}

# ── Лимиты и таймауты WEB у цели ──────────────────────────────
# Свои оверрайды цели — отдельно от expert.conf своего движка: при смене
# режима они не должны попасть в чужой конфиг.
WEB_TARGET_TUNING_SECTIONS="web.limits web.timeouts web.retry_jitter web.limits.wildcard"

# Файлы, подключённые к конфигу цели через include = "…" (путь от его каталога).
_web_target_includes() {
    local _dir _p
    _dir=$(dirname "${DETECTED_CONFIG_PATH:-.}")
    _web_target_outside_block | sed -n 's/^[[:space:]]*include[[:space:]]*=[[:space:]]*["'"'"']\([^"'"'"']*\)["'"'"'].*/\1/p' |
    while IFS= read -r _p; do
        [ "${_p#/}" = "$_p" ] && _p="${_dir}/${_p}"
        [ -f "$_p" ] && printf '%s\n' "$_p"
    done
}

# Где у цели вне нашего блока объявлена таблица: сам конфиг или include.
# Вторая такая же таблица в нашем блоке — «duplicate key», цель не стартует.
_web_target_table_file() {
    local _s="$1" _f
    _web_target_has_section "$_s" && { printf '%s\n' "$DETECTED_CONFIG_PATH"; return 0; }
    while IFS= read -r _f; do
        [ -n "$_f" ] || continue
        awk -v s="[$_s]" '
            { t = $0; sub(/^[[:space:]]+/, "", t); sub(/[[:space:]]*#.*$/, "", t); sub(/[[:space:]]+$/, "", t) }
            t == s { f = 1 } END { exit !f }' "$_f" && { printf '%s\n' "$_f"; return 0; }
    done < <(_web_target_includes)
    return 1
}

# Ключи секции для цели: «auto|max_profiles|N», если лимит надо поднять под
# число профилей, и «set|ключ|значение» — оверрайды эксперта.
_web_target_tuning_lines() {
    local _s="$1" _lim
    local EXPERT_OVERRIDES_FILE="$EXPERT_TARGET_OVERRIDES_FILE"
    if [ "$_s" = "web.limits" ] && [ -z "$(get_expert_override_value web.limits max_profiles)" ]; then
        _lim=$(web_profiles_limit)
        [ "${_lim:-32}" -gt "$WEB_PROFILES_STEP" ] && printf 'auto|max_profiles|%s\n' "$_lim"
    fi
    [ -f "$EXPERT_OVERRIDES_FILE" ] || return 0
    awk -F'|' -v s="$_s" '$1 == s && $2 != "" { print "set|" $2 "|" $3 }' "$EXPERT_OVERRIDES_FILE"
}

# Таблицы, которых у цели нет, — внутрь нашего блока.
_web_target_tuning_toml() {
    local _s _src _k _v _hdr _value
    for _s in $WEB_TARGET_TUNING_SECTIONS; do
        _web_target_table_file "$_s" >/dev/null && continue
        _hdr=""
        while IFS='|' read -r _src _k _v; do
            [ -n "$_k" ] || continue
            _expert_supported "$_s" "$_k" || continue
            [ -n "$_hdr" ] || { _hdr=1; printf '\n[%s]\n' "$_s"; }
            _value=$(_expert_toml_value "$_s" "$_k" "$_v") || return 1
            printf '%s = %s\n' "$_k" "$_value"
        done < <(_web_target_tuning_lines "$_s")
    done
}

# Таблицу хозяина (в конфиге или include) не дублируем, а дописываем в неё.
# Его max_profiles не понижаем: поднимаем, только если профилей больше.
_web_target_merge_tuning() {
    local _s _f _src _k _v _cur _value
    for _s in $WEB_TARGET_TUNING_SECTIONS; do
        _f=$(_web_target_table_file "$_s") || continue
        while IFS='|' read -r _src _k _v; do
            [ -n "$_k" ] || continue
            _expert_supported "$_s" "$_k" || continue
            if [ "$_src" = "auto" ]; then
                _cur=$(_toml_get_string_in_section "$_s" "$_k" "$_f" 2>/dev/null)
                [[ "$_cur" =~ ^[0-9]+$ ]] && [ "$_cur" -ge "$_v" ] && continue
            fi
            _value=$(_expert_toml_value "$_s" "$_k" "$_v") || return 1
            _toml_safe_set "$_k" "$_value" "$_s" "$_f" || {
                log_error "Не удалось записать ${_k} в [${_s}] (${_f})"
                return 1
            }
        done < <(_web_target_tuning_lines "$_s")
    done
}

# ── Проверка лимитов WEB по формуле движка (telemt 3.5.13+) ───
# Движок отвергает конфиг, если резервы не помещаются в memory_envelope_bytes
# или лимит владельца больше общего, — а узнаётся это только перезапуском.
WEB_LIMITS_DEFAULTS="pending_bytes_global=536870912 max_body_bytes_global=67108864 \
max_static_bytes=67108864 debug_records_capacity=65536 debug_bytes_global=67108864 \
max_carrier_learning_entries=4096 max_profiles=32 max_streams_per_session=128 \
max_tombstones_per_session=4096 max_sessions_global=128 max_http_connections=1024 \
max_header_bytes=16384 max_http_overload_connections=64 memory_envelope_bytes=1342177280 \
max_body_readers=32 max_body_bytes=2097152 pending_bytes_per_session=33554432 \
pending_bytes_per_lane=8388608 max_sessions_per_ip=16 max_streams_global=4096 \
max_stream_handshakes=256 max_bootstraps_per_ip=64 max_bootstraps_global=512 \
max_http_handlers=512 max_static_file_bytes=8388608 wildcard_enabled=0 \
wildcard_max_rules=32 wildcard_max_profiles_per_request=256 wildcard_cache_bytes=8388608"

# Вход — строки «ключ=значение» (позднее перекрывает раннее), выход — проблемы.
web_limits_problems() {
    awk -F= -v defs="$WEB_LIMITS_DEFAULTS" '
        function m(x) { return int((x + 1048575) / 1048576) }
        function le(a, b) { if (v[a] > v[b]) printf "%s (%s) больше %s (%s)\n", a, v[a], b, v[b] }
        BEGIN { n = split(defs, d, " "); for (i = 1; i <= n; i++) { split(d[i], kv, "="); v[kv[1]] = kv[2] + 0 } }
        { gsub(/[[:space:]_]/, "", $2) } $1 != "" && $2 ~ /^[0-9]+$/ { v[$1] = $2 + 0 }
        END {
            lane = (v["max_streams_per_session"] + v["max_tombstones_per_session"] + 1) * v["max_sessions_global"] * 1024
            ring = v["debug_records_capacity"] * 8
            res = v["pending_bytes_global"] + v["max_body_bytes_global"] + v["max_static_bytes"] \
                + ring + 2 * 8388608 + v["debug_bytes_global"] + 2 * ring + 2 * 4194304 \
                + v["max_carrier_learning_entries"] * 512 + v["max_profiles"] * 64 + lane \
                + v["max_http_connections"] * v["max_header_bytes"] + v["max_http_overload_connections"] * 4096
            if (v["wildcard_enabled"])
                res += v["wildcard_max_profiles_per_request"] * 32 * v["max_http_handlers"] \
                    + 1024 * v["max_http_handlers"] + v["wildcard_cache_bytes"] \
                    + v["wildcard_max_rules"] * 1024 + v["max_profiles"] * 1024 \
                    + (v["max_bootstraps_global"] + v["max_sessions_global"]) * 1024
            if (res > v["memory_envelope_bytes"])
                printf "резервы WEB %d МиБ не помещаются в memory_envelope_bytes %d МиБ (состояние потоков %d МиБ = (max_streams_per_session + max_tombstones_per_session + 1) × max_sessions_global × 1 КиБ) — поднимите memory_envelope_bytes до %d или уменьшите лимиты\n", \
                    m(res), m(v["memory_envelope_bytes"]), m(lane), m(res) * 1048576
            if (v["memory_envelope_bytes"] > 4294967296) print "memory_envelope_bytes больше 4 ГиБ"
            if (v["max_body_readers"] * v["max_body_bytes"] > v["max_body_bytes_global"])
                printf "max_body_readers × max_body_bytes (%d МиБ) больше max_body_bytes_global (%d МиБ)\n", \
                    m(v["max_body_readers"] * v["max_body_bytes"]), m(v["max_body_bytes_global"])
            le("pending_bytes_per_session", "pending_bytes_global")
            le("pending_bytes_per_lane", "pending_bytes_per_session")
            le("max_sessions_per_ip", "max_sessions_global")
            le("max_streams_per_session", "max_streams_global")
            le("max_stream_handshakes", "max_streams_global")
            le("max_bootstraps_per_ip", "max_bootstraps_global")
            le("max_http_handlers", "max_http_connections")
            le("max_body_readers", "max_http_handlers")
            le("max_static_file_bytes", "max_static_bytes")
        }'
}

# Числовые ключи таблицы из файла — «ключ=значение».
_toml_section_numbers() {
    awk -v s="[$1]" '
        { t = $0; sub(/^[[:space:]]+/, "", t); h = t; sub(/[[:space:]]*#.*$/, "", h); sub(/[[:space:]]+$/, "", h) }
        h ~ /^\[/ { ins = (h == s); next }
        ins && t ~ /^[A-Za-z0-9_]+[[:space:]]*=[[:space:]]*[0-9_]+[[:space:]]*(#.*)?$/ {
            k = t; sub(/[[:space:]]*=.*/, "", k); val = t; sub(/^[^=]*=[[:space:]]*/, "", val)
            sub(/[[:space:]]*#.*$/, "", val); gsub(/_/, "", val); print k "=" val
        }' "$2" 2>/dev/null
}

# Действующие web.limits: наш max_profiles, значения хозяина цели, оверрайды.
_web_limits_effective() {
    local _f
    if web_is_reanimator; then
        local EXPERT_OVERRIDES_FILE="$EXPERT_TARGET_OVERRIDES_FILE"
    fi
    [ -n "$(get_expert_override_value web.limits max_profiles)" ] || echo "max_profiles=$(web_profiles_limit 2>/dev/null || echo 32)"
    if web_is_reanimator; then
        _f=$(_web_target_table_file web.limits 2>/dev/null) && _toml_section_numbers web.limits "$_f"
    fi
    awk -F'|' '$1 == "web.limits" && $2 != "" { print $2 "=" $3 }' "$EXPERT_OVERRIDES_FILE" 2>/dev/null
    if [ "$(get_expert_override_value web allow_wildcard_hosts)" = true ]; then
        echo 'wildcard_enabled=1'
        awk -F'|' '$1 == "web.limits.wildcard" && ($2 == "max_rules" || $2 == "max_profiles_per_request" || $2 == "cache_bytes") {print "wildcard_" $2 "=" $3}' "$EXPERT_OVERRIDES_FILE" 2>/dev/null
    fi
}

# Проблемы лимитов WEB, если кто-то их задавал и движок считает по этой формуле.
web_limits_check() {
    local _eff _ver
    _eff=$(_web_limits_effective)
    grep -qv '^max_profiles=' <<< "$_eff" || return 0
    _ver=$(web_engine_version 2>/dev/null)
    [[ "$_ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]] && ! _version_ge "${BASH_REMATCH[0]}" 3.5.13 && return 0
    web_limits_problems <<< "$_eff"
}

# Хозяин мог завести свою [web.limits]/[web.timeouts] уже после включения
# WEB: таблица тогда и у него, и в нашем блоке — цель не поднимется с
# «duplicate key». Пересборка блока переносит наши ключи в его таблицу.
web_target_dup_tables() {
    local _s _blk
    _web_target_has_block || return 0
    _blk=$(awk -v b="$WEB_TARGET_BEGIN" -v e="$WEB_TARGET_END" '
        index($0, b) == 1 { f = 1; next } index($0, e) == 1 { f = 0 }
        f { t = $0; gsub(/^[[:space:]]+|[[:space:]]*(#.*)?$/, "", t); print t }' "$DETECTED_CONFIG_PATH")
    for _s in $WEB_TARGET_TUNING_SECTIONS; do
        grep -qxF "[$_s]" <<< "$_blk" && _web_target_table_file "$_s" >/dev/null && echo "$_s"
    done
    return 0
}

web_target_heal_tables() {
    web_target_managed || return 0
    local _d; _d=$(web_target_dup_tables)
    [ -n "$_d" ] || return 0
    _web_target_write || { log_error "В конфиге цели две таблицы ${_d//$'\n'/, } — пересобрать блок WEB не удалось"; return 1; }
    log_warn "В конфиге цели была вторая таблица ${_d//$'\n'/, } — наши ключи перенесены в таблицу хозяина"
}

# max_profiles цели: из таблицы хозяина или include, иначе из нашего блока.
_web_target_max_profiles() {
    local _f
    _f=$(_web_target_table_file web.limits) || _f="${DETECTED_CONFIG_PATH:-}"
    _toml_get_string_in_section "web.limits" "max_profiles" "$_f" 2>/dev/null
}

# Включённые пользователи цели с уникальным секретом — по профилю на каждого.
_web_target_users() {
    local _st _lb _v _seen=" "
    while IFS='|' read -r _st _lb _v; do
        [ "$_st" = "on" ] && [ -n "$_lb" ] || continue
        _v="${_v//\"/}"; _v="${_v//\'/}"
        case "$_seen" in *" ${_v} "*) continue ;; esac
        _seen+="${_v} "
        printf '%s\n' "$_lb"
    done < <(_target_section_pairs "access.users" 2>/dev/null)
}

# Почему MTProxyL не может поднять WEB у этой цели. Пусто — может.
web_target_problems() {
    if web_is_mtdd; then
        [ -f "${DETECTED_CONFIG_PATH:-}" ] || echo 'Конфиг mtdd не найден'
        web_target_foreign_web && echo 'WEB цели настроен её владельцем'
        return 0
    fi
    local _p=""
    case "${DETECTED_MODE:-unknown}" in
        mtproxymax) _p+="цель ведёт mtproxymax — WEB включают в нём самом"$'\n' ;;
        local|config_only|manual|docker) ;;
        *) _p+="цель не обнаружена: mtproxyl detect"$'\n' ;;
    esac
    [ -f "${DETECTED_CONFIG_PATH:-}" ] || { _p+="конфиг цели не найден"$'\n'; printf '%s' "$_p"; return 0; }
    if [ "${DETECTED_NETWORK_MODE:-host}" = "bridge" ]; then
        _p+="цель в Docker без сети хоста — до её приватного порта WEB nginx не достучится; нужен network_mode: host"$'\n'
    elif [ "${DETECTED_MODE:-}" = "docker" ] && [ "${WEB_DECOY_MODE:-empty}" != "http_upstream" ]; then
        _p+="цель в Docker не видит каталоги этого сервера — выберите заглушку HTTP-origin: mtproxyl web set WEB_DECOY_MODE http_upstream"$'\n'
    fi
    web_target_foreign_web && _p+="WEB в конфиге цели уже настроил её хозяин — MTProxyL его только показывает"$'\n'
    if ! web_layout_is_split; then
        _web_target_own_listeners \
            && _p+="у цели свои [[server.listeners]] — перенести её с :443 автоматически нельзя; переведите цель на другой порт или настройте WEB вручную"$'\n'
        [ "$(_web_target_raw_get proxy_protocol server)" = "true" ] \
            && _p+="цель уже принимает PROXY protocol, значит :443 держит другой frontend — WEB настраивайте в нём"$'\n'
    fi
    printf '%s' "$_p"
}

# Listener'ы цели. Явный список отменяет порт из [server], поэтому при
# переходе на него обычный MTProto перечисляем сами.
_web_target_listeners_toml() {
    if ! web_layout_is_split; then
        cat << TOML

[[server.listeners]]
ip = "${WEB_LISTEN_ADDR:-127.0.0.1}"
port = ${WEB_MTPROXY_PORT:-15443}
transport = "mtproxy"
proxy_protocol = true
TOML
    elif ! _web_target_own_listeners; then
        local _v4 _v6 _pp
        _v4=$(_web_target_raw_get listen_addr_ipv4 server | tr -d '"\047')
        _v6=$(_web_target_raw_get listen_addr_ipv6 server | tr -d '"\047')
        _pp=$(_web_target_raw_get proxy_protocol server)
        [ "$_pp" = "true" ] || _pp="false"
        cat << TOML

[[server.listeners]]
ip = "${_v4:-0.0.0.0}"
port = $(web_target_public_port)
transport = "mtproxy"
proxy_protocol = ${_pp}
TOML
        if [ -s /proc/net/if_inet6 ] && [ "${_v6-::}" != "" ]; then
            cat << TOML

[[server.listeners]]
ip = "${_v6:-::}"
port = $(web_target_public_port)
transport = "mtproxy"
proxy_protocol = ${_pp}
TOML
        fi
    fi
    cat << TOML

[[server.listeners]]
ip = "${WEB_LISTEN_ADDR:-127.0.0.1}"
port = ${WEB_LISTEN_PORT:-15080}
transport = "web"
proxy_protocol = false
reuse_allow = false
web_client_ip_source = "x_forwarded_for"
web_trusted_proxy_cidrs = $(web_trusted_proxy_cidrs_toml)
TOML
}

_web_target_strip() {
    local _f="${DETECTED_CONFIG_PATH:-}" _tmp _u _m
    [ -f "$_f" ] || return 1
    if _web_target_has_block; then
        _tmp=$(_mktemp "$(dirname "$_f")") || return 1
        awk -v b="$WEB_TARGET_BEGIN" -v e="$WEB_TARGET_END" '
            index($0, b) == 1 { skip = 1; next }
            skip { if (index($0, e) == 1) skip = 0; next }
            { print }' "$_f" > "$_tmp" || { rm -f "$_tmp"; return 1; }
        # Пустые строки, оставшиеся в конце после блока, не копим.
        sed -i -e :a -e '/^\n*$/{$d;N;ba' -e '}' "$_tmp"
        cat "$_tmp" > "$_f"; rm -f "$_tmp"
    fi
    while IFS='|' read -r _u _m; do
        [ -n "$_u" ] && web_target_remove_profile "$_u" >/dev/null 2>&1
    done <<< "$(web_target_profiles 2>/dev/null)"
    return 0
}

# Ключи вне блока, которые shared меняет в чужих секциях. Прежние значения
# запоминаем, чтобы выключение вернуло их как было.
_WEB_TARGET_EXTRA=""
_web_target_set_key() {
    local _key="$1" _val="$2" _sect="$3" _var="$4" _cur
    if ! _web_target_has_section "$_sect"; then
        _WEB_TARGET_EXTRA+=$(printf '\n[%s]\n%s = %s' "$_sect" "$_key" "$_val")
        return 0
    fi
    if [ "${WEB_TARGET_PREV_SAVED:-false}" != "true" ]; then
        _cur=$(_web_target_raw_get "$_key" "$_sect")
        printf -v "$_var" '%s' "${_cur:-__absent__}"
    fi
    _toml_safe_set "$_key" "$_val" "$_sect" "$DETECTED_CONFIG_PATH" >/dev/null
}

_web_target_restore_key() {
    local _key="$1" _sect="$2" _prev="$3"
    [ -n "$_prev" ] || return 0
    if [ "$_prev" = "__absent__" ]; then
        _toml_safe_unset "$_key" "$_sect" "$DETECTED_CONFIG_PATH" >/dev/null 2>&1 || true
    else
        _toml_safe_set "$_key" "$_prev" "$_sect" "$DETECTED_CONFIG_PATH" >/dev/null 2>&1 || true
    fi
}

_web_target_restore_keys() {
    [ "${WEB_TARGET_PREV_SAVED:-false}" = "true" ] || return 0
    _web_target_restore_key public_port general.links "${WEB_TARGET_PREV_PUBLIC_PORT:-}"
    _web_target_restore_key proxy_protocol_trusted_cidrs server "${WEB_TARGET_PREV_PP_CIDRS:-}"
    WEB_TARGET_PREV_SAVED="false"; WEB_TARGET_PREV_PUBLIC_PORT=""; WEB_TARGET_PREV_PP_CIDRS=""
}

# Цель перечитывает конфиг после каждой записи, а снятие блока, профилей и
# правка ключей — это несколько записей. Делаем их в копии и кладём результат
# одной записью: иначе цель успела бы увидеть конфиг без [web].
_web_target_in_copy() {
    local _real="${DETECTED_CONFIG_PATH:-}" _work _rc=0
    [ -f "$_real" ] || return 1
    _work=$(_mktemp "$(dirname "$_real")") || return 1
    cat "$_real" > "$_work" || { rm -f "$_work"; return 1; }
    DETECTED_CONFIG_PATH="$_work" "$@" || _rc=$?
    if [ "$_rc" -eq 0 ] && ! cmp -s "$_work" "$_real"; then
        cat "$_work" > "$_real" || _rc=1
    fi
    rm -f "$_work"
    return "$_rc"
}

# Пишет блок заново. Секции, которых у цели нет, уходят внутрь блока.
_web_target_write() { if web_is_mtdd; then mtdd_web_target_write; return; fi; _target_toml_guard || return 1; _web_target_in_copy _web_target_write_now; }

_web_target_unwrite_now() { if web_is_mtdd; then mtdd_web_target_unwrite; return; fi; _web_target_strip && _web_target_restore_keys; }

_web_target_write_now() {
    local _f="$DETECTED_CONFIG_PATH"
    _web_target_strip || return 1
    _WEB_TARGET_EXTRA=""
    if ! web_layout_is_split; then
        _web_target_set_key public_port "$(web_target_public_port)" general.links WEB_TARGET_PREV_PUBLIC_PORT
        _web_target_set_key proxy_protocol_trusted_cidrs \
            "$(web_trusted_proxy_cidrs_toml "${WEB_TRUSTED_PROXY_CIDRS:-127.0.0.1/32}")" server WEB_TARGET_PREV_PP_CIDRS
        WEB_TARGET_PREV_SAVED="true"
    fi
    _web_target_merge_tuning || return 1
    local _block
    _block=$(
        echo ""
        echo "$WEB_TARGET_BEGIN"
        [ -z "$_WEB_TARGET_EXTRA" ] || printf '%s\n' "$_WEB_TARGET_EXTRA"
        _web_target_listeners_toml
        web_sections_toml || exit 1
        echo "$WEB_TARGET_END"
    ) || { log_error "Не удалось собрать WEB-конфиг цели"; return 1; }
    printf '%s\n' "$_block" >> "$_f"
}

_web_target_logs_hint() {
    if web_is_mtdd; then
        log_info "Логи цели: journalctl -u ${MTDD_UNIT:-mtdd.service} -n 50"
        journalctl -u "${MTDD_UNIT:-mtdd.service}" -n 10 --no-pager 2>/dev/null | sed 's/^/    /'
        return
    fi
    if [ "${DETECTED_MODE:-}" = "docker" ] && [ -n "${DETECTED_CONTAINER:-}" ]; then
        log_info "Логи цели: docker logs --tail 50 ${DETECTED_CONTAINER}"
        docker logs --tail 10 "$DETECTED_CONTAINER" 2>&1 | sed 's/^/    /'
    else
        log_info "Логи цели: journalctl -u telemt -n 50"
        journalctl -u telemt -n 10 --no-pager 2>/dev/null | sed 's/^/    /'
    fi
}

# Откат к виду до включения: конфиг цели — из резервной копии, nginx — без WEB.
_web_target_rollback() {
    local _backup="$1" _was="${2:-false}"
    WEB_TARGET_ENABLED="$_was"
    if [ -n "$_backup" ] && [ -f "$_backup" ]; then
        cat "$_backup" > "$DETECTED_CONFIG_PATH"
        [ "$_was" = "true" ] || { WEB_TARGET_PREV_SAVED="false"; WEB_TARGET_PREV_PUBLIC_PORT=""; WEB_TARGET_PREV_PP_CIDRS=""; }
    else
        if web_is_mtdd; then mtdd_web_target_unwrite; else _web_target_in_copy _web_target_unwrite_now; fi
        WEB_TARGET_ENABLED="false"
    fi
    if [ "${WEB_TARGET_ENABLED}" != "true" ]; then
        WEB_TARGET_PORT=""
        web_is_mtdd && rm -f "$(mtdd_web_target_snapshot_path)"
    fi
    save_settings || true
    if [ "${SELFMASK_ENABLED:-false}" = "true" ] || [ "${WEB_TARGET_ENABLED}" = "true" ]; then
        _selfmask_configure_nginx >/dev/null 2>&1 && systemctl restart "$(front_service)" >/dev/null 2>&1 || true
    else
        front_stop
    fi
    restart_target >/dev/null 2>&1 || true
}

# Порядок как в менеджере: сертификат, цель уходит с :443 на приватные порты,
# затем nginx занимает публичный. Любой сбой возвращает цель как было.
web_target_enable() {
    if web_target_foreign_web && ! _web_target_has_block; then
        log_error "WEB в конфиге цели уже настроил её хозяин — MTProxyL его только показывает"
        log_info "Ссылки: mtproxyl web links"
        return 1
    fi
    local _was="${WEB_TARGET_ENABLED:-false}"
    [ "$_was" = "true" ] || WEB_TARGET_PORT="${DETECTED_PORT:-${PROXY_PORT:-443}}"
    WEB_TARGET_ENABLED="true"

    local _problems
    _problems="$(web_target_problems)$(web_preflight_problems "$_was")"
    if [ -n "$_problems" ]; then
        log_error "WEB Proxy у цели включить нельзя:"
        printf '%s' "$_problems" | sed 's/^/    • /'
        WEB_TARGET_ENABLED="$_was"
        return 1
    fi
    if web_is_mtdd; then mtdd_web_prepare_tls || { WEB_TARGET_ENABLED="$_was"; return 1; }; fi
    _web_prepare_frontend || { WEB_TARGET_ENABLED="$_was"; return 1; }

    log_info "Выпуск сертификата с WEB-доменом $(web_domain)..."
    _web_obtain_cert || { WEB_TARGET_ENABLED="$_was"; return 1; }
    [ "${SELFMASK_CERT_MODE:-letsencrypt}" = "letsencrypt" ] && _selfmask_setup_renewal || true

    backup_target_config "web" "true" || true
    local _backup="${TARGET_CONFIG_BACKUP:-}"
    if ! _web_target_write; then
        _web_target_rollback "$_backup" "$_was"
        return 1
    fi
    save_settings || true

    if web_layout_is_split; then
        log_info "Цель остаётся на порту $(web_target_public_port), WEB принимает $(front_title) на :443..."
    else
        log_info "Цель уходит с :443 на ${WEB_LISTEN_ADDR:-127.0.0.1}:${WEB_MTPROXY_PORT:-15443}, :443 займёт $(front_title)..."
    fi
    restart_target >/dev/null 2>&1 || true
    if ! _web_wait_listener; then
        log_error "Цель не открыла приватный WEB-порт ${WEB_LISTEN_PORT:-15080} — откатываем"
        _web_target_logs_hint
        _web_target_rollback "$_backup" "$_was"
        return 1
    fi

    log_info "Настройка $(front_title) на публичном порту..."
    if ! _selfmask_configure_nginx || ! systemctl restart "$(front_service)" &>/dev/null; then
        log_error "$(front_title) не поднялся — возвращаем цель как было"
        _web_target_rollback "$_backup" "$_was"
        return 1
    fi
    _web_reapply_geoblock
    if web_is_mtdd; then mtdd_rtc_nft_refresh || log_warn "Проверьте правила UDP WebRTC"; fi
    log_success "WEB Proxy у цели включён: $(web_domain), carrier $(web_carriers_chain)"
    [ -n "$_backup" ] && log_info "Резервная копия конфига цели: ${_backup}"
    echo ""
    draw_header "ССЫЛКИ WEB PROXY"
    _web_target_wait_links
    web_links_print || true
    echo -e "  ${DIM}Порта в ссылке нет: клиент WEB ходит только на 443. Обычные ссылки не изменились.${NC}"
    echo ""
}

# Ссылка собирается из конфига, но имеет смысл, когда цель уже приняла его.
_web_target_wait_links() {
    local _i
    for _i in 1 2 3 4 5; do
        _web_listener_ready && return 0
        sleep 1
    done
}

web_target_disable() {
    if ! web_target_managed; then
        if web_target_enabled 2>/dev/null; then
            log_error "WEB в конфиге цели настроил её хозяин — выключает его тоже он"
            return 1
        fi
        log_info "WEB Proxy у цели и так выключен"
        return 0
    fi
    if [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ] &&
       [ "${SELFMASK_ENABLED:-false}" != "true" ] &&
       declare -F panel_selfmask_disable >/dev/null; then
        panel_selfmask_disable || {
            log_error "Не удалось снять общий путь панели — отключение WEB отменено"
            return 1
        }
    fi
    if web_is_mtdd; then
        local _copy; _copy=$(mktemp) || return 1
        cp -p "$DETECTED_CONFIG_PATH" "$_copy" || { rm -f "$_copy"; return 1; }
        if ! mtdd_web_target_unwrite; then rm -f "$_copy"; return 1; fi
        WEB_TARGET_ENABLED=false
        save_settings || { _web_target_rollback "$_copy" true; rm -f "$_copy"; return 1; }
        if [ "${SELFMASK_ENABLED:-false}" = true ]; then
            if ! _selfmask_configure_nginx || ! systemctl restart "$(front_service)"; then
                _web_target_rollback "$_copy" true; rm -f "$_copy"; return 1
            fi
        else front_stop; fi
        if ! restart_target; then
            _web_target_rollback "$_copy" true; rm -f "$_copy"; return 1
        fi
        rm -f "$_copy" "$(mtdd_web_target_snapshot_path)"
        WEB_TARGET_PORT=""; save_settings || true
        systemctl disable --now mtproxyl-web-decoy.service >/dev/null 2>&1 || true
        _web_reapply_geoblock
        mtdd_rtc_nft_refresh || log_warn "Проверьте правила UDP WebRTC"
        log_success 'WEB Proxy у цели выключен'
        return 0
    fi
    WEB_TARGET_ENABLED="false"
    save_settings || return 1

    log_info "Снятие $(front_title) с :443..."
    if [ "${SELFMASK_ENABLED:-false}" = "true" ]; then
        _selfmask_configure_nginx && systemctl restart "$(front_service)" &>/dev/null \
            || log_warn "$(front_title) Selfmask не перезапустился — проверьте: mtproxyl selfmask status"
    else
        front_stop
    fi

    backup_target_config "web-off" "true" || true
    _web_target_in_copy _web_target_unwrite_now || return 1
    WEB_TARGET_PORT=""
    save_settings || true
    log_info "Цель возвращается на порт $(web_target_public_port)..."
    restart_target >/dev/null 2>&1 || true
    _web_reapply_geoblock
    if web_is_mtdd; then mtdd_rtc_nft_refresh || log_warn "Проверьте правила UDP WebRTC"; fi
    log_success "WEB Proxy у цели выключен"
}
