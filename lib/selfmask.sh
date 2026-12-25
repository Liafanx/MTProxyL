#!/bin/bash
# MTProxyL — Selfmask через локальный nginx + Let's Encrypt
# Важно: backend nginx для mask работает на TLS 1.3

SELFMASK_PQ_PREFIX="/opt/mtproxyl-nginx"
SELFMASK_PQ_SERVICE="mtproxyl-pq-nginx.service"
SELFMASK_PQ_RELEASE_TAG="pq-nginx-1.31.9-openssl4.1.0"
SELFMASK_PQ_NGINX_VERSION="1.31.9"
SELFMASK_PQ_OPENSSL_VERSION="4.1.0"

_selfmask_pq_nginx_bin() {
    echo "${SELFMASK_PQ_PREFIX}/sbin/nginx"
}

_selfmask_pq_openssl_bin() {
    echo "${SELFMASK_PQ_PREFIX}/bin/openssl"
}

# Минимальная версия OpenSSL с постквантовым обменом ключами (X25519MLKEM768)
# из коробки. До 3.5.0 его нет вовсе, и нужен наш собранный.
SELFMASK_MIN_SYSTEM_OPENSSL="3.5.0"

# Сравнение версий вида 3.5.7: возвращает 0, если $1 >= $2.
_version_ge() {
    [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" = "$2" ]
}

# Умеет ли системный OpenSSL постквантовый обмен ключами.
# С 3.5.0 X25519MLKEM768 штатно — своя сборка не нужна.
_system_openssl_has_pq() {
    local _bin; _bin=$(command -v openssl 2>/dev/null) || return 1
    local _ver; _ver=$("$_bin" version 2>/dev/null | awk '{print $2}')
    # Версия бывает с суффиксом: "3.5.7", "3.6.0-dev". Берём числовую часть.
    _ver="${_ver%%-*}"
    [[ "$_ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
    _version_ge "$_ver" "$SELFMASK_MIN_SYSTEM_OPENSSL" || return 1
    # Версия — необходимое условие, но сборка может быть собрана без ML-KEM.
    # Спрашиваем сам бинарник, а не полагаемся на номер.
    "$_bin" list -kem-algorithms 2>/dev/null | grep -qi 'mlkem768\|ml-kem-768' && return 0
    "$_bin" list -group-algorithms 2>/dev/null | grep -qi 'X25519MLKEM768' && return 0
    return 1
}

# Какой openssl использовать для проверок PQ: системный, если он умеет, иначе
# наш собранный. Пустой вывод означает, что подходящего нет вовсе.
_pq_openssl_bin() {
    if _system_openssl_has_pq; then
        command -v openssl
        return 0
    fi
    local _own; _own=$(_selfmask_pq_openssl_bin)
    [ -x "$_own" ] && { echo "$_own"; return 0; }
    return 1
}

# Умеет ли системный nginx PQ. Важно, с чем слинкован он сам, а не
# версия CLI openssl — это разные пакеты. Спрашиваем nginx через -V.
_system_nginx_has_pq() {
    local _bin; _bin=$(command -v nginx 2>/dev/null) || return 1
    local _ssl
    _ssl=$("$_bin" -V 2>&1 | grep -oE 'OpenSSL [0-9]+\.[0-9]+\.[0-9]+' | head -1 | awk '{print $2}')
    [ -n "$_ssl" ] || return 1
    _version_ge "$_ssl" "$SELFMASK_MIN_SYSTEM_OPENSSL"
}

_nginx_bin_has_static_stream() {
    local _bin="$1" _args
    [ -x "$_bin" ] || command -v "$_bin" >/dev/null 2>&1 || return 1
    _args=$("$_bin" -V 2>&1)
    grep -q -- '--with-stream_ssl_preread_module' <<< "$_args" || return 1
    grep -qE -- '--with-stream([[:space:]]|$)' <<< "$_args" || return 1
    ! grep -q -- '--with-stream=dynamic' <<< "$_args"
}

_system_nginx_has_stream() {
    local _bin; _bin=$(command -v nginx 2>/dev/null) || return 1
    _nginx_bin_has_static_stream "$_bin"
}

_selfmask_web_needs_stream() {
    web_is_enabled 2>/dev/null && ! web_is_only_mode && ! web_layout_is_split
}

# Какой nginx использовать для заглушки. Системный годится при OpenSSL
# 3.5.0+, но запускаем со своим конфигом и юнитом: в /etc/nginx чужой сайт.
_selfmask_nginx_bin() {
    if _system_nginx_has_pq \
       && { ! _selfmask_web_needs_stream || _system_nginx_has_stream; }; then
        command -v nginx
        return 0
    fi
    echo "$(_selfmask_pq_nginx_bin)"
}

_selfmask_conf_needs_stream() {
    [ -f "$1" ] && grep -qE '^[[:space:]]*stream[[:space:]]*\{' "$1" 2>/dev/null
}

_selfmask_nginx_bin_for_conf() {
    local _conf="$1"
    if _selfmask_conf_needs_stream "$_conf" && ! _system_nginx_has_stream; then
        echo "$(_selfmask_pq_nginx_bin)"
    else
        _selfmask_nginx_bin
    fi
}

_selfmask_nginx_source() {
    if _system_nginx_has_pq \
       && { ! _selfmask_web_needs_stream || _system_nginx_has_stream; }; then
        echo "системный nginx ($(nginx -V 2>&1 | grep -oE 'OpenSSL [0-9]+\.[0-9]+\.[0-9]+' | head -1))"
    else
        echo "nginx из состава MTProxyL (OpenSSL ${SELFMASK_PQ_OPENSSL_VERSION})"
    fi
}

# Человекочитаемое описание источника — для вывода и для панели.
_pq_openssl_source() {
    if _system_openssl_has_pq; then
        echo "системный OpenSSL $(openssl version 2>/dev/null | awk '{print $2}')"
    elif [ -x "$(_selfmask_pq_openssl_bin)" ]; then
        echo "PQ OpenSSL из состава MTProxyL"
    else
        echo ""
    fi
}

NGINX_CUSTOM_FILE="${INSTALL_DIR:-/opt/mtproxyl}/nginx-custom.conf"

_selfmask_generated_pq_conf() {
    echo "${SELFMASK_PQ_PREFIX}/conf/nginx.conf"
}

_selfmask_custom_pq_conf() {
    echo "$NGINX_CUSTOM_FILE"
}

nginx_custom_active() {
    [ "${NGINX_CUSTOM_ENABLED:-false}" = "true" ] && [ -f "$(front_custom_file)" ]
}

_selfmask_pq_conf() {
    front_active_conf
}

# Без mime.types nginx отдаёт всё как text/plain, и браузер такой CSS не
# применяет — многофайловая заглушка открывалась без стилей. Файла может не
# оказаться в чужой сборке: тогда лучше без include, чем nginx, который не
# стартует.
_selfmask_nginx_mime_block() {
    local _f="${SELFMASK_PQ_PREFIX}/conf/mime.types"
    if [ -f "$_f" ]; then
        printf '    include       %s;\n    default_type  application/octet-stream;\n\n' "$_f"
        return 0
    fi
    # Старые архивы PQ nginx могли не содержать mime.types. С nosniff браузер
    # отвергает CSS/JS, отданные как text/plain, и пользователь видит голый
    # HTML. Минимальной встроенной таблицы хватает обычному статическому сайту.
    cat <<'EOF'
    types {
        text/html                             html htm;
        text/css                              css;
        application/javascript               js;
        application/json                     json;
        image/avif                            avif;
        image/gif                             gif;
        image/jpeg                            jpeg jpg;
        image/png                             png;
        image/svg+xml                         svg svgz;
        image/webp                            webp;
        image/x-icon                          ico;
        font/woff                             woff;
        font/woff2                            woff2;
        application/pdf                      pdf;
        application/wasm                     wasm;
    }
    default_type application/octet-stream;

EOF
}

# Явно включённый доступ к панели через домен Selfmask. Панель слушает только
# loopback и сама обслуживает base_path; nginx завершает внешний TLS тем же
# сертификатом, что и сайт-заглушка, и передаёт URI без переписывания.
# Путь, схема и порт панели для публикации на домене заглушки — или ничего.
_selfmask_panel_proxy_params() {
    [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ] || return 1
    [ "${NGINX_CUSTOM_ENABLED:-false}" != "true" ] || return 1

    local _cfg="${PANEL_CONFIG_DIR:-/etc/mtproxyl-panel}/config.toml"
    local _path="${PANEL_SELFMASK_PATH:-}" _listen _host _port _scheme="http"
    [ -f "$_cfg" ] && [ -x "${PANEL_BINARY:-/usr/local/bin/mtproxyl-panel}" ] || return 1
    [[ "$_path" =~ ^/[A-Za-z0-9_-]{1,64}$ ]] || return 1

    _listen=$(_panel_config_value listen)
    _host="${_listen%:*}"; _port="${_listen##*:}"
    case "$_host" in
        127.0.0.1|localhost|::1|"[::1]") ;;
        *) return 1 ;;
    esac
    [[ "$_port" =~ ^[0-9]+$ ]] && [ "$_port" -ge 1 ] && [ "$_port" -le 65535 ] || return 1
    grep -qE '^[[:space:]]*(cert_file|acme_domain)[[:space:]]*=' "$_cfg" 2>/dev/null && _scheme="https"
    echo "$_path $_scheme $_port"
}

_selfmask_panel_proxy_block() {
    local _p _path _scheme _port _tls=""
    _p=$(_selfmask_panel_proxy_params) || return 0
    read -r _path _scheme _port <<< "$_p"
    if [ "$_scheme" = "https" ]; then
        _tls=$(cat << 'TLS_EOF'
            proxy_ssl_verify off;
            proxy_ssl_server_name on;
TLS_EOF
)
    fi

    cat << EOF
        # MTProxyL-Panel: публикуется только после команды panel selfmask on.
        location = ${_path} {
            # Иначе nginx собирает абсолютный Location из внутреннего listener
            # (8444/15444), и обновление страницы уводит браузер на backend-порт.
            absolute_redirect off;
            return 308 ${_path}/;
        }

        location ^~ ${_path}/ {
            client_max_body_size 8m;
            proxy_pass ${_scheme}://127.0.0.1:${_port};
            proxy_http_version 1.1;
            proxy_set_header Host \$host;
            proxy_set_header X-Forwarded-Host \$host;
            proxy_set_header X-Forwarded-Proto https;
            # Не сохраняем присланный клиентом X-Forwarded-For: иначе им
            # обходился лимитер bcrypt на странице входа.
            proxy_set_header X-Forwarded-For \$remote_addr;
            proxy_set_header Upgrade \$http_upgrade;
            proxy_set_header Connection \$http_connection;
            proxy_read_timeout 3600s;
            proxy_buffering off;
${_tls}
        }
EOF
}

_selfmask_template_label() {
    case "${1:-stub}" in
        stub)        echo "Простая заглушка" ;;
        filemanager) echo "Файловый менеджер" ;;
        catrunner)   echo "Cat Runner" ;;
        mekodoom)    echo "MEKODOOM (Freedoom)" ;;
        mekorunner)  echo "MEKO Runner" ;;
        http*)       echo "$1" ;;
        /*)          echo "свой сайт: $1" ;;
        *)           echo "${1:-stub}" ;;
    esac
}

# Настоящий внешний адрес сервера — спрошенный у сети, а не у настроек.
# get_public_ip первым делом отдаёт CUSTOM_IP, «IP/домен сервера» для
# tg://-ссылок: там бывает домен, и сверка с A-записью тогда не сходится
# никогда.
_selfmask_real_public_ip() {
    CUSTOM_IP="" get_public_ip 2>/dev/null
}

# Все адреса этого сервера: переданный внешний плюс адреса интерфейсов.
# Каждый печатаем отдельным printf: источники не гарантируют перевод строки,
# и без этого адреса склеиваются в одну строку.
_selfmask_own_addresses() {
    if [ "${PROXY_IPV6:-auto}" = true ]; then proxy_ipv6_addresses; fi
    if [ -n "${PROXY_BIND_IP:-}" ]; then printf '%s\n' "$PROXY_BIND_IP"; return 0; fi
    local _pub="${1:-}" _ip
    [ -n "$_pub" ] && printf '%s\n' "$_pub"
    for _ip in $(hostname -I 2>/dev/null); do
        printf '%s\n' "$_ip"
    done
}

# Указывает ли домен на этот сервер.
# 0 — да, 1 — нет, 2 — проверить не удалось.
_selfmask_check_dns() {
    local _domain="$1"
    local _a; _a=$(getent ahostsv4 "$_domain" 2>/dev/null | awk '{print $1}' | sort -u)

    if [ "${PROXY_IPV6:-auto}" = true ]; then
        _a=$( { printf '%s\n' "$_a"; getent ahostsv6 "$_domain" 2>/dev/null | awk '$1 ~ /:/ && $1 !~ /[.]/ {print $1}'; } | sed '/^$/d' | sort -u)
    fi
    if [ -z "$_a" ]; then
        log_warn "Нет подходящей записи DNS для ${_domain}"
        log_info "Домен должен резолвиться в адрес этого сервера, иначе Let's Encrypt откажет"
        return 2
    fi
    log_info "DNS ${_domain}: $(echo "$_a" | tr '\n' ' ')"

    local _pub; _pub=$(_selfmask_real_public_ip)
    local _own _ip
    _own=$(_selfmask_own_addresses "$_pub" | grep -v '^[[:space:]]*$' | sort -u)
    if [ -n "$_pub" ]; then
        log_info "Внешний IP сервера: ${_pub}"
    elif [ -n "$_own" ]; then
        log_info "Адреса сервера: $(echo "$_own" | tr '\n' ' ')"
    else
        log_warn "Не удалось узнать внешний IP сервера — сверить не с чем"
        return 2
    fi
    while IFS= read -r _ip; do
        [ -n "$_ip" ] || continue
        if printf '%s\n' "$_own" | grep -qxF "$_ip"; then
            log_success "Домен указывает на этот сервер"
            return 0
        fi
    done <<< "$_a"

    log_warn "A-запись домена не совпадает ни с одним адресом этого сервера"
    log_info "Так бывает за CDN или обратным прокси — тогда это нормально"
    return 1
}

# Каталог с готовым сайтом. Принимает и путь к index.html — берём его папку,
# сайт это не один файл, рядом лежат стили, скрипты и картинки.
# Печатает каталог в stdout, диагностику — в stderr: результат забирают через $( ).
_selfmask_resolve_local_site() {
    local _p="${1%/}"
    [ -n "$_p" ] || { log_error "Путь не задан" >&2; return 1; }
    case "$_p" in
        /*) ;;
        *) log_error "Нужен абсолютный путь, например /var/www/site.ru" >&2; return 1 ;;
    esac

    [ -e "$_p" ] || { log_error "Путь не существует: ${_p}" >&2; return 1; }
    [ -f "$_p" ] && _p=$(dirname "$_p")
    [ -d "$_p" ] || { log_error "Не каталог: ${_p}" >&2; return 1; }
    [ -f "${_p}/index.html" ] || { log_error "В каталоге нет index.html: ${_p}" >&2; return 1; }

    # Копировать каталог сам в себя нечем и незачем.
    if [ "$_p" = "${SELFMASK_SITE_DIR%/}" ]; then
        log_error "Это и есть каталог заглушки — укажите другой" >&2
        return 1
    fi
    echo "$_p"
}

# Копирует сайт оператора в каталог заглушки.
_selfmask_copy_local_site() {
    local _src; _src=$(_selfmask_resolve_local_site "$1") || return 1
    if [ -n "$(find "$_src" -type l -print -quit 2>/dev/null)" ]; then
        log_error "В каталоге сайта есть символические ссылки — копирование отменено"
        return 1
    fi

    log_info "Копирование сайта из ${_src}"
    # Каталог чистим, но не .well-known: там лежит challenge Let's Encrypt.
    find "$SELFMASK_SITE_DIR" -mindepth 1 -maxdepth 1 \
        ! -name '.well-known' -exec rm -rf {} + 2>/dev/null || true

    if ! cp -rP "${_src}/." "$SELFMASK_SITE_DIR/" 2>/dev/null; then
        log_error "Не удалось скопировать сайт из ${_src}"
        return 1
    fi
    log_success "Сайт скопирован: $(find "$SELFMASK_SITE_DIR" -type f | wc -l) файлов"
}

_selfmask_selfsigned_dir() {
    echo "${SELFMASK_PQ_PREFIX}/selfsigned/${SELFMASK_DOMAIN}"
}

_selfmask_external_validate() {
    local dir="$1" domain="$2" cert="$1/fullchain.pem" key="$1/privkey.pem" pub keypub
    if ! [[ "$dir" =~ ^/[A-Za-z0-9._/-]+$ ]] || [ ! -f "$cert" ] || [ ! -r "$cert" ] ||
       [ ! -f "$key" ] || [ ! -r "$key" ]; then
        log_error "Нужен абсолютный путь к каталогу без пробелов с читаемыми fullchain.pem и privkey.pem" >&2
        return 1
    fi
    command -v openssl >/dev/null || { log_error "Для проверки внешнего сертификата нужен openssl" >&2; return 1; }
    # Проверяем пару и имя локально. Доверие к издателю определяет контроллер.
    openssl verify -partial_chain -trusted "$cert" -purpose sslserver -verify_hostname "$domain" "$cert" >/dev/null 2>&1 ||
        { log_error "Внешний сертификат недействителен или не подходит для $domain" >&2; return 1; }
    pub=$(openssl x509 -in "$cert" -pubkey -noout 2>/dev/null) &&
        keypub=$(openssl pkey -in "$key" -passin pass: -pubout 2>/dev/null) &&
        [ -n "$pub" ] && [ "$pub" = "$keypub" ] ||
        { log_error "Нужен приватный ключ без пароля, соответствующий fullchain.pem" >&2; return 1; }
}

_selfmask_cert_dir() {
    case "${SELFMASK_CERT_MODE:-letsencrypt}" in
        external)
            [[ "${SELFMASK_CERT_DIR:-}" =~ ^/[A-Za-z0-9._/-]+$ ]] || return 1
            printf '%s\n' "$SELFMASK_CERT_DIR" ;;
        selfsigned) _selfmask_selfsigned_dir ;;
        *) echo "/etc/letsencrypt/live/${SELFMASK_DOMAIN}" ;;
    esac
}

_selfmask_nginx_limits_valid() {
    local conn="${1:-1024}" files="${2:-}" n
    for n in "$conn" "${files:-65536}"; do
        if ! [[ "$n" =~ ^[1-9][0-9]{0,6}$ ]] || (( n < 128 || n > 1048576 )); then
            log_error "Лимиты nginx должны быть целыми числами от 128 до 1048576" >&2
            return 1
        fi
    done
    if [ -n "$files" ] && (( files < conn )); then
        log_error "--nginx-worker-rlimit-nofile не может быть меньше --nginx-worker-connections" >&2
        return 1
    fi
}

_selfmask_nginx_workers() {
    local conn="${NGINX_WORKER_CONNECTIONS:-1024}" files="${NGINX_WORKER_RLIMIT_NOFILE:-}"
    _selfmask_nginx_limits_valid "$conn" "$files" || return 1
    echo 'worker_processes auto;'
    [ -z "$files" ] || echo "worker_rlimit_nofile $files;"
    printf '\nevents {\n    worker_connections %s;\n}\n' "$conn"
}

# Самоподписанный сертификат на произвольный (в т.ч. несуществующий) домен —
# не требует A-записи и внешнего порта 80. CN/SAN = SELFMASK_DOMAIN.
_selfmask_generate_selfsigned_cert() {
    local _dir; _dir="$(_selfmask_selfsigned_dir)"
    if [ -f "${_dir}/fullchain.pem" ] && [ -f "${_dir}/privkey.pem" ]; then
        log_success "Самоподписанный сертификат уже существует"
        return 0
    fi

    mkdir -p "$_dir"

    # Системный openssl: у PQ-сборки нет своего OPENSSLDIR и 'req -x509' в ней
    # не работает. На PQ это не влияет — X25519MLKEM768 согласует nginx.
    local _openssl="openssl"
    command -v openssl &>/dev/null || _openssl="$(_selfmask_pq_openssl_bin)"

    local _err=""
    if ! _err=$("$_openssl" req -x509 -newkey rsa:2048 -nodes -days 3650 \
        -keyout "${_dir}/privkey.pem" -out "${_dir}/fullchain.pem" \
        -subj "/CN=${SELFMASK_DOMAIN}" \
        -addext "subjectAltName=DNS:${SELFMASK_DOMAIN}" 2>&1); then
        log_error "Не удалось сгенерировать самоподписанный сертификат"
        [ -n "$_err" ] && echo "$_err" | sed 's/^/    /' >&2
        return 1
    fi
    chmod 600 "${_dir}/privkey.pem"
    log_success "Самоподписанный сертификат создан (CN=${SELFMASK_DOMAIN}, 10 лет)"
}

_selfmask_get_tls_info() {
    local _conf="$(_selfmask_pq_conf)"
    if [ -f "$_conf" ]; then
        local _proto _curve
        _proto=$(grep -m1 'ssl_protocols' "$_conf" 2>/dev/null | awk '{$1=""; print}' | tr -d ';' | xargs)
        _curve=$(grep -m1 'ssl_ecdh_curve' "$_conf" 2>/dev/null | awk '{$1=""; print}' | tr -d ';' | xargs)
        if [ -n "$_proto" ]; then
            [ -n "$_curve" ] && echo "${_proto} (${_curve})" || echo "${_proto}"
            return 0
        fi
    fi
    echo "TLSv1.3 (X25519MLKEM768)"
}

selfmask_supported_os() {
    [ "$(detect_os)" = "debian" ]
}

selfmask_status_line() {
    if [ "${SELFMASK_ENABLED:-false}" = "true" ] || [ "${SELFMASK_CONFIGURE_ACTIVE:-false}" = "true" ]; then
        echo -e "${GREEN}включён${NC} (${SELFMASK_DOMAIN:-?} → 127.0.0.1:${SELFMASK_NGINX_BACKEND_PORT:-8444})"
    else
        echo -e "${DIM}выключен${NC}"
    fi
}

# Машинный статус для панели: mtproxyl selfmask status --json
selfmask_show_status_json() {
    local _cert="false" _nginx="false" _conf
    _conf="$(_selfmask_pq_conf)"
    [ -n "${SELFMASK_DOMAIN:-}" ] && [ -f "$(_selfmask_cert_dir)/fullchain.pem" ] && _cert="true"
    front_is_active && _nginx="true"

    printf '{"enabled":%s,"domain":"%s","site_source":"%s","site_dir":"%s","backend_port":%d,"cert_mode":"%s","auto_renew":%s,"nginx_conf":"%s","nginx_conf_exists":%s,"nginx_custom_enabled":%s,"nginx_custom_active":%s,"nginx_custom_file":"%s","nginx_custom_file_exists":%s,"cert_found":%s,"pq_nginx_active":%s,"pq_source":"%s","pq_available":%s,"pq_system":%s,"prev_saved":%s,"prev_domain":"%s","front":"%s","front_title":"%s","front_source":"%s"}\n' \
        "$([ "${SELFMASK_ENABLED:-false}" = "true" ] && echo true || echo false)" \
        "$(json_escape "${SELFMASK_DOMAIN:-}")" \
        "$(json_escape "${SELFMASK_SITE_SOURCE:-stub}")" \
        "$(json_escape "${SELFMASK_SITE_DIR:-/var/www/mtproxyl-selfmask}")" \
        "${SELFMASK_NGINX_BACKEND_PORT:-8444}" \
        "$(json_escape "${SELFMASK_CERT_MODE:-letsencrypt}")" \
        "$([ "${SELFMASK_AUTO_RENEW:-true}" = "true" ] && echo true || echo false)" \
        "$(json_escape "$_conf")" \
        "$([ -f "$_conf" ] && echo true || echo false)" \
        "$([ "${NGINX_CUSTOM_ENABLED:-false}" = "true" ] && echo true || echo false)" \
        "$(nginx_custom_active && echo true || echo false)" \
        "$(json_escape "$(front_custom_file)")" \
        "$([ -f "$(front_custom_file)" ] && echo true || echo false)" \
        "$_cert" "$_nginx" \
        "$(json_escape "$(_pq_openssl_source)")" \
        "$(_pq_openssl_bin >/dev/null 2>&1 && echo true || echo false)" \
        "$(_system_openssl_has_pq && echo true || echo false)" \
        "$([ "${SELFMASK_PREV_SAVED:-false}" = "true" ] && echo true || echo false)" \
        "$(json_escape "${SELFMASK_PREV_DOMAIN:-}")" \
        "$(front_server)" "$(front_title)" "$(json_escape "$(front_source 2>/dev/null)")"
}

selfmask_show_requirements() {
    echo ""
    echo -e "  ${BOLD}Selfmask / FakeTLS:${NC}"
    echo -e "  ${GREEN}${SYM_CHECK}${NC} ${DIM}Заглушка ставится самим MTProxyL — PQ hybrid${NC}"
    echo -e "    ${DIM}(X25519MLKEM768) поддерживается гарантированно.${NC}"
    echo -e "  ${DIM}• Заглушка ($(front_title)) работает на ${BOLD}TLS 1.3${NC}${DIM}.${NC}"
    echo ""
    if [ "${SELFMASK_CERT_MODE:-letsencrypt}" = "selfsigned" ]; then
        # Самоподписанный сертификат мы выписываем сами и на любой домен —
        # чужого домена в этой схеме нет, проверять на PQ нечего.
        echo -e "  ${DIM}Сертификат самоподписанный: домен может быть любым, даже${NC}"
        echo -e "  ${DIM}несуществующим — A-запись, порт 80 и Let's Encrypt не нужны.${NC}"
        echo -e "  ${DIM}Домен нигде не проверяется: TLS отдаёт наш же $(front_title), поэтому${NC}"
        echo -e "  ${DIM}поддержка PQ не зависит от выбранного имени.${NC}"
    elif [ "${SELFMASK_CERT_MODE:-}" = external ]; then
        echo "  Внешний сертификат. После замены PEM-файлов выполните mtproxyl selfmask apply."
    else
        echo -e "  ${DIM}Если вы используете ${BOLD}чужой${NC}${DIM} домен для FakeTLS — его поддержку${NC}"
        echo -e "  ${DIM}PQ можно проверить: меню ${BOLD}Дополнения${NC}${DIM} → проверка домена на PQ,${NC}"
        echo -e "  ${DIM}либо ботом ${CYAN}@Sni_checker_bot${NC}${DIM}.${NC}"
    fi
    echo ""
}

# При включённом WEB публичный порт держит уже не движок, а nginx: он разбирает
# SNI и разводит FakeTLS и WEB по разным бэкендам. Старая строка про
# «telemt :443 → mask» в этом случае описывала несуществующий путь.
_selfmask_scheme_line() {
    local _back="127.0.0.1:${SELFMASK_NGINX_BACKEND_PORT:-8444}"
    # WEB, поднятый хозяином цели, нам не принадлежит: раскладки его портов
    # мы не знаем. Свой WEB у цели описывается так же, как в менеджере.
    if web_is_reanimator 2>/dev/null && ! web_is_enabled 2>/dev/null; then
        local _p="${DETECTED_PORT:-${PROXY_PORT:-443}}" _eng="telemt"
        engine_is_mtdd && _eng="mtdd"
        if web_target_enabled 2>/dev/null; then
            echo "${_eng} :${_p} → mask → $(front_title) ${_back}; WEB у цели: $(web_target_host 2>/dev/null || echo '—')"
        else
            echo "${_eng} :${_p} → mask → $(front_title) ${_back}"
        fi
        return 0
    fi
    if ! web_is_enabled 2>/dev/null; then
        echo "telemt :${PROXY_PORT:-443} → mask → $(front_title) ${_back}"
        return 0
    fi
    if web_layout_is_split; then
        echo "telemt :${PROXY_PORT:-443} → mask → $(front_title) ${_back}; WEB: $(front_title) :$(web_public_port) → telemt :${WEB_LISTEN_PORT:-15080}"
    else
        echo "$(front_title) :${PROXY_PORT:-443} → по SNI: telemt :${WEB_MTPROXY_PORT:-15443} → mask → $(front_title) ${_back}; $(web_domain 2>/dev/null) → $(front_title) :${WEB_TLS_PORT:-15444} → telemt :${WEB_LISTEN_PORT:-15080}"
    fi
}

selfmask_show_status() {
    echo ""
    draw_header "SELFMASK"
    echo ""
    echo -e "  ${BOLD}Статус:${NC}         $(selfmask_status_line)"
    echo -e "  ${BOLD}Домен:${NC}          ${SELFMASK_DOMAIN:-${DIM}не задан${NC}}"
    echo -e "  ${BOLD}Источник сайта:${NC} $(_selfmask_template_label "${SELFMASK_SITE_SOURCE:-stub}")"
    echo -e "  ${BOLD}Каталог сайта:${NC}  ${SELFMASK_SITE_DIR:-/var/www/mtproxyl-selfmask}"
    echo -e "  ${BOLD}Backend:${NC}        127.0.0.1:${SELFMASK_NGINX_BACKEND_PORT:-8444}"
    echo -e "  ${BOLD}Схема:${NC}          $(_selfmask_scheme_line)"
    echo -e "  ${BOLD}TLS backend:${NC}    $(_selfmask_get_tls_info)"
    echo -e "  ${BOLD}Тип сертификата:${NC} ${SELFMASK_CERT_MODE:-letsencrypt}"
    [ "${SELFMASK_CERT_MODE:-letsencrypt}" = "letsencrypt" ] && echo -e "  ${BOLD}Продление cert:${NC} ${SELFMASK_AUTO_RENEW:-true}"
    echo ""

    local _site_conf="$(_selfmask_pq_conf)"
    [ -f "$_site_conf" ] && echo -e "  ${BOLD}Конфиг:${NC}         ${_site_conf}" || echo -e "  ${BOLD}Конфиг:${NC}         ${DIM}не найден${NC}"
    echo -e "  ${BOLD}Свой конфиг:${NC}    $(nginx_custom_status_line)"

    if [ -n "${SELFMASK_DOMAIN:-}" ] && [ -f "$(_selfmask_cert_dir)/fullchain.pem" ]; then
        echo -e "  ${BOLD}Сертификат:${NC}     ${GREEN}найден${NC}"
    else
        echo -e "  ${BOLD}Сертификат:${NC}     ${DIM}не найден${NC}"
    fi

    echo -e "  ${BOLD}Держатель:${NC}      $(front_title) — $(front_source 2>/dev/null)"
    if front_is_active; then
        echo -e "  ${BOLD}Служба:${NC}         ${GREEN}активна${NC} ($(front_service))"
    else
        echo -e "  ${BOLD}Служба:${NC}         ${DIM}не запущена${NC} ($(front_service))"
    fi

    selfmask_show_requirements
}

_selfmask_collect_params() {
    echo ""
    draw_header "ПАРАМЕТРЫ SELFMASK"
    echo ""
    echo -e "  ${DIM}Selfmask маскирует прокси под реальный сайт на вашем домене.${NC}"
    echo -e "  ${DIM}MTProto остаётся на порту прокси (${PROXY_PORT:-443}), браузерные запросы и mask идут на локальную заглушку.${NC}"
    front_pick_tui
    echo ""
    echo -e "  ${BOLD}Тип сертификата${NC}"
    echo -e "  ${DIM}[1]${NC} Let's Encrypt ${DIM}(реальный домен, нужна A-запись на этот сервер)${NC}"
    echo -e "  ${DIM}[2]${NC} Самоподписанный ${DIM}(любой домен, в т.ч. несуществующий, A-запись не нужна)${NC}"
    local _cm_default="1"; [ "${SELFMASK_CERT_MODE:-letsencrypt}" = "selfsigned" ] && _cm_default="2"
    if [ -n "${SELFMASK_CERT_DIR:-}" ]; then
        echo "  [3] Внешний сертификат из $SELFMASK_CERT_DIR"
        [ "${SELFMASK_CERT_MODE:-}" = external ] && _cm_default=3
    fi
    local _cm; _cm=$(read_choice "выбор" "$_cm_default")
    if [ "$_cm" = "3" ] && [ -n "${SELFMASK_CERT_DIR:-}" ]; then
        SELFMASK_CERT_MODE=external
    elif [ "$_cm" = "2" ]; then
        SELFMASK_CERT_MODE="selfsigned"
    else
        SELFMASK_CERT_MODE="letsencrypt"
    fi

    [ "$SELFMASK_CERT_MODE" = "letsencrypt" ] && echo -e "  ${DIM}Нужен домен с A-записью на этот сервер.${NC}"
    selfmask_show_requirements

    local _domain=""
    local _saved_domain="${SELFMASK_DOMAIN:-}"
    if web_is_enabled && ! web_layout_is_split && [ "$_saved_domain" = "$(web_domain)" ]; then
        _saved_domain=""
        log_warn "В shared Selfmask и WEB нужны разные домены. Укажите отдельный домен Selfmask."
    fi

    while true; do
        if [ -n "$_saved_domain" ] && validate_domain "$_saved_domain"; then
            echo -en "  ${BOLD}Ваш домен [${_saved_domain}]:${NC} "
        else
            echo -en "  ${BOLD}Ваш домен:${NC} "
        fi

        read_line _domain
        [ -z "$_domain" ] && _domain="$_saved_domain"
        _domain=$(echo "$_domain" | tr '[:upper:]' '[:lower:]')

        if validate_domain "$_domain"; then
            if web_is_enabled && ! web_layout_is_split && [ "$_domain" = "$(web_domain)" ]; then
                log_error "Домен занят WEB: в shared этот SNI не попадёт в MTProto. Выберите другой домен."
                continue
            fi
            SELFMASK_DOMAIN="$_domain"
            break
        fi
        log_error "Некорректный домен"
    done

    if [ "$SELFMASK_CERT_MODE" = "letsencrypt" ]; then
        local _email_default
        if [ -n "${SELFMASK_CERT_EMAIL:-}" ]; then
            _email_default="${SELFMASK_CERT_EMAIL}"
        else
            _email_default="admin@${SELFMASK_DOMAIN}"
        fi

        echo -en "  ${BOLD}Email для Let's Encrypt [${_email_default}]:${NC} "
        local _email=""
        read_line _email
        SELFMASK_CERT_EMAIL="${_email:-$_email_default}"

        echo ""
        log_info "Проверяем DNS..."
        _selfmask_check_dns "$SELFMASK_DOMAIN"
        case "$?" in
            0) ;;
            *)
                echo -en "  ${BOLD}Продолжить всё равно? [y/N]:${NC} "
                local _dns_yn
                read_line _dns_yn
                [[ "$_dns_yn" =~ ^[yY] ]] || return 1
                ;;
        esac
    elif [ "$SELFMASK_CERT_MODE" = external ]; then
        log_info "Внешний сертификат — проверка A-записи не требуется"
    else
        log_info "Самоподписанный сертификат — проверка A-записи не требуется"
    fi

    echo ""
    draw_header "ШАБЛОН САЙТА"
    echo ""
    local _saved_tpl="${SELFMASK_SITE_SOURCE:-stub}"
    echo -e "  ${BOLD}Текущий шаблон:${NC} $(_selfmask_template_label "$_saved_tpl")"
    echo ""
    echo -e "  ${DIM}[0]${NC} Оставить текущий шаблон"
    echo -e "  ${DIM}[1]${NC} Простая заглушка ${DIM}(«Сайт временно недоступен»)${NC}"
    echo -e "  ${DIM}[2]${NC} Файловый менеджер ${DIM}(форма входа с логином/паролем)${NC}"
    echo -e "  ${DIM}[3]${NC} Cat Runner ${DIM}(мини-игра: кот прыгает через кактусы)${NC}"
    echo -e "  ${DIM}[4]${NC} MEKO Runner ${DIM}(мини-игра с MEKO)${NC}"
    echo -e "  ${CYAN}[5]${NC} Указать свой URL ${DIM}(прямая ссылка на index.html)${NC}"
    echo -e "  ${CYAN}[6]${NC} Свой сайт с этого сервера ${DIM}(путь к папке с index.html)${NC}"
    echo -e "  ${DIM}[7]${NC} MEKODOOM ${DIM}(Freedoom, игра в браузере, установка около 34 МБ)${NC}"
    echo ""

    local _tpl
    _tpl=$(read_choice "выбор" "0")
    case "$_tpl" in
        0|"")
            SELFMASK_SITE_SOURCE="$_saved_tpl"
            log_info "Оставлен текущий шаблон: $(_selfmask_template_label "$SELFMASK_SITE_SOURCE")"
            ;;
        2)
            SELFMASK_SITE_SOURCE="filemanager"
            log_info "Выбран шаблон: Файловый менеджер"
            ;;
        3)
            SELFMASK_SITE_SOURCE="catrunner"
            log_info "Выбран шаблон: Cat Runner"
            ;;
        4)
            SELFMASK_SITE_SOURCE="mekorunner"
            log_info "Выбран шаблон: MEKO Runner"
            ;;
        5)
            echo -en "  ${BOLD}URL файла index.html:${NC} "
            local _custom_url
            read_line _custom_url
            if [[ "$_custom_url" =~ ^https?:// ]]; then
                SELFMASK_SITE_SOURCE="$_custom_url"
                log_info "Пользовательский шаблон: ${_custom_url}"
            else
                log_error "Нужен URL вида http(s)://..."
                return 1
            fi
            ;;
        6)
            echo ""
            echo -e "  ${DIM}Каталог с готовым сайтом на этом сервере. Можно указать и путь${NC}"
            echo -e "  ${DIM}к index.html — возьмём его папку целиком, со всеми файлами.${NC}"
            echo -e "  ${DIM}Например: /var/www/some.name.ru${NC}"
            echo -en "  ${BOLD}Путь:${NC} "
            local _local_path
            read_line _local_path
            local _resolved
            _resolved=$(_selfmask_resolve_local_site "$_local_path") || return 1
            SELFMASK_SITE_SOURCE="$_resolved"
            log_info "Свой сайт: ${_resolved}"
            log_info "Файлы копируются в ${SELFMASK_SITE_DIR} при применении"
            ;;
        7)
            SELFMASK_SITE_SOURCE="mekodoom"
            log_info "Выбран шаблон: MEKODOOM"
            ;;
        *)
            SELFMASK_SITE_SOURCE="stub"
            log_info "Выбрана простая заглушка"
            ;;
    esac

    echo ""
    echo -en "  ${BOLD}Локальный порт заглушки [${SELFMASK_NGINX_BACKEND_PORT:-8444}]:${NC} "
    local _bp
    read_line _bp
    if [ -n "$_bp" ]; then
        validate_port "$_bp" || { log_error "Некорректный порт"; return 1; }
        SELFMASK_NGINX_BACKEND_PORT="$_bp"
    fi

    echo ""
    echo -e "  ${BOLD}Итоговые параметры:${NC}"
    echo -e "    Домен:     ${SELFMASK_DOMAIN}"
    if [ "$SELFMASK_CERT_MODE" = "selfsigned" ]; then
        echo -e "    Сертификат: самоподписанный (10 лет)"
    elif [ "$SELFMASK_CERT_MODE" = external ]; then
        echo "    Сертификат: $SELFMASK_CERT_DIR"
    else
        echo -e "    Email:     ${SELFMASK_CERT_EMAIL}"
    fi
    echo -e "    Сайт:      $(_selfmask_template_label "${SELFMASK_SITE_SOURCE:-stub}")"
    echo -e "    Каталог:   ${SELFMASK_SITE_DIR}"
    echo -e "    Backend:   127.0.0.1:${SELFMASK_NGINX_BACKEND_PORT}"
    echo -e "    TLS:       TLSv1.3 (PQ)"
    echo -e "    Порт прокси: ${PROXY_PORT:-443}"
    echo ""

    echo -en "  ${BOLD}Продолжить настройку? [Y/n]:${NC} "
    local _yn
    read_line _yn
    [[ "$_yn" =~ ^[nN] ]] && return 1

    return 0
}

_selfmask_install_deps() {
    log_info "Установка зависимостей..."

    local _os _missing=() _pkg
    _os=$(detect_os)

    if [ "${SELFMASK_CERT_MODE:-letsencrypt}" = letsencrypt ] || front_needs_http80 2>/dev/null; then
        command -v certbot &>/dev/null || _missing+=("certbot")
    fi
    # Имена пакетов зависят от дистрибутива: libpcre2-8-0/zlib1g у Debian,
    # pcre2/zlib у RHEL и Alpine, ca-certificates везде одинаково.
    case "$_os" in
        rhel)
            rpm -q pcre2 &>/dev/null 2>&1 || _missing+=("pcre2")
            rpm -q zlib &>/dev/null 2>&1 || _missing+=("zlib")
            rpm -q ca-certificates &>/dev/null 2>&1 || _missing+=("ca-certificates")
            ;;
        alpine)
            apk info -e pcre2 &>/dev/null 2>&1 || _missing+=("pcre2")
            apk info -e zlib &>/dev/null 2>&1 || _missing+=("zlib")
            apk info -e ca-certificates &>/dev/null 2>&1 || _missing+=("ca-certificates")
            ;;
        *)
            dpkg -s libpcre2-8-0 &>/dev/null 2>&1 || _missing+=("libpcre2-8-0")
            dpkg -s zlib1g &>/dev/null 2>&1 || _missing+=("zlib1g")
            dpkg -s ca-certificates &>/dev/null 2>&1 || _missing+=("ca-certificates")
            ;;
    esac

    if [ ${#_missing[@]} -gt 0 ]; then
        case "$_os" in
            rhel)
                _pkg=$(command -v dnf || command -v yum) || {
                    log_error "Нет dnf/yum — установите вручную: ${_missing[*]}"
                    return 1
                }
                "$_pkg" install -y "${_missing[@]}" || {
                    log_error "Не удалось установить зависимости: ${_missing[*]}"
                    log_info "certbot на RHEL и AlmaLinux берётся из EPEL: dnf install epel-release && dnf install certbot"
                    return 1
                }
                ;;
            alpine)
                apk add --no-cache "${_missing[@]}" || {
                    log_error "Не удалось установить зависимости: ${_missing[*]}"
                    return 1
                }
                ;;
            *)
                _wait_apt
                apt-get update -qq || true
                apt-get install -y -qq "${_missing[@]}" || {
                    log_error "Не удалось установить зависимости: ${_missing[*]}"
                    return 1
                }
                ;;
        esac
    fi

    log_success "Зависимости установлены"
}

_selfmask_install_pq_nginx() {
    local _prefix="${SELFMASK_PQ_PREFIX}"
    # Заглушке нужен nginx, проверке домена — openssl. Пакеты разные: системный
    # nginx бывает с OpenSSL 3.5+, когда CLI openssl ещё старый.
    local _need="${1:-nginx}"
    # force — качать нашу сборку в любом случае. Нужен, когда системного nginx
    # или уже стоящего не хватает по возможностям (например, нет stream).
    local _force="${2:-}"
    if [ "$_need" = "nginx" ] && ! front_is nginx; then
        front_install "$_force"
        return
    fi

    # Системный nginx с OpenSSL 3.5.0+ умеет X25519MLKEM768 сам — качать свою
    # сборку незачем. Каталоги под конфиг и логи всё равно готовим: запускаем
    # его со своим конфигом, чтобы не трогать чужой /etc/nginx.
    if [ "$_need" = "nginx" ] && [ "$_force" != "force" ] && _system_nginx_has_pq \
       && { ! _selfmask_web_needs_stream || _system_nginx_has_stream; }; then
        log_success "Используем $(_selfmask_nginx_source)"
        log_info "Своя сборка nginx не нужна — обновления придут из дистрибутива"
        mkdir -p /var/log/mtproxyl-nginx /var/lib/mtproxyl-nginx/{body,proxy,fastcgi} /var/lock
        mkdir -p "${_prefix}/logs" "${_prefix}/conf"
        return 0
    fi

    if [ "$_force" != "force" ] && [ -x "$(_selfmask_pq_nginx_bin)" ] && [ -x "$(_selfmask_pq_openssl_bin)" ]; then
        local _ver
        _ver=$("$(_selfmask_pq_openssl_bin)" version 2>/dev/null | awk '{print $2}')
        log_success "PQ nginx уже установлен (OpenSSL ${_ver:-?})"
        return 0
    fi

    _selfmask_replace_pq_nginx
}

_selfmask_replace_pq_nginx() (
    local _prefix="$SELFMASK_PQ_PREFIX" _arch _stage _archive _url _sha _next
    local _nginx _openssl _info _ssl _pid _conf _restart=false
    _arch=$(_front_arch) || { log_error "Архитектура не поддерживается"; return 1; }
    _stage=$(mktemp -d "${_prefix%/*}/.mtproxyl-pq.XXXXXX") || return 1
    trap 'rm -rf -- "$_stage"' EXIT

    _archive="mtproxyl-pq-nginx-${SELFMASK_PQ_NGINX_VERSION}-openssl${SELFMASK_PQ_OPENSSL_VERSION}-linux-${_arch}.tar.gz"
    _url="https://github.com/${GITHUB_REPO}/releases/download/${SELFMASK_PQ_RELEASE_TAG}/${_archive}"
    log_info "Скачивание PQ nginx ${SELFMASK_PQ_NGINX_VERSION} и OpenSSL ${SELFMASK_PQ_OPENSSL_VERSION}..."
    if ! curl -fsSL --max-time 180 "$_url" -o "$_stage/$_archive" ||
       ! curl -fsSL --max-time 30 "$_url.sha256" -o "$_stage/checksum" ||
       ! read -r _sha _ < "$_stage/checksum" ||
       ! [[ "$_sha" =~ ^[[:xdigit:]]{64}$ ]] ||
       ! printf '%s  %s\n' "$_sha" "$_stage/$_archive" | sha256sum -c --status; then
        log_error "Не удалось скачать PQ nginx или проверить SHA256"
        return 1
    fi
    tar xzf "$_stage/$_archive" -C "$_stage" || return 1
    _next="$_stage/opt/mtproxyl-nginx"
    _nginx=$(_selfmask_pq_nginx_bin)
    _openssl=$(_selfmask_pq_openssl_bin)
    if ! _info=$("$_next/sbin/nginx" -V 2>&1) ||
       ! _ssl=$("$_next/bin/openssl" version 2>/dev/null) ||
       [[ "$_info" != *"nginx/${SELFMASK_PQ_NGINX_VERSION}"$'\n'* ||
          "$_info" != *"built with OpenSSL ${SELFMASK_PQ_OPENSSL_VERSION} "* ||
          "$_ssl" != "OpenSSL ${SELFMASK_PQ_OPENSSL_VERSION} "* ]]; then
        log_error "Не удалось проверить версии nginx и OpenSSL в архиве"
        return 1
    fi

    # Служба MTProxyL может использовать системный nginx. Обновляем только свой бинарник.
    _pid=$(systemctl show "$SELFMASK_PQ_SERVICE" -p MainPID --value 2>/dev/null) || _pid=""
    if [[ "$_pid" =~ ^[1-9][0-9]*$ ]] && [ "/proc/${_pid}/exe" -ef "$_nginx" ]; then
        _conf=$(_selfmask_pq_conf)
        "$_next/sbin/nginx" -t -c "$_conf" || { log_error "Новая сборка не приняла конфиг nginx"; return 1; }
        _restart=true
    fi

    mkdir -p /var/log/mtproxyl-nginx /var/lib/mtproxyl-nginx/{body,proxy,fastcgi} /var/lock \
        "$_prefix"/{sbin,bin,logs,conf,html} || return 1
    if [ -e "$_nginx" ]; then cp -p "$_nginx" "$_stage/old-nginx" || return 1; fi
    if [ -e "$_openssl" ]; then cp -p "$_openssl" "$_stage/old-openssl" || return 1; fi
    # Действующие сертификаты, конфиг и вспомогательные файлы остаются на месте.
    cp -an "$_next/conf/." "$_prefix/conf/" || return 1
    cp -an "$_next/html/." "$_prefix/html/" || return 1
    if ! mv -f "$_next/sbin/nginx" "$_nginx" ||
       ! mv -f "$_next/bin/openssl" "$_openssl" ||
       { $_restart && ! systemctl restart "$SELFMASK_PQ_SERVICE"; }; then
        if [ -e "$_stage/old-nginx" ]; then mv -f "$_stage/old-nginx" "$_nginx"; else rm -f "$_nginx"; fi
        if [ -e "$_stage/old-openssl" ]; then mv -f "$_stage/old-openssl" "$_openssl"; else rm -f "$_openssl"; fi
        if $_restart; then
            systemctl restart "$SELFMASK_PQ_SERVICE" || log_error "Не удалось запустить прежний nginx"
        fi
        log_error "Не удалось обновить PQ nginx"
        return 1
    fi
    log_success "PQ nginx ${SELFMASK_PQ_NGINX_VERSION} установлен (OpenSSL ${SELFMASK_PQ_OPENSSL_VERSION})"
)

_selfmask_update_bundled_pq() {
    local _nginx _ssl
    [ -x "$(_selfmask_pq_nginx_bin)" ] || [ -x "$(_selfmask_pq_openssl_bin)" ] || return 0
    _nginx=$("$(_selfmask_pq_nginx_bin)" -v 2>&1) || _nginx=""
    _nginx="${_nginx##*nginx/}"
    _ssl=$("$(_selfmask_pq_openssl_bin)" version 2>/dev/null | awk '{print $2}') || _ssl=""
    if [[ "$_nginx" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$_ssl" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] &&
       _version_ge "$_nginx" "$SELFMASK_PQ_NGINX_VERSION" &&
       _version_ge "$_ssl" "$SELFMASK_PQ_OPENSSL_VERSION"; then
        return 0
    fi
    _selfmask_replace_pq_nginx
}

_selfmask_install_pq_service() {
    local _conf="${1:-$(_selfmask_pq_conf)}" _nginx_bin
    _nginx_bin="$(_selfmask_nginx_bin_for_conf "$_conf")"
    local _limit=""
    if [ -n "${NGINX_WORKER_RLIMIT_NOFILE:-}" ] && [ "$_conf" != "${NGINX_CUSTOM_FILE:-}" ]; then
        _selfmask_nginx_limits_valid "${NGINX_WORKER_CONNECTIONS:-}" "$NGINX_WORKER_RLIMIT_NOFILE" || return 1
        _limit="LimitNOFILE=$NGINX_WORKER_RLIMIT_NOFILE"
    fi
    cat > "/etc/systemd/system/${SELFMASK_PQ_SERVICE}" << EOF
[Unit]
Description=MTProxyL PQ nginx for selfmask
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
${_limit}
ExecStartPre=${_nginx_bin} -t -c ${_conf}
ExecStart=${_nginx_bin} -c ${_conf} -g 'daemon off;'
ExecReload=/bin/kill -HUP \$MAINPID
ExecStop=/bin/kill -QUIT \$MAINPID
Restart=on-failure
RestartSec=3
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable "${SELFMASK_PQ_SERVICE}" &>/dev/null || true
}

SELFMASK_SYSTEM_NGINX_WAS_ACTIVE="false"
SELFMASK_PANEL_WAS_ACTIVE="false"

_selfmask_stop_own_nginx() {
    # Порт 80 держит и Caddy/HAProxy — свой держатель занятым не считаем.
    local _f
    for _f in caddy haproxy; do front_stop "$_f"; done
    if systemctl is-active "${SELFMASK_PQ_SERVICE}" &>/dev/null 2>&1; then
        log_info "Останавливаем предыдущий экземпляр PQ nginx"
        systemctl stop "${SELFMASK_PQ_SERVICE}" &>/dev/null || true
    fi

    # На всякий случай убиваем только наш nginx
    pkill -f "${SELFMASK_PQ_PREFIX}/sbin/nginx" 2>/dev/null || true
}

_selfmask_free_ports() {
    # 1. Останавливаем наш PQ nginx если он уже запущен
    _selfmask_stop_own_nginx

    # При самоподписанном Selfmask порт 80 может требоваться сертификату WEB.
    front_needs_http80 || return 0

    if [ -n "${PROXY_BIND_IP:-}" ]; then
        is_port_available 80 "$PROXY_BIND_IP" && return 0
        log_error "Порт ${PROXY_BIND_IP}:80 занят: привяжите соседнюю службу к её IP вместо 0.0.0.0"
        show_port_listener 80
        return 1
    fi

    # 2. Проверяем занят ли порт 80 кем-то ещё.
    # Вывод в переменную, а не пайп в grep -q: grep закрывает пайп, источник
    # ловит SIGPIPE и под pipefail пайплайн ненулевой при найденном совпадении.
    local _port80_busy="false"
    local _listen_out=""
    if command -v ss &>/dev/null; then
        _listen_out=$(ss -tln 2>/dev/null)
    elif command -v netstat &>/dev/null; then
        _listen_out=$(netstat -tln 2>/dev/null)
    fi
    printf '%s\n' "$_listen_out" | awk '{print $4}' | grep -qE '(^|:|])80$' && _port80_busy="true"

    # Если порт 80 свободен — отлично
    [ "$_port80_busy" != "true" ] && return 0

    # 3. Если активен системный nginx — спрашиваем пользователя
    local _unit_files; _unit_files=$(systemctl list-unit-files 2>/dev/null)
    if printf '%s\n' "$_unit_files" | grep -q '^nginx\.service' && systemctl is-active nginx &>/dev/null 2>&1; then
        echo ""
        log_warn "Обнаружен системный nginx, который использует порт 80"
        echo -e "  ${DIM}Selfmask требует порт 80 для Let's Encrypt и http→https redirect.${NC}"
        echo -e "  ${DIM}Если остановить системный nginx, его сайты/панели временно станут недоступны.${NC}"
        echo ""
        echo -en "  ${BOLD}Временно остановить системный nginx? [y/N]:${NC} "
        local _yn
        read_line _yn
        if [[ "$_yn" =~ ^[yY] ]]; then
            SELFMASK_SYSTEM_NGINX_WAS_ACTIVE="true"
            systemctl stop nginx &>/dev/null || {
                log_error "Не удалось остановить системный nginx"
                return 1
            }
            log_info "Системный nginx временно остановлен"
            return 0
        else
            log_error "Настройка selfmask отменена: порт 80 занят системным nginx"
            return 1
        fi
    fi

    # 4. Веб-панель держит порт 80 постоянно ради своего Let's Encrypt.
    # Тот же вопрос, что для системного nginx.
    if printf '%s\n' "$_unit_files" | grep -q '^mtproxyl-panel\.service' && systemctl is-active mtproxyl-panel &>/dev/null 2>&1; then
        # Под ASSUME_YES эту команду зовёт сама панель: остановив её, systemd
        # убьёт и наш процесс — она останется выключенной. Отказываем явно.
        if [ "${MTPROXYL_ASSUME_YES:-}" = "1" ]; then
            log_error "Порт 80 занят веб-панелью MTProxyL-Panel — не могу остановить её автоматически"
            log_info "Остановите панель вручную (sudo systemctl stop mtproxyl-panel), повторите"
            log_info "selfmask apply, затем запустите панель обратно (sudo systemctl start mtproxyl-panel)"
            return 1
        fi
        echo ""
        log_warn "Порт 80 занят веб-панелью MTProxyL-Panel (её собственный Let's Encrypt)"
        echo -e "  ${DIM}Selfmask требует порт 80 для своего Let's Encrypt и http→https redirect.${NC}"
        echo -e "  ${DIM}Панель будет недоступна на несколько секунд, пока сертификат не выпущен.${NC}"
        echo ""
        echo -en "  ${BOLD}Временно остановить панель? [y/N]:${NC} "
        local _yn
        read_line _yn
        if [[ "$_yn" =~ ^[yY] ]]; then
            SELFMASK_PANEL_WAS_ACTIVE="true"
            systemctl stop mtproxyl-panel &>/dev/null || {
                log_error "Не удалось остановить mtproxyl-panel"
                return 1
            }
            log_info "Панель временно остановлена"
            return 0
        else
            log_error "Настройка selfmask отменена: порт 80 занят панелью"
            return 1
        fi
    fi

    # 5. Если занят чем-то ещё — просто сообщаем
    log_error "Порт 80 уже занят другим процессом"
    log_info "Освободите порт 80 и повторите настройку selfmask"
    return 1
}

_selfmask_restore_port80_holders() {
    if [ "${SELFMASK_SYSTEM_NGINX_WAS_ACTIVE:-false}" = "true" ]; then
        log_info "Возвращаем системный nginx в исходное состояние..."
        systemctl start nginx &>/dev/null || log_warn "Не удалось снова запустить системный nginx"
        SELFMASK_SYSTEM_NGINX_WAS_ACTIVE="false"
    fi
    if [ "${SELFMASK_PANEL_WAS_ACTIVE:-false}" = "true" ]; then
        log_info "Возвращаем веб-панель в исходное состояние..."
        systemctl start mtproxyl-panel &>/dev/null || log_warn "Не удалось снова запустить mtproxyl-panel"
        SELFMASK_PANEL_WAS_ACTIVE="false"
    fi
}

# Статические файлы и исходники выбранной сборки. Ничего из пакета не запускаем на сервере.
_selfmask_fetch_mekodoom() (
    set -o pipefail
    local _work="$1" _base="$2" _url _name _hash _path
    local _fw="https://raw.githubusercontent.com/hakyong-tae/freedoom-web/f43c98de3f6a912b38540dbc91fd98b1b024758e"
    local _dw="ddf0347a4fc115b11ffb1c5710768b7c47c46698"
    cd "$_work" || return 1
    mkdir meko-v1 || return 1
    while read -r _hash _name _url; do
        case "$_name" in
            index.html|*.wad|index.wasm|index.data) _path="$_name" ;;
            *) _path="meko-v1/$_name" ;;
        esac
        curl -fsSL --connect-timeout 8 --max-time 60 --retry 1 --max-filesize 32000000 \
            -o "$_path" "$_url" && printf '%s  %s\n' "$_hash" "$_path" | sha256sum -c --status - || {
            log_error "MEKODOOM — не удалось загрузить или проверить $_name"
            return 1
        }
    done <<EOF
3ec1902e6fb67b3598fb0cd886e1fb01d3af27b6e02428f37387e19959c57a0c index.html $_base/index.html
00602e6b19696596aabd6484e1894cbf978ce577809936363c4904e706903756 cover.webp $_base/cover.webp
4088cc426bd025f424975ea7185b71dea6e57dfc167beeb7bc6ee1e8be613920 play.js $_base/play.js
db3a5dff69b2a3643aa77475da4a077c7cefd28c15ff15fa2ad74a89d5e9d817 face.js $_base/face.js
8b62338abebf52845383d9fbe8fbe37b7be84363cfa9acd4eb3931f3a91afd40 style.css $_base/style.css
2815783fb1729c1c74c0160ac616e1144964671444d2e1df136f77707e6e6004 engine.patch $_fw/engine-patches/0001-verse8-rewarded-revive.patch
342324242e09f998bdac17db3801ade65d33d22bcadde67595494d51a6e7437e dwasm.tar.gz https://codeload.github.com/GMH-Code/Dwasm/tar.gz/$_dw
7323bcc168c5a45ff10749b339960e98314740a734c30d4b9f3337001f9e703d freedoom1.wad $_fw/public/freedoom1.wad
7c62f2c520769c798774f416637eec4921e5f0aafdac1245ae7c8a8cf65fe102 FREEDOOM-COPYING.txt $_fw/public/FREEDOOM-COPYING.txt
72364333d295c598d75ef9553d3b3661ad0b60e27271c87b7637c74b2f46918a FREEDOOM-CREDITS.txt $_fw/public/FREEDOOM-CREDITS.txt
1cba07ce0f6d1366d84b7cc62b76966ba79075e5f379c1e230c3ff0635fa789f GPL.txt https://raw.githubusercontent.com/GMH-Code/Dwasm/$_dw/COPYING
5643fb92207c8c10721293dddd29f7b50e7c531d6d3463f278419e830f137946 index.data $_fw/public/index.data
1c3e98ba538066213d1abf214564ed2b7bdfffe000f2bb80b4454b7920612127 index.js $_fw/public/index.js
66db2a1e0eacaa02d530bb27cb71c3b274af5a92701245f9d6556a9425b9c194 index.wasm $_fw/public/index.wasm
4f83e13781236030ce176a42d7fd42a162527bb597864f773cec0de6d21cf0c7 build.txt $_fw/engine-patches/README.md
EOF
    cat freedoom1.wad index.wasm index.data | gzip -6n > phase1.bin || return 1
    split -d -n 16 phase1.bin meko-v1/part || return 1
    printf '%s\n' 'MTProxyL MEKODOOM v1' > meko-v1/owner.txt
)

_selfmask_mekodoom_managed() {
    [ ! -L "$1" ] && [ -f "$1/owner.txt" ] && grep -qxF 'MTProxyL MEKODOOM v1' "$1/owner.txt"
}

_selfmask_deploy_mekodoom() (
    local _site="$SELFMASK_SITE_DIR" _work _stage _old=false
    if { [ -e "$_site/meko-v1" ] || [ -L "$_site/meko-v1" ]; } && ! _selfmask_mekodoom_managed "$_site/meko-v1"; then
        log_error "Каталог meko-v1 занят пользовательскими файлами"
        return 1
    fi
    log_info "MEKODOOM — скачивание и проверка игры (около 34 МБ)..."
    _work=$(mktemp -d) || return 1
    trap 'rm -rf -- "$_work"' EXIT
    _selfmask_fetch_mekodoom "$_work" "$1/mekodoom" || return 1
    _stage=$(mktemp -d "$_site/.meko.XXXXXXXX") || return 1
    trap 'rm -rf -- "$_work" "$_stage"' EXIT
    cp -R "$_work"/{index.html,meko-v1} "$_stage/" || return 1
    chmod 755 "$_stage/meko-v1" && chmod 644 "$_stage"/{index.html,meko-v1/*} || return 1
    if [ -d "$_site/meko-v1" ]; then
        mv -T "$_site/meko-v1" "$_stage/previous" || return 1
        _old=true
    fi
    if ! mv -T "$_stage/meko-v1" "$_site/meko-v1" ||
       ! mv -T "$_stage/index.html" "$_site/index.html"; then
        _selfmask_mekodoom_managed "$_site/meko-v1" && rm -rf -- "$_site/meko-v1"
        [ "$_old" = false ] || mv -T "$_stage/previous" "$_site/meko-v1"
        return 1
    fi
    log_success "MEKODOOM установлен"
)

_selfmask_deploy_site() {
    log_info "Развёртывание сайта-маски..."

    mkdir -p "$SELFMASK_SITE_DIR"
    local _src="${SELFMASK_SITE_SOURCE:-stub}"
    local _templates_base="${GITHUB_RAW}/templates_html"

    case "$_src" in
        stub)
            _selfmask_download_builtin_template "${_templates_base}/stub.html" || _selfmask_fallback_stub
            ;;
        filemanager)
            _selfmask_download_builtin_template "${_templates_base}/filemanager.html" || _selfmask_fallback_stub
            ;;
        catrunner)
            _selfmask_download_builtin_template "${_templates_base}/catrunner.html" || _selfmask_fallback_stub
            ;;
        mekodoom)
            _selfmask_deploy_mekodoom "$_templates_base" || return 1
            ;;
        mekorunner)
            _selfmask_download_builtin_template "${_templates_base}/mekorunner.html" || _selfmask_fallback_stub
            ;;
        http*)
            _selfmask_download_template "$_src" || _selfmask_fallback_stub
            ;;
        /*)
            _selfmask_copy_local_site "$_src" || _selfmask_fallback_stub
            ;;
    esac

    rm -f "${SELFMASK_SITE_DIR}/mtproxyl-decoy.css" "${SELFMASK_SITE_DIR}/mtproxyl-decoy.js" \
          "${SELFMASK_SITE_DIR}/mtproxyl-web-inline.css" "${SELFMASK_SITE_DIR}/mtproxyl-web-inline.js"

    if [ "$_src" != mekodoom ] && _selfmask_mekodoom_managed "$SELFMASK_SITE_DIR/meko-v1"; then
        rm -f -- "$SELFMASK_SITE_DIR"/meko-v1/{part[01][0-9],owner.txt,cover.webp,index.js,play.js,face.js,style.css,build.txt,engine.patch,dwasm.tar.gz,GPL.txt,FREEDOOM-COPYING.txt,FREEDOOM-CREDITS.txt}
        rmdir -- "$SELFMASK_SITE_DIR/meko-v1" 2>/dev/null || true
    fi
    _selfmask_deploy_site_extras

    chown -R www-data:www-data "$SELFMASK_SITE_DIR" 2>/dev/null || true
    chmod -R 755 "$SELFMASK_SITE_DIR" 2>/dev/null || true
}

# Обычный сайт отвечает своей страницей на неизвестный путь и держит
# robots.txt с favicon. Пустой 404 и голый nginx на этих путях выдавали
# заглушку не хуже уникального CSP.
# Суммы 404, которые MTProxyL писал сам: такую страницу пересобираем под
# текущий шаблон, а исправленную пользователем не трогаем.
SELFMASK_404_SUMS="${INSTALL_DIR}/.site-404.sums"
# До 1.6.26 страница брала оформление из /style.css сайта, а у шаблонов-игр
# там стили только для игры: текст выходил чёрным на тёмном фоне.
SELFMASK_404_LEGACY_SHA="d15c6399d1a9bc15960374236aaf630f6b42c6cea95142cd4920b6888322c863"

_selfmask_404_is_ours() {
    local _f="$1" _sum
    [ -s "$_f" ] || return 0
    _sum=$(sha256sum "$_f" 2>/dev/null | cut -d' ' -f1)
    [ "$_sum" = "$SELFMASK_404_LEGACY_SHA" ] && return 0
    awk -v f="$_f" -v s="$_sum" '$1 == f && $2 == s { found = 1 } END { exit !found }' \
        "$SELFMASK_404_SUMS" 2>/dev/null
}

# Фон сайта: правило body в style.css или index.html, либо bg-[#…] у Tailwind.
_selfmask_site_bg() {
    local _dir="$1" _bg
    _bg=$(cat "${_dir}/style.css" "${_dir}/index.html" 2>/dev/null | tr -d '\n' \
        | grep -oE '(^|[^-a-zA-Z0-9_])body[^{]*\{[^}]*background(-color)?:[[:space:]]*#[0-9a-fA-F]{3,6}' \
        | grep -oE '#[0-9a-fA-F]{3,6}$' | head -1)
    [ -n "$_bg" ] || _bg=$(grep -oE '<body[^>]*bg-\[#[0-9a-fA-F]{3,6}\]' "${_dir}/index.html" 2>/dev/null \
        | grep -oE '#[0-9a-fA-F]{3,6}' | head -1)
    printf '%s' "$_bg"
}

# Страница 404 со своими стилями: у сайта может не быть общих стилей для
# обычного текста. Фон берём у сайта, цвет текста — по его яркости.
_selfmask_write_404() {
    local _dir="$1" _n="${2:-0}" _f="${1}/404.html" _bg _hex _fg _muted _accent _title _text _sum
    _selfmask_404_is_ours "$_f" || return 0
    _bg=$(_selfmask_site_bg "$_dir"); _hex="${_bg#\#}"
    [ "${#_hex}" -eq 3 ] && _hex="${_hex:0:1}${_hex:0:1}${_hex:1:1}${_hex:1:1}${_hex:2:1}${_hex:2:1}"
    [ "${#_hex}" -eq 6 ] || _hex="f5f6f8"
    local -a _accents=("#4f8cff" "#22a06b" "#e08a00" "#e5484d" "#8b5cf6" "#0e9f9a")
    _accent="${_accents[$(( _n % 6 ))]}"
    if (( (16#${_hex:0:2} * 299 + 16#${_hex:2:2} * 587 + 16#${_hex:4:2} * 114) / 1000 < 128 )); then
        _fg="#e6e8ee"; _muted="#9aa3b5"
    else
        _fg="#1f2330"; _muted="#5b6272"
    fi
    case $(( _n % 3 )) in
        0) _title="Страница не найдена"; _text="Такой страницы здесь нет. Проверьте адрес или вернитесь на главную." ;;
        1) _title="Ничего не нашлось"; _text="Возможно, страница переехала или адрес набран с ошибкой." ;;
        *) _title="Страница не найдена"; _text="Ссылка устарела или адрес введён неверно." ;;
    esac
    cat > "$_f" << HTML_EOF
<!doctype html>
<html lang="ru">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${_title}</title>
<style>
html,body{margin:0;min-height:100%}
body{display:flex;align-items:center;justify-content:center;min-height:100vh;padding:24px;box-sizing:border-box;background:#${_hex};color:${_fg};font-family:system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;text-align:center}
main{max-width:460px}
.code{font-size:72px;font-weight:800;line-height:1;letter-spacing:4px;color:${_accent}}
h1{font-size:22px;margin:16px 0 8px}
p{margin:0 0 24px;line-height:1.5;color:${_muted}}
a{display:inline-block;padding:10px 22px;border-radius:10px;background:${_accent};color:#fff;text-decoration:none;font-weight:600}
footer{margin-top:40px;font-size:12px;color:${_muted}}
</style>
</head>
<body>
<main>
<div class="code">404</div>
<h1>${_title}</h1>
<p>${_text}</p>
<a href="/">На главную</a>
<footer>&copy; 2026</footer>
</main>
</body>
</html>
HTML_EOF
    chmod 644 "$_f" 2>/dev/null || true
    _sum=$(sha256sum "$_f" 2>/dev/null | cut -d' ' -f1)
    [ -n "$_sum" ] || return 0
    { awk -v f="$_f" '$1 != f' "$SELFMASK_404_SUMS" 2>/dev/null; printf '%s %s\n' "$_f" "$_sum"; } \
        > "${SELFMASK_404_SUMS}.tmp" && mv -f "${SELFMASK_404_SUMS}.tmp" "$SELFMASK_404_SUMS"
}

_selfmask_deploy_site_extras() {
    local _dir="${1:-$SELFMASK_SITE_DIR}" _seed _d1 _d2
    [ -d "$_dir" ] || return 0
    _seed=$(printf 'site%s' "$(web_fp_seed 2>/dev/null)" | md5sum 2>/dev/null | cut -c1-2)
    _d1=$(( 16#${_seed:0:1} )); _d2=$(( 16#${_seed:1:1} ))

    _selfmask_write_404 "$_dir" "$_d2"

    if [ ! -e "${_dir}/robots.txt" ]; then
        case $(( _d1 % 3 )) in
            0) printf 'User-agent: *\nDisallow:\n' > "${_dir}/robots.txt" ;;
            1) printf 'User-agent: *\nAllow: /\n' > "${_dir}/robots.txt" ;;
            *) printf 'User-agent: *\nDisallow: /admin/\nDisallow: /private/\n' > "${_dir}/robots.txt" ;;
        esac
    fi

    [ -e "${_dir}/favicon.ico" ] || _selfmask_write_favicon "${_dir}/favicon.ico" "$_d2"
}

# 16×16 однотонная иконка: заголовок ICO, BITMAPINFOHEADER, пиксели BGRA и
# пустая AND-маска. Цвет берём из seed установки.
_selfmask_write_favicon() {
    local _f="$1" _n="${2:-0}" _i _r _g _b _px
    _r=$(( 32 + (_n * 13) % 190 )); _g=$(( 48 + (_n * 29) % 170 )); _b=$(( 64 + (_n * 47) % 160 ))
    {
        printf '\x00\x00\x01\x00\x01\x00\x10\x10\x00\x00\x01\x00\x20\x00\x68\x04\x00\x00\x16\x00\x00\x00'
        printf '\x28\x00\x00\x00\x10\x00\x00\x00\x20\x00\x00\x00\x01\x00\x20\x00\x00\x00\x00\x00'
        printf '\x00\x04\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00'
        _px=$(printf '\\x%02x\\x%02x\\x%02x\\xff' "$_b" "$_g" "$_r")
        for (( _i = 0; _i < 256; _i++ )); do printf "$_px"; done
        for (( _i = 0; _i < 64; _i++ )); do printf '\x00'; done
    } > "$_f"
}

_selfmask_download_builtin_template() {
    _selfmask_download_template "$1" || return 1
    rm -f "${SELFMASK_SITE_DIR}/mtproxyl-decoy.css" "${SELFMASK_SITE_DIR}/mtproxyl-decoy.js" \
          "${SELFMASK_SITE_DIR}/style.css" "${SELFMASK_SITE_DIR}/app.js"
    _selfmask_externalize_inline_assets style app
}

_selfmask_externalize_tag() {
    local _html="$1" _tag="$2" _asset="$3" _replacement="$4" _counts _tmp _asset_tmp

    _counts=$(awk -v tag="$_tag" '
        BEGIN { open_re = "<" tag "[[:space:]]*>"; close_re = "</" tag "[[:space:]]*>" }
        {
            line = tolower($0)
            while (match(line, open_re)) { opens++; line = substr(line, RSTART + RLENGTH) }
            line = tolower($0)
            while (match(line, close_re)) { closes++; line = substr(line, RSTART + RLENGTH) }
        }
        END { print opens + 0 ":" closes + 0 }
    ' "$_html") || return 1
    [ "$_counts" = "1:1" ] || return 0

    _tmp=$(_mktemp "$SELFMASK_SITE_DIR") || return 1
    _asset_tmp=$(_mktemp "$SELFMASK_SITE_DIR") || { rm -f "$_tmp"; return 1; }
    if ! awk -v tag="$_tag" -v asset="$_asset_tmp" -v replacement="$_replacement" '
        BEGIN { open_re = "<" tag "[[:space:]]*>"; close_re = "</" tag "[[:space:]]*>" }
        {
            line = $0
            out = ""
            while (1) {
                if (!inside) {
                    if (match(tolower(line), open_re)) {
                        out = out substr(line, 1, RSTART - 1) replacement
                        line = substr(line, RSTART + RLENGTH)
                        inside = 1
                        continue
                    }
                    out = out line
                    break
                }
                if (match(tolower(line), close_re)) {
                    print substr(line, 1, RSTART - 1) >> asset
                    line = substr(line, RSTART + RLENGTH)
                    inside = 0
                    continue
                }
                print line >> asset
                break
            }
            print out
        }
        END { if (inside) exit 1 }
    ' "$_html" > "$_tmp"; then
        rm -f "$_tmp" "$_asset_tmp"
        return 1
    fi

    mv "$_asset_tmp" "$_asset" || { rm -f "$_tmp" "$_asset_tmp"; return 1; }
    mv "$_tmp" "$_html" || return 1
}

_selfmask_has_inline_assets() {
    awk '
        {
            line = tolower($0)
            if (line ~ /<style([[:space:]>])/) found = 1
            while (match(line, /<script[^>]*>/)) {
                tag = substr(line, RSTART, RLENGTH)
                if (tag !~ /[[:space:]]src[[:space:]]*=/) found = 1
                line = substr(line, RSTART + RLENGTH)
            }
        }
        END { exit found ? 0 : 1 }
    ' "$1"
}

_selfmask_externalize_inline_assets() {
    local _style_base="${1:-style}" _script_base="${2:-app}"
    local _html="${SELFMASK_SITE_DIR}/index.html" _tmp _legacy_login="false" _script_tag
    [ -f "$_html" ] || return 1

    if [ "${SELFMASK_SITE_SOURCE:-stub}" = "filemanager" ] \
       && grep -q 'onsubmit="return tryLogin()"' "$_html"; then
        _legacy_login="true"
        _tmp=$(_mktemp "$SELFMASK_SITE_DIR") || return 1
        awk '{gsub(/ onsubmit="return tryLogin\(\)"/, ""); print}' "$_html" > "$_tmp"
        mv "$_tmp" "$_html"
    fi

    _selfmask_externalize_tag \
        "$_html" style "${SELFMASK_SITE_DIR}/${_style_base}.css" \
        "<link rel=\"stylesheet\" href=\"/${_style_base}.css\">" || return 1

    _script_tag="<script src=\"/${_script_base}.js\"></script>"
    case "${SELFMASK_SITE_SOURCE:-stub}" in
        stub|filemanager|catrunner|mekorunner|mekodoom)
            _script_tag="<script src=\"/${_script_base}.js\" defer></script>" ;;
    esac
    _selfmask_externalize_tag \
        "$_html" script "${SELFMASK_SITE_DIR}/${_script_base}.js" "$_script_tag" || return 1

    if [ "$_legacy_login" = "true" ] && [ -f "${SELFMASK_SITE_DIR}/${_script_base}.js" ]; then
        cat >> "${SELFMASK_SITE_DIR}/${_script_base}.js" <<'JS_EOF'
document.getElementById('lf').addEventListener('submit',function(e){
  e.preventDefault();
  tryLogin();
});
JS_EOF
    fi

    chmod 644 "$_html" 2>/dev/null || return 1
    [ ! -f "${SELFMASK_SITE_DIR}/${_style_base}.css" ] || \
        chmod 644 "${SELFMASK_SITE_DIR}/${_style_base}.css" 2>/dev/null || return 1
    [ ! -f "${SELFMASK_SITE_DIR}/${_script_base}.js" ] || \
        chmod 644 "${SELFMASK_SITE_DIR}/${_script_base}.js" 2>/dev/null || return 1
}

_selfmask_migrate_asset_names() {
    local _html="${SELFMASK_SITE_DIR}/index.html" _old="$1" _style="$2" _script="$3"
    [ -f "$_html" ] || return 0
    if grep -q "/${_old}.css" "$_html"; then
        [ ! -f "${SELFMASK_SITE_DIR}/${_old}.css" ] \
            || mv -f "${SELFMASK_SITE_DIR}/${_old}.css" "${SELFMASK_SITE_DIR}/${_style}.css"
        sed -i "s|/${_old}\\.css|/${_style}.css|g" "$_html"
    fi
    if grep -q "/${_old}.js" "$_html"; then
        [ ! -f "${SELFMASK_SITE_DIR}/${_old}.js" ] \
            || mv -f "${SELFMASK_SITE_DIR}/${_old}.js" "${SELFMASK_SITE_DIR}/${_script}.js"
        sed -i "s|/${_old}\\.js|/${_script}.js|g" "$_html"
    fi
}

selfmask_prepare_web_decoy() {
    [ "${WEB_DECOY_MODE:-empty}" = "static_directory" ] || return 0
    [ -e "${SELFMASK_SITE_DIR}/404.html" ] \
        || install -m 0644 /dev/null "${SELFMASK_SITE_DIR}/404.html" || return 1
    case "${SELFMASK_SITE_SOURCE:-stub}" in
        stub|filemanager|catrunner|mekorunner|mekodoom)
            _selfmask_migrate_asset_names mtproxyl-decoy style app
            _selfmask_externalize_inline_assets style app || return 1
            ;;
        *)
            _selfmask_migrate_asset_names mtproxyl-web-inline inline-style inline-script
            _selfmask_externalize_inline_assets inline-style inline-script || return 1
            ;;
    esac
    case "${SELFMASK_SITE_SOURCE:-stub}" in
        stub|filemanager|catrunner|mekorunner|mekodoom) return 0 ;;
    esac
    if _selfmask_has_inline_assets "${SELFMASK_SITE_DIR}/index.html"; then
        log_warn "WEB: в пользовательской заглушке остался inline CSS или JavaScript"
        log_info "Вынесите сложные inline-блоки в отдельные локальные .css/.js файлы"
    fi
}

_selfmask_url_is_public() {
    local _url="$1"
    if command -v python3 >/dev/null 2>&1; then
        python3 -I - "$_url" <<'PY' >/dev/null 2>&1
import ipaddress, socket, sys, urllib.parse
u = urllib.parse.urlparse(sys.argv[1])
if u.scheme not in ("http", "https") or not u.hostname:
    sys.exit(1)
host = u.hostname.lower().rstrip(".")
if host in ("localhost", "localhost.localdomain") or host.endswith(".localhost"):
    sys.exit(1)
def bad(ip):
    return ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_multicast or ip.is_reserved or ip.is_unspecified
try:
    ip = ipaddress.ip_address(host)
    sys.exit(1 if bad(ip) else 0)
except ValueError:
    pass
try:
    infos = socket.getaddrinfo(host, u.port or (443 if u.scheme == "https" else 80), type=socket.SOCK_STREAM)
except OSError:
    sys.exit(0)
for fam, _, _, _, sockaddr in infos:
    ip = ipaddress.ip_address(sockaddr[0].split("%")[0])
    if bad(ip):
        sys.exit(1)
PY
        return $?
    fi
    case "$_url" in
        http://127.*|https://127.*|http://localhost*|https://localhost*|http://\[::1\]*|https://\[::1\]*|http://169.254.*|https://169.254.*|http://0.*|https://0.*) return 1 ;;
    esac
    return 0
}

_selfmask_download_template() {
    local _url="$1"
    if ! _selfmask_url_is_public "$_url"; then
        log_error "Скачивание шаблона с локальных и служебных адресов запрещено: ${_url}"
        return 1
    fi
    log_info "Скачивание шаблона: ${_url}"
    if curl -fsSL --proto '=http,https' --max-redirs 3 --max-filesize 5242880 --max-time 15 "$_url" -o "${SELFMASK_SITE_DIR}/index.html" 2>/dev/null; then
        log_success "Шаблон установлен"
        return 0
    else
        log_warn "Не удалось скачать шаблон"
        return 1
    fi
}

_selfmask_fallback_stub() {
    log_info "Создаём встроенную заглушку..."
    rm -f "${SELFMASK_SITE_DIR}/mtproxyl-decoy.css" "${SELFMASK_SITE_DIR}/mtproxyl-decoy.js" \
          "${SELFMASK_SITE_DIR}/style.css" "${SELFMASK_SITE_DIR}/app.js"
    cat > "${SELFMASK_SITE_DIR}/index.html" << 'HTML_EOF'
<!doctype html>
<html lang="ru">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Добро пожаловать</title>
<style>
  body{font-family:system-ui,-apple-system,sans-serif;max-width:680px;margin:80px auto;padding:0 20px;color:#333;background:#fafafa}
  h1{font-size:1.6rem;color:#111}
  p{color:#666;line-height:1.6}
  .footer{margin-top:60px;font-size:.85rem;color:#aaa}
</style>
</head>
<body>
  <h1>Сайт временно недоступен</h1>
  <p>Ведутся технические работы. Пожалуйста, зайдите позже.</p>
  <p class="footer">&copy; 2026</p>
</body>
</html>
HTML_EOF
    _selfmask_externalize_inline_assets style app || return 1
    log_success "Встроенная заглушка создана"
}

_selfmask_open_public_ports() {
    if command -v ufw &>/dev/null && ufw status 2>/dev/null | grep -q "active"; then
        ufw allow 80/tcp &>/dev/null || true
        ufw allow 443/tcp &>/dev/null || true
        log_info "UFW: открыты 80 и 443"
    elif command -v firewall-cmd &>/dev/null && systemctl is-active firewalld &>/dev/null 2>&1; then
        firewall-cmd --permanent --add-port=80/tcp &>/dev/null || true
        firewall-cmd --permanent --add-port=443/tcp &>/dev/null || true
        firewall-cmd --reload &>/dev/null || true
        log_info "firewalld: открыты 80 и 443"
    elif command -v iptables &>/dev/null; then
        iptables -C INPUT -p tcp --dport 80 -j ACCEPT 2>/dev/null || iptables -I INPUT 1 -p tcp --dport 80 -j ACCEPT
        iptables -C INPUT -p tcp --dport 443 -j ACCEPT 2>/dev/null || iptables -I INPUT 1 -p tcp --dport 443 -j ACCEPT
        log_info "iptables: открыты 80 и 443"
    fi
}

# Годен ли лежащий сертификат: оба файла, наш домен, больше 30 дней до
# истечения. Наличия fullchain.pem мало — просроченный файл никуда не девается.
# Доменов может быть несколько: при включённом WEB его имя лежит в том же
# сертификате отдельным SAN, и без него ветка WEB отдавала бы чужое имя.
_selfmask_cert_is_valid() {
    local _dir="$1"; shift
    [ -f "${_dir}/fullchain.pem" ] && [ -f "${_dir}/privkey.pem" ] || return 1

    # Проверить нечем — считаем годным: своей проверкой мы бы только выбросили
    # рабочий сертификат и упёрлись в недельный лимит Let's Encrypt.
    command -v openssl &>/dev/null || return 0

    openssl x509 -in "${_dir}/fullchain.pem" -noout -checkend 2592000 &>/dev/null || return 1

    local _sans _d
    _sans=$(openssl x509 -in "${_dir}/fullchain.pem" -noout -text 2>/dev/null \
        | grep -oE 'DNS:[^,[:space:]]+' | cut -d: -f2)
    # Домен сверяем по SAN точным совпадением: grep по строке с доменом принял
    # бы и чужой сертификат, где наш домен — лишь часть другого имени.
    for _d in "$@"; do
        [ -n "$_d" ] || continue
        printf '%s\n' "$_sans" | grep -Fxq "$_d" || return 1
    done
    return 0
}

# Под словом «лимит» у Let's Encrypt прячутся разные вещи с разными причинами и
# разными способами обойти. Раньше мы называли один и тот же — «5 сертификатов на
# набор доменов» — и уверяли, что с DNS всё хорошо; при упёршейся проверке домена
# это было прямой ложью. Теперь разбираем, что именно ответил сервер, и в любом
# случае показываем его собственный текст.
_selfmask_explain_cert_error() {
    local _out="$1" _retry _bucket

    _retry=$(printf '%s\n' "$_out" | grep -oE 'retry after [0-9T:-]+( [0-9:]+)?( UTC)?' | head -1)

    case "$_out" in
        *"too many failed authorizations"*|*"too many failed validations"*)
            log_error "Слишком много неудачных проверок домена подряд"
            log_info "Это следствие, а не причина: Let's Encrypt не смог подтвердить домен"
            log_info "и временно перестал принимать попытки. Проверьте A-запись и порт 80,"
            log_info "иначе следующая попытка упрётся в то же самое"
            ;;
        *"exact set of domains"*|*"too many duplicate certificates"*)
            log_error "Уже выдано 5 одинаковых сертификатов на этот же набор доменов за 168 часов"
            log_info "С DNS и портом 80 всё в порядке — упёрлись именно в повторные выпуски"
            ;;
        *"too many certificates"*|*"too many new certificates"*)
            # Лимит считается по регистрируемому домену, и сервер сам его называет.
            _bucket=$(printf '%s\n' "$_out" | grep -oE 'already issued for(:| )+"?[A-Za-z0-9.*-]+' | head -1 | grep -oE '[A-Za-z0-9.*-]+$')
            log_error "Достигнут лимит сертификатов${_bucket:+ по домену ${_bucket}}"
            log_info "Лимит считается по регистрируемому домену, а не по вашему поддомену."
            if [ -n "$_bucket" ] && [ "$_bucket" != "$SELFMASK_DOMAIN" ]; then
                log_warn "Похоже, ${_bucket} — сервис чужих поддоменов: квоту расходуете не только вы"
                log_info "Свой домен решает это насовсем, у него будет отдельная квота"
            fi
            ;;
        *rateLimited*|*"rate limit"*)
            log_error "Let's Encrypt ограничил выпуск — точную причину он назвал ниже"
            ;;
        *)
            log_info "Проверьте DNS домена и доступность порта 80 извне"
            ;;
    esac

    [ -n "$_retry" ] && log_info "Повторить можно после: ${_retry#retry after }"
    log_info "Не дожидаясь: mtproxyl selfmask set SELFMASK_CERT_MODE selfsigned, затем selfmask apply"

    # Текст сервера показываем всегда: наша расшифровка может не угадать, а он
    # называет и лимит, и домен, по которому тот считается.
    echo ""
    log_info "Ответ Let's Encrypt:"
    printf '%s\n' "$_out" | grep -iE 'error|limit|detail|problem|urn:ietf' | tail -6 | sed 's/^/    /'
    [ -f /var/log/letsencrypt/letsencrypt.log ] && \
        log_info "Полный лог: /var/log/letsencrypt/letsencrypt.log"
    return 0
}

# Отдельный сертификат только на WEB-домен, своим cert-name. Нужен, когда общий
# набор отвергнут из-за домена маскировки: у другого домена своя квота, и WEB
# поднимется, даже пока Selfmask ждёт.
# HTTP-01 должен попадать на выбранный IPv4, в том числе при продлении.
_selfmask_cert_bind_dns() {
    [ -n "${PROXY_BIND_IP:-}" ] || return 0
    web_dns_check_disabled 2>/dev/null && return 0
    local _v6=""
    if [ "${PROXY_IPV6:-auto}" = true ]; then _v6=$(proxy_ipv6_addresses | paste -sd, -); fi
    python3 -I - "$PROXY_BIND_IP" "$_v6" "$@" <<'PY'
import socket, sys
expected = sys.argv[1]
allowed = {expected} | {x for x in sys.argv[2].split(",") if x}
for domain in sys.argv[3:]:
    try:
        answers = {r[4][0] for r in socket.getaddrinfo(domain, 80, type=socket.SOCK_STREAM)}
    except socket.gaierror:
        answers = set()
    if not answers or not answers.issubset(allowed):
        extra = " или IPv6 этого сервера" if len(allowed) > 1 else ""
        print(f"HTTP-01: DNS {domain} должен вести только на {expected}{extra}; "
              "уберите лишние A/AAAA либо настройте передачу challenge через CDN "
              "и WEB_DNS_CHECK=false.", file=sys.stderr)
        sys.exit(1)
PY
}

_selfmask_obtain_web_cert() {
    local _wd _dir
    web_is_enabled 2>/dev/null || return 1
    _wd=$(web_domain 2>/dev/null) || return 1
    [ -n "$_wd" ] && [ "$_wd" != "$SELFMASK_DOMAIN" ] || return 1

    _dir=$(web_own_cert_dir) || return 1
    local -a _names=() _domains=()
    mapfile -t _names < <(web_exact_hostnames)
    local _name
    for _name in "${_names[@]}"; do _domains+=(-d "$_name"); done
    if _selfmask_cert_is_valid "$_dir" "${_names[@]}"; then
        log_success "У WEB уже есть свой сертификат на ${_wd}"
        return 0
    fi

    log_info "Пробуем отдельный сертификат только на ${_wd}..."
    _selfmask_cert_bind_dns "${_names[@]}" || return 1
    local -a _mail2=(--register-unsafely-without-email)
    [ -n "${SELFMASK_CERT_EMAIL:-}" ] && _mail2=(-m "$SELFMASK_CERT_EMAIL")

    local _out
    if _out=$(certbot certonly --webroot -w "$SELFMASK_SITE_DIR" \
        "${_domains[@]}" --non-interactive --agree-tos \
        "${_mail2[@]}" --cert-name "$_wd" 2>&1); then
        log_success "Сертификат для ${_wd} получен"
        return 0
    fi
    log_warn "Отдельный сертификат для ${_wd} тоже не вышел"
    _selfmask_explain_cert_error "$_out"
    return 1
}

_selfmask_obtain_cert() {
    if [ "${SELFMASK_CERT_MODE:-}" = external ]; then
        _selfmask_external_validate "${SELFMASK_CERT_DIR:-}" "$SELFMASK_DOMAIN"
        return $?
    fi
    log_info "Получение сертификата Let's Encrypt..."

    local _cert_dir; _cert_dir="$(_selfmask_cert_dir)"
    local -a _need=("$SELFMASK_DOMAIN")
    # Если WEB уже обзавёлся своим сертификатом, требовать его имя от общего
    # незачем — иначе мы бы выпускали общий заново на каждом применении.
    if web_is_enabled 2>/dev/null && { ! web_has_own_cert 2>/dev/null || [ "$(web_domain)" = "$SELFMASK_DOMAIN" ]; }; then
        local _wd
        while IFS= read -r _wd; do
            [ -n "$_wd" ] && [ "$_wd" != "$SELFMASK_DOMAIN" ] && _need+=("$_wd")
        done < <(web_exact_hostnames)
    fi
    if _selfmask_cert_is_valid "$_cert_dir" "${_need[@]}"; then
        local _until
        _until=$(openssl x509 -in "${_cert_dir}/fullchain.pem" -noout -enddate 2>/dev/null | cut -d= -f2)
        log_success "Сертификат для ${SELFMASK_DOMAIN} уже есть в системе — используем его"
        [ -n "$_until" ] && log_info "Действителен до: ${_until}"
        log_info "Порт 80 не понадобится: выпускать нечего"
        return 0
    fi

    # Файлы есть, но не годятся — так бывает после смены домена или когда
    # сертификат успел истечь. Выпускаем заново, но говорим почему.
    if [ -f "${_cert_dir}/fullchain.pem" ]; then
        log_warn "Найден сертификат, но он истёк или выдан на другой домен — выпускаем заново"
    fi

    _selfmask_cert_bind_dns "${_need[@]}" || return 1
    mkdir -p "${SELFMASK_SITE_DIR}/.well-known/acme-challenge"
    if ! front_is nginx; then
        _selfmask_open_public_ports
        front_start_acme || return 1
    else
        mkdir -p "${SELFMASK_PQ_PREFIX}/conf"

        local _mime; _mime=$(_selfmask_nginx_mime_block)

        local _acme_conf
        _acme_conf="$(_selfmask_generated_pq_conf)"
        local _workers
        _workers=$(_selfmask_nginx_workers) || return 1
        cat > "$_acme_conf" << EOF
${_workers}

    http {
    ${_mime}
        server_tokens off;
    $(_selfmask_nginx_access_log)
        server_names_hash_bucket_size 128;

        server {
            $(web_nginx_public_listen 80)
            server_name ${SELFMASK_DOMAIN};
            root ${SELFMASK_SITE_DIR};

            location /.well-known/acme-challenge/ {
                root ${SELFMASK_SITE_DIR};
                allow all;
            }

            location / {
                return 200 'ok';
                add_header Content-Type text/plain;
            }
        }
    }
EOF

        _selfmask_open_public_ports
        _selfmask_install_pq_service "$_acme_conf"
        _selfmask_free_ports || { _selfmask_restore_custom_service || true; return 1; }

        mkdir -p /var/lib/mtproxyl-nginx/body
        mkdir -p /var/lib/mtproxyl-nginx/proxy
        mkdir -p /var/lib/mtproxyl-nginx/fastcgi
        mkdir -p /var/log/mtproxyl-nginx
        mkdir -p /var/lock
        rm -f /run/mtproxyl-nginx.pid 2>/dev/null || true

        local _test_out=""
        _test_out=$("$(_selfmask_nginx_bin)" -t -c "$_acme_conf" 2>&1) || {
            log_error "Ошибка временного конфига PQ nginx для ACME"
            echo "$_test_out" | sed 's/^/    /'
            _selfmask_restore_custom_service || true
            return 1
        }
    
        systemctl restart "${SELFMASK_PQ_SERVICE}" &>/dev/null || {
            log_error "Не удалось запустить PQ nginx"
            _selfmask_restore_custom_service || true
            return 1
        }
    fi

    # Почта необязательна: без неё certbot регистрируется анонимно, только
    # писем об истечении не будет. Пустое -m он не принимает вовсе.
    local -a _mail_args=(--register-unsafely-without-email)
    [ -n "${SELFMASK_CERT_EMAIL:-}" ] && _mail_args=(-m "$SELFMASK_CERT_EMAIL")

    # Вывод certbot нужен целиком: без него причина отказа терялась, и любая
    # неудача выглядела как проблема с DNS или портом 80.
    # WEB-домен идёт в тот же сертификат отдельным SAN: --cert-name не меняем,
    # поэтому пути в конфиге nginx остаются прежними.
    local -a _domain_args=(-d "$SELFMASK_DOMAIN")
    if web_is_enabled 2>/dev/null; then
        local _cert_host
        while IFS= read -r _cert_host; do
            [ -n "$_cert_host" ] && [ "$_cert_host" != "$SELFMASK_DOMAIN" ] && _domain_args+=(-d "$_cert_host")
        done < <(web_exact_hostnames)
    fi

    local _cb_out
    if _cb_out=$(certbot certonly --webroot -w "$SELFMASK_SITE_DIR" \
        "${_domain_args[@]}" \
        --non-interactive --agree-tos \
        "${_mail_args[@]}" \
        --cert-name "$SELFMASK_DOMAIN" 2>&1); then
        log_success "Сертификат получен"
        _selfmask_restore_custom_service || true
        return 0
    fi

    # Общий сертификат не вышел. Если в наборе был ещё и WEB-домен, пробуем
    # выпустить ему отдельный: чаще всего упирается именно домен маскировки —
    # он идёт в каждом запросе, — и тогда развязка спасает WEB целиком.
    if [ "${#_domain_args[@]}" -gt 2 ] && _selfmask_obtain_web_cert; then
        log_warn "Общий сертификат выпустить не удалось, но у WEB теперь свой"
        log_info "Причина отказа по общему набору:"
        _selfmask_explain_cert_error "$_cb_out"
        _selfmask_restore_custom_service || true
        return 0
    fi

    log_error "Не удалось получить сертификат"
    _selfmask_explain_cert_error "$_cb_out"
    _selfmask_restore_custom_service || true
    return 1
}

_selfmask_restore_custom_service() {
    front_is nginx || return 0
    nginx_custom_active || return 0
    "$(_selfmask_nginx_bin_for_conf "$NGINX_CUSTOM_FILE")" -t -c "$NGINX_CUSTOM_FILE" &>/dev/null || return 1
    _selfmask_install_pq_service "$NGINX_CUSTOM_FILE"
    systemctl restart "${SELFMASK_PQ_SERVICE}" &>/dev/null
}

SELFMASK_LOG_DIR="/var/log/mtproxyl-nginx"
SELFMASK_LOGROTATE="/etc/logrotate.d/mtproxyl"

# Журнал запросов выключен по умолчанию: его никто не читает, а с WEB он
# пишет строку на каждый запрос клиента.
_selfmask_nginx_access_log() {
    if [ "${NGINX_ACCESS_LOG:-false}" = "true" ]; then
        echo "    access_log ${SELFMASK_LOG_DIR}/access.log combined buffer=64k flush=1m;"
    else
        echo "    access_log off;"
    fi
}

_selfmask_logrotate_conf() {
    cat << LR_EOF
${SELFMASK_LOG_DIR}/*.log {
    daily
    maxsize 20M
    rotate 3
    compress
    delaycompress
    missingok
    notifempty
    sharedscripts
    postrotate
        [ -s /run/mtproxyl-nginx.pid ] && kill -USR1 "\$(cat /run/mtproxyl-nginx.pid)" 2>/dev/null || true
    endscript
}

${ZAPRET2_DEBUG_LOG:-/var/log/mtproxyl-nfqws2.log} {
    daily
    maxsize 20M
    rotate 2
    compress
    missingok
    notifempty
    copytruncate
}
LR_EOF
}

# Потолок для логов nginx и nfqws2: ротация logrotate, а без него (или пока
# он не дошёл) файл больше 100 МБ обрезается до последних 10 МБ.
_selfmask_ensure_log_limits() {
    [ "$(id -u)" -eq 0 ] || return 0
    local _dbg="${ZAPRET2_DEBUG_LOG:-/var/log/mtproxyl-nfqws2.log}" _want _f _tmp
    [ -d "$SELFMASK_LOG_DIR" ] || [ -f "$_dbg" ] || return 0
    if [ -d /etc/logrotate.d ]; then
        _want=$(_selfmask_logrotate_conf)
        [ "$(cat "$SELFMASK_LOGROTATE" 2>/dev/null)" = "$_want" ] \
            || printf '%s\n' "$_want" > "$SELFMASK_LOGROTATE"
    fi
    for _f in "$SELFMASK_LOG_DIR"/*.log "$_dbg"; do
        [ -n "$(find "$_f" -maxdepth 0 -size +100M 2>/dev/null)" ] || continue
        _tmp=$(mktemp) || continue
        tail -c 10M "$_f" > "$_tmp" && cat "$_tmp" > "$_f"
        rm -f "$_tmp"
    done
    _selfmask_patch_access_log
}

# Конфиг, собранный до появления настройки, получает access_log на месте —
# без пересборки и перезапуска nginx.
_selfmask_patch_access_log() {
    front_is nginx || return 0
    local _conf; _conf=$(_selfmask_generated_pq_conf)
    [ "${NGINX_CUSTOM_ENABLED:-false}" != "true" ] && [ -f "$_conf" ] || return 0
    [ ! -e "${_conf}.log-patch-failed" ] || return 0
    grep -q '^    access_log ' "$_conf" && return 0
    grep -q '^    server_tokens off;$' "$_conf" || return 0
    local _bak="${_conf}.bak-log" _line
    _line=$(_selfmask_nginx_access_log)
    cp -p "$_conf" "$_bak" || return 0
    awk -v l="$_line" '{ print } !d && $0 == "    server_tokens off;" { print l; d = 1 }' \
        "$_bak" > "$_conf"
    if "$(_selfmask_nginx_bin_for_conf "$_conf")" -t -c "$_conf" >/dev/null 2>&1; then
        rm -f "$_bak"
        systemctl reload "${SELFMASK_PQ_SERVICE}" &>/dev/null || true
    else
        mv -f "$_bak" "$_conf"
        : > "${_conf}.log-patch-failed"
    fi
}

_selfmask_activate_nginx_conf() {
    local _conf="$1" _test_out="" _nginx_bin
    [ -f "$_conf" ] || { log_error "Конфиг nginx не найден: ${_conf}"; return 1; }
    _nginx_bin="$(_selfmask_nginx_bin_for_conf "$_conf")"
    if _selfmask_conf_needs_stream "$_conf" \
       && ! _nginx_bin_has_static_stream "$_nginx_bin"; then
        log_info "Конфигу нужен статический stream — устанавливаем nginx из состава MTProxyL"
        _selfmask_install_pq_nginx nginx force || return 1
        _nginx_bin="$(_selfmask_pq_nginx_bin)"
        _nginx_bin_has_static_stream "$_nginx_bin" || {
            log_error "Установленный nginx не содержит статический stream"
            return 1
        }
    fi

    _test_out=$("$_nginx_bin" -t -c "$_conf" 2>&1) || {
        log_error "Ошибка конфига nginx"
        echo "$_test_out" | sed 's/^/    /'
        return 1
    }

    _selfmask_install_pq_service "$_conf"
    front_stop_others
    _selfmask_free_ports || { _selfmask_restore_port80_holders; return 1; }

    mkdir -p /var/lib/mtproxyl-nginx/{body,proxy,fastcgi}
    mkdir -p /var/log/mtproxyl-nginx /var/lock
    rm -f /run/mtproxyl-nginx.pid 2>/dev/null || true

    systemctl restart "${SELFMASK_PQ_SERVICE}" &>/dev/null || {
        log_error "Не удалось перезапустить PQ nginx"
        journalctl -u "${SELFMASK_PQ_SERVICE}" -n 20 --no-pager 2>/dev/null | sed 's/^/    /'
        _selfmask_restore_port80_holders
        return 1
    }
}

_selfmask_nginx_mtdd_fallback() {
    local _cert _decoy
    _cert=$(web_cert_dir) || return 1
    _decoy=$(mtdd_web_direct_decoy_origin) || return 1
    cat <<EOF
    server {
        listen 127.0.0.1:$(mtdd_web_direct_decoy_port);
        listen 127.0.0.1:${WEB_TLS_PORT:-15444} ssl proxy_protocol;
        server_name $(web_exact_hostnames | paste -sd ' ');

        ssl_certificate ${_cert}/fullchain.pem;
        ssl_certificate_key ${_cert}/privkey.pem;
        ssl_protocols TLSv1.2 TLSv1.3;
        set_real_ip_from 127.0.0.1;
        real_ip_header proxy_protocol;

$(_selfmask_panel_proxy_block)
        location / {
            proxy_pass http://${_decoy};
            proxy_set_header Host \$http_host;
            proxy_set_header X-Forwarded-For \$remote_addr;
            add_header X-Content-Type-Options nosniff always;
            $(https_nginx_headers letsencrypt)
        }
    }
EOF
}

_selfmask_configure_nginx() {
    if [ "${SELFMASK_CERT_MODE:-}" = external ] &&
       { [ "${SELFMASK_ENABLED:-}" = true ] || [ "${SELFMASK_CONFIGURE_ACTIVE:-}" = true ]; }; then
        _selfmask_external_validate "${SELFMASK_CERT_DIR:-}" "$SELFMASK_DOMAIN" || return 1
    fi
    front_is nginx || { front_configure_alt; return; }
    log_info "Настройка PQ nginx..."

    local _cert_dir
    if [ "${SELFMASK_ENABLED:-false}" = "true" ] || [ "${SELFMASK_CONFIGURE_ACTIVE:-false}" = "true" ]; then
        _cert_dir="$(_selfmask_cert_dir)"
    else
        _cert_dir="$(web_cert_dir 2>/dev/null)"
    fi
    [ -f "${_cert_dir}/fullchain.pem" ] || { log_error "Сертификат не найден"; return 1; }

    mkdir -p "${SELFMASK_PQ_PREFIX}/conf"

    if [ "${NGINX_CUSTOM_ENABLED:-false}" = "true" ]; then
        [ -f "$NGINX_CUSTOM_FILE" ] || {
            log_error "Пользовательский конфиг nginx не найден: ${NGINX_CUSTOM_FILE}"
            return 1
        }
        _selfmask_activate_nginx_conf "$NGINX_CUSTOM_FILE" || return 1
        log_success "PQ nginx настроен (пользовательский конфиг)"
        return 0
    fi

    # Блоки на порту 80 (ACME-challenge + http→https redirect) нужны только
    # для Let's Encrypt. При самоподписанном сертификате домена в DNS нет,
    # ACME не используется, и занимать общий порт 80 незачем.
    local _http80="" _frontend_domain="${SELFMASK_DOMAIN}"
    if [ "${SELFMASK_ENABLED:-false}" != "true" ] && [ "${SELFMASK_CONFIGURE_ACTIVE:-false}" != "true" ]; then
        _frontend_domain=$(web_domain 2>/dev/null)
    fi
    if front_needs_http80; then
        _http80=$(cat << EOF
    server {
        $(web_nginx_public_listen 80 default_server)
        server_name _;

        # HTTP-01 для любого домена, смотрящего на этот сервер: порт 80 занят
        # нами постоянно, иначе сертификат для панели не выпустить.
        location /.well-known/acme-challenge/ {
            root ${SELFMASK_SITE_DIR};
            allow all;
        }

        location / {
            return 444;
        }
    }

    server {
        $(web_nginx_public_listen 80)
        server_name ${_frontend_domain};
        root ${SELFMASK_SITE_DIR};

        location /.well-known/acme-challenge/ {
            root ${SELFMASK_SITE_DIR};
            allow all;
        }

        location / {
            return 301 https://${_frontend_domain}\$request_uri;
        }
    }
EOF
)
    fi

    # WEB Proxy: публичный порт забирает nginx и разводит по SNI, движок
    # уходит на loopback. Без WEB конфиг остаётся прежним.
    local _mime; _mime=$(_selfmask_nginx_mime_block)

    local _web_stream="" _web_map="" _web_server="" _mtdd_listen="" _mtdd_realip=""
    if mtdd_web_direct_active 2>/dev/null; then
        _web_server=$(_selfmask_nginx_mtdd_fallback) || return 1
        _mtdd_listen="listen 127.0.0.1:${WEB_TLS_PORT:-15444} ssl proxy_protocol;"
        _mtdd_realip=$'set_real_ip_from 127.0.0.1;\n        real_ip_header proxy_protocol;'
    elif web_is_enabled 2>/dev/null; then
        _web_stream=$(web_nginx_stream_block) || {
            log_error "Не удалось собрать stream-блок WEB"; return 1; }
        if web_frontend_is_direct 2>/dev/null && [ -n "$_web_stream" ]; then
            log_error "WEB: раскладка split/WEB-only не должна содержать stream-блок"
            return 1
        fi
        _web_map=$(web_nginx_upgrade_map)
        _web_server=$(web_nginx_http_server "$_cert_dir") || return 1
        if web_uses_managed_nginx 2>/dev/null \
           && [ "$(grep -c 'proxy_next_upstream off;' <<< "$_web_server")" -ne 1 ]; then
            log_error "WEB: proxy_next_upstream off должен встречаться в nginx-блоке ровно один раз"
            return 1
        fi
    fi

    local _selfmask_servers="" _panel_proxy=""
    if [ "${SELFMASK_ENABLED:-false}" = "true" ] || [ "${SELFMASK_CONFIGURE_ACTIVE:-false}" = "true" ]; then
        _panel_proxy=$(_selfmask_panel_proxy_block)
        _selfmask_servers=$(cat << EOF
    server {
        listen 127.0.0.1:${SELFMASK_NGINX_BACKEND_PORT} ssl default_server;
        server_name _;

        ssl_protocols TLSv1.3;
        ssl_ecdh_curve X25519MLKEM768:X25519:prime256v1;
        ssl_prefer_server_ciphers on;

        ssl_certificate     ${_cert_dir}/fullchain.pem;
        ssl_certificate_key ${_cert_dir}/privkey.pem;

        return 444;
    }

    server {
        listen 127.0.0.1:${SELFMASK_NGINX_BACKEND_PORT} ssl;
        ${_mtdd_listen}
        ${_mtdd_realip}
        server_name ${SELFMASK_DOMAIN};
        server_tokens off;

        ssl_protocols TLSv1.3;
        ssl_ecdh_curve X25519MLKEM768:X25519:prime256v1;
        ssl_prefer_server_ciphers on;

        ssl_certificate     ${_cert_dir}/fullchain.pem;
        ssl_certificate_key ${_cert_dir}/privkey.pem;

        root ${SELFMASK_SITE_DIR};
        index index.html index.htm;
        # Своя 404 сайта вместо стандартной страницы nginx с его подписью.
        error_page 404 /404.html;

        add_header X-Content-Type-Options nosniff always;
        add_header X-Frame-Options SAMEORIGIN always;
        add_header Referrer-Policy no-referrer always;
        $(https_nginx_headers "${SELFMASK_CERT_MODE:-letsencrypt}")

${_panel_proxy}

        location ~* "(wget|curl|chmod|/tmp/|eval\\(|base64)" {
            return 403;
        }

        location / {
            try_files \$uri \$uri/ =404;
        }
    }
EOF
)
    fi

    local _generated_conf
    _generated_conf="$(_selfmask_generated_pq_conf)"
    local _workers
    _workers=$(_selfmask_nginx_workers) || return 1
    cat > "$_generated_conf" << EOF
${_workers}

${_web_stream}
http {
${_mime}
    server_tokens off;
$(_selfmask_nginx_access_log)
    map_hash_bucket_size 128;
    server_names_hash_bucket_size 128;
${_web_map}
${_http80}
${_selfmask_servers}
${_web_server}
}
EOF

    _selfmask_activate_nginx_conf "$_generated_conf" || return 1
    log_success "PQ nginx настроен"
}

# Запомнить то, что Selfmask сейчас перепишет. Снимок делается один раз,
# иначе повторное применение запишет в «прежние» его же значения.
_selfmask_snapshot_manager_settings() {
    [ "${SELFMASK_PREV_SAVED:-false}" = "true" ] && return 0
    SELFMASK_PREV_DOMAIN="${PROXY_DOMAIN:-}"
    SELFMASK_PREV_MASKING_ENABLED="${MASKING_ENABLED:-}"
    SELFMASK_PREV_MASK_HOST="${MASKING_HOST:-}"
    SELFMASK_PREV_MASK_PORT="${MASKING_PORT:-}"
    SELFMASK_PREV_UNKNOWN_SNI="${UNKNOWN_SNI_ACTION:-}"
    SELFMASK_PREV_FAKE_CERT_LEN="${FAKE_CERT_LEN:-}"
    SELFMASK_PREV_SAVED="true"
}

# Вернуть настройки менеджера к состоянию до Selfmask.
# Возвращает 1, если снимка нет (selfmask включали ещё старой версией).
_selfmask_restore_manager_settings() {
    [ "${SELFMASK_PREV_SAVED:-false}" = "true" ] || return 1

    local _was_domain="${SELFMASK_PREV_DOMAIN}"
    PROXY_DOMAIN="${SELFMASK_PREV_DOMAIN}"
    MASKING_ENABLED="${SELFMASK_PREV_MASKING_ENABLED:-true}"
    MASKING_HOST="${SELFMASK_PREV_MASK_HOST}"
    MASKING_PORT="${SELFMASK_PREV_MASK_PORT:-443}"
    UNKNOWN_SNI_ACTION="${SELFMASK_PREV_UNKNOWN_SNI:-reject_handshake}"
    [ -n "${SELFMASK_PREV_FAKE_CERT_LEN}" ] && FAKE_CERT_LEN="${SELFMASK_PREV_FAKE_CERT_LEN}"

    SELFMASK_PREV_SAVED="false"
    SELFMASK_PREV_DOMAIN=""
    SELFMASK_PREV_MASK_HOST=""
    SELFMASK_PREV_MASK_PORT=""
    SELFMASK_PREV_UNKNOWN_SNI=""
    SELFMASK_PREV_MASKING_ENABLED=""
    SELFMASK_PREV_FAKE_CERT_LEN=""
    [ "${CUSTOM_IP:-}" = "${SELFMASK_DOMAIN:-}" ] && CUSTOM_IP=""

    log_success "Возвращены настройки, которые были до Selfmask"
    [ -n "$_was_domain" ] && log_info "Fake SNI: ${_was_domain}"
    log_info "Backend маскировки: ${MASKING_HOST:-${PROXY_DOMAIN}}:${MASKING_PORT}"
    return 0
}

# Снимок [censorship]/[general.links] цели перед тем, как их перепишет Selfmask.
_selfmask_snapshot_target_settings() {
    [ "${SELFMASK_PREV_SAVED:-false}" = "true" ] && return 0
    local _cfg="${DETECTED_CONFIG_PATH:-}"
    [ -f "$_cfg" ] || return 1
    _target_is_mtdd && { mtdd_selfmask_snapshot; return; }
    SELFMASK_PREV_DOMAIN=$(_toml_get_string_in_section "censorship" "tls_domain" "$_cfg" 2>/dev/null)
    SELFMASK_PREV_MASK_HOST=$(_toml_get_string_in_section "censorship" "mask_host" "$_cfg" 2>/dev/null)
    SELFMASK_PREV_MASK_PORT=$(_toml_get_string_in_section "censorship" "mask_port" "$_cfg" 2>/dev/null)
    SELFMASK_PREV_UNKNOWN_SNI=$(_toml_get_string_in_section "censorship" "unknown_sni_action" "$_cfg" 2>/dev/null)
    SELFMASK_PREV_PUBLIC_HOST=$(_toml_get_string_in_section "general.links" "public_host" "$_cfg" 2>/dev/null)
    SELFMASK_PREV_SAVED="true"
    return 0
}

# Вернуть конфиг цели к состоянию до Selfmask. Возвращаем только те ключи,
# что реально стояли: у отсутствовавших прежний вид — отсутствие.
_selfmask_restore_target_settings() {
    [ "${SELFMASK_PREV_SAVED:-false}" = "true" ] || return 1
    if [ -z "${DETECTED_CONFIG_PATH:-}" ] || [ ! -f "${DETECTED_CONFIG_PATH:-}" ]; then
        log_warn "Конфиг цели не найден — вернуть прежние параметры автоматически не получится"
        return 1
    fi
    _target_is_mtdd && { mtdd_selfmask_restore; return; }

    local _ok=true _touched=false _skipped=""
    _selfmask_restore_target_key() {
        local _key="$1" _val="$2" _section="$3"
        if [ -z "$_val" ]; then
            _skipped+="${_skipped:+, }${_key}"
            return 0
        fi
        apply_target_tuning "$_key" "$_val" "$_section" true || _ok=false
        _touched=true
    }

    _selfmask_restore_target_key "tls_domain" "${SELFMASK_PREV_DOMAIN}" "censorship"
    _selfmask_restore_target_key "mask_host" "${SELFMASK_PREV_MASK_HOST}" "censorship"
    _selfmask_restore_target_key "mask_port" "${SELFMASK_PREV_MASK_PORT}" "censorship"
    _selfmask_restore_target_key "unknown_sni_action" "${SELFMASK_PREV_UNKNOWN_SNI}" "censorship"
    _selfmask_restore_target_key "public_host" "${SELFMASK_PREV_PUBLIC_HOST}" "general.links"
    unset -f _selfmask_restore_target_key

    SELFMASK_PREV_SAVED="false"
    SELFMASK_PREV_DOMAIN=""
    SELFMASK_PREV_MASK_HOST=""
    SELFMASK_PREV_MASK_PORT=""
    SELFMASK_PREV_UNKNOWN_SNI=""
    SELFMASK_PREV_PUBLIC_HOST=""

    if [ "$_touched" = "true" ] && [ "$_ok" = "true" ]; then
        log_success "Конфиг цели возвращён к состоянию до Selfmask"
    elif [ "$_touched" = "true" ]; then
        log_warn "Не все прежние параметры удалось вернуть — проверьте [censorship] в конфиге цели"
    fi
    if [ -n "$_skipped" ]; then
        log_info "До Selfmask эти ключи в конфиге не стояли, поэтому не восстанавливались: ${_skipped}"
        log_info "Если движок их не любит пустыми — удалите их из конфига вручную"
    fi
    [ "$_ok" = "true" ]
}

_selfmask_apply_mtproxyl_settings() {
    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        _selfmask_apply_target_settings
        return $?
    fi

    log_info "Применение selfmask-настроек в MTProxyL..."

    _selfmask_snapshot_manager_settings
    SELFMASK_ENABLED="true"

    PROXY_DOMAIN="${SELFMASK_DOMAIN}"
    MASKING_ENABLED="true"
    MASKING_HOST="127.0.0.1"
    MASKING_PORT="${SELFMASK_NGINX_BACKEND_PORT}"
    # При сертификате Let's Encrypt ссылки ведут на реальный домен Selfmask;
    # при самоподписанном — оставляем IP сервера.
    if [ "${SELFMASK_CERT_MODE:-letsencrypt}" = "letsencrypt" ] && [ -n "${SELFMASK_DOMAIN:-}" ]; then
        CUSTOM_IP="${SELFMASK_DOMAIN}"
    elif [ "${CUSTOM_IP:-}" = "${SELFMASK_DOMAIN:-}" ]; then
        CUSTOM_IP=""
    fi
    # Чужой SNI — TLS-отказ, как у nginx без такого сайта; свой домен и
    # вход без SNI по-прежнему ведут на заглушку.
    UNKNOWN_SNI_ACTION="reject_handshake"
    # Свой конфиг держателя может обслуживать и другие домены — им нужен mask.
    nginx_custom_active && UNKNOWN_SNI_ACTION="mask"

    # Длину берём из своего же сертификата: по сети на 443 этого домена
    # отвечает прокси, а не nginx Selfmask, и замер никогда не удавался.
    auto_set_fake_cert_len "${SELFMASK_DOMAIN}" "$(_selfmask_cert_dir)/fullchain.pem" 2>/dev/null || \
        log_warn "Не удалось определить fake_cert_len для '${SELFMASK_DOMAIN}', оставляем ${FAKE_CERT_LEN:-2048}"

    save_settings
    log_success "Selfmask-настройки сохранены"

    if is_proxy_running; then
        log_info "Перезапуск прокси..."
        load_secrets
        load_upstreams
        restart_proxy_container || return 1
        if web_is_enabled 2>/dev/null; then
            _web_ensure_static_snapshot || return 1
        fi
    else
        log_info "Прокси не запущен — запустите позже командой mtproxyl start"
    fi
}

# Reanimator: конфиг чужой, точечно патчим [censorship] через
# apply_target_tuning(). Инструкцию печатаем всегда — автопатч не универсален.
_selfmask_apply_target_settings() {
    SELFMASK_ENABLED="true"
    save_settings

    _target_is_mtdd && { mtdd_selfmask_apply; return; }

    local _old_domain; _old_domain=$(_target_tls_domain 2>/dev/null)
    local _sni; _sni=$(sni_action_for_engine reject_handshake "$(target_engine_version 2>/dev/null)")
    nginx_custom_active && _sni="mask"

    echo ""
    echo -e "  ${BOLD}Нужно применить в конфиге цели, секция [censorship]:${NC}"
    echo -e "    tls_domain = \"${SELFMASK_DOMAIN}\"${_old_domain:+  ${DIM}(было: ${_old_domain})${NC}}"
    echo -e "    mask_host = \"127.0.0.1\""
    echo -e "    mask_port = ${SELFMASK_NGINX_BACKEND_PORT}"
    echo -e "    unknown_sni_action = \"${_sni}\""
    echo -e "  ${BOLD}и в секции [general.links]:${NC}"
    echo -e "    public_host = \"${SELFMASK_DOMAIN}\"  ${DIM}(иначе ссылки будут с IP, а не с доменом)${NC}"
    echo ""
    if [ -n "$_old_domain" ] && [ "$_old_domain" != "${SELFMASK_DOMAIN}" ]; then
        log_warn "Смена SNI-домена меняет FakeTLS-ссылки — старые ee-ссылки перестанут работать"
        echo -e "  ${DIM}Новые ссылки будут показаны после перезапуска цели.${NC}"
        echo ""
    fi

    if [ -z "${DETECTED_CONFIG_PATH:-}" ] || [ ! -f "${DETECTED_CONFIG_PATH:-}" ]; then
        log_warn "Конфиг цели не найден — примените параметры выше вручную и перезапустите цель"
        return 1
    fi

    local _yn; read_line _yn "  ${BOLD}Применить в ${DETECTED_CONFIG_PATH} и перезапустить цель? [Y/n]:${NC} "
    if [[ "$_yn" =~ ^[nN] ]]; then
        log_info "Пропущено — примените параметры вручную и перезапустите цель"
        return 0
    fi

    # То же, что и в менеджере: запоминаем, что стояло в конфиге цели, чтобы
    # отключение вернуло это назад, а не оставило чужой конфиг с нашим доменом.
    _selfmask_snapshot_target_settings

    # Пакетный режим: перезапуск один раз в конце, а не после каждого ключа.
    local _ok=true
    apply_target_tuning "tls_domain" "${SELFMASK_DOMAIN}" "censorship" true || _ok=false
    apply_target_tuning "mask_host" "127.0.0.1" "censorship" true || _ok=false
    apply_target_tuning "mask_port" "${SELFMASK_NGINX_BACKEND_PORT}" "censorship" true || _ok=false
    apply_target_tuning "unknown_sni_action" "${_sni}" "censorship" true || _ok=false
    # Домен selfmask — заведомо наш, с проверенной A-записью сюда. Без
    # public_host движок подставляет в ссылки определённый им IP, и клиент
    # получает адрес, по которому FakeTLS-домен не совпадает с именем хоста.
    apply_target_tuning "public_host" "${SELFMASK_DOMAIN}" "general.links" true || _ok=false

    if [ "$_ok" = "true" ]; then
        log_success "Параметры selfmask применены в конфиге цели"
    else
        log_warn "Не всё удалось применить автоматически — сверьтесь с инструкцией выше"
    fi

    if is_proxy_running; then
        restart_target
    else
        log_info "Цель не запущена — запустите её, чтобы изменения вступили в силу"
        return 0
    fi

    # Ссылки печатаем в самом конце setup'а: сразу после рестарта их
    # затирали бы вывод verify и итоговая сводка, а API цели к этому
    # моменту ещё не успевал подняться.
    _SELFMASK_LINKS_PENDING="true"
}

# Новые ссылки цели — последним блоком, когда всё уже настроено.
_selfmask_show_links_tail() {
    [ "${_SELFMASK_LINKS_PENDING:-false}" = "true" ] || return 0
    _SELFMASK_LINKS_PENDING="false"

    echo ""
    draw_header "НОВЫЕ ССЫЛКИ (SNI: ${SELFMASK_DOMAIN})"
    # Ждём не просто ответа API, а появления самих ссылок: после рестарта
    # telemt отдаёт пользователей раньше, чем заполняет [general.links].
    if _wait_target_links 15; then
        show_target_links_ipv4 || true
    elif _get_telemt_users_json "" --no-links --no-ips >/dev/null 2>&1; then
        log_warn "Цель отвечает, но ссылок в ответе пока нет"
        echo -e "  ${DIM}Посмотреть позже: главное меню → Ссылки на прокси${NC}"
        echo -e "  ${DIM}Если цель отдаёт только IPv6 — задайте [general.links] public_host${NC}"
    else
        log_warn "Ссылки недоступны: $(_telemt_api_unavailable_reason)"
        echo -e "  ${DIM}Позже: главное меню → Ссылки на прокси${NC}"
    fi
}

# Выполняется после любого успешного продления — хоть по certbot.timer,
# хоть по cron. В --deploy-hook нашей cron-строки его держать нельзя: на
# системе со штатным таймером та строка не добавляется вовсе.
SELFMASK_DEPLOY_HOOK="${SELFMASK_DEPLOY_HOOK:-/etc/letsencrypt/renewal-hooks/deploy/mtproxyl-selfmask.sh}"

_selfmask_install_deploy_hook() {
    mkdir -p "$(dirname "$SELFMASK_DEPLOY_HOOK")"
    cat > "$SELFMASK_DEPLOY_HOOK" << HOOKEOF
#!/bin/bash
# MTProxyL — обновление служб после продления сертификата Let's Encrypt.
# Ставится автоматически (lib/selfmask.sh), правки будут перезаписаны.
# MTPROXYL_DEPLOY_HOOK_REV=2

[ -n "\${RENEWED_LINEAGE:-}" ] || exit 0
[ -x "${INSTALL_DIR}/mtproxyl.sh" ] || exit 0

exec "${INSTALL_DIR}/mtproxyl.sh" certs apply --from-hook "\$RENEWED_LINEAGE" >/dev/null 2>&1
HOOKEOF
    chmod 700 "$SELFMASK_DEPLOY_HOOK"
}

# Панель со своим ACME на нашем домене обречена: порт 80 занят нашим nginx.
# Отдаём ей копию сертификата certbot и снимаем acme_domain — заодно панель
# перестаёт слушать 80 вовсе (см. internal/server/server.go).
# Отдать панели текущий сертификат Selfmask. Нужно после переустановки панели
# (в том числе при переезде): свой файл она делает самоподписанным, и в её
# интерфейсе вместо домена снова появляется голый IP.
selfmask_sync_panel_cert() {
    local _panel_cfg="/etc/mtproxyl-panel/config.toml"
    local _panel_certs="/var/lib/mtproxyl-panel/certs"
    local _cert_dir; _cert_dir="$(_selfmask_cert_dir)"

    [ -f "$_panel_cfg" ] || { log_info "Панель не установлена — отдавать сертификат некому"; return 0; }
    id mtproxyl-panel &>/dev/null || { log_info "Пользователя панели нет"; return 0; }
    if [ "${SELFMASK_ENABLED:-false}" != "true" ] || [ -z "${SELFMASK_DOMAIN:-}" ]; then
        log_info "Selfmask выключен — своего сертификата у нас нет"
        return 0
    fi
    [ -f "${_cert_dir}/fullchain.pem" ] || { log_error "Сертификат Selfmask не найден: ${_cert_dir}"; return 1; }

    # Панель со своим или чужим сертификатом трогать нельзя — это выбор хозяина.
    if ! grep -qF "${_panel_certs}/panel.crt" "$_panel_cfg" 2>/dev/null; then
        log_warn "Панель настроена на свой сертификат — не трогаем"
        log_info "Чтобы она взяла наш: пропишите cert_file = \"${_panel_certs}/panel.crt\""
        return 0
    fi

    mkdir -p "$_panel_certs"
    install -o mtproxyl-panel -g mtproxyl-panel -m 0644 \
        "${_cert_dir}/fullchain.pem" "${_panel_certs}/panel.crt" 2>/dev/null || {
        log_error "Не удалось скопировать сертификат для панели"; return 1; }
    install -o mtproxyl-panel -g mtproxyl-panel -m 0600 \
        "${_cert_dir}/privkey.pem" "${_panel_certs}/panel.key" 2>/dev/null || {
        log_error "Не удалось скопировать ключ для панели"; return 1; }
    systemctl restart mtproxyl-panel 2>/dev/null || true
    log_success "Панель получила сертификат Selfmask — она снова на ${SELFMASK_DOMAIN}"
}

_selfmask_handoff_cert_to_panel() {
    local _panel_cfg="/etc/mtproxyl-panel/config.toml"
    local _panel_certs="/var/lib/mtproxyl-panel/certs"
    local _cert_dir; _cert_dir="$(_selfmask_cert_dir)"

    [ -f "$_panel_cfg" ] || return 0
    id mtproxyl-panel &>/dev/null || return 0

    # Трогаем только панель, которая просит Let's Encrypt на наш же домен.
    # Свой сертификат или самоподписанный — осознанный выбор пользователя.
    grep -qE "^acme_domain[[:space:]]*=[[:space:]]*\"${SELFMASK_DOMAIN}\"" "$_panel_cfg" 2>/dev/null || return 0

    log_info "Панель использует Let's Encrypt на этом же домене — передаём ей сертификат"

    mkdir -p "$_panel_certs"
    install -o mtproxyl-panel -g mtproxyl-panel -m 0644 \
        "${_cert_dir}/fullchain.pem" "${_panel_certs}/panel.crt" 2>/dev/null || {
        log_warn "Не удалось скопировать сертификат для панели"
        return 0
    }
    install -o mtproxyl-panel -g mtproxyl-panel -m 0600 \
        "${_cert_dir}/privkey.pem" "${_panel_certs}/panel.key" 2>/dev/null || {
        log_warn "Не удалось скопировать ключ для панели"
        return 0
    }

    # acme_domain убираем, cert_file/key_file добавляем — сохраняя остальной
    # конфиг как есть: он принадлежит панели, а не нам.
    local _tmp; _tmp=$(mktemp) || return 0
    awk -v certs="$_panel_certs" '
        /^acme_domain[[:space:]]*=/ { next }
        /^acme_cache_dir[[:space:]]*=/ { next }
        /^cert_file[[:space:]]*=/ { next }
        /^key_file[[:space:]]*=/ { next }
        /^\[tls\]/ {
            print
            print "cert_file = \"" certs "/panel.crt\""
            print "key_file = \"" certs "/panel.key\""
            next
        }
        { print }
    ' "$_panel_cfg" > "$_tmp" 2>/dev/null || { rm -f "$_tmp"; return 0; }

    if ! grep -q '^cert_file' "$_tmp"; then
        rm -f "$_tmp"
        log_warn "Не удалось перенастроить панель — секция [tls] не найдена"
        return 0
    fi

    cat "$_tmp" > "$_panel_cfg"
    rm -f "$_tmp"
    chown mtproxyl-panel:mtproxyl-panel "$_panel_cfg" 2>/dev/null || true
    chmod 600 "$_panel_cfg" 2>/dev/null || true

    log_success "Панель переведена на сертификат selfmask — порт 80 ей больше не нужен"

    # Конфиг читается при старте. Остановленную поднимет
    # _selfmask_restore_port80_holders, работающую перезапускаем здесь.
    systemctl is-active mtproxyl-panel &>/dev/null || return 0
    if [ "${MTPROXYL_ASSUME_YES:-}" = "1" ]; then
        # Зовёт сама панель — перезапуск оборвал бы её же запрос.
        log_warn "Панель перечитает сертификат после перезапуска:"
        log_info "  sudo systemctl restart mtproxyl-panel"
        return 0
    fi
    if systemctl restart mtproxyl-panel 2>/dev/null; then
        log_success "Панель перезапущена с новым сертификатом"
    else
        log_warn "Не удалось перезапустить панель — сделайте это вручную"
    fi
}

_selfmask_setup_renewal() {
    log_info "Настройка автопродления сертификата..."

    _selfmask_install_deploy_hook
    log_success "Хук обновления служб установлен (${SELFMASK_DEPLOY_HOOK})"

    if systemctl is-enabled certbot.timer &>/dev/null 2>&1; then
        log_success "certbot.timer уже активен — продление по расписанию системы"
        return 0
    fi

    if [ -f /etc/cron.d/certbot ]; then
        log_success "Системный cron certbot уже настроен"
        return 0
    fi

    # Свой cron нужен только там, где certbot не принёс ни таймера, ни
    # cron.d. Перезагрузку служб оставляем хуку выше — иначе она была бы
    # в двух местах и разошлась бы при первой же правке.
    local _cron_line="0 3 * * * certbot renew --quiet"
    if ! crontab -l 2>/dev/null | grep -q "certbot renew"; then
        (crontab -l 2>/dev/null; echo "$_cron_line") | crontab -
        log_success "Добавлен cron для автопродления"
    else
        log_info "Cron автопродления уже существует"
    fi
}

_selfmask_verify_public_listener() {
    local _domain="${SELFMASK_DOMAIN:-}" _port="${PROXY_PORT:-443}" _result _http _error _addr
    local -a _options=()
    [ -n "$_domain" ] || return 1
    if [ "${MTPROXYL_MODE:-manager}" = reanimator ]; then
        _port="${DETECTED_PORT:-$_port}"
    elif web_is_only_mode 2>/dev/null; then
        _port=$(web_public_port) || return 1
    fi
    if [ "${SELFMASK_CERT_MODE:-letsencrypt}" = selfsigned ]; then
        _addr=$(_availability_server_ip) || {
            log_warn "Не удалось определить IP для проверки входа Selfmask"
            return 1
        }
        _options=(--insecure --resolve "${_domain}:${_port}:${_addr}")
    elif [ "${SELFMASK_CERT_MODE:-}" = external ]; then
        _addr="${PROXY_BIND_IP:-127.0.0.1}"
        case "$_addr" in
            0.0.0.0) _addr=127.0.0.1 ;;
            ::|"[::]") _addr="[::1]" ;;
            "["*"]") ;;
            *:*) _addr="[$_addr]" ;;
        esac
        _options=(--cacert "$SELFMASK_CERT_DIR/fullchain.pem" --resolve "${_domain}:${_port}:${_addr}")
    fi
    # Служба уже active, но после перезапуска порт может открыться позже.
    _http=000; _error=""
    local _attempt _rc _deadline=$((SECONDS + 10)) _left
    for _attempt in 1 2 3 4 5 6; do
        _left=$((_deadline - SECONDS))
        [ "$_left" -gt 0 ] || break
        _rc=0
        _result=$(curl -q -s --noproxy '*' --connect-timeout 4 --max-time "$_left" -o /dev/null \
            -w '%{http_code} %{errormsg}' "${_options[@]}" "https://${_domain}:${_port}/") || _rc=$?
        _http=${_result%% *}
        _error=${_result#* }
        case "$_rc" in
            0)
                case "$_http" in
                    200|3[0-9][0-9]|403|404)
                        log_success "Вход прокси ${_domain}:${_port} отвечает (HTTP ${_http}, попытка ${_attempt})"
                        return 0 ;;
                esac
                break ;;
            7|28|35|52|56)
                [ "$_attempt" -lt 6 ] && [ "$SECONDS" -lt "$_deadline" ] || break
                sleep 1 ;;
            *) break ;;
        esac
    done
    # При letsencrypt внешний запрос с самого сервера может не проходить из-за NAT hairpinning,
    # CDN или фаервола хостера — перепроверяем вход прокси напрямую по локальному адресу.
    if [ "${SELFMASK_CERT_MODE:-letsencrypt}" = letsencrypt ]; then
        local _local_ip="${PROXY_BIND_IP:-127.0.0.1}" _local_res _local_http
        case "$_local_ip" in ""|0.0.0.0|::|"[::]") _local_ip="127.0.0.1" ;; esac
        if _local_res=$(curl -q -s --noproxy '*' --connect-timeout 4 --max-time 10 -o /dev/null \
            -w '%{http_code} %{errormsg}' --resolve "${_domain}:${_port}:${_local_ip}" "https://${_domain}:${_port}/"); then
            _local_http=${_local_res%% *}
            case "$_local_http" in
                200|3[0-9][0-9]|403|404)
                    log_success "Вход прокси локально (${_local_ip}:${_port}, SNI ${_domain}) отвечает (HTTP ${_local_http})"
                    log_warn "Внешний запрос к ${_domain}:${_port} с этого сервера не прошёл (HTTP ${_http:-000})${_error:+: ${_error}}"
                    log_info "Обычно это NAT без hairpinning, фаервол хостера или A-запись домена на другой IP — проверьте доступ снаружи."
                    return 0 ;;
            esac
        fi
        _local_http=${_local_res%% *}
        local _local_error=${_local_res#* }
        log_warn "Локальный вход ${_local_ip}:${_port} (SNI ${_domain}) не прошёл проверку (HTTP ${_local_http:-000})${_local_error:+: ${_local_error}}"
    fi
    log_warn "Запрос через вход прокси ${_domain}:${_port} не прошёл (HTTP ${_http:-000})${_error:+: ${_error}}"
    return 1
}

selfmask_verify() {
    echo ""
    draw_header "ПРОВЕРКА SELFMASK"
    echo ""

    local _ok=true

    if ! front_is nginx; then
        log_success "Держатель заглушки: $(front_title) — $(front_source)"
    elif [ -x "$(_selfmask_nginx_bin)" ]; then
        log_success "nginx с поддержкой PQ: $(_selfmask_nginx_source)"
    else
        log_error "nginx с поддержкой PQ не найден"; _ok=false
    fi
    # Годится любой openssl с X25519MLKEM768 — системный 3.5.0+ ничем не хуже
    # нашей сборки, и требовать именно её значит ронять проверку на ровном месте.
    local _verify_openssl=""
    if _verify_openssl=$(_pq_openssl_bin 2>/dev/null); then
        log_success "openssl с поддержкой PQ: $(_pq_openssl_source)"
    else
        log_error "openssl с поддержкой PQ не найден"; _ok=false
    fi
    if [ "${SELFMASK_CERT_MODE:-letsencrypt}" = "letsencrypt" ]; then
        command -v certbot &>/dev/null && log_success "certbot установлен" || { log_error "certbot не установлен"; _ok=false; }
    fi

    if [ -f "$(_selfmask_cert_dir)/fullchain.pem" ]; then
        log_success "Сертификат найден (${SELFMASK_CERT_MODE:-letsencrypt})"
    else
        log_warn "Сертификат не найден"
        _ok=false
    fi

    if front_is_active; then
        log_success "$(front_title) активен"
    else
        log_warn "$(front_title) не запущен"
        _ok=false
    fi

    local _site_conf="$(_selfmask_pq_conf)"
    [ -f "$_site_conf" ] && log_success "Конфиг $(front_title) найден" || { log_warn "Конфиг $(front_title) не найден"; _ok=false; }

    local _http_code=""
    if [ -n "${SELFMASK_DOMAIN:-}" ]; then
        _http_code=$(curl -sk --noproxy '*' --connect-timeout 4 --max-time 10 -o /dev/null -w "%{http_code}" \
            --resolve "${SELFMASK_DOMAIN}:${SELFMASK_NGINX_BACKEND_PORT}:127.0.0.1" \
            "https://${SELFMASK_DOMAIN}:${SELFMASK_NGINX_BACKEND_PORT}/" 2>/dev/null || true)
    fi

    if [ "$_http_code" = "200" ] || [ "$_http_code" = "403" ] || [ "$_http_code" = "404" ]; then
        log_success "Заглушка $(front_title) отвечает (HTTP ${_http_code})"
    else
        log_warn "Локальная заглушка $(front_title) не отвечает как ожидалось (HTTP ${_http_code:-?})"
        _ok=false
    fi
    _selfmask_verify_public_listener || _ok=false

    if [ -n "${SELFMASK_DOMAIN:-}" ] && [ -n "$_verify_openssl" ]; then
        local _pq_out _pq_line
        _pq_out=$(timeout 8 "$_verify_openssl" s_client \
            -tls1_3 \
            -groups X25519MLKEM768 \
            -connect "127.0.0.1:${SELFMASK_NGINX_BACKEND_PORT}" \
            -servername "${SELFMASK_DOMAIN}" </dev/null 2>&1 || true)

        _pq_line=$(grep -im1 -E '^(Server Temp Key|Peer Temp Key|Negotiated( TLS1\.3)? group):.*X25519MLKEM768' <<< "$_pq_out" || true)

        if [ -n "$_pq_line" ]; then
            log_success "PQ handshake активен"
            [ -n "$_pq_line" ] && log_info "${_pq_line}"
        else
            log_warn "PQ handshake не подтверждён"
            _ok=false
        fi
    fi   

    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        # Сверяем конфиг ЦЕЛИ, а не собственные настройки менеджера —
        # в этом режиме mask/SNI живут в чужом toml.
        local _t_host _t_port _t_dom
        if _target_is_mtdd; then
            _t_host=$(mtdd_cfg_get fallback_host)
            _t_port=$(mtdd_cfg_get fallback_port)
        else
        _t_host=$(_toml_get_string_in_section "censorship" "mask_host" "${DETECTED_CONFIG_PATH:-}" 2>/dev/null)
        _t_port=$(_toml_get_string_in_section "censorship" "mask_port" "${DETECTED_CONFIG_PATH:-}" 2>/dev/null)
        fi
        _t_dom=$(_target_tls_domain 2>/dev/null)
        if [ "$_t_host" = "127.0.0.1" ] && \
           [ "$_t_port" = "${SELFMASK_NGINX_BACKEND_PORT}" ] && \
           [ "$_t_dom" = "${SELFMASK_DOMAIN:-}" ]; then
            log_success "Конфиг цели настроен под selfmask (SNI: ${_t_dom})"
        else
            log_warn "Конфиг цели не совпадает с selfmask"
            echo -e "    ${DIM}ожидалось: tls_domain=${SELFMASK_DOMAIN} mask_host=127.0.0.1 mask_port=${SELFMASK_NGINX_BACKEND_PORT}${NC}"
            echo -e "    ${DIM}в конфиге: tls_domain=${_t_dom:-—} mask_host=${_t_host:-—} mask_port=${_t_port:-—}${NC}"
            _ok=false
        fi
    elif [ "${SELFMASK_ENABLED:-false}" = "true" ] && \
       [ "${MASKING_HOST:-}" = "127.0.0.1" ] && \
       [ "${MASKING_PORT:-}" = "${SELFMASK_NGINX_BACKEND_PORT}" ] && \
       [ "${PROXY_DOMAIN:-}" = "${SELFMASK_DOMAIN:-}" ]; then
        log_success "Настройки MTProxyL для selfmask применены"
    else
        log_warn "Настройки MTProxyL не совпадают с selfmask"
        _ok=false
    fi

    echo ""
    if $_ok; then
        log_success "Проверка selfmask завершена успешно"
    else
        log_warn "Selfmask настроен не полностью — проверьте предупреждения выше"
    fi

    selfmask_show_requirements
    "$_ok"
}

_selfmask_web_decoy_notice() {
    web_is_enabled 2>/dev/null || return 0
    [ "${WEB_DECOY_MODE:-empty}" = "empty" ] || return 0
    log_warn "WEB-домен $(web_domain 2>/dev/null) сейчас отдаёт пустую заглушку — это отдельный режим, сайт Selfmask на него не переносится"
    log_info "Порт ${WEB_TLS_PORT:-15444} должен передавать WEB-запросы движку, а статика Selfmask обслуживается на ${SELFMASK_NGINX_BACKEND_PORT:-8444}"
    log_info "Чтобы показать тот же сайт и на WEB: mtproxyl web set WEB_DECOY_MODE static_directory; mtproxyl web set WEB_DECOY_DIR '${SELFMASK_SITE_DIR}'; mtproxyl web enable"
}

selfmask_setup() {
    check_root

    if web_is_enabled 2>/dev/null && web_frontend_is_haproxy 2>/dev/null; then
        log_error "Selfmask нельзя включить, пока внешний HAProxy держит WEB на :443"
        return 1
    fi

    if ! selfmask_supported_os; then
        log_error "Selfmask пока поддерживается только на Debian/Ubuntu"
        return 1
    fi

    if [ "${SELFMASK_ENABLED:-false}" = "true" ]; then
        echo ""
        log_warn "Selfmask уже включён"
        echo -e "  ${BOLD}Текущие параметры:${NC}"
        echo -e "    Домен:    ${SELFMASK_DOMAIN:-${DIM}не задан${NC}}"
        echo -e "    Шаблон:   $(_selfmask_template_label "${SELFMASK_SITE_SOURCE:-stub}")"
        echo -e "    Backend:  127.0.0.1:${SELFMASK_NGINX_BACKEND_PORT:-8444}"
        echo ""
        if [ "${MTPROXYL_NONINTERACTIVE:-false}" != "true" ]; then
            echo -en "  ${BOLD}Переустановить / обновить настройку? [y/N]:${NC} "
            local _re
            read_line _re
            [[ "$_re" =~ ^[yY] ]] || return 0
        fi
    fi

    # При установке аргументами параметры уже разложены по переменным.
    if [ "${MTPROXYL_NONINTERACTIVE:-false}" = "true" ]; then
        [ -n "${SELFMASK_DOMAIN:-}" ] || { log_error "Selfmask: домен не задан"; return 1; }
        log_info "Домен ${SELFMASK_DOMAIN}, сертификат ${SELFMASK_CERT_MODE}, шаблон $(_selfmask_template_label "${SELFMASK_SITE_SOURCE:-stub}")"
    else
        _selfmask_collect_params   || return 1
    fi
    if web_is_enabled && ! web_layout_is_split && [ "${SELFMASK_DOMAIN:-}" = "$(web_domain)" ]; then
        log_error "В shared домены Selfmask и WEB должны различаться; используйте другой домен или split"
        return 1
    fi
    if [ "${SELFMASK_CERT_MODE:-}" = external ]; then
        _selfmask_external_validate "${SELFMASK_CERT_DIR:-}" "$SELFMASK_DOMAIN" || return 1
    fi
    _selfmask_install_deps         || return 1
    _selfmask_install_pq_nginx     || return 1
    _selfmask_deploy_site          || return 1
    if [ "$SELFMASK_CERT_MODE" = "selfsigned" ]; then
        _selfmask_generate_selfsigned_cert || return 1
    elif [ "$SELFMASK_CERT_MODE" != external ]; then
        _selfmask_obtain_cert          || { _selfmask_restore_port80_holders; return 1; }
    fi
    SELFMASK_CONFIGURE_ACTIVE="true" _selfmask_configure_nginx || { _selfmask_restore_port80_holders; return 1; }
    _selfmask_apply_mtproxyl_settings || { _selfmask_restore_port80_holders; return 1; }
    if [ "$SELFMASK_CERT_MODE" = "letsencrypt" ]; then
        _selfmask_setup_renewal || true
        # До возврата панели: она читает конфиг только при старте, и поднимать
        # её со старым acme_domain значило бы разбудить второго претендента на
        # порт 80, который уже занят нашим nginx.
        _selfmask_handoff_cert_to_panel || true
    fi
    # Возвращаем всех, кого останавливали ради выпуска сертификата.
    # Раньше это делалось только на путях с ошибкой.
    _selfmask_restore_port80_holders
    [ "${1:-}" = --defer-verify ] && return 0
    _selfmask_setup_finish
}

_selfmask_setup_finish() {
    selfmask_verify || return 1

    echo ""
    log_success "Selfmask настроен"
    _selfmask_web_decoy_notice
    if [ "$SELFMASK_CERT_MODE" = external ]; then
        echo "  Домен (SNI): $SELFMASK_DOMAIN, внешний сертификат из $SELFMASK_CERT_DIR"
    elif [ "$SELFMASK_CERT_MODE" = "selfsigned" ]; then
        echo -e "  ${BOLD}Домен(SNI):${NC} ${SELFMASK_DOMAIN} ${DIM}(самоподписанный, A-запись не нужна)${NC}"
        echo -e "  ${DIM}Снаружи домен не открывается — заглушка отдаётся только по SNI${NC}"
        echo -e "  ${DIM}на mask-backend, порт 80 не занимается.${NC}"
    else
        echo -e "  ${BOLD}Домен:${NC}   https://${SELFMASK_DOMAIN}"
    fi
    echo -e "  ${BOLD}Сайт:${NC}    ${SELFMASK_SITE_DIR}"
    echo -e "  ${BOLD}Схема:${NC}   $(_selfmask_scheme_line)"
    echo ""

    _selfmask_show_links_tail
}

selfmask_disable() {
    check_root

    echo ""
    echo -e "  ${YELLOW}${BOLD}Отключение Selfmask${NC}"
    echo -e "  ${DIM}Будет отключена заглушка selfmask ($(front_title)) и MTProxyL перестанет использовать локальный mask backend.${NC}"
    if [ "${SELFMASK_PREV_SAVED:-false}" = "true" ]; then
        echo -e "  ${DIM}Fake SNI и маскировка вернутся к тому, что было до включения${NC}"
        echo -e "  ${DIM}(${SELFMASK_PREV_DOMAIN:-домен не был задан}). Ссылки при этом изменятся.${NC}"
    else
        echo -e "  ${DIM}Прежний fake SNI не сохранён — домен останется selfmask'овым,${NC}"
        echo -e "  ${DIM}задайте нужный вручную после отключения.${NC}"
    fi
    echo -e "  ${DIM}Каталог сайта и сертификаты удаляться не будут.${NC}"
    echo ""
    echo -en "  ${BOLD}Продолжить? [y/N]:${NC} "
    local _yn
    read_line _yn
    [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }

    # Иначе nginx исчезнет, а панель останется на 127.0.0.1 со скрытым
    # base_path и пользователь потеряет внешний доступ к ней.
    if [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ] && ! web_is_enabled &&
       declare -F panel_selfmask_disable >/dev/null; then
        panel_selfmask_disable || {
            log_error "Сначала не удалось снять доступ панели через Selfmask — отключение отменено"
            return 1
        }
    fi

    if ! web_is_enabled 2>/dev/null; then
        front_disable_current
    fi

    SELFMASK_ENABLED="false"

    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        # Раньше здесь только просили вернуть всё руками, и в чужом конфиге
        # оставался наш домен вместе с mask_host = 127.0.0.1 — то есть цель
        # продолжала ходить на уже выключенную заглушку.
        if _selfmask_restore_target_settings; then
            log_warn "Ссылки цели изменились — проверьте их после перезапуска"
        else
            echo -e "  ${DIM}Заглушка selfmask отключена. Конфиг цели не тронут —${NC}"
            echo -e "  ${DIM}при необходимости верните в [censorship] цели прежние${NC}"
            echo -e "  ${DIM}tls_domain/mask_host/mask_port/unknown_sni_action вручную${NC}"
            echo -e "  ${DIM}и перезапустите цель.${NC}"
        fi
    elif _selfmask_restore_manager_settings; then
        log_warn "Проверьте ссылки после отключения selfmask: mtproxyl secret link"
    elif [ "${MASKING_HOST:-}" = "127.0.0.1" ] && [ "${MASKING_PORT:-}" = "${SELFMASK_NGINX_BACKEND_PORT}" ]; then
        # Снимка нет: selfmask включали версией, которая его ещё не делала.
        # Тогда как раньше — только маскировка, fake SNI остаётся selfmask'овым.
        MASKING_ENABLED="true"
        MASKING_HOST=""
        MASKING_PORT="443"
        [ "${CUSTOM_IP:-}" = "${SELFMASK_DOMAIN:-}" ] && CUSTOM_IP=""
        log_info "Selfmask отключён — маскировка возвращена в обычный режим"
        log_info "Теперь backend по умолчанию: ${PROXY_DOMAIN}:443"
        log_warn "Прежний fake SNI не сохранялся (selfmask включён до обновления)"
        log_warn "Задайте домен вручную: mtproxyl settings set PROXY_DOMAIN <домен>"
        log_warn "Проверьте ссылки после отключения selfmask: mtproxyl secret link"
    fi

    if mtdd_mgr_active && [ "${MTDD_OWN_TLS:-false}" = true ]; then
        MTDD_OWN_TLS=false
        _mtdd_own_tls_stop || log_warn "Проверьте mtproxyl-own-tls.service"
    fi
    save_settings

    if web_is_enabled 2>/dev/null; then
        _selfmask_configure_nginx || return 1
        log_info "$(front_title) оставлен для WEB Proxy"
    fi

    if [ "${MTPROXYL_MODE:-manager}" != "manager" ]; then
        is_proxy_running && restart_target
    elif is_proxy_running; then
        load_secrets
        restart_proxy_container || true
    fi

    log_success "Selfmask отключён"
}

selfmask_remove_pq_nginx() {
    check_root

    echo ""
    echo -e "  ${RED}${BOLD}Полное удаление PQ nginx${NC}"
    echo ""
    echo -e "  ${DIM}Будет удалено:${NC}"
    echo -e "  ${DIM}  - /opt/mtproxyl-nginx/ (nginx + OpenSSL)${NC}"
    echo -e "  ${DIM}  - Служба ${SELFMASK_PQ_SERVICE}${NC}"
    echo -e "  ${DIM}  - /var/log/mtproxyl-nginx/  /var/lib/mtproxyl-nginx/${NC}"
    echo ""
    echo -e "  ${GREEN}Не будет удалено:${NC}"
    echo -e "  ${DIM}  - Сертификаты Let's Encrypt${NC}"
    echo -e "  ${DIM}  - Каталог сайта ${SELFMASK_SITE_DIR}${NC}"
    echo -e "  ${DIM}  - Системный nginx и OpenSSL${NC}"
    echo ""

    echo -en "  ${BOLD}Удалить PQ nginx? [y/N]:${NC} "
    local _yn
    read_line _yn
    [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }

    if [ "${PANEL_SELFMASK_ENABLED:-false}" = "true" ] &&
       declare -F panel_selfmask_disable >/dev/null; then
        panel_selfmask_disable || {
            log_error "Не удалось снять доступ панели через Selfmask — удаление nginx отменено"
            return 1
        }
    fi

    # Сначала отключаем selfmask если активен — если его держит nginx.
    if [ "${SELFMASK_ENABLED:-false}" = "true" ] && front_is nginx; then
        log_info "Отключаем selfmask..."
        systemctl disable --now "${SELFMASK_PQ_SERVICE}" &>/dev/null || true
        rm -f "/etc/systemd/system/${SELFMASK_PQ_SERVICE}" 2>/dev/null || true
        rm -f "$(_selfmask_generated_pq_conf)" 2>/dev/null || true

        SELFMASK_ENABLED="false"
        if [ "${MTPROXYL_MODE:-manager}" = "manager" ] && \
           [ "${MASKING_HOST:-}" = "127.0.0.1" ] && [ "${MASKING_PORT:-}" = "${SELFMASK_NGINX_BACKEND_PORT}" ]; then
            MASKING_ENABLED="true"
            MASKING_HOST=""
            MASKING_PORT="443"
        fi
        save_settings
        log_success "Selfmask отключён"
    fi

    # Останавливаем сервис
    systemctl disable --now "${SELFMASK_PQ_SERVICE}" &>/dev/null || true
    rm -f "/etc/systemd/system/${SELFMASK_PQ_SERVICE}" 2>/dev/null || true
    systemctl daemon-reload &>/dev/null || true
    pkill -f "${SELFMASK_PQ_PREFIX}/sbin/nginx" 2>/dev/null || true

    # Удаляем файлы PQ nginx
    rm -rf "${SELFMASK_PQ_PREFIX}"
    rm -rf /var/log/mtproxyl-nginx "$SELFMASK_LOGROTATE"
    rm -rf /var/lib/mtproxyl-nginx

    log_success "PQ nginx полностью удалён"

    # Перезапуск: в reanimator-режиме нельзя дёргать restart_proxy_container —
    # он пересобирает СВОЙ образ telemt (а Docker на хосте может быть вообще
    # не установлен). Цель перезапускаем её же способом.
    if [ "${MTPROXYL_MODE:-manager}" != "manager" ]; then
        if is_proxy_running; then
            echo ""
            log_warn "Заглушка удалена, но в конфиге цели остались mask_host/mask_port на 127.0.0.1:${SELFMASK_NGINX_BACKEND_PORT}"
            echo -e "  ${DIM}Поправьте [censorship] в ${DETECTED_CONFIG_PATH:-конфиге цели} (меню: Цель/режим → Редактировать конфиг цели),${NC}"
            echo -e "  ${DIM}иначе маскировка будет ссылаться на несуществующий backend.${NC}"
        fi
        return 0
    fi

    if is_proxy_running; then
        log_info "Перезапуск прокси..."
        load_secrets
        restart_proxy_container || true
    fi
}

_selfmask_cleanup_for_uninstall() {
    # Отключаем selfmask
    if [ "${SELFMASK_ENABLED:-false}" = "true" ]; then
        SELFMASK_ENABLED="false"
        save_settings 2>/dev/null || true
    fi

    declare -F mtdd_web_cleanup >/dev/null && mtdd_web_cleanup
    front_remove_alt
    declare -F api_uninstall >/dev/null && api_uninstall >/dev/null 2>&1
    # Останавливаем и удаляем PQ nginx сервис
    systemctl disable --now "${SELFMASK_PQ_SERVICE}" &>/dev/null || true
    rm -f "/etc/systemd/system/${SELFMASK_PQ_SERVICE}" 2>/dev/null || true
    pkill -f "${SELFMASK_PQ_PREFIX}/sbin/nginx" 2>/dev/null || true

    # Удаляем PQ nginx
    rm -rf "${SELFMASK_PQ_PREFIX}" 2>/dev/null || true
    rm -rf /var/log/mtproxyl-nginx "$SELFMASK_LOGROTATE" 2>/dev/null || true
    rm -rf /var/lib/mtproxyl-nginx 2>/dev/null || true

    systemctl daemon-reload &>/dev/null || true
}

# Ставит нашу сборку поверх любой текущей: системный nginx без stream или
# устаревшая своя — обе лечатся одинаково.
selfmask_refresh_pq_nginx() {
    check_root
    front_is nginx || { front_update; return; }
    log_info "Обновление nginx из состава MTProxyL (${SELFMASK_PQ_RELEASE_TAG})..."
    _selfmask_install_pq_nginx nginx force || return 1
    local _bin; _bin=$(_selfmask_pq_nginx_bin)
    if _nginx_bin_has_static_stream "$_bin"; then
        log_success "nginx умеет stream и ssl_preread — WEB Proxy можно включать"
    else
        log_warn "В этой сборке нет stream — раскладка shared работать не будет"
    fi

    # Конфиг переживает распаковку сам (его откладывает установка), остаётся
    # перезапустить службу на новом бинарнике.
    if [ "${SELFMASK_ENABLED:-false}" = "true" ] || web_is_enabled 2>/dev/null; then
        _selfmask_install_pq_service "$(_selfmask_pq_conf)"
        systemctl restart "${SELFMASK_PQ_SERVICE}" &>/dev/null || {
            log_error "nginx не поднялся после обновления"; return 1; }
        log_success "Служба перезапущена на новой сборке"
    fi
}

nginx_custom_status_line() {
    if nginx_custom_active; then
        echo -e "${GREEN}включён${NC}"
    elif [ -f "$(front_custom_file)" ]; then
        echo -e "${DIM}выключен, файл сохранён${NC}"
    else
        echo -e "${DIM}выключен${NC}"
    fi
}

nginx_custom_status_json() {
    local _size=0 _mtime=""
    if [ -f "$(front_custom_file)" ]; then
        _size=$(stat -c %s "$(front_custom_file)" 2>/dev/null || echo 0)
        _mtime=$(stat -c %y "$(front_custom_file)" 2>/dev/null || true)
    fi
    printf '{"enabled":%s,"active":%s,"file":"%s","file_exists":%s,"size":%s,"modified":"%s","front":"%s"}\n' \
        "$([ "${NGINX_CUSTOM_ENABLED:-false}" = "true" ] && echo true || echo false)" \
        "$(nginx_custom_active && echo true || echo false)" \
        "$(json_escape "$(front_custom_file)")" \
        "$([ -f "$(front_custom_file)" ] && echo true || echo false)" \
        "${_size:-0}" "$(json_escape "$_mtime")" "$(front_server)"
}

# Базовая защита от явно опасных директив в пользовательском конфиге фронтенда.
_front_custom_check_directives() {
    local _conf="$1" _front
    _front=$(front_server)
    local _line _low _path
    while IFS= read -r _line; do
        _line="${_line%%#*}"
        _line="${_line#"${_line%%[![:space:]]*}"}"
        [ -n "$_line" ] || continue
        _low="${_line,,}"
        case "$_front" in
            nginx)
                if [[ "$_low" =~ ^(load_module|ssl_engine|perl_modules|perl_require|js_import|js_include|init_by_lua|content_by_lua|access_by_lua|rewrite_by_lua|header_filter_by_lua|body_filter_by_lua|log_by_lua|lua_package_path|lua_package_cpath)([[:space:];]|$) ]]; then
                    log_error "Запрещённая директива в конфиге nginx: ${_line%%[[:space:];]*}"
                    return 1
                fi
                if [[ "$_low" =~ ^user[[:space:]]+root([[:space:];]|$) ]]; then
                    log_error "Запуск рабочих процессов nginx от root (user root) запрещён"
                    return 1
                fi
                if [[ "$_low" =~ ^include[[:space:]]+([^[:space:];]+) ]]; then
                    _path="${BASH_REMATCH[1]}"
                    _path="${_path%\"}"; _path="${_path#\"}"
                    _path="${_path%\'}"; _path="${_path#\'}"
                    case "$_path" in
                        *..*)
                            log_error "Путь include с «..» запрещён: ${_path}"; return 1 ;;
                        /etc/nginx/*|/opt/mtproxyl-nginx/*|/opt/mtproxyl-pq-nginx/*|/opt/mtproxyl/*|/usr/share/nginx/*|mime.types|conf.d/*) ;;
                        *)
                            log_error "Путь include вне разрешённых каталогов nginx: ${_path}"; return 1 ;;
                    esac
                fi
                ;;
            haproxy)
                if [[ "$_low" =~ ^(lua-load|lua-load-per-thread|external-check|insecure-fork-wanted)([[:space:]]|$) ]] || [[ "$_low" =~ ^user[[:space:]]+root([[:space:]]|$) ]]; then
                    log_error "Запрещённая директива в конфиге HAProxy: ${_line%%[[:space:]]*}"
                    return 1
                fi
                ;;
            caddy)
                if [[ "$_low" =~ ^exec([[:space:]]|$) ]]; then
                    log_error "Запрещённая директива в Caddyfile: exec"
                    return 1
                fi
                if [[ "$_low" =~ ^import[[:space:]]+([^[:space:]]+) ]]; then
                    _path="${BASH_REMATCH[1]}"
                    case "$_path" in
                        *..*)
                            log_error "Путь import с «..» запрещён: ${_path}"; return 1 ;;
                        /*)
                            case "$_path" in
                                /opt/mtproxyl-caddy/*|/etc/caddy/*) ;;
                                *) log_error "Путь import вне разрешённых каталогов Caddy: ${_path}"; return 1 ;;
                            esac ;;
                    esac
                fi
                ;;
        esac
    done < "$_conf"
    return 0
}

_nginx_custom_validate() {
    local _conf="$1" _out=""
    [ -s "$_conf" ] || { log_error "Конфиг $(front_title) пуст"; return 1; }
    _front_custom_check_directives "$_conf" || return 1
    if ! front_is nginx; then
        front_install >/dev/null || return 1
        _out=$(front_test_conf "$_conf") || {
            log_error "Проверка конфига $(front_title) завершилась ошибкой"
            echo "$_out" | sed 's/^/    /' | tail -20
            return 1
        }
        return 0
    fi
    if _selfmask_conf_needs_stream "$_conf" && ! _system_nginx_has_stream \
       && [ ! -x "$(_selfmask_pq_nginx_bin)" ]; then
        log_info "Конфигу нужен stream — устанавливаем nginx из состава MTProxyL"
        _selfmask_install_pq_nginx nginx force || return 1
    fi
    _out=$("$(_selfmask_nginx_bin_for_conf "$_conf")" -t -c "$_conf" 2>&1) || {
        log_error "Проверка nginx -t завершилась ошибкой"
        echo "$_out" | sed 's/^/    /'
        return 1
    }
    [ -n "$_out" ] && echo "$_out" | sed 's/^/    /'
    return 0
}

nginx_custom_show() {
    local _conf="$(front_custom_file)"
    [ -f "$_conf" ] || _conf="$(front_generated_conf)"
    [ -f "$_conf" ] || { log_error "Конфиг $(front_title) ещё не создан"; return 1; }
    cat "$_conf"
}

nginx_custom_test() {
    local _conf="$(front_custom_file)"
    [ -f "$_conf" ] || { log_error "Пользовательский конфиг не найден"; return 1; }
    _nginx_custom_validate "$_conf" || return 1
    log_success "Конфиг $(front_title) корректен"
}

nginx_custom_enable() {
    check_root
    if mtdd_web_direct_requested 2>/dev/null; then
        log_error 'Перед включением своего конфига выполните mtproxyl web direct off'
        return 1
    fi
    if nginx_custom_active; then
        log_info "Свой конфиг $(front_title) уже включён"
        return 0
    fi
    if [ "${SELFMASK_ENABLED:-false}" != "true" ] && ! web_is_enabled 2>/dev/null; then
        log_error "Сначала включите Selfmask или WEB Proxy"
        return 1
    fi

    echo ""
    log_warn "MTProxyL перестанет пересобирать конфиг $(front_title) при изменении настроек"
    echo -e "  ${DIM}Маршруты, домены и порты в пользовательском файле нужно синхронизировать вручную.${NC}"
    local _yn; read_line _yn "  ${BOLD}Включить свой конфиг $(front_title)? [y/N]:${NC} "
    [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }

    if [ ! -f "$(front_custom_file)" ]; then
        NGINX_CUSTOM_ENABLED="false"
        _selfmask_configure_nginx || { _selfmask_restore_port80_holders; return 1; }
        mkdir -p "$INSTALL_DIR"
        cp "$(front_generated_conf)" "$(front_custom_file)" || {
            _selfmask_restore_port80_holders
            log_error "Не удалось создать $(front_custom_file)"
            return 1
        }
        chmod 600 "$(front_custom_file)"
        log_success "Создан пользовательский конфиг из текущего рабочего"
    else
        log_info "Используем сохранённый пользовательский конфиг"
    fi

    _nginx_custom_validate "$(front_custom_file)" || {
        _selfmask_restore_port80_holders
        return 1
    }
    NGINX_CUSTOM_ENABLED="true"
    if ! save_settings; then
        NGINX_CUSTOM_ENABLED="false"
        _selfmask_restore_port80_holders
        return 1
    fi
    if ! _selfmask_configure_nginx; then
        NGINX_CUSTOM_ENABLED="false"
        save_settings
        _selfmask_configure_nginx >/dev/null 2>&1 || true
        _selfmask_restore_port80_holders
        log_error "Пользовательский конфиг не включён"
        return 1
    fi
    _selfmask_restore_port80_holders
    log_success "Свой конфиг $(front_title) включён"
    echo -e "  ${BOLD}Файл:${NC} $(front_custom_file)"
    # Другие сайты этого конфига получают :443 через маскировку движка.
    if [ "${UNKNOWN_SNI_ACTION:-}" = "reject_handshake" ]; then
        echo -e "  ${DIM}Другим доменам на :443 нужна SNI-политика mask: mtproxyl sni-policy mask${NC}"
    fi
}

nginx_custom_disable() {
    check_root
    if [ "${NGINX_CUSTOM_ENABLED:-false}" != "true" ]; then
        log_info "Свой конфиг $(front_title) уже выключен"
        return 0
    fi

    echo ""
    log_warn "$(front_title) снова будет собираться из настроек MTProxyL"
    echo -e "  ${DIM}Пользовательский файл останется на месте для повторного включения.${NC}"
    local _yn; read_line _yn "  ${BOLD}Выключить свой конфиг $(front_title)? [y/N]:${NC} "
    [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }

    NGINX_CUSTOM_ENABLED="false"
    if ! save_settings; then
        NGINX_CUSTOM_ENABLED="true"
        return 1
    fi
    if [ "${SELFMASK_ENABLED:-false}" = "true" ] || web_is_enabled 2>/dev/null; then
        if ! _selfmask_configure_nginx; then
            NGINX_CUSTOM_ENABLED="true"
            save_settings
            _selfmask_configure_nginx >/dev/null 2>&1 || true
            _selfmask_restore_port80_holders
            log_error "Не удалось вернуться к стандартному конфигу"
            return 1
        fi
        _selfmask_restore_port80_holders
    fi
    log_success "Стандартный конфиг $(front_title) включён, свой файл сохранён"
}

nginx_custom_write() {
    check_root
    mkdir -p "$INSTALL_DIR"
    local _tmp _size _backup; _backup="$(front_custom_file).bak"
    _tmp=$(_mktemp "$INSTALL_DIR") || return 1
    cat > "$_tmp"
    _size=$(stat -c %s "$_tmp" 2>/dev/null || echo 0)
    if [ "${_size:-0}" -eq 0 ] || [ "${_size:-0}" -gt 2097152 ]; then
        rm -f "$_tmp"
        log_error "Размер конфига должен быть от 1 байта до 2 МБ"
        return 1
    fi
    _nginx_custom_validate "$_tmp" || { rm -f "$_tmp"; return 1; }

    [ ! -f "$(front_custom_file)" ] || cp -f "$(front_custom_file)" "$_backup"
    chmod 600 "$_tmp"
    mv -f "$_tmp" "$(front_custom_file)"

    if nginx_custom_active && ! _selfmask_configure_nginx; then
        if [ -f "$_backup" ]; then
            mv -f "$_backup" "$(front_custom_file)"
            _selfmask_configure_nginx >/dev/null 2>&1 || true
        fi
        _selfmask_restore_port80_holders
        log_error "Изменение отменено: $(front_title) не запустился"
        return 1
    fi
    _selfmask_restore_port80_holders
    log_success "Свой конфиг $(front_title) сохранён"
}

# Переписать свой конфиг актуальным сгенерированным: после обновлений
# MTProxyL меняет конфиг держателя, а свой файл остаётся прежним. Как
# пересоздание файла супер эксперта; прежний файл остаётся рядом с .bak.
nginx_custom_reset() {
    check_root
    if [ "${SELFMASK_ENABLED:-false}" != "true" ] && ! web_is_enabled 2>/dev/null; then
        log_error "Сначала включите Selfmask или WEB Proxy"
        return 1
    fi
    echo ""
    if [ -f "$(front_custom_file)" ]; then
        log_warn "Свой конфиг $(front_title) будет перезаписан актуальным из настроек MTProxyL"
        echo -e "  ${DIM}Ваши правки пропадут; копия останется в $(front_custom_file).bak${NC}"
    else
        echo -e "  ${DIM}Свой конфиг $(front_title) будет создан из настроек MTProxyL.${NC}"
    fi
    local _yn; read_line _yn "  ${BOLD}Переписать свой конфиг? [y/N]:${NC} "
    [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }

    local _was="${NGINX_CUSTOM_ENABLED:-false}"
    # Сгенерированный конфиг собирается только при выключенном своём.
    NGINX_CUSTOM_ENABLED="false"
    if ! _selfmask_configure_nginx; then
        NGINX_CUSTOM_ENABLED="$_was"
        _selfmask_configure_nginx >/dev/null 2>&1 || true
        _selfmask_restore_port80_holders
        log_error "Не удалось собрать конфиг $(front_title)"
        return 1
    fi
    mkdir -p "$INSTALL_DIR"
    local _had=false
    [ -f "$(front_custom_file)" ] && { _had=true; cp -f "$(front_custom_file)" "$(front_custom_file).bak"; }
    if ! cp "$(front_generated_conf)" "$(front_custom_file)"; then
        NGINX_CUSTOM_ENABLED="$_was"
        _selfmask_restore_port80_holders
        log_error "Не удалось записать $(front_custom_file)"
        return 1
    fi
    chmod 600 "$(front_custom_file)"
    NGINX_CUSTOM_ENABLED="$_was"
    if [ "$_was" = "true" ] && ! _selfmask_configure_nginx; then
        _selfmask_restore_port80_holders
        log_error "$(front_title) не принял новый конфиг — остался сгенерированный"
        return 1
    fi
    _selfmask_restore_port80_holders
    if [ "$_had" = true ]; then
        log_success "Свой конфиг $(front_title) переписан актуальным"
    else
        log_success "Свой конфиг $(front_title) создан из текущих настроек"
    fi
    [ "$_was" = "true" ] || log_info "Он выключен — включить: mtproxyl selfmask nginx-config on"
    echo -e "  ${BOLD}Файл:${NC} $(front_custom_file)"
}

nginx_custom_edit() {
    check_root
    [ -f "$(front_custom_file)" ] || {
        log_error "Пользовательский конфиг не найден — сначала включите режим"
        return 1
    }
    if [ "${MTPROXYL_ASSUME_YES:-}" = "1" ] || [ ! -t 0 ]; then
        log_error "Редактор недоступен без терминала"
        log_info "Из скрипта: mtproxyl selfmask nginx-config write < nginx.conf"
        return 1
    fi

    local _tmp _editor="${EDITOR:-nano}"
    _tmp=$(_mktemp "$INSTALL_DIR") || return 1
    cp "$(front_custom_file)" "$_tmp" || return 1
    command -v "$_editor" &>/dev/null || _editor="vi"
    "$_editor" "$_tmp"
    cmp -s "$_tmp" "$(front_custom_file)" && { rm -f "$_tmp"; log_info "Файл не изменён"; return 0; }
    nginx_custom_write < "$_tmp"
    local _rc=$?
    rm -f "$_tmp"
    return $_rc
}

handle_nginx_custom_command() {
    local _cmd="${1:-status}"
    case "$_cmd" in
        status) nginx_custom_status_json ;;
        on|enable) nginx_custom_enable ;;
        off|disable) nginx_custom_disable ;;
        show) nginx_custom_show ;;
        write) nginx_custom_write ;;
        edit) nginx_custom_edit ;;
        test) nginx_custom_test ;;
        reset|recreate) nginx_custom_reset ;;
        *)
            log_error "Использование: mtproxyl selfmask nginx-config {status|on|off|show|write|edit|test|reset}"
            return 1
            ;;
    esac
}

handle_selfmask_command() {
    local subcmd="${1:-status}"
    shift 2>/dev/null || true

    case "$subcmd" in
        own-tls) check_root; mtdd_own_tls_command "$@" ;;
        status)
            if [ "${1:-}" = "--json" ]; then
                selfmask_show_status_json
            else
                selfmask_show_status
            fi
            ;;
        setup)   selfmask_setup ;;
        apply)   selfmask_apply ;;
        pq-install) selfmask_install_pq_tools ;;
        pq-nginx)   selfmask_refresh_pq_nginx ;;
        pq-upgrade) check_root; _selfmask_update_bundled_pq ;;
        nginx-config) handle_nginx_custom_command "$@" ;;
        panel-cert) check_root; selfmask_sync_panel_cert ;;
        set)     selfmask_set_param "$1" "$2" ;;
        settable) selfmask_settable_json ;;
        verify)  selfmask_verify ;;
        disable) selfmask_disable ;;
        menu)    tui_selfmask_menu ;;
        *)
            echo -e "  ${BOLD}Selfmask:${NC}"
            echo -e "    ${GREEN}selfmask status${NC}   Статус"
            echo -e "    ${GREEN}selfmask setup${NC}    Настроить через мастер"
            echo -e "    ${GREEN}selfmask apply${NC}    Применить по сохранённым параметрам"
            echo -e "    ${GREEN}selfmask set${NC} K V   Изменить параметр"
            echo -e "    ${GREEN}selfmask settable${NC} Список параметров (JSON)"
            echo -e "    ${GREEN}selfmask pq-nginx${NC}  Обновить nginx из состава MTProxyL (нужен stream для WEB)"
            echo -e "    ${GREEN}selfmask pq-upgrade${NC}  Обновить установленную сборку PQ nginx"
            echo -e "    ${GREEN}selfmask nginx-config${NC} Свой конфиг держателя (nginx/Caddy/HAProxy)"
            echo -e "    ${GREEN}selfmask panel-cert${NC} Отдать сертификат веб-панели"
            echo -e "    ${GREEN}selfmask verify${NC}   Проверка"
            echo -e "    ${GREEN}selfmask disable${NC}  Отключить"
            echo -e "    ${GREEN}selfmask menu${NC}     Открыть меню"
            ;;
    esac
}

# ── Настраиваемые параметры для внешней панели ───────────────────────────────
# Формат: КЛЮЧ|валидатор|описание — как в каталоге NFT.
# Только то, что спрашивает мастер: производным состоянием и путями
# управляет сама установка.
_SELFMASK_SETTABLE=(
    "SELFMASK_DOMAIN|custom:_validate_selfmask_domain|Домен сайта-заглушки"
    "SELFMASK_CERT_MODE|enum:letsencrypt,selfsigned,external|Тип сертификата"
    "SELFMASK_CERT_EMAIL|custom:_validate_selfmask_email|Email для Let's Encrypt"
    "SELFMASK_SITE_SOURCE|custom:_validate_selfmask_template|Шаблон, URL на index.html или путь к папке с сайтом"
    "SELFMASK_NGINX_BACKEND_PORT|range:1:65535|Порт локального nginx"
    "SELFMASK_AUTO_RENEW|bool|Автопродление сертификата"
)

_validate_selfmask_domain() {
    validate_domain "$1" && return 0
    echo "Домен вида example.com"; return 1
}

# Пустой email допустим — установка подставит admin@<домен>.
_validate_selfmask_email() {
    [ -z "$1" ] && return 0
    [[ "$1" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] && return 0
    echo "Адрес вида user@example.com"; return 1
}

# Либо имя встроенного шаблона, либо ссылка на свой index.html.
_validate_selfmask_template() {
    case "$1" in
        stub|filemanager|catrunner|mekorunner|mekodoom) return 0 ;;
        http://*|https://*)
            case "$1" in
                *[[:space:]]*|*'"'*|*"'"*|*"<"*|*">"*|*[[:cntrl:]]*)
                    echo "URL шаблона не может содержать пробелы, кавычки или управляющие символы"
                    return 1 ;;
            esac
            return 0 ;;
        /*)
            # Путь проверяем сразу: иначе панель приняла бы несуществующий
            # каталог, и подмена вскрылась бы только заглушкой вместо сайта.
            _selfmask_resolve_local_site "$1" >/dev/null 2>&1 && return 0
            echo "Каталог не найден или в нём нет index.html: $1"
            return 1
            ;;
    esac
    echo "Допустимо: stub, filemanager, catrunner, mekorunner, mekodoom, http(s)://... или путь к папке с index.html"
    return 1
}

_selfmask_find_settable() {
    local _key="$1" _entry
    for _entry in "${_SELFMASK_SETTABLE[@]}"; do
        [ "${_entry%%|*}" = "$_key" ] && { echo "$_entry"; return 0; }
    done
    return 1
}

# mtproxyl selfmask set <КЛЮЧ> <значение> — меняет только сохранённое
# значение. Сайт и сертификат перевыпускает selfmask apply.
selfmask_set_param() {
    local _key="$1" _val="$2" _entry
    if [ -z "$_key" ]; then
        log_error "Использование: mtproxyl selfmask set <ключ> <значение>"
        return 1
    fi
    if ! _entry=$(_selfmask_find_settable "$_key"); then
        log_error "Параметр '${_key}' недоступен для изменения"
        log_info "Список: mtproxyl selfmask settable"
        return 1
    fi
    local _rest="${_entry#*|}"
    local _validator="${_rest%%|*}"

    local _err
    if ! _err=$(_expert_validate "$_validator" "$_val" 2>&1); then
        log_error "Недопустимое значение для ${_key}: ${_err}"
        return 1
    fi

    if [ "$_key" = SELFMASK_CERT_MODE ] && [ "$_val" = external ]; then
        _selfmask_external_validate "${SELFMASK_CERT_DIR:-}" "${SELFMASK_DOMAIN:-}" || return 1
    fi
    printf -v "$_key" '%s' "$_val"
    save_selfmask_settings
    log_success "${_key} = ${_val}"
    log_info "Примените настройку заново: mtproxyl selfmask apply"
}

selfmask_settable_json() {
    local _entry _key _validator _desc _first=1
    local _JSON_ESCAPE_OUT _key_json _valid_json _desc_json
    printf '['
    for _entry in "${_SELFMASK_SETTABLE[@]}"; do
        _key="${_entry%%|*}"
        local _rest="${_entry#*|}"
        _validator="${_rest%%|*}"
        if [ "$_key" = SELFMASK_CERT_MODE ] && [ -z "${SELFMASK_CERT_DIR:-}" ]; then
            _validator="enum:letsencrypt,selfsigned"
        fi
        _desc="${_rest#*|}"
        [ $_first -eq 1 ] || printf ','
        _first=0
        json_escape_fast "$_key"; _key_json="$_JSON_ESCAPE_OUT"
        json_escape_fast "$_validator"; _valid_json="$_JSON_ESCAPE_OUT"
        json_escape_fast "$_desc"; _desc_json="$_JSON_ESCAPE_OUT"
        json_escape_fast "${!_key:-}"
        printf '{"key":"%s","validator":"%s","description":"%s","value":"%s"}' \
            "$_key_json" "$_valid_json" "$_desc_json" "$_JSON_ESCAPE_OUT"
    done
    printf ']\n'
}

# Неинтерактивная установка по сохранённым параметрам.
# selfmask_setup для панели не годится: под обходом подтверждений он берёт
# значения по умолчанию, а не введённые в интерфейсе.
selfmask_apply() {
    check_root

    if web_is_enabled 2>/dev/null && web_frontend_is_haproxy 2>/dev/null; then
        log_error "Selfmask нельзя применить, пока внешний HAProxy держит WEB на :443"
        return 1
    fi

    if ! selfmask_supported_os; then
        log_error "Selfmask пока поддерживается только на Debian/Ubuntu"
        return 1
    fi

    if ! validate_domain "${SELFMASK_DOMAIN:-}"; then
        log_error "Домен не задан или некорректен"
        log_info "Задайте его: mtproxyl selfmask set SELFMASK_DOMAIN example.com"
        return 1
    fi

    if web_is_enabled && ! web_layout_is_split && [ "${SELFMASK_DOMAIN:-}" = "$(web_domain)" ]; then
        log_error "В shared домены Selfmask и WEB должны различаться; используйте другой домен или split"
        return 1
    fi

    # Мастер подставляет email сам, здесь делаем то же явно.
    if [ "${SELFMASK_CERT_MODE:-letsencrypt}" = "letsencrypt" ] && [ -z "${SELFMASK_CERT_EMAIL:-}" ]; then
        SELFMASK_CERT_EMAIL="admin@${SELFMASK_DOMAIN}"
    fi

    log_info "Домен:   ${SELFMASK_DOMAIN}"
    log_info "Шаблон:  $(_selfmask_template_label "${SELFMASK_SITE_SOURCE:-stub}")"
    log_info "Сертификат: ${SELFMASK_CERT_MODE:-letsencrypt}"

    if [ "${SELFMASK_CERT_MODE:-}" = external ]; then
        _selfmask_external_validate "${SELFMASK_CERT_DIR:-}" "$SELFMASK_DOMAIN" || return 1
    fi
    _selfmask_install_deps         || return 1
    _selfmask_install_pq_nginx     || return 1
    _selfmask_deploy_site          || return 1
    if [ "${SELFMASK_CERT_MODE:-letsencrypt}" = "selfsigned" ]; then
        _selfmask_generate_selfsigned_cert || return 1
    elif [ "${SELFMASK_CERT_MODE:-}" != external ]; then
        _selfmask_obtain_cert      || { _selfmask_restore_port80_holders; return 1; }
    fi
    if web_is_enabled && web_needs_separate_cert; then
        _web_obtain_cert || { _selfmask_restore_port80_holders; return 1; }
    fi
    if mtdd_web_direct_active; then mtdd_web_direct_sync_cert || return 1; fi
    if mtdd_own_tls_active; then mtdd_web_direct_sync_cert "" own || return 1; fi
    SELFMASK_CONFIGURE_ACTIVE="true" _selfmask_configure_nginx || { _selfmask_restore_port80_holders; return 1; }
    _selfmask_apply_mtproxyl_settings || { _selfmask_restore_port80_holders; return 1; }
    if [ "${SELFMASK_CERT_MODE:-letsencrypt}" = "letsencrypt" ]; then
        _selfmask_setup_renewal || true
        _selfmask_handoff_cert_to_panel || true
    fi
    if web_is_enabled && web_needs_separate_cert; then _selfmask_setup_renewal || true; fi
    _selfmask_restore_port80_holders
    selfmask_verify || return 1

    echo ""
    log_success "Selfmask настроен"
    _selfmask_web_decoy_notice
}

# Поставить только инструменты PQ, без настройки заглушки: проверке домена
# нужен openssl с X25519MLKEM768, а ради неё весь мастер — чересчур.
# Установка из Release. Раньше выходила молча, если что-то уже стояло, —
# и обновиться на свежий релиз можно было только снеся каталог руками.
# Теперь показываем, что стоит и что предлагается, и переспрашиваем.
selfmask_install_pq_tools() {
    check_root

    local _installed=""
    [ -x "$(_selfmask_pq_openssl_bin)" ] && \
        _installed=$("$(_selfmask_pq_openssl_bin)" version 2>/dev/null | awk '{print $2}')

    if _system_openssl_has_pq && [ -z "$_installed" ]; then
        log_success "Уже есть: $(_pq_openssl_source)"
        log_info "Системный OpenSSL умеет PQ сам, своя сборка не обязательна"
        echo ""
        local _a; read_line _a "  ${BOLD}Всё равно поставить сборку из Release (${SELFMASK_PQ_OPENSSL_VERSION})? [y/N]:${NC} "
        [[ "$_a" =~ ^[yY] ]] || { log_info "Оставляем системный"; return 0; }
    elif [ -n "$_installed" ]; then
        log_info "Установлено сейчас: OpenSSL ${_installed}"
        log_info "В Release: OpenSSL ${SELFMASK_PQ_OPENSSL_VERSION} (${SELFMASK_PQ_RELEASE_TAG})"
        if [ "$_installed" = "${SELFMASK_PQ_OPENSSL_VERSION}" ]; then
            log_warn "Версия та же — переустановка заменит файлы теми же самыми"
        fi
        echo ""
        local _a; read_line _a "  ${BOLD}Скачать и переустановить из Release? [y/N]:${NC} "
        [[ "$_a" =~ ^[yY] ]] || { log_info "Оставляем как есть"; return 0; }
    fi

    if ! selfmask_supported_os; then
        log_error "Готовая сборка есть только для Debian/Ubuntu"
        log_info "На других системах поставьте OpenSSL ${SELFMASK_MIN_SYSTEM_OPENSSL}+ средствами дистрибутива"
        return 1
    fi

    # force: без него установка увидела бы уже лежащие файлы и вышла молча.
    _selfmask_install_pq_nginx openssl force || return 1
    log_success "Готово: $(_pq_openssl_source)"
}
