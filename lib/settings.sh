#!/bin/bash
# MTProxyL — сохранение / загрузка настроек

# ── Значения по умолчанию ─────────────────────────────────────
MTPROXYL_MODE="manager"
# Чем менеджер держит движок: binary — бинарник MTProxyL-Telemt под systemd
# (по умолчанию), docker — образ в контейнере. ENGINE_VERSION пуст = последний telemt.
ENGINE_BACKEND="binary"
# Какой прокси держит менеджер: telemt (по умолчанию) или mtdd
# (https://github.com/ugDeDe/mtdd, только бинарник под systemd, x86_64).
ENGINE_KIND="telemt"
ENGINE_VERSION=""
# Свой бинарник telemt: ссылка https и sha256, если его указали. Пусто — релиз.
ENGINE_CUSTOM_URL=""
ENGINE_CUSTOM_SHA256=""
# Имя службы и бинарника движка-бинарника: random — случайное (по умолчанию
# для новых установок), standard — mtproxyl-telemt. Пусто — ещё не выбрано.
ENGINE_SERVICE_NAMING=""
ENGINE_SERVICE_NAME=""
# Случайное имя службы mtdd (ENGINE_KIND=mtdd, ENGINE_SERVICE_NAMING=random):
# своё, потому что при смене движка службы telemt и mtdd стоят рядом.
MTDD_SERVICE_NAME=""
PROXY_PORT=443
PROXY_BIND_IP=""
PROXY_IPV6="auto"
# Какие клиентские транспорты поднимает менеджер: обычный MTProto, WEB или оба.
# Для старых settings.conf значение выводится из WEB_ENABLED при загрузке.
PROXY_MODE="mtproto"
PROXY_METRICS_PORT=9090
# REST API движка. MTProxyL включает его явно и вешает на localhost:
# у telemt по умолчанию listen = "0.0.0.0:9091", то есть без явной
# записи API смотрел бы в интернет.
PROXY_API_PORT=9091
PROXY_DOMAIN="autoscout24.ru"
PROXY_CONCURRENCY=8192
PROXY_CPUS=""
PROXY_MEMORY=""
CUSTOM_IP=""
# Публичные IPv4 прокси: пусто — один адрес, как раньше; all — все с интерфейсов.
SERVER_IPS=""
FAKE_CERT_LEN=2048
PROXY_PROTOCOL="false"
PROXY_PROTOCOL_TRUSTED_CIDRS=""
AD_TAG=""
GEOBLOCK_MODE="blacklist"
BLOCKLIST_COUNTRIES=""
MASKING_ENABLED="true"
MASKING_HOST=""
MASKING_PORT=443
MASKING_RELAY_MAX_BYTES=""
UNKNOWN_SNI_ACTION="reject_handshake"
PROXY_SECRET_URL=""
PROXY_CONFIG_V4_URL=""
PROXY_CONFIG_V6_URL=""
# Только оптимизация: telemt на сервере нет и не нужен, работаем как набор
# host-фиксов (zapret2, лимитер, By-MEKO, гео). Всё, что требует движка,
# из меню уходит — включая жалобы на его отсутствие.
TOOLS_ONLY="false"
# Порог покрытия дата-центров Telegram, ниже которого бот шлёт уведомление.
DC_THRESHOLD="80"
# Перезапуск движка, если покрытие DC ниже порога. Охлаждение — пауза между
# перезапусками, минут: после старта DC поднимаются не сразу.
DC_RESTART_ENABLED="false"
DC_RESTART_THRESHOLD="50"
DC_RESTART_COOLDOWN="5"
IP_HISTORY_LIMIT="200"
# Как часто снимать адреса в историю, минут. 0 — только при открытой панели.
IP_HISTORY_INTERVAL="5"
BACKUP_RETENTION_DAYS="30"

# Доступность из России (Globalping). Токен лежит отдельно, в
# ${INSTALL_DIR}/availability/token: settings.conf читается всем миром.
AVAILABILITY_ENABLED="false"
AVAILABILITY_INTERVAL="15"
AVAILABILITY_PROBES="20"
AVAILABILITY_THRESHOLD="50"
AVAILABILITY_HISTORY_LIMIT="1000"
AVAILABILITY_HOST=""
AVAILABILITY_PORT=""
AVAILABILITY_SNI=""
AVAILABILITY_SOCKS=""

# Маршрут до Telegram через Cloudflare WARP (warpscout). В туннель уходят
# только подсети Telegram; клиенты приходят на сервер по-прежнему напрямую.
WARP_ENABLED="false"
WARP_WATCHDOG_ENABLED="true"
# socks — вариант A (SOCKS5 warpscout + redsocks), iface — вариант B
# (интерфейс WireGuard и policy routing).
WARP_MODE="socks"
WARP_PROTO="awg"
# Пусто — лучший по задержке; иначе коды стран (DE,NL) или узлов (FRA,AMS).
WARP_LOCATION=""
WARP_ENDPOINT=""
# Узлы Cloudflare, исключённые из выбора; пусто — без исключений.
WARP_EXCLUDE="DME"
WARP_SOCKS_PORT="41080"
WARP_REDIR_PORT="41081"
WARP_MTU="1280"
WARP_FWMARK="0x100000"
# Маршруты движка, выключенные на время работы варианта C — вернём при выключении.
WARP_DISABLED_UPSTREAMS=""
# VLESS (Xray-core): локальный SOCKS5, через который идёт весь трафик движка.
VLESS_ENABLED="false"
VLESS_PORT=41100
VLESS_DANTE_PORT=0
VLESS_ACTIVE=""
VLESS_DISABLED_UPSTREAMS=""
VLESS_WATCHDOG_ENABLED="true"
VLESS_ME_DISABLED="false"
# HWID и клиент подписки: провайдеры Happ/INCY отдают ссылки только знакомому
# User-Agent и считают устройства по x-hwid.
VLESS_HWID=""
VLESS_HWID_ENABLED="true"
VLESS_SUB_UA="Happ/3.23.0"

# Режим супер эксперта: конфиг движка ведёт пользователь вручную,
# менеджер только копирует его файл на место config.toml
SUPEREXPERT_ENABLED="false"
NGINX_CUSTOM_ENABLED="false"
FRONT_SERVER="nginx"          # nginx|caddy|haproxy — держатель заглушки Selfmask и WEB
API_ENABLED="false"           # mtproxyl-api — внешний API управления
API_LISTEN="127.0.0.1:9190"
API_ALLOW=""
API_TLS="off"                 # off|selfmask
HTTPS_HSTS_ENABLED="true"
HTTPS_PERMISSIONS_ENABLED="true"
# Журнал запросов nginx: по умолчанию не пишется, растёт на гигабайты
NGINX_ACCESS_LOG="false"
NGINX_WORKER_CONNECTIONS=""
NGINX_WORKER_RLIMIT_NOFILE=""

# Selfmask (локальный nginx + Let's Encrypt либо самоподписанный сертификат)
SELFMASK_ENABLED="false"
SELFMASK_DOMAIN=""
SELFMASK_SITE_SOURCE="stub"
SELFMASK_SITE_DIR="/var/www/mtproxyl-selfmask"
SELFMASK_NGINX_BACKEND_PORT="8444"
SELFMASK_CERT_EMAIL=""
SELFMASK_NGINX_SITE_NAME="mtproxyl-selfmask"
SELFMASK_AUTO_RENEW="true"
SELFMASK_TLS_PROTOCOLS="TLSv1.3"
SELFMASK_CERT_DIR=""
SELFMASK_CERT_MODE="letsencrypt"  # letsencrypt|selfsigned|external

# Доступ к панели через домен Selfmask. Путь хранится отдельно и включается
# только явной командой `mtproxyl panel selfmask on`: один base_path сам по
# себе не должен неожиданно публиковать панель через заглушку.
PANEL_SELFMASK_ENABLED="false"
PANEL_SELFMASK_PATH=""
PANEL_SELFMASK_PREV_LISTEN=""
PANEL_SELFMASK_PREV_BASE_PATH=""
PANEL_SELFMASK_STATE_FILE="${INSTALL_DIR}/panel-selfmask.conf"

# WEB Proxy (движок 3.5.1+). Публичный TLS держит nginx MTProxyL либо внешний
# HAProxy. Домен и сайт по умолчанию берутся у Selfmask.
WEB_ENABLED="false"
MTDD_WEB_DIRECT="false"
MTDD_OWN_TLS="false"
WEB_MTDD_RTC=""
WEB_MTDD_HTTP2="auto"
WEB_FRONTEND="nginx"       # nginx|haproxy, кто держит публичный TLS endpoint
# shared — WEB и FakeTLS на одном публичном порту, nginx разводит их по SNI.
# split — у WEB свой порт, движок остаётся на PROXY_PORT напрямую; тогда
# ssl_preread не нужен, а zapret2 и лимитер фильтруются по порту прокси.
WEB_LAYOUT="shared"
WEB_PUBLIC_PORT="443"       # публичный порт встроенного nginx
WEB_DOMAIN=""
WEB_HOSTS=""               # дополнительные WEB-домены через запятую, telemt 3.5.15+
WEB_CARRIER="websocket"        # https|https-lanes|websocket|websocket-lanes
WEB_TARGET_ENABLED="false"  # реаниматор: WEB у цели поднят MTProxyL
WEB_TARGET_PORT=""          # публичный порт цели на время WEB
WEB_TARGET_PREV_SAVED="false"
WEB_TARGET_PREV_PUBLIC_PORT=""
WEB_TARGET_PREV_PP_CIDRS=""
WEB_CARRIERS=""             # порядок перебора через запятую (telemt 3.5.4+); пусто — перебора нет
WEB_SECRET_MODE="dd"        # plain|dd, ee движок в WEB не поддерживает
WEB_LISTEN_ADDR="127.0.0.1" # интерфейс plain HTTP listener'а telemt
WEB_LISTEN_PORT="15080"     # приватный listener telemt, transport = "web"
WEB_TRUSTED_PROXY_CIDRS="127.0.0.1/32" # кто может передавать X-Forwarded-For
WEB_TLS_PORT="15444"        # приватный TLS frontend shared
WEB_MTPROXY_PORT="15443"    # куда nginx отдаёт FakeTLS после разбора SNI
WEB_HAPROXY_CERT=""          # PEM с сертификатом и ключом для готового фрагмента
WEB_DECOY_MODE="empty"              # empty|static_directory|mekodoom|http_upstream
WEB_DECOY_DIR=""
WEB_DECOY_UPSTREAM=""
WEB_DECOY_RESOLVE="never"  # never|startup: DNS origin только при подготовке конфига
WEB_DEBUG="false"           # [web.debug].enabled, страница /web-status
WEB_DEBUG_SIDEBAND="false"  # [web.debug].sideband: отчёты bridge-страницы (telemt 3.5.8+)
WEB_DNS_CHECK="true"        # false — не сверять A-запись WEB-домена (CDN, балансировщик)
WEB_BASE_PATH=""            # [[web.vhosts]].base_path: WEB под путём (telemt 3.5.8+)
WEB_FP_SEED=""              # своя строка на установку: из неё берётся CSP заглушки
WEB_ONLY_PREV_NFT="false"
WEB_ONLY_PREV_ZAPRET2="false"

# Снимок того, что было до включения Selfmask — иначе отключение не может
# вернуть прежний fake SNI. Файл per-mode: один набор имён на оба режима.
SELFMASK_PREV_SAVED="false"
SELFMASK_PREV_DOMAIN=""
SELFMASK_PREV_MASK_HOST=""
SELFMASK_PREV_MASK_PORT=""
SELFMASK_PREV_UNKNOWN_SNI=""
SELFMASK_PREV_MASKING_ENABLED=""
SELFMASK_PREV_FAKE_CERT_LEN=""
SELFMASK_PREV_PUBLIC_HOST=""

# Порт, запомненный за каждым режимом: при переключении режима порт
# восстанавливается, а не тянется из предыдущего режима.
PORT_PROFILE_MANAGER=""
PORT_PROFILE_REANIMATOR=""

# Права на settings.conf: порт, fake SNI и домен видно снаружи по одному
# подключению, секретов в файле нет — они в secrets.conf с правами 600.
# Каталог остаётся 711: проход к файлу с известным именем, без листинга.
_SETTINGS_FILE_MODE="644"
_INSTALL_DIR_MODE="711"

# Убирает одинарные кавычки и переводы строк перед записью в конфиги формата KEY='val'.
_settings_sanitize_vars() {
    local _k _v
    for _k in "$@"; do
        _v="${!_k:-}"
        case "$_v" in
            *\'*|*$'\n'*|*$'\r'*)
                _v="${_v//\'/}"
                _v="${_v//$'\n'/ }"
                _v="${_v//$'\r'/}"
                printf -v "$_k" '%s' "$_v" ;;
        esac
    done
}

save_settings() {
    mkdir -p "$INSTALL_DIR"
    _settings_sanitize_vars MTPROXYL_MODE ENGINE_BACKEND ENGINE_KIND ENGINE_VERSION ENGINE_CUSTOM_URL ENGINE_CUSTOM_SHA256 ENGINE_SERVICE_NAMING ENGINE_SERVICE_NAME MTDD_SERVICE_NAME PROXY_MODE PROXY_PORT PROXY_BIND_IP PROXY_IPV6 PROXY_METRICS_PORT PROXY_API_PORT PROXY_DOMAIN PROXY_CONCURRENCY PROXY_CPUS PROXY_MEMORY CUSTOM_IP SERVER_IPS FAKE_CERT_LEN PROXY_PROTOCOL PROXY_PROTOCOL_TRUSTED_CIDRS AD_TAG GEOBLOCK_MODE BLOCKLIST_COUNTRIES MASKING_ENABLED MASKING_HOST MASKING_PORT MASKING_RELAY_MAX_BYTES UNKNOWN_SNI_ACTION PROXY_SECRET_URL PROXY_CONFIG_V4_URL PROXY_CONFIG_V6_URL TOOLS_ONLY DC_THRESHOLD DC_RESTART_ENABLED DC_RESTART_THRESHOLD DC_RESTART_COOLDOWN IP_HISTORY_LIMIT IP_HISTORY_INTERVAL BACKUP_RETENTION_DAYS AVAILABILITY_ENABLED AVAILABILITY_INTERVAL AVAILABILITY_PROBES AVAILABILITY_THRESHOLD AVAILABILITY_HISTORY_LIMIT AVAILABILITY_HOST AVAILABILITY_PORT AVAILABILITY_SNI AVAILABILITY_SOCKS WARP_ENABLED WARP_WATCHDOG_ENABLED WARP_MODE WARP_PROTO WARP_LOCATION WARP_ENDPOINT WARP_EXCLUDE WARP_SOCKS_PORT WARP_REDIR_PORT WARP_MTU WARP_FWMARK WARP_DISABLED_UPSTREAMS VLESS_ENABLED VLESS_PORT VLESS_DANTE_PORT VLESS_ACTIVE VLESS_DISABLED_UPSTREAMS VLESS_WATCHDOG_ENABLED VLESS_ME_DISABLED VLESS_HWID VLESS_HWID_ENABLED VLESS_SUB_UA SELFMASK_ENABLED SELFMASK_DOMAIN SELFMASK_SITE_SOURCE SELFMASK_SITE_DIR SELFMASK_NGINX_BACKEND_PORT SELFMASK_CERT_EMAIL SELFMASK_NGINX_SITE_NAME SELFMASK_AUTO_RENEW SELFMASK_TLS_PROTOCOLS SELFMASK_CERT_MODE SELFMASK_CERT_DIR WEB_ENABLED MTDD_WEB_DIRECT MTDD_OWN_TLS WEB_MTDD_RTC WEB_MTDD_HTTP2 WEB_FRONTEND WEB_LAYOUT WEB_PUBLIC_PORT WEB_DOMAIN WEB_HOSTS WEB_CARRIER WEB_CARRIERS WEB_TARGET_ENABLED WEB_TARGET_PORT WEB_TARGET_PREV_SAVED WEB_TARGET_PREV_PUBLIC_PORT WEB_TARGET_PREV_PP_CIDRS WEB_SECRET_MODE WEB_LISTEN_ADDR WEB_LISTEN_PORT WEB_TRUSTED_PROXY_CIDRS WEB_TLS_PORT WEB_MTPROXY_PORT WEB_HAPROXY_CERT WEB_DECOY_MODE WEB_DECOY_DIR WEB_DECOY_UPSTREAM WEB_DECOY_RESOLVE WEB_DEBUG WEB_DEBUG_SIDEBAND WEB_DNS_CHECK WEB_BASE_PATH WEB_FP_SEED WEB_ONLY_PREV_NFT WEB_ONLY_PREV_ZAPRET2 SUPEREXPERT_ENABLED NGINX_CUSTOM_ENABLED FRONT_SERVER API_ENABLED API_LISTEN API_ALLOW API_TLS HTTPS_HSTS_ENABLED HTTPS_PERMISSIONS_ENABLED NGINX_ACCESS_LOG NGINX_WORKER_CONNECTIONS NGINX_WORKER_RLIMIT_NOFILE PORT_PROFILE_MANAGER PORT_PROFILE_REANIMATOR IPBLOCK_ENABLED IPBLOCK_ACTION IPBLOCK_LIST IPBLOCK_LIST6
    chmod "$_INSTALL_DIR_MODE" "$INSTALL_DIR" 2>/dev/null || true
    local tmp
    # Временный файл рядом с целевым: mv в пределах одной ФС — это rename(2),
    # то есть замена целиком. Через /tmp (обычно tmpfs) mv выродился бы в
    # copy+truncate, и читатель увидел бы файл в середине записи.
    tmp=$(_mktemp "$INSTALL_DIR") || { log_error "Не удалось создать временный файл"; return 1; }

    cat > "$tmp" << SETTINGS_EOF || return 1
# MTProxyL — настройки v${VERSION}
# Создано: $(date -u '+%Y-%m-%d %H:%M:%S UTC')
# НЕ РЕДАКТИРУЙТЕ ВРУЧНУЮ — используйте 'mtproxyl' для изменения

# Режим работы: manager (владеет своим telemt) | reanimator (чинит чужой)
MTPROXYL_MODE='${MTPROXYL_MODE}'

# Движок менеджера: docker | binary; прокси: telemt | mtdd
ENGINE_BACKEND='${ENGINE_BACKEND}'
ENGINE_KIND='${ENGINE_KIND}'
ENGINE_VERSION='${ENGINE_VERSION}'
ENGINE_CUSTOM_URL='${ENGINE_CUSTOM_URL}'
ENGINE_CUSTOM_SHA256='${ENGINE_CUSTOM_SHA256}'
ENGINE_SERVICE_NAMING='${ENGINE_SERVICE_NAMING}'
ENGINE_SERVICE_NAME='${ENGINE_SERVICE_NAME}'
MTDD_SERVICE_NAME='${MTDD_SERVICE_NAME}'

# Конфигурация прокси
PROXY_MODE='${PROXY_MODE}'
PROXY_PORT='${PROXY_PORT}'
PROXY_BIND_IP='${PROXY_BIND_IP}'
PROXY_IPV6='${PROXY_IPV6:-auto}'
PROXY_METRICS_PORT='${PROXY_METRICS_PORT}'
PROXY_API_PORT='${PROXY_API_PORT}'
PROXY_DOMAIN='${PROXY_DOMAIN}'
PROXY_CONCURRENCY='${PROXY_CONCURRENCY}'
PROXY_CPUS='${PROXY_CPUS}'
PROXY_MEMORY='${PROXY_MEMORY}'
CUSTOM_IP='${CUSTOM_IP}'
SERVER_IPS='${SERVER_IPS}'
FAKE_CERT_LEN='${FAKE_CERT_LEN}'
PROXY_PROTOCOL='${PROXY_PROTOCOL}'
PROXY_PROTOCOL_TRUSTED_CIDRS='${PROXY_PROTOCOL_TRUSTED_CIDRS}'

# Рекламная метка (от @MTProxyBot)
AD_TAG='${AD_TAG}'

# Гео-блокировка
GEOBLOCK_MODE='${GEOBLOCK_MODE}'
BLOCKLIST_COUNTRIES='${BLOCKLIST_COUNTRIES}'

# Маскировка трафика
MASKING_ENABLED='${MASKING_ENABLED}'
MASKING_HOST='${MASKING_HOST}'
MASKING_PORT='${MASKING_PORT}'
MASKING_RELAY_MAX_BYTES='${MASKING_RELAY_MAX_BYTES}'
UNKNOWN_SNI_ACTION='${UNKNOWN_SNI_ACTION}'

# Пользовательские URL инфраструктуры Telegram
PROXY_SECRET_URL='${PROXY_SECRET_URL}'
PROXY_CONFIG_V4_URL='${PROXY_CONFIG_V4_URL}'
PROXY_CONFIG_V6_URL='${PROXY_CONFIG_V6_URL}'

# Автообновление

# Автоматическая ротация секретов
TOOLS_ONLY='${TOOLS_ONLY}'
DC_THRESHOLD='${DC_THRESHOLD}'
DC_RESTART_ENABLED='${DC_RESTART_ENABLED}'
DC_RESTART_THRESHOLD='${DC_RESTART_THRESHOLD}'
DC_RESTART_COOLDOWN='${DC_RESTART_COOLDOWN}'
IP_HISTORY_LIMIT='${IP_HISTORY_LIMIT}'
IP_HISTORY_INTERVAL='${IP_HISTORY_INTERVAL}'
BACKUP_RETENTION_DAYS='${BACKUP_RETENTION_DAYS}'

# Доступность из России
AVAILABILITY_ENABLED='${AVAILABILITY_ENABLED}'
AVAILABILITY_INTERVAL='${AVAILABILITY_INTERVAL}'
AVAILABILITY_PROBES='${AVAILABILITY_PROBES}'
AVAILABILITY_THRESHOLD='${AVAILABILITY_THRESHOLD}'
AVAILABILITY_HISTORY_LIMIT='${AVAILABILITY_HISTORY_LIMIT}'
AVAILABILITY_HOST='${AVAILABILITY_HOST}'
AVAILABILITY_PORT='${AVAILABILITY_PORT}'
AVAILABILITY_SNI='${AVAILABILITY_SNI}'
AVAILABILITY_SOCKS='${AVAILABILITY_SOCKS}'

# Маршрут до Telegram через WARP
WARP_ENABLED='${WARP_ENABLED}'
WARP_WATCHDOG_ENABLED='${WARP_WATCHDOG_ENABLED}'
WARP_MODE='${WARP_MODE}'
WARP_PROTO='${WARP_PROTO}'
WARP_LOCATION='${WARP_LOCATION}'
WARP_ENDPOINT='${WARP_ENDPOINT}'
WARP_EXCLUDE='${WARP_EXCLUDE}'
WARP_SOCKS_PORT='${WARP_SOCKS_PORT}'
WARP_REDIR_PORT='${WARP_REDIR_PORT}'
WARP_MTU='${WARP_MTU}'
WARP_FWMARK='${WARP_FWMARK}'
WARP_DISABLED_UPSTREAMS='${WARP_DISABLED_UPSTREAMS}'

# VLESS
VLESS_ENABLED='${VLESS_ENABLED}'
VLESS_PORT='${VLESS_PORT}'
VLESS_DANTE_PORT='${VLESS_DANTE_PORT}'
VLESS_ACTIVE='${VLESS_ACTIVE}'
VLESS_DISABLED_UPSTREAMS='${VLESS_DISABLED_UPSTREAMS}'
VLESS_WATCHDOG_ENABLED='${VLESS_WATCHDOG_ENABLED}'
VLESS_ME_DISABLED='${VLESS_ME_DISABLED}'
VLESS_HWID='${VLESS_HWID}'
VLESS_HWID_ENABLED='${VLESS_HWID_ENABLED}'
VLESS_SUB_UA='${VLESS_SUB_UA}'

# Selfmask
SELFMASK_ENABLED='${SELFMASK_ENABLED}'
SELFMASK_DOMAIN='${SELFMASK_DOMAIN}'
SELFMASK_SITE_SOURCE='${SELFMASK_SITE_SOURCE}'
SELFMASK_SITE_DIR='${SELFMASK_SITE_DIR}'
SELFMASK_NGINX_BACKEND_PORT='${SELFMASK_NGINX_BACKEND_PORT}'
SELFMASK_CERT_EMAIL='${SELFMASK_CERT_EMAIL}'
SELFMASK_NGINX_SITE_NAME='${SELFMASK_NGINX_SITE_NAME}'
SELFMASK_AUTO_RENEW='${SELFMASK_AUTO_RENEW}'
SELFMASK_TLS_PROTOCOLS='${SELFMASK_TLS_PROTOCOLS}'
SELFMASK_CERT_MODE='${SELFMASK_CERT_MODE}'
SELFMASK_CERT_DIR='${SELFMASK_CERT_DIR:-}'

# WEB Proxy
WEB_ENABLED='${WEB_ENABLED}'
MTDD_WEB_DIRECT='${MTDD_WEB_DIRECT}'
MTDD_OWN_TLS='${MTDD_OWN_TLS}'
WEB_MTDD_RTC='${WEB_MTDD_RTC}'
WEB_MTDD_HTTP2='${WEB_MTDD_HTTP2}'
WEB_FRONTEND='${WEB_FRONTEND}'
WEB_LAYOUT='${WEB_LAYOUT}'
WEB_PUBLIC_PORT='${WEB_PUBLIC_PORT}'
WEB_DOMAIN='${WEB_DOMAIN}'
WEB_HOSTS='${WEB_HOSTS}'
WEB_CARRIER='${WEB_CARRIER}'
WEB_CARRIERS='${WEB_CARRIERS}'
WEB_TARGET_ENABLED='${WEB_TARGET_ENABLED}'
WEB_TARGET_PORT='${WEB_TARGET_PORT}'
WEB_TARGET_PREV_SAVED='${WEB_TARGET_PREV_SAVED}'
WEB_TARGET_PREV_PUBLIC_PORT='${WEB_TARGET_PREV_PUBLIC_PORT}'
WEB_TARGET_PREV_PP_CIDRS='${WEB_TARGET_PREV_PP_CIDRS}'
WEB_SECRET_MODE='${WEB_SECRET_MODE}'
WEB_LISTEN_ADDR='${WEB_LISTEN_ADDR}'
WEB_LISTEN_PORT='${WEB_LISTEN_PORT}'
WEB_TRUSTED_PROXY_CIDRS='${WEB_TRUSTED_PROXY_CIDRS}'
WEB_TLS_PORT='${WEB_TLS_PORT}'
WEB_MTPROXY_PORT='${WEB_MTPROXY_PORT}'
WEB_HAPROXY_CERT='${WEB_HAPROXY_CERT}'
WEB_DECOY_MODE='${WEB_DECOY_MODE}'
WEB_DECOY_DIR='${WEB_DECOY_DIR}'
WEB_DECOY_UPSTREAM='${WEB_DECOY_UPSTREAM}'
WEB_DECOY_RESOLVE='${WEB_DECOY_RESOLVE}'
WEB_DEBUG='${WEB_DEBUG}'
WEB_DEBUG_SIDEBAND='${WEB_DEBUG_SIDEBAND}'
WEB_DNS_CHECK='${WEB_DNS_CHECK}'
WEB_BASE_PATH='${WEB_BASE_PATH}'
WEB_FP_SEED='${WEB_FP_SEED}'
WEB_ONLY_PREV_NFT='${WEB_ONLY_PREV_NFT}'
WEB_ONLY_PREV_ZAPRET2='${WEB_ONLY_PREV_ZAPRET2}'

# Режим супер эксперта
SUPEREXPERT_ENABLED='${SUPEREXPERT_ENABLED}'

# Пользовательский конфиг nginx
NGINX_CUSTOM_ENABLED='${NGINX_CUSTOM_ENABLED}'
FRONT_SERVER='${FRONT_SERVER}'
API_ENABLED='${API_ENABLED}'
API_LISTEN='${API_LISTEN}'
API_ALLOW='${API_ALLOW}'
API_TLS='${API_TLS}'
HTTPS_HSTS_ENABLED='${HTTPS_HSTS_ENABLED}'
HTTPS_PERMISSIONS_ENABLED='${HTTPS_PERMISSIONS_ENABLED}'
NGINX_ACCESS_LOG='${NGINX_ACCESS_LOG}'
NGINX_WORKER_CONNECTIONS='${NGINX_WORKER_CONNECTIONS:-}'
NGINX_WORKER_RLIMIT_NOFILE='${NGINX_WORKER_RLIMIT_NOFILE:-}'

# Порты, запомненные за режимами
PORT_PROFILE_MANAGER='${PORT_PROFILE_MANAGER}'
PORT_PROFILE_REANIMATOR='${PORT_PROFILE_REANIMATOR}'

# Блокировка IP адресов
IPBLOCK_ENABLED='${IPBLOCK_ENABLED}'
IPBLOCK_ACTION='${IPBLOCK_ACTION}'
IPBLOCK_LIST='${IPBLOCK_LIST}'
IPBLOCK_LIST6='${IPBLOCK_LIST6}'
SETTINGS_EOF

    chmod "$_SETTINGS_FILE_MODE" "$tmp" || return 1
    local _digest
    if [ -n "${_CH_EXPECT:-}" ]; then
        _digest=$(_change_digest "$tmp") || return 1
        if [ "$(_change_digest "$SETTINGS_FILE")" != "$_CH_EXPECT" ]; then
            log_error "Настройки изменились параллельно, повторите действие."
            return 1
        fi
    fi
    if [ "${_CH_TUI:-}" = 1 ]; then _change_menu_begin settings; fi
    if ! mv "$tmp" "$SETTINGS_FILE"; then
        if [ "${_CH_TUI:-}" = 1 ]; then _change_menu_end 1 || :; fi
        return 1
    fi
    if [ -n "${_CH_EXPECT:-}" ]; then _CH_EXPECT=$_digest; _CH_WROTE=1; fi

    local _save_rc=0
    save_selfmask_settings || _save_rc=1
    save_panel_selfmask_settings || _save_rc=1
    if [ "${_CH_TUI:-}" = 1 ]; then _change_menu_end "$_save_rc" || :; fi
    return "$_save_rc"
}

# ── Selfmask: отдельный набор настроек на каждый режим ─────────
# PQ nginx на хосте один, но «чей» selfmask настроен — у manager и reanimator
# своё, иначе после переключения светится чужой.
_selfmask_conf_file() {
    echo "${INSTALL_DIR}/selfmask-${MTPROXYL_MODE:-manager}.conf"
}

save_selfmask_settings() {
    mkdir -p "$INSTALL_DIR"
    _settings_sanitize_vars SELFMASK_ENABLED SELFMASK_DOMAIN SELFMASK_SITE_SOURCE SELFMASK_SITE_DIR SELFMASK_NGINX_BACKEND_PORT SELFMASK_CERT_EMAIL SELFMASK_NGINX_SITE_NAME SELFMASK_AUTO_RENEW SELFMASK_TLS_PROTOCOLS SELFMASK_CERT_MODE SELFMASK_CERT_DIR SELFMASK_PREV_SAVED SELFMASK_PREV_DOMAIN SELFMASK_PREV_MASK_HOST SELFMASK_PREV_MASK_PORT SELFMASK_PREV_UNKNOWN_SNI SELFMASK_PREV_MASKING_ENABLED SELFMASK_PREV_FAKE_CERT_LEN SELFMASK_PREV_PUBLIC_HOST
    local _f; _f=$(_selfmask_conf_file)
    local _tmp
    _tmp=$(_mktemp "$INSTALL_DIR") || { log_error "Не удалось создать временный файл"; return 1; }
    cat > "$_tmp" << SELFMASK_EOF
# MTProxyL — настройки Selfmask для режима ${MTPROXYL_MODE:-manager}
SELFMASK_ENABLED='${SELFMASK_ENABLED}'
SELFMASK_DOMAIN='${SELFMASK_DOMAIN}'
SELFMASK_SITE_SOURCE='${SELFMASK_SITE_SOURCE}'
SELFMASK_SITE_DIR='${SELFMASK_SITE_DIR}'
SELFMASK_NGINX_BACKEND_PORT='${SELFMASK_NGINX_BACKEND_PORT}'
SELFMASK_CERT_EMAIL='${SELFMASK_CERT_EMAIL}'
SELFMASK_NGINX_SITE_NAME='${SELFMASK_NGINX_SITE_NAME}'
SELFMASK_AUTO_RENEW='${SELFMASK_AUTO_RENEW}'
SELFMASK_TLS_PROTOCOLS='${SELFMASK_TLS_PROTOCOLS}'
SELFMASK_CERT_MODE='${SELFMASK_CERT_MODE}'
SELFMASK_CERT_DIR='${SELFMASK_CERT_DIR:-}'

# Что было до включения Selfmask — для возврата при отключении
SELFMASK_PREV_SAVED='${SELFMASK_PREV_SAVED}'
SELFMASK_PREV_DOMAIN='${SELFMASK_PREV_DOMAIN}'
SELFMASK_PREV_MASK_HOST='${SELFMASK_PREV_MASK_HOST}'
SELFMASK_PREV_MASK_PORT='${SELFMASK_PREV_MASK_PORT}'
SELFMASK_PREV_UNKNOWN_SNI='${SELFMASK_PREV_UNKNOWN_SNI}'
SELFMASK_PREV_MASKING_ENABLED='${SELFMASK_PREV_MASKING_ENABLED}'
SELFMASK_PREV_FAKE_CERT_LEN='${SELFMASK_PREV_FAKE_CERT_LEN}'
SELFMASK_PREV_PUBLIC_HOST='${SELFMASK_PREV_PUBLIC_HOST}'
SELFMASK_EOF
    chmod 600 "$_tmp"
    mv "$_tmp" "$_f"
}

# Общий URL только задаёт точку входа и не заменяет логин с паролем.
# Не кладём его в общий settings.conf с правами 644: отдельный файл читает root.
save_panel_selfmask_settings() {
    mkdir -p "$INSTALL_DIR"
    _settings_sanitize_vars PANEL_SELFMASK_ENABLED PANEL_SELFMASK_PATH PANEL_SELFMASK_PREV_LISTEN PANEL_SELFMASK_PREV_BASE_PATH
    local _tmp; _tmp=$(_mktemp "$INSTALL_DIR") || return 1
    cat > "$_tmp" << PANEL_SELFMASK_EOF
# MTProxyL — доступ панели через домен Selfmask
PANEL_SELFMASK_ENABLED='${PANEL_SELFMASK_ENABLED}'
PANEL_SELFMASK_PATH='${PANEL_SELFMASK_PATH}'
PANEL_SELFMASK_PREV_LISTEN='${PANEL_SELFMASK_PREV_LISTEN}'
PANEL_SELFMASK_PREV_BASE_PATH='${PANEL_SELFMASK_PREV_BASE_PATH}'
PANEL_SELFMASK_EOF
    chmod 600 "$_tmp"
    mv "$_tmp" "$PANEL_SELFMASK_STATE_FILE"
}

load_panel_selfmask_settings() {
    [ -f "$PANEL_SELFMASK_STATE_FILE" ] || return 0
    local _line _key _val
    while IFS= read -r _line; do
        [[ "$_line" =~ ^[[:space:]]*# ]] && continue
        [[ "$_line" =~ ^([A-Z_][A-Z0-9_]*)=\'([^\']*)\'$ ]] || continue
        _key="${BASH_REMATCH[1]}"; _val="${BASH_REMATCH[2]}"
        case "$_key" in
            PANEL_SELFMASK_ENABLED|PANEL_SELFMASK_PATH|PANEL_SELFMASK_PREV_LISTEN|PANEL_SELFMASK_PREV_BASE_PATH)
                printf -v "$_key" '%s' "$_val" ;;
        esac
    done < "$PANEL_SELFMASK_STATE_FILE"
}

# Значения из per-mode файла перекрывают то, что пришло из settings.conf.
# Если файла ещё нет (обновление со старой версии) — остаются текущие,
# и они запишутся в per-mode файл при первом сохранении.
load_selfmask_settings() {
    local _f; _f=$(_selfmask_conf_file)
    [ -f "$_f" ] || return 0
    local _line _key _val
    while IFS= read -r _line; do
        [[ "$_line" =~ ^[[:space:]]*# ]] && continue
        [[ "$_line" =~ ^([A-Z_][A-Z0-9_]*)=\'([^\']*)\'$ ]] || continue
        _key="${BASH_REMATCH[1]}"; _val="${BASH_REMATCH[2]}"
        case "$_key" in
            SELFMASK_ENABLED|SELFMASK_DOMAIN|SELFMASK_SITE_SOURCE|SELFMASK_SITE_DIR|\
            SELFMASK_NGINX_BACKEND_PORT|SELFMASK_CERT_EMAIL|SELFMASK_NGINX_SITE_NAME|\
            SELFMASK_AUTO_RENEW|SELFMASK_TLS_PROTOCOLS|SELFMASK_CERT_MODE|SELFMASK_CERT_DIR|\
            SELFMASK_PREV_SAVED|SELFMASK_PREV_DOMAIN|SELFMASK_PREV_MASK_HOST|\
            SELFMASK_PREV_MASK_PORT|SELFMASK_PREV_UNKNOWN_SNI|\
            SELFMASK_PREV_MASKING_ENABLED|SELFMASK_PREV_FAKE_CERT_LEN|\
            SELFMASK_PREV_PUBLIC_HOST)
                printf -v "$_key" '%s' "$_val" ;;
        esac
    done < "$_f"
}

_selfmask_reset_defaults() {
    SELFMASK_ENABLED="false"
    SELFMASK_DOMAIN=""
    SELFMASK_SITE_SOURCE="stub"
    SELFMASK_SITE_DIR="/var/www/mtproxyl-selfmask"
    SELFMASK_NGINX_BACKEND_PORT="8444"
    SELFMASK_CERT_EMAIL=""
    SELFMASK_NGINX_SITE_NAME="mtproxyl-selfmask"
    SELFMASK_AUTO_RENEW="true"
    SELFMASK_TLS_PROTOCOLS="TLSv1.3"
    SELFMASK_CERT_MODE="letsencrypt"
    SELFMASK_CERT_DIR=""
    SELFMASK_PREV_SAVED="false"
    SELFMASK_PREV_DOMAIN=""
    SELFMASK_PREV_MASK_HOST=""
    SELFMASK_PREV_MASK_PORT=""
    SELFMASK_PREV_UNKNOWN_SNI=""
    SELFMASK_PREV_MASKING_ENABLED=""
    SELFMASK_PREV_FAKE_CERT_LEN=""
    SELFMASK_PREV_PUBLIC_HOST=""
}

# Смена режима: профиль старого режима сохраняем, профиль нового
# подгружаем (а если его ещё нет — начинаем с чистых значений, чтобы
# selfmask одного режима не «протёк» в другой).
switch_selfmask_profile() {
    local _new="$1"
    save_selfmask_settings
    MTPROXYL_MODE="$_new"
    if [ -f "$(_selfmask_conf_file)" ]; then
        load_selfmask_settings
    else
        _selfmask_reset_defaults
    fi
}

# Запоминаем порт уходящего режима и восстанавливаем порт входящего.
# Для manager, если запомненного нет, берём порт из его же config.toml.
# Возвращает 0, если порт изменился (вызывающий переприменяет правила).
switch_port_profile() {
    local _new="$1" _old="${MTPROXYL_MODE:-manager}"
    local _before="${PROXY_PORT:-}"

    case "$_old" in
        manager)    PORT_PROFILE_MANAGER="$_before" ;;
        reanimator) PORT_PROFILE_REANIMATOR="$_before" ;;
    esac

    local _restore=""
    case "$_new" in
        manager)
            _restore="${PORT_PROFILE_MANAGER}"
            local _ecfg; _ecfg=$(engine_config_path 2>/dev/null || echo "${CONFIG_DIR}/config.toml")
            if [ -z "$_restore" ] && [ -f "$_ecfg" ]; then
                _restore=$(awk '/^port[[:space:]]*=/{gsub(/[^0-9]/,"",$3); print $3; exit}' "$_ecfg" 2>/dev/null)
            fi ;;
        reanimator) _restore="${PORT_PROFILE_REANIMATOR}" ;;
    esac

    [ -n "$_restore" ] && [[ "$_restore" =~ ^[0-9]+$ ]] && PROXY_PORT="$_restore"
    [ "$PROXY_PORT" != "$_before" ]
}

# Привести права каталога и settings.conf к нужным — для копий, где каталог
# остался 700 с прошлых версий. Обычный вызов обходится одним stat.
_fix_settings_perms() {
    [ "${EUID:-$(id -u)}" -eq 0 ] || return 0
    [ -f "$SETTINGS_FILE" ] || return 0
    local _cur
    _cur=$(stat -c '%a' "$INSTALL_DIR" "$SETTINGS_FILE" 2>/dev/null | tr '\n' ' ')
    if [ "$_cur" = "${_INSTALL_DIR_MODE} ${_SETTINGS_FILE_MODE} " ]; then
        [ -f "$PANEL_SELFMASK_STATE_FILE" ] && chmod 600 "$PANEL_SELFMASK_STATE_FILE" 2>/dev/null || true
        return 0
    fi
    chmod "$_INSTALL_DIR_MODE" "$INSTALL_DIR" 2>/dev/null || true
    chmod "$_SETTINGS_FILE_MODE" "$SETTINGS_FILE" 2>/dev/null || true
    [ -f "$PANEL_SELFMASK_STATE_FILE" ] && chmod 600 "$PANEL_SELFMASK_STATE_FILE" 2>/dev/null || true
    # Подкаталоги закрываем явно: до сих пор их прятал только закрытый на
    # листинг родитель, а теперь через него можно пройти.
    chmod 700 "${STATS_DIR:-${INSTALL_DIR}/relay_stats}" "${BACKUP_DIR:-${INSTALL_DIR}/backups}" 2>/dev/null || true
}

load_settings() {
    local _proxy_mode_loaded="false"
    local _engine_backend_loaded="false"
    # Отсутствие settings.conf раньше означало выход сразу, вместе с ним
    # пропускался load_selfmask_settings — и 'selfmask set' затирал значения.
    if [ -f "$SETTINGS_FILE" ]; then
        while IFS= read -r line; do
            [[ "$line" =~ ^[[:space:]]*# ]] && continue
            [[ "$line" =~ ^[[:space:]]*$ ]] && continue

            if [[ "$line" =~ ^([A-Z_][A-Z0-9_]*)=\'([^\']*)\'$ ]]; then
                local key="${BASH_REMATCH[1]}" val="${BASH_REMATCH[2]}"
            elif [[ "$line" =~ ^([A-Z_][A-Z0-9_]*)=\"([^\"]*)\"$ ]]; then
                local key="${BASH_REMATCH[1]}" val="${BASH_REMATCH[2]}"
            elif [[ "$line" =~ ^([A-Z_][A-Z0-9_]*)=([^[:space:]]*)$ ]]; then
                local key="${BASH_REMATCH[1]}" val="${BASH_REMATCH[2]}"
            else
                continue
            fi

            case "$key" in
                MTPROXYL_MODE|ENGINE_BACKEND|ENGINE_KIND|ENGINE_VERSION|ENGINE_CUSTOM_URL|ENGINE_CUSTOM_SHA256|\
                ENGINE_SERVICE_NAMING|ENGINE_SERVICE_NAME|MTDD_SERVICE_NAME|\
                PROXY_MODE|PROXY_PORT|PROXY_BIND_IP|PROXY_IPV6|PROXY_METRICS_PORT|PROXY_API_PORT|PROXY_DOMAIN|PROXY_CONCURRENCY|\
                PROXY_CPUS|PROXY_MEMORY|CUSTOM_IP|SERVER_IPS|FAKE_CERT_LEN|\
                PROXY_PROTOCOL|PROXY_PROTOCOL_TRUSTED_CIDRS|\
                AD_TAG|GEOBLOCK_MODE|BLOCKLIST_COUNTRIES|\
                MASKING_ENABLED|MASKING_HOST|MASKING_PORT|MASKING_RELAY_MAX_BYTES|\
                UNKNOWN_SNI_ACTION|\
                PROXY_SECRET_URL|PROXY_CONFIG_V4_URL|PROXY_CONFIG_V6_URL|\
                BACKUP_RETENTION_DAYS|IP_HISTORY_LIMIT|IP_HISTORY_INTERVAL|TOOLS_ONLY|DC_THRESHOLD|\
                DC_RESTART_ENABLED|DC_RESTART_THRESHOLD|DC_RESTART_COOLDOWN|\
                AVAILABILITY_ENABLED|AVAILABILITY_INTERVAL|AVAILABILITY_PROBES|\
                AVAILABILITY_THRESHOLD|AVAILABILITY_HISTORY_LIMIT|AVAILABILITY_HOST|AVAILABILITY_PORT|AVAILABILITY_SNI|AVAILABILITY_SOCKS|\
                WARP_ENABLED|WARP_WATCHDOG_ENABLED|WARP_MODE|WARP_PROTO|WARP_LOCATION|WARP_ENDPOINT|WARP_EXCLUDE|\
                WARP_SOCKS_PORT|WARP_REDIR_PORT|WARP_MTU|WARP_FWMARK|\
                WARP_DISABLED_UPSTREAMS|VLESS_ENABLED|VLESS_PORT|VLESS_DANTE_PORT|VLESS_ACTIVE|VLESS_DISABLED_UPSTREAMS|VLESS_WATCHDOG_ENABLED|VLESS_ME_DISABLED|VLESS_HWID|VLESS_HWID_ENABLED|VLESS_SUB_UA|\
                SELFMASK_ENABLED|SELFMASK_DOMAIN|SELFMASK_SITE_SOURCE|SELFMASK_SITE_DIR|\
                SELFMASK_NGINX_BACKEND_PORT|SELFMASK_CERT_EMAIL|SELFMASK_NGINX_SITE_NAME|\
                SELFMASK_AUTO_RENEW|SELFMASK_TLS_PROTOCOLS|SELFMASK_CERT_MODE|SELFMASK_CERT_DIR|\
                PANEL_SELFMASK_ENABLED|PANEL_SELFMASK_PATH|PANEL_SELFMASK_PREV_LISTEN|\
                PANEL_SELFMASK_PREV_BASE_PATH|\
                WEB_ENABLED|MTDD_WEB_DIRECT|MTDD_OWN_TLS|WEB_MTDD_RTC|WEB_MTDD_HTTP2|WEB_FRONTEND|WEB_LAYOUT|WEB_PUBLIC_PORT|WEB_DOMAIN|WEB_HOSTS|WEB_DECOY_RESOLVE|WEB_CARRIER|WEB_CARRIERS|WEB_TARGET_ENABLED|WEB_TARGET_PORT|WEB_TARGET_PREV_SAVED|WEB_TARGET_PREV_PUBLIC_PORT|WEB_TARGET_PREV_PP_CIDRS|WEB_SECRET_MODE|\
                WEB_LISTEN_ADDR|WEB_LISTEN_PORT|WEB_TRUSTED_PROXY_CIDRS|\
                WEB_TLS_PORT|WEB_MTPROXY_PORT|\
                WEB_HAPROXY_CERT|\
                WEB_DECOY_MODE|WEB_DECOY_DIR|WEB_DECOY_UPSTREAM|WEB_DEBUG|WEB_FP_SEED|\
                WEB_DEBUG_SIDEBAND|WEB_BASE_PATH|WEB_DNS_CHECK|\
                WEB_ONLY_PREV_NFT|WEB_ONLY_PREV_ZAPRET2|\
                SUPEREXPERT_ENABLED|NGINX_CUSTOM_ENABLED|FRONT_SERVER|API_ENABLED|API_LISTEN|API_ALLOW|API_TLS|HTTPS_HSTS_ENABLED|HTTPS_PERMISSIONS_ENABLED|NGINX_ACCESS_LOG|NGINX_WORKER_CONNECTIONS|NGINX_WORKER_RLIMIT_NOFILE|\
                IPBLOCK_ENABLED|IPBLOCK_ACTION|IPBLOCK_LIST|IPBLOCK_LIST6|\
                PORT_PROFILE_MANAGER|PORT_PROFILE_REANIMATOR)
                    printf -v "$key" '%s' "$val"
                    [ "$key" = "PROXY_MODE" ] && _proxy_mode_loaded="true"
                    [ "$key" = "ENGINE_BACKEND" ] && _engine_backend_loaded="true"
                    ;;
            esac
        done < "$SETTINGS_FILE"
    fi

    # Root-only файл имеет приоритет. Чтение из settings.conf выше оставлено
    # только для миграции ранней dev-реализации этого режима.
    load_panel_selfmask_settings

    # Валидация
    case "$MTPROXYL_MODE" in
        manager|reanimator) ;;
        *) MTPROXYL_MODE="manager" ;;
    esac
    # Старый settings.conf без ENGINE_BACKEND на Docker-установке остаётся на docker.
    if [ -f "$SETTINGS_FILE" ] && [ "$_engine_backend_loaded" != "true" ] && \
       [ -f "${CONFIG_DIR:-${INSTALL_DIR}/mtproxy}/config.toml" ] && \
       [ ! -f "${CONFIG_DIR:-${INSTALL_DIR}/mtproxy}/telemt.toml" ] && \
       [ ! -f "${INSTALL_DIR}/engine/.version" ]; then
        ENGINE_BACKEND="docker"
    fi
    case "$ENGINE_BACKEND" in
        docker|binary) ;;
        *) ENGINE_BACKEND="binary" ;;
    esac
    case "$ENGINE_KIND" in
        telemt|mtdd) ;;
        *) ENGINE_KIND="telemt" ;;
    esac
    case "$ENGINE_SERVICE_NAMING" in random|standard|"") ;; *) ENGINE_SERVICE_NAMING="" ;; esac
    [[ "$ENGINE_SERVICE_NAME" =~ ^[a-z][a-z0-9-]{2,31}$ ]] || ENGINE_SERVICE_NAME=""
    [[ "$MTDD_SERVICE_NAME" =~ ^[a-z][a-z0-9-]{2,31}$ ]] || MTDD_SERVICE_NAME=""
    declare -F binengine_apply_names >/dev/null && binengine_apply_names
    declare -F mtdd_mgr_ctx >/dev/null && mtdd_mgr_ctx
    case "${PROXY_IPV6:-auto}" in auto|true|false) ;; *) log_error "Некорректный PROXY_IPV6"; return 1 ;; esac
    if [ -n "${PROXY_BIND_IP:-}" ] && { ! validate_ip_literal "$PROXY_BIND_IP" || [[ "$PROXY_BIND_IP" = *:* ]] || [ "$PROXY_BIND_IP" = 0.0.0.0 ]; }; then
        log_error "Некорректный PROXY_BIND_IP в settings.conf"
        return 1
    fi
    [[ "$PROXY_PORT" =~ ^[0-9]+$ ]] && [ "$PROXY_PORT" -ge 1 ] && [ "$PROXY_PORT" -le 65535 ] || PROXY_PORT=443
    [[ "$PROXY_METRICS_PORT" =~ ^[0-9]+$ ]] && [ "$PROXY_METRICS_PORT" -ge 1 ] && [ "$PROXY_METRICS_PORT" -le 65535 ] || PROXY_METRICS_PORT=9090
    [[ "$PROXY_API_PORT" =~ ^[0-9]+$ ]] && [ "$PROXY_API_PORT" -ge 1 ] && [ "$PROXY_API_PORT" -le 65535 ] || PROXY_API_PORT=9091
    [[ "$MASKING_PORT" =~ ^[0-9]+$ ]] && [ "$MASKING_PORT" -ge 1 ] && [ "$MASKING_PORT" -le 65535 ] || MASKING_PORT=443
    [[ "$FAKE_CERT_LEN" =~ ^[0-9]+$ ]] && [ "$FAKE_CERT_LEN" -ge 512 ] || FAKE_CERT_LEN=2048
    [[ "$VLESS_PORT" =~ ^[0-9]+$ ]] && [ "$VLESS_PORT" -ge 1 ] && [ "$VLESS_PORT" -le 65535 ] || VLESS_PORT=41100
    [[ "$VLESS_DANTE_PORT" =~ ^[1-9][0-9]{0,4}$ ]] && [ "$VLESS_DANTE_PORT" -le 65535 ] || VLESS_DANTE_PORT=0
    [ "$VLESS_ENABLED" = "true" ] || VLESS_ENABLED="false"
    [ "$VLESS_WATCHDOG_ENABLED" = "false" ] || VLESS_WATCHDOG_ENABLED="true"
    [ "$VLESS_ME_DISABLED" = "true" ] || VLESS_ME_DISABLED="false"
    [ "$VLESS_HWID_ENABLED" = "false" ] || VLESS_HWID_ENABLED="true"
    [[ "$VLESS_HWID" =~ ^[A-Za-z0-9=-]{10,64}$ ]] || VLESS_HWID=""
    [ -n "$VLESS_SUB_UA" ] || VLESS_SUB_UA="Happ/3.23.0"
    [[ "$VLESS_ACTIVE" =~ ^[0-9a-f]{8}$ ]] || VLESS_ACTIVE=""
    [[ "$PROXY_CONCURRENCY" =~ ^[0-9]+$ ]] || PROXY_CONCURRENCY=8192
    [[ "$PROXY_PROTOCOL" == "true" ]] || PROXY_PROTOCOL="false"
    if [ -n "$PROXY_PROTOCOL_TRUSTED_CIDRS" ] \
       && ! _validate_cidr_list "$PROXY_PROTOCOL_TRUSTED_CIDRS" >/dev/null 2>&1; then
        PROXY_PROTOCOL_TRUSTED_CIDRS=""
    fi
    [[ "$GEOBLOCK_MODE" == "whitelist" ]] || GEOBLOCK_MODE="blacklist"
    case "$UNKNOWN_SNI_ACTION" in
        mask|drop|accept|reject_handshake) ;;
        *) UNKNOWN_SNI_ACTION="reject_handshake" ;;
    esac

    [[ "$SELFMASK_NGINX_BACKEND_PORT" =~ ^[0-9]+$ ]] && [ "$SELFMASK_NGINX_BACKEND_PORT" -ge 1 ] && [ "$SELFMASK_NGINX_BACKEND_PORT" -le 65535 ] || SELFMASK_NGINX_BACKEND_PORT="8444"
    [ "$SELFMASK_ENABLED" = "true" ] || SELFMASK_ENABLED="false"
    [ "$SELFMASK_AUTO_RENEW" = "false" ] || SELFMASK_AUTO_RENEW="true"
    [ -n "$SELFMASK_SITE_DIR" ] || SELFMASK_SITE_DIR="/var/www/mtproxyl-selfmask"
    [ -n "$SELFMASK_NGINX_SITE_NAME" ] || SELFMASK_NGINX_SITE_NAME="mtproxyl-selfmask"
    [ -n "$SELFMASK_SITE_SOURCE" ] || SELFMASK_SITE_SOURCE="stub"
    [ "$SELFMASK_TLS_PROTOCOLS" = "TLSv1.3" ] || SELFMASK_TLS_PROTOCOLS="TLSv1.3"
    [ "$PANEL_SELFMASK_ENABLED" = "true" ] || PANEL_SELFMASK_ENABLED="false"
    if [ "$PANEL_SELFMASK_ENABLED" = "true" ] &&
       ! [[ "$PANEL_SELFMASK_PATH" =~ ^/[A-Za-z0-9_-]{1,64}$ ]]; then
        PANEL_SELFMASK_ENABLED="false"
        PANEL_SELFMASK_PATH=""
    fi
    # Selfmask своего режима — уже после того, как известен MTPROXYL_MODE
    load_selfmask_settings

    case "$SELFMASK_CERT_MODE" in
        letsencrypt|selfsigned|external) ;;
        *) SELFMASK_CERT_MODE="letsencrypt" ;;
    esac

    [ "$WEB_ENABLED" = "true" ] || WEB_ENABLED="false"
    if [ "${_proxy_mode_loaded:-false}" != "true" ]; then
        [ "$WEB_ENABLED" = "true" ] && PROXY_MODE="combined" || PROXY_MODE="mtproto"
    fi
    case "$PROXY_MODE" in
        mtproto)  WEB_ENABLED="false" ;;
        web)      WEB_ENABLED="true" ;;
        combined) WEB_ENABLED="true" ;;
        *)        PROXY_MODE="$([ "$WEB_ENABLED" = "true" ] && echo combined || echo mtproto)" ;;
    esac
    [ "$MTDD_WEB_DIRECT" = true ] || MTDD_WEB_DIRECT=false
    case "$WEB_LAYOUT" in
        shared|split) ;;
        *) WEB_LAYOUT="shared" ;;
    esac
    case "$WEB_FRONTEND" in
        nginx|haproxy|haproxy-nginx) ;;
        *) WEB_FRONTEND="nginx" ;;
    esac
    [[ "$WEB_PUBLIC_PORT" =~ ^[0-9]+$ ]] && [ "$WEB_PUBLIC_PORT" -ge 1 ] && [ "$WEB_PUBLIC_PORT" -le 65535 ] || WEB_PUBLIC_PORT="443"
    [ "$WEB_DEBUG" = "true" ] || WEB_DEBUG="false"
    [[ "$ENGINE_CUSTOM_URL" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?/[^[:space:]\"\'\`\\\$]+$ ]] || ENGINE_CUSTOM_URL=""
    [[ "$ENGINE_CUSTOM_SHA256" =~ ^[0-9a-f]{64}$ ]] || ENGINE_CUSTOM_SHA256=""
    [ "$WEB_DEBUG_SIDEBAND" = "true" ] || WEB_DEBUG_SIDEBAND="false"
    [ "$WEB_DNS_CHECK" = "false" ] || WEB_DNS_CHECK="true"
    [ -z "$WEB_BASE_PATH" ] || { [ "${#WEB_BASE_PATH}" -le 128 ] \
        && [[ "$WEB_BASE_PATH" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*(/[A-Za-z0-9][A-Za-z0-9_-]*)*$ ]]; } || WEB_BASE_PATH=""
    case "$WEB_CARRIER" in
        https|https-lanes|websocket|websocket-lanes) ;;
        *) WEB_CARRIER="websocket" ;;
    esac
    [ "$WEB_TARGET_ENABLED" = "true" ] || WEB_TARGET_ENABLED="false"
    [[ "$WEB_TARGET_PORT" =~ ^[0-9]{1,5}$ ]] || WEB_TARGET_PORT=""
    if { [ "${ENGINE_KIND:-}" = mtdd ] || [ "${MTPROXYL_MODE:-}" = reanimator ]; } &&
        [[ "$WEB_CARRIERS" =~ ^(websocket|https|webrtc)(,(websocket|https|webrtc)){0,2}$ ]]; then :
    elif ! [[ "$WEB_CARRIERS" =~ ^(https|https-lanes|websocket|websocket-lanes)(,(https|https-lanes|websocket|websocket-lanes)){0,3}$ ]]; then WEB_CARRIERS=""; fi
    # ee движок в WEB не принимает — только plain и dd.
    case "$WEB_SECRET_MODE" in
        plain|dd) ;;
        *) WEB_SECRET_MODE="dd" ;;
    esac
    case "$WEB_DECOY_MODE" in
        empty|static_directory|mekodoom|http_upstream) ;;
        *) WEB_DECOY_MODE="empty" ;;
    esac
    _validate_web_listen_addr "$WEB_LISTEN_ADDR" >/dev/null 2>&1 || WEB_LISTEN_ADDR="127.0.0.1"
    _validate_web_trusted_proxy_cidrs "$WEB_TRUSTED_PROXY_CIDRS" >/dev/null 2>&1 \
        || WEB_TRUSTED_PROXY_CIDRS="127.0.0.1/32"
    [[ "$WEB_LISTEN_PORT" =~ ^[0-9]+$ ]] && [ "$WEB_LISTEN_PORT" -ge 1 ] && [ "$WEB_LISTEN_PORT" -le 65535 ] || WEB_LISTEN_PORT="15080"
    [[ "$WEB_TLS_PORT" =~ ^[0-9]+$ ]] && [ "$WEB_TLS_PORT" -ge 1 ] && [ "$WEB_TLS_PORT" -le 65535 ] || WEB_TLS_PORT="15444"
    [[ "$WEB_MTPROXY_PORT" =~ ^[0-9]+$ ]] && [ "$WEB_MTPROXY_PORT" -ge 1 ] && [ "$WEB_MTPROXY_PORT" -le 65535 ] || WEB_MTPROXY_PORT="15443"

    [ "$SUPEREXPERT_ENABLED" = "true" ] || SUPEREXPERT_ENABLED="false"
    [ "$NGINX_CUSTOM_ENABLED" = "true" ] || NGINX_CUSTOM_ENABLED="false"
    case "$FRONT_SERVER" in nginx|caddy|haproxy) ;; *) FRONT_SERVER="nginx" ;; esac
    [ "$API_ENABLED" = "true" ] || API_ENABLED="false"
    [[ "$API_LISTEN" =~ ^(\[[0-9a-fA-F:]+\]|[0-9.]+):[0-9]+$ ]] || API_LISTEN="127.0.0.1:9190"
    [[ "$API_ALLOW" =~ ^[0-9a-fA-F:.,/]*$ ]] || API_ALLOW=""
    case "$API_TLS" in off|selfmask) ;; *) API_TLS="off" ;; esac
    [[ "$IP_HISTORY_INTERVAL" =~ ^[0-9]+$ ]] || IP_HISTORY_INTERVAL="5"

    [ "$AVAILABILITY_ENABLED" = "true" ] || AVAILABILITY_ENABLED="false"
    [[ "$AVAILABILITY_INTERVAL" =~ ^[0-9]+$ ]] && [ "$AVAILABILITY_INTERVAL" -ge 1 ] || AVAILABILITY_INTERVAL="15"
    [[ "$AVAILABILITY_PROBES" =~ ^[0-9]+$ ]] && [ "$AVAILABILITY_PROBES" -ge 1 ] && [ "$AVAILABILITY_PROBES" -le 50 ] || AVAILABILITY_PROBES="20"
    [[ "$AVAILABILITY_THRESHOLD" =~ ^[0-9]+$ ]] && [ "$AVAILABILITY_THRESHOLD" -le 100 ] || AVAILABILITY_THRESHOLD="50"
    [ "$DC_RESTART_ENABLED" = "true" ] || DC_RESTART_ENABLED="false"
    _validate_server_ips "${SERVER_IPS:-}" >/dev/null || SERVER_IPS=""
    [[ "$DC_RESTART_THRESHOLD" =~ ^[0-9]+$ ]] && [ "$DC_RESTART_THRESHOLD" -ge 1 ] && [ "$DC_RESTART_THRESHOLD" -le 100 ] || DC_RESTART_THRESHOLD="50"
    [[ "$DC_RESTART_COOLDOWN" =~ ^[0-9]+$ ]] && [ "$DC_RESTART_COOLDOWN" -ge 1 ] && [ "$DC_RESTART_COOLDOWN" -le 1440 ] || DC_RESTART_COOLDOWN="5"
    [[ "$AVAILABILITY_HISTORY_LIMIT" =~ ^[0-9]+$ ]] && [ "$AVAILABILITY_HISTORY_LIMIT" -ge 1 ] && [ "$AVAILABILITY_HISTORY_LIMIT" -le 100000 ] || AVAILABILITY_HISTORY_LIMIT="1000"

    _fix_settings_perms
    # Команды только на чтение (их зовут панель и API на каждый запрос) не
    # чинят таймеры и логи — это десятки форков на каждый вызов.
    [ "${_SETTINGS_READ_ONLY:-}" = 1 ] && return 0
    _ensure_ip_history_timer
    _ensure_availability_timer
    if declare -F _ensure_dc_watch_timer >/dev/null; then _ensure_dc_watch_timer; fi
    # Починка юнитов и логов — десятки форков; хватает раза в 10 минут
    # и сразу после смены версии.
    local _stamp="${INSTALL_DIR}/.maint-stamp" _st_t=0 _st_v=""
    read -r _st_t _st_v 2>/dev/null < "$_stamp" || true
    [[ "$_st_t" =~ ^[0-9]+$ ]] || _st_t=0
    if [ "$_st_v" = "${VERSION:-}" ] && [ $(( ${EPOCHSECONDS:-0} - _st_t )) -ge 0 ] \
       && [ $(( ${EPOCHSECONDS:-0} - _st_t )) -lt 600 ]; then
        return 0
    fi
    _ensure_quiet_timers
    if declare -F _selfmask_ensure_log_limits >/dev/null; then _selfmask_ensure_log_limits; fi
    if declare -F shaping_ensure_tick_script >/dev/null; then shaping_ensure_tick_script || true; fi
    # Реаниматор: вторая [web.limits] от ручной правки хозяина уронит цель на
    # следующем старте — чиним, не дожидаясь своих операций с ней.
    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ] && declare -F web_target_heal_tables >/dev/null; then
        ( load_detect_settings && web_target_heal_tables ) >/dev/null 2>&1 || true
    fi
    # Новая версия может поменять раскладку zapret2 — один раз после обновления.
    if [ "$_st_v" != "${VERSION:-}" ] && declare -F zapret2_refresh_if_needed >/dev/null; then
        ( load_nft_settings && zapret2_refresh_if_needed ) >/dev/null 2>&1 || true
    fi
    [ "${EUID:-1}" -eq 0 ] && printf '%s %s\n' "${EPOCHSECONDS:-0}" "${VERSION:-}" 2>/dev/null > "$_stamp"
    return 0
}

# Юниты по таймеру пишут «Starting/Finished» на каждый запуск. Старые установки
# получают тишину здесь, новые — сразу из генераторов юнитов.
_ensure_quiet_timers() {
    [ "$(id -u)" -eq 0 ] || return 0
    local _t _svc _changed=""
    for _t in /etc/systemd/system/mtproxyl*.timer; do
        [ -f "$_t" ] || continue
        _svc=$(sed -n 's/^Unit=//p' "$_t" | head -1)
        _svc="/etc/systemd/system/${_svc:-$(basename "$_t" .timer).service}"
        [ -f "$_svc" ] && ! grep -q '^LogLevelMax=' "$_svc" || continue
        sed -i '/^Type=oneshot$/a LogLevelMax=notice\nSyslogLevel=notice' "$_svc" && _changed=1
    done
    [ -z "$_changed" ] || systemctl daemon-reload 2>/dev/null || true
}
