#!/bin/bash
# MTProxyL — установка режима менеджера аргументами, без единого вопроса.
# Нужна при переезде: заблокировали адрес — поднимаем копию на другом сервере
# с тем же портом, доменом ссылок, секретами и меткой, и меняем только A-запись.

# Ответы мастера фиксов задаются здесь, а читает их _fix_read (lib/install.sh).
_FIX_ANS_ZAPRET2=""
_FIX_ANS_ZAPRET2_SET="false"
_FIX_ANS_LIMITER=""
_FIX_ANS_LIMITER_SET="false"
_FIX_ANS_OTHER_ACTION=""
_FIX_ANS_MEKO=""
_FIX_ANS_ENGINE=""
_FIX_ANS_ENGINE_VERSION=""

# Пусто — «не задано»: такие параметры остаются на значениях по умолчанию.
_IA_PORT=""; _IA_METRICS_PORT=""; _IA_API_PORT=""
_IA_PROXY_MODE=""
_IA_HOST=""; _IA_SNI=""; _IA_AD_TAG=""
_IA_SERVER_IPS=""
_IA_LISTEN_IP=""
_IA_IPV6=""
_IA_MASK=""; _IA_SNI_POLICY=""
_IA_CPUS=""; _IA_MEMORY=""
_IA_SECRETS=()
_IA_NGX_CONN=""; _IA_NGX_FILES=""; _IA_SELFMASK_CERT_DIR=""
_IA_SELFMASK_DOMAIN=""; _IA_SELFMASK_CERT=""; _IA_SELFMASK_EMAIL=""
_IA_SELFMASK_TEMPLATE=""; _IA_SELFMASK_BACKEND_PORT=""; _IA_FRONT=""
_IA_WEB=""; _IA_WEB_DOMAIN=""; _IA_WEB_CARRIER=""; _IA_WEB_CARRIERS=""; _IA_WEB_LAYOUT=""; _IA_WEB_FRONTEND=""
_IA_WEB_HOSTS=""; _IA_WEB_DECOY_RESOLVE=""
_IA_WEB_HAPROXY_CERT=""
_IA_WEB_PORT=""; _IA_WEB_SECRET_MODE=""; _IA_WEB_PATH=""
_IA_WEB_DECOY=""; _IA_WEB_DECOY_UPSTREAM=""
_IA_GEOIP=""
_IA_WEB_DNS_CHECK=""
_IA_API=""; _IA_API_LISTEN=""; _IA_API_ALLOW=""; _IA_API_TLS=""
_IA_BLOCK_FILE=""
_IA_BLOCK_LIST=""
_IA_BLOCK_ACTION=""
_IA_ENGINE=""; _IA_ENGINE_VERSION=""; _IA_ENGINE_URL=""; _IA_ENGINE_SHA256=""; _IA_SERVICE_NAME=""
# Вид движка Manager: telemt (носитель — _IA_ENGINE) или mtdd.
_IA_ENGINE_KIND=""
_IA_TGBOT_TOKEN=""; _IA_TGBOT_ADMIN=""
_IA_DC_RESTART=""; _IA_DC_RESTART_COOLDOWN=""
_IA_SHAPING_MODE=""; _IA_SHAPING_CHANNEL=""; _IA_SHAPING_RESERVE=""
_IA_SHAPING_USERS=""; _IA_SHAPING_TOTAL=""; _IA_SHAPING_IP=""
_IA_SHAPING_PROFILES=(); _IA_SHAPING_IPS=()
_IA_FORCE="false"
# Реаниматор аргументами: пока только mtdd, который ставим сами.
_IA_MODE="manager"; _IA_TARGET=""; _IA_MTDD_CHANNEL=""
_IA_MTDD_MEDIA_USER=""; _IA_MTDD_MEDIA_TOTAL=""
_IA_MTDD_MEDIA_BURST=""; _IA_MTDD_MEDIA_DCS=""
_IA_MTDD_MEDIA_UP_USER=""; _IA_MTDD_MEDIA_UP_TOTAL=""
_IA_MTDD_MEDIA_UP_BURST=""; _IA_MTDD_MEDIA_UP_DCS=""
_IA_ZAPRET2_PROFILE=""; _IA_ZAPRET2_WIN=""; _IA_ZAPRET2_ACK_WIN=""
_IA_ZAPRET2_SPLIT=""; _IA_ZAPRET2_RELEASE=""; _IA_ZAPRET2_PAWS=""
_IA_ZAPRET2_IOS=""; _IA_ZAPRET2_IOS_MSS=""; _IA_ZAPRET2_QUEUE_BYTES=""
_IA_ZAPRET2_NOTS=""; _IA_ZAPRET2_FB=""
_IA_MTDD_NET_OPT=""
_IA_MTDD_OWN_TLS=""; _IA_MTDD_WEB_DIRECT=""; _IA_MTDD_HTTP2=""; _IA_MTDD_RTC=""
_IA_MTDD_TUNE=(); _IA_MTDD_PAIRS=(); _IA_MTDD_RESTART=false
_IA_SEEN=()

install_args_help() {
    cat <<'EOF'
  Установка аргументами (без вопросов)

    mtproxyl install --mode manager [параметры]
    --mode manager|reanimator  по умолчанию manager
    --target mtdd              обязателен для reanimator
    --help, -h                 показать эту справку

  Движок
    --engine binary|docker     чем держать telemt: бинарник MTProxyL-Telemt
                               под systemd (по умолчанию) или контейнер
    --engine-version <тег>     версия telemt или mtdd для бинарника (по умолчанию
                               последняя), например 3.5.5
    --engine-url <ссылка>      свой бинарник telemt или архив .tar.gz по https,
                               ставится бинарным движком
    --engine-sha256 <хеш>      sha256 файла по ссылке (без него — без проверки)
    --service-name random|standard
                               имя службы и бинарника движка: случайное
                               (по умолчанию) или стандартное для движка
    --engine mtdd              движок mtdd вместо telemt: бинарник из релизов
                               ugDeDe/mtdd под systemd; --ad-tag по желанию
    --mtdd-channel main|latest|dev|X.Y.Z  сборка mtdd (по умолчанию main)
                               У mtdd нет: --engine-url/sha256,
                               --sni-policy, --dc-restart*; скорость --user
                               от 8192 бит/с; свой тег пользователя поддержан
    --mtdd-media-user-mbps N   скачивание медиа на профиль, Мбит/с (все IP вместе)
    --mtdd-media-total-mbps N  скачивание медиа на весь сервер, Мбит/с
    --mtdd-media-burst-kib N   burst скачивания медиа, КиБ (0 или 16..1048576)
    --mtdd-media-dcs СПИСОК    медиа-DC для скачивания, например -2,-4 (пусто — все)
    --mtdd-media-upload-user-mbps N
                               отправка медиа на профиль, Мбит/с
    --mtdd-media-upload-total-mbps N
                               отправка медиа на весь сервер, Мбит/с
    --mtdd-media-upload-burst-kib N
                               burst отправки медиа, КиБ (0 или 16..1048576)
    --mtdd-media-upload-dcs СПИСОК
                               медиа-DC для отправки, например -2,-4
                               0 — без лимита; до 3 знаков после точки/запятой
    --mtdd-tune ключ=значение  параметр каталога expert mtdd; можно повторять
                               числа, true/false, списки через запятую
    --mtdd-net-opt yes|no      настройки ядра, fq и NAPI для mtdd (по умолчанию no)

  mtdd с Selfmask в Manager (--engine mtdd --selfmask <домен>)
    --mtdd-own-tls yes|no      TLS для Selfmask обрабатывает mtdd (по умолчанию no)
                               нужен MTProto с маскировкой, с WEB — --mtdd-web-direct yes

  mtdd с WEB в Manager (--engine mtdd --web yes)
    --mtdd-web-direct yes|no   mtdd сам принимает WEB/TLS на 443, --front выбирает
                               заглушку и ACME (по умолчанию nginx). Требует --engine mtdd --web yes
    --mtdd-http2 yes|no        HTTP/2 на встроенном TLS mtdd
    --mtdd-rtc off|auto|IP@IP:порт   WebRTC, до четырёх UDP-адресов через запятую

  Прокси
    --proxy-mode mtproto|web|combined
                               обычный MTProto, только WEB или оба транспорта
    --port N                   порт прокси (по умолчанию 443)
    --metrics-port N           порт метрик Prometheus (по умолчанию свободный)
    --api-port N               порт REST API движка (по умолчанию свободный)
    --host <ip|домен>          что подставлять в ссылки (по умолчанию свой IP)
    --ipv6 yes|no|auto        принимать подключения IPv6 вместе с IPv4 (Manager)
    --listen-ip <IPv4>|all   локальный IPv4 для MTProto, WEB и HTTP-01 (80); all — все IP
    --server-ips all|<ip,ip>   публичные IPv4 прокси: правила NFT только для них
    --sni <домен>              FakeTLS домен (по умолчанию autoscout24.ru)
    --secret [метка:]<32 hex>  секрет; можно повторять; без него сгенерируем
    --user 'метка|ключ|создан|вкл|соед|IP|квота|срок|заметка|метка|скорость'
                               пользователь с лимитами — строка secrets.conf;
                               можно повторять, вместе с --secret
    --ad-tag <32 hex>          рекламная метка
    --mask on|off              маскировка трафика (по умолчанию on)
    --sni-policy <политика>    reject_handshake (по умолчанию), mask, drop или accept
    --cpus N                   лимит CPU: ядра контейнера либо CPUQuota службы
    --memory 512m              лимит памяти: контейнера либо MemoryMax службы
    --dc-restart on|off|N      перезапуск движка в случае падения DC: при
                               покрытии ниже N% (on — 50%), по умолчанию off
    --dc-restart-cooldown N    охлаждение после перезапуска, минут (по умолчанию 5)

  Обход блокировок
    --zapret2 yes|no|v3.1|v6|v5|v4|v3|v2|v1
                               Zapret2 MTProto fix (по умолчанию yes, профиль v3.1, fb=0)
    --zapret2-profile v3.1|v6|v5|v4|v3|v2|v1
                               профиль Zapret2 (v3.1 по умолчанию, v5 — безопасный лимитер, v4 — эксп.)
    --zapret2-paws N|N-M       объём PAWS для v3.1/v3/v4: байты или K/KB (напр. 3584, 3.5K, 0)
    --zapret2-win N            окно SYN+ACK (v1/v2/v3/v3.1/v4)
    --zapret2-ack-win N        окно ACK (v1: raw, v4: байты)
    --zapret2-split N          длина фрагмента (v1/v2 split, v3/v4/v5 SH_CHOP; в v3.1 по умолчанию 0)
    --zapret2-release N        порог освобождения окна (v2) или предел SH_LIMIT (v3.1/v4/v5)
    --zapret2-nots badsum|badack|badseq|datanoack|chop
                               метод для без-TS клиентов в v3.1 (по умолчанию badack)
    --zapret2-fb on|off        адаптивный fallback SYN-лимитер в v3.1 (по умолчанию off)
    --zapret2-ios bypass|exclude|split|normal
                               режим обработки iOS
    --zapret2-ios-mss N        MSS/фрагмент для iOS (64..1460)
    --zapret2-queue-bytes IN[,OUT]
                               бюджет очереди v3.1/v3/v4/v5 в байтах (0..1048576)
    --syn-limiter dec2026|meko|classic|off
                               NFT SYN limiter (dec2026 — Smart Limiter December 2026)
    --limiter-action icmp|reject|drop
                               действие для не-iOS в режиме dec2026 / meko
    --meko yes|no              базовая сетевая оптимизация (по умолчанию yes)

  Шейпинг отдачи по IPv4 (необязателен)
    --shaping manual|fixed|dynamic|off
                               off — явно выключить при --force
    --shaping-total N          общий потолок Мбит/с для manual
    --shaping-ip N             Мбит/с на один IPv4 для manual
    --shaping-channel N        ширина канала Мбит/с для fixed/dynamic
    --shaping-reserve N        резерв 0..90% (по умолчанию 10)
    --shaping-users N          ожидаемое/минимальное число IP, от 2
    --shaping-exempt-profile ИМЯ
                               профиль без персонального лимита; повторяется
    --shaping-exempt-ip IPv4/CIDR
                               адрес вне общего потолка; повторяется

  Selfmask
    --selfmask <домен>         включить Selfmask на этом домене
    --selfmask-cert letsencrypt|selfsigned|external
    --selfmask-cert-dir /path  для external — каталог fullchain.pem и privkey.pem
    --nginx-worker-connections N    соединения одного процесса nginx
    --nginx-worker-rlimit-nofile N  лимит открытых файлов процесса nginx
    --selfmask-email <email>   почта для Let's Encrypt (необязательна)
    --selfmask-template stub|filemanager|catrunner|mekorunner|mekodoom|<url>|</path>
    --selfmask-backend-port N  локальный порт заглушки (по умолчанию 8444)
    --front nginx|caddy|haproxy
                               чем держать заглушку и TLS Selfmask/WEB
                               (по умолчанию nginx)

  WEB Proxy
    --web yes|no               включить WEB Proxy
    --web-layout shared|split  один порт с FakeTLS по SNI либо свой порт
    --web-frontend nginx|haproxy|haproxy-nginx
                               встроенный nginx, внешний HAProxy либо
                               HAProxy перед встроенным nginx
    --web-haproxy-cert ПУТЬ    PEM сертификат + ключ для фрагмента HAProxy
    --web-domain <домен>       по умолчанию web.<домен selfmask>
    --web-hosts <домены>       дополнительные домены через запятую (telemt 3.5.15+)
    --web-decoy-resolve <режим> never или startup для DNS origin (telemt 3.5.14+)
    --web-carrier https|https-lanes|websocket|websocket-lanes
    --web-carriers <список>    перебор carrier через запятую (telemt 3.5.4+ или mtdd)
    --web-port N               публичный порт WEB для WEB-only и split
    --web-dns-check yes|no     сверять A-запись WEB-домена (no — CDN, балансировщик)
    --web-secret-mode plain|dd
    --web-path <путь>          WEB под путём, например app/sync (telemt 3.5.8+)
    --web-decoy empty|site|mekodoom|upstream
                               пустой ответ, каталог сайта, MEKODOOM или HTTP-origin
    --web-decoy-upstream URL   приватный HTTP-origin для режима upstream

  Дополнения
    --geoip yes|no             база GeoIP: страна, город и ASN в истории IP

  API управления (описание — api.md)
    --api yes|no               включить mtproxyl-api; ключ выводится в конце
    --api-listen АДРЕС:ПОРТ    где слушать (по умолчанию 127.0.0.1:9190)
    --api-allow СПИСОК         разрешённые IP/подсети через запятую
    --api-tls off|selfmask     HTTPS на сертификате Selfmask
    --block-file ПУТЬ          список заблокированных адресов из файла (# — комментарии)
    --block СПИСОК             заблокированные адреса через запятую
    --block-action drop|reject что делать с заблокированными, по умолчанию drop
                               (по умолчанию no)
    --tgbot-token <токен>      установить Telegram-бота без вопросов
    --tgbot-admin <id>         числовой Telegram ID первого администратора;
                               задаётся только вместе с --tgbot-token

  Прочее
    --force, --yes, -y         ставить поверх существующей установки

  Другие имена аргументов
    --ip = --host, --domain = --sni, --tag = --ad-tag, --ram = --memory
    --limiter = --syn-limiter, --zapret2-chop = --zapret2-split
    --shaping-mode = --shaping, --bot-admin = --tgbot-admin, --bot-token = --tgbot-token
    --mtdd-media-download-user-mbps = --mtdd-media-user-mbps
    --mtdd-media-download-total-mbps = --mtdd-media-total-mbps
    --mtdd-media-download-burst-kib = --mtdd-media-burst-kib
    --mtdd-media-download-dcs = --mtdd-media-dcs

  Реаниматор с mtdd (ставится официальным установщиком mtdd)
    mtproxyl install --mode reanimator --target mtdd [--ad-tag <32 hex>] [параметры]
    --mtdd-channel main|latest|dev|X.Y.Z  сборка mtdd (по умолчанию main)
    Подходят: --engine-version, --mtdd-tune, --mtdd-net-opt, --mtdd-media-*,
    --port, --sni, --host, --ad-tag, --secret, --user,
    --mask, --cpus, --memory, --server-ips, --selfmask*, --front, фиксы
    (--zapret2, --syn-limiter, --limiter-action, --meko), шейпинг, --geoip,
    --api*, --block*, --tgbot-*, --web*.
    У цели mtdd нет: --engine, --engine-url, --engine-sha256, --service-name, --proxy-mode web|combined,
    --sni-policy, --dc-restart*, --api-port, --metrics-port.
    Если mtdd уже стоит, его не переставляем: заводим пользователей и фиксы.

  Пример переезда на новый сервер:
    mtproxyl install --mode manager --port 443 --host proxy.example.com \
      --sni m.beboo.ru --secret vpn:0123...ef --ad-tag 89ab...01 \
      --zapret2 yes --selfmask proxy.example.com --selfmask-cert letsencrypt
EOF
}

# Разбор аргументов. 1 — аргумент неизвестен или значение не годится,
# 2 — попросили справку.
_install_args_parse() {
    # «--ключ=значение» разбираем в два токена, дальше форма ровно одна.
    local -a _a=()
    local _t
    for _t in "$@"; do
        case "$_t" in
            --*=*) _a+=("${_t%%=*}" "${_t#*=}") ;;
            *)     _a+=("$_t") ;;
        esac
    done

    local _k _v _i=0
    while [ $_i -lt ${#_a[@]} ]; do
        _k="${_a[$_i]}"
        _v=""
        # Ключам со значением оно обязательно: молча съесть следующий ключ
        # как значение — верный способ поставить не то, что просили.
        case "$_k" in
            --force|--yes|-y|-h|--help) ;;
            *)
                _v="${_a[$((_i + 1))]-}"
                if [ -z "$_v" ] || [ "${_v#--}" != "$_v" ]; then
                    log_error "${_k}: не хватает значения"
                    return 1
                fi
                _i=$((_i + 1)) ;;
        esac

        _IA_SEEN+=("$_k")
        case "$_k" in
            --mode)
                case "$_v" in
                    manager|reanimator) _IA_MODE="$_v" ;;
                    *) log_error "--mode: manager или reanimator"; return 1 ;;
                esac ;;
            --target)
                case "${_v,,}" in
                    mtdd) _IA_TARGET="mtdd" ;;
                    telemt)
                        log_error "Реаниматор telemt аргументами не ставится: он чинит уже стоящий telemt"
                        log_info "Аргументами реаниматор ставит mtdd: --mode reanimator --target mtdd"
                        return 1 ;;
                    *) log_error "--target: mtdd"; return 1 ;;
                esac ;;
            --mtdd-channel)
                case "${_v,,}" in
                    main|dev|latest) _IA_MTDD_CHANNEL="${_v,,}" ;;
                    *) _mtdd_valid_version "$_v" || { log_error "--mtdd-channel: main, dev или X.Y.Z"; return 1; }; _IA_MTDD_CHANNEL="${_v#v}" ;;
                esac ;;
            --mtdd-media-user-mbps|--mtdd-media-download-user-mbps) _IA_MTDD_MEDIA_USER="$_v" ;;
            --mtdd-media-total-mbps|--mtdd-media-download-total-mbps) _IA_MTDD_MEDIA_TOTAL="$_v" ;;
            --mtdd-media-burst-kib|--mtdd-media-download-burst-kib) _IA_MTDD_MEDIA_BURST="$_v" ;;
            --mtdd-media-dcs|--mtdd-media-download-dcs) _IA_MTDD_MEDIA_DCS="$_v" ;;
            --mtdd-media-upload-user-mbps) _IA_MTDD_MEDIA_UP_USER="$_v" ;;
            --mtdd-media-upload-total-mbps) _IA_MTDD_MEDIA_UP_TOTAL="$_v" ;;
            --mtdd-media-upload-burst-kib) _IA_MTDD_MEDIA_UP_BURST="$_v" ;;
            --mtdd-media-upload-dcs) _IA_MTDD_MEDIA_UP_DCS="$_v" ;;
            --mtdd-tune) _IA_MTDD_TUNE+=("$_v") ;;
            --mtdd-net-opt)
                case "${_v,,}" in
                    yes|y|true|on) _IA_MTDD_NET_OPT=yes ;;
                    no|n|false|off) _IA_MTDD_NET_OPT=no ;;
                    *) log_error '--mtdd-net-opt: yes или no'; return 1 ;;
                esac ;;
            --engine)
                case "${_v,,}" in
                    docker|контейнер) _IA_ENGINE="docker" ;;
                    binary|bin|бинарник) _IA_ENGINE="binary" ;;
                    mtdd) _IA_ENGINE_KIND="mtdd" ;;
                    *) log_error "--engine: docker, binary или mtdd"; return 1 ;;
                esac ;;
            --engine-version) _IA_ENGINE_VERSION="$_v" ;;
            --engine-url)    _IA_ENGINE_URL="$_v" ;;
            --engine-sha256) _IA_ENGINE_SHA256="${_v,,}" ;;
            --service-name)
                case "${_v,,}" in
                    random|случайное) _IA_SERVICE_NAME="random" ;;
                    standard|стандартное) _IA_SERVICE_NAME="standard" ;;
                    *) log_error "--service-name: random или standard"; return 1 ;;
                esac ;;
            --port)          _IA_PORT="$_v" ;;
            --proxy-mode)    _IA_PROXY_MODE="${_v,,}" ;;
            --metrics-port)  _IA_METRICS_PORT="$_v" ;;
            --api-port)      _IA_API_PORT="$_v" ;;
            --host|--ip)     _IA_HOST="$_v" ;;
            --server-ips)    _IA_SERVER_IPS="$_v" ;;
            --ipv6)
                case "${_v,,}" in
                    yes|true|on) _IA_IPV6=true ;;
                    no|false|off) _IA_IPV6=false ;;
                    auto) _IA_IPV6=auto ;;
                    *) log_error "--ipv6: yes, no или auto"; return 1 ;;
                esac ;;
            --listen-ip)     _IA_LISTEN_IP="$_v" ;;
            --sni|--domain)  _IA_SNI="$_v" ;;
            --ad-tag|--tag)  _IA_AD_TAG="$_v" ;;
            --mask)          _IA_MASK="$_v" ;;
            --sni-policy)    _IA_SNI_POLICY="$_v" ;;
            --cpus)          _IA_CPUS="$_v" ;;
            --memory|--ram)  _IA_MEMORY="$_v" ;;
            --secret)        _IA_SECRETS+=("$_v") ;;
            --user)          _IA_SECRETS+=("$_v") ;;
            --zapret2)
                _FIX_ANS_ZAPRET2_SET="true"
                case "${_v,,}" in
                    yes|y|да|true|on)          _FIX_ANS_ZAPRET2="" ;;
                    no|n|нет|false|off)        _FIX_ANS_ZAPRET2="n" ;;
                    v1|v2|v3|v3.1|v4|v5|v6)       _FIX_ANS_ZAPRET2=""; _IA_ZAPRET2_PROFILE="${_v,,}" ;;
                    *) log_error "--zapret2: yes, no или профиль v3.1|v6|v5|v4|v3|v2|v1"; return 1 ;;
                esac ;;
            --zapret2-profile)
                case "${_v,,}" in
                    v1|v2|v3|v3.1|v4|v5|v6) _IA_ZAPRET2_PROFILE="${_v,,}"; [ "$_FIX_ANS_ZAPRET2" = "n" ] || _FIX_ANS_ZAPRET2_SET="true" ;;
                    *) log_error "--zapret2-profile: v6, v3.1, v5, v4, v3, v2 или v1"; return 1 ;;
                esac ;;
            --zapret2-paws)        _IA_ZAPRET2_PAWS="$_v" ;;
            --zapret2-win)         _IA_ZAPRET2_WIN="$_v" ;;
            --zapret2-ack-win)     _IA_ZAPRET2_ACK_WIN="$_v" ;;
            --zapret2-split|--zapret2-chop) _IA_ZAPRET2_SPLIT="$_v" ;;
            --zapret2-release)     _IA_ZAPRET2_RELEASE="$_v" ;;
            --zapret2-nots)        _IA_ZAPRET2_NOTS="${_v,,}" ;;
            --zapret2-fb)
                case "${_v,,}" in
                    1|on|yes|true)  _IA_ZAPRET2_FB="1" ;;
                    0|off|no|false) _IA_ZAPRET2_FB="0" ;;
                    *) log_error "--zapret2-fb: on|off или 1|0"; return 1 ;;
                esac ;;
            --zapret2-ios)         _IA_ZAPRET2_IOS="${_v,,}" ;;
            --zapret2-ios-mss)     _IA_ZAPRET2_IOS_MSS="$_v" ;;
            --zapret2-queue-bytes) _IA_ZAPRET2_QUEUE_BYTES="$_v" ;;
            --syn-limiter|--limiter)
                _FIX_ANS_LIMITER_SET="true"
                case "${_v,,}" in
                    dec2026|smart_dec2026|smart-dec2026) _FIX_ANS_LIMITER="1" ;;
                    classic)    _FIX_ANS_LIMITER="2" ;;
                    meko|smart) _FIX_ANS_LIMITER="3" ;;
                    off|no|нет) _FIX_ANS_LIMITER="0" ;;
                    *) log_error "--syn-limiter: dec2026, meko, classic или off"; return 1 ;;
                esac ;;
            --limiter-action)
                case "${_v,,}" in
                    icmp|icmp-host-unreachable) _FIX_ANS_OTHER_ACTION="1" ;;
                    reject) _FIX_ANS_OTHER_ACTION="2" ;;
                    drop)   _FIX_ANS_OTHER_ACTION="3" ;;
                    *) log_error "--limiter-action: icmp, reject или drop"; return 1 ;;
                esac ;;
            --meko)
                case "${_v,,}" in
                    yes|y|да|true|on)   _FIX_ANS_MEKO="" ;;
                    no|n|нет|false|off) _FIX_ANS_MEKO="n" ;;
                    *) log_error "--meko: yes или no"; return 1 ;;
                esac ;;
            --web)
                case "${_v,,}" in
                    yes|y|да|true|on)   _IA_WEB="yes" ;;
                    no|n|нет|false|off) _IA_WEB="no" ;;
                    *) log_error "--web: yes или no"; return 1 ;;
                esac ;;
            --web-domain)      _IA_WEB_DOMAIN="${_v,,}" ;;
            --web-hosts)       _IA_WEB_HOSTS="${_v,,}" ;;
            --web-decoy-resolve) _IA_WEB_DECOY_RESOLVE="$_v" ;;
            --web-carrier)     _IA_WEB_CARRIER="$_v" ;;
            --web-carriers)    _IA_WEB_CARRIERS="${_v,,}" ;;
            --mtdd-http2)
                case "$_v" in
                    yes|true|on) _IA_MTDD_HTTP2=true ;;
                    no|false|off) _IA_MTDD_HTTP2=false ;;
                    *) log_error '--mtdd-http2: yes или no'; return 1 ;;
                esac ;;
            --mtdd-rtc)
                _mtdd_valid_rtc "$_v" || return 1
                _IA_MTDD_RTC="$_v" ;;
            --mtdd-own-tls)
                case "${_v,,}" in
                    yes|true|on) _IA_MTDD_OWN_TLS=on ;;
                    no|false|off) _IA_MTDD_OWN_TLS=off ;;
                    *) log_error '--mtdd-own-tls: yes или no'; return 1 ;;
                esac ;;
            --mtdd-web-direct)
                case "${_v,,}" in
                    yes|true|on) _IA_MTDD_WEB_DIRECT=true ;;
                    no|false|off) _IA_MTDD_WEB_DIRECT=false ;;
                    *) log_error '--mtdd-web-direct: yes или no'; return 1 ;;
                esac ;;
            --web-layout)      _IA_WEB_LAYOUT="$_v" ;;
            --web-frontend)    _IA_WEB_FRONTEND="${_v,,}" ;;
            --web-haproxy-cert) _IA_WEB_HAPROXY_CERT="$_v" ;;
            --web-port)        _IA_WEB_PORT="$_v" ;;
            --web-dns-check)
                case "${_v,,}" in
                    yes|y|да|true|on)   _IA_WEB_DNS_CHECK="true" ;;
                    no|n|нет|false|off) _IA_WEB_DNS_CHECK="false" ;;
                    *) log_error "--web-dns-check: yes или no"; return 1 ;;
                esac ;;
            --web-secret-mode) _IA_WEB_SECRET_MODE="$_v" ;;
            --web-path)        _IA_WEB_PATH="${_v#/}"; _IA_WEB_PATH="${_IA_WEB_PATH%/}" ;;
            --web-decoy)       _IA_WEB_DECOY="${_v,,}" ;;
            --web-decoy-upstream) _IA_WEB_DECOY_UPSTREAM="$_v" ;;
            --selfmask)              _IA_SELFMASK_DOMAIN="$_v" ;;
            --nginx-worker-connections) _IA_NGX_CONN="$_v" ;;
            --nginx-worker-rlimit-nofile) _IA_NGX_FILES="$_v" ;;
            --selfmask-cert-dir) _IA_SELFMASK_CERT_DIR="$_v" ;;
            --selfmask-cert)         _IA_SELFMASK_CERT="$_v" ;;
            --selfmask-email)        _IA_SELFMASK_EMAIL="$_v" ;;
            --selfmask-template)     _IA_SELFMASK_TEMPLATE="$_v" ;;
            --selfmask-backend-port) _IA_SELFMASK_BACKEND_PORT="$_v" ;;
            --front)           _IA_FRONT="${_v,,}" ;;
            --block-file)   _IA_BLOCK_FILE="$_v" ;;
            --block)        _IA_BLOCK_LIST="$_v" ;;
            --block-action)
                case "${_v,,}" in
                    drop|reject) _IA_BLOCK_ACTION="${_v,,}" ;;
                    *) log_error "--block-action: drop или reject"; return 1 ;;
                esac ;;
            --api)
                case "${_v,,}" in
                    yes|y|да|true|on)   _IA_API="yes" ;;
                    no|n|нет|false|off) _IA_API="no" ;;
                    *) log_error "--api: yes или no"; return 1 ;;
                esac ;;
            --api-listen) _IA_API_LISTEN="$_v" ;;
            --api-allow)  _IA_API_ALLOW="$_v" ;;
            --api-tls)    _IA_API_TLS="${_v,,}" ;;
            --geoip)
                case "${_v,,}" in
                    yes|y|да|true|on)   _IA_GEOIP="yes" ;;
                    no|n|нет|false|off) _IA_GEOIP="no" ;;
                    *) log_error "--geoip: yes или no"; return 1 ;;
                esac ;;
            --dc-restart) _IA_DC_RESTART="${_v,,}" ;;
            --dc-restart-cooldown) _IA_DC_RESTART_COOLDOWN="$_v" ;;
            --tgbot-token|--bot-token) _IA_TGBOT_TOKEN="$_v" ;;
            --tgbot-admin|--bot-admin) _IA_TGBOT_ADMIN="$_v" ;;
            --shaping|--shaping-mode) _IA_SHAPING_MODE="${_v,,}" ;;
            --shaping-total) _IA_SHAPING_TOTAL="$_v" ;;
            --shaping-ip) _IA_SHAPING_IP="$_v" ;;
            --shaping-channel) _IA_SHAPING_CHANNEL="$_v" ;;
            --shaping-reserve) _IA_SHAPING_RESERVE="$_v" ;;
            --shaping-users) _IA_SHAPING_USERS="$_v" ;;
            --shaping-exempt-profile) _IA_SHAPING_PROFILES+=("$_v") ;;
            --shaping-exempt-ip) _IA_SHAPING_IPS+=("$_v") ;;
            --force|--yes|-y)        _IA_FORCE="true" ;;
            -h|--help)               install_args_help; return 2 ;;
            *) log_error "Неизвестный аргумент: ${_k}"; return 1 ;;
        esac
        _i=$((_i + 1))
    done
    return 0
}

_ia_shaping_validate() {
    local mode="$_IA_SHAPING_MODE" value name secret known
    if [ -z "$mode" ] || [ "$mode" = off ]; then
        if [ -n "$_IA_SHAPING_CHANNEL$_IA_SHAPING_RESERVE$_IA_SHAPING_USERS$_IA_SHAPING_TOTAL$_IA_SHAPING_IP" ] \
           || [ "${#_IA_SHAPING_PROFILES[@]}" -gt 0 ] || [ "${#_IA_SHAPING_IPS[@]}" -gt 0 ]; then
            log_error 'Параметры шейпера требуют --shaping manual|fixed|dynamic'
            return 1
        fi
        return 0
    fi
    case "$mode" in
        manual)
            if [ -z "$_IA_SHAPING_TOTAL" ] || [ -z "$_IA_SHAPING_IP" ] \
               || [ -n "$_IA_SHAPING_CHANNEL$_IA_SHAPING_RESERVE$_IA_SHAPING_USERS" ]; then
                log_error 'manual требует --shaping-total и --shaping-ip; параметры формулы здесь не нужны'
                return 1
            fi ;;
        fixed|dynamic)
            if [ -z "$_IA_SHAPING_CHANNEL" ] || [ -z "$_IA_SHAPING_USERS" ] \
               || [ -n "$_IA_SHAPING_TOTAL$_IA_SHAPING_IP" ]; then
                log_error 'fixed/dynamic требуют --shaping-channel и --shaping-users; ручные лимиты здесь не нужны'
                return 1
            fi ;;
        *) log_error '--shaping: manual, fixed, dynamic или off'; return 1 ;;
    esac
    for value in "$_IA_SHAPING_CHANNEL" "$_IA_SHAPING_TOTAL"; do
        [ -n "$value" ] || continue
        [[ "$value" =~ ^[1-9][0-9]{0,5}$ ]] && (( value <= 100000 )) || {
            log_error 'Ширина канала и общий потолок: целое число 1..100000 Мбит/с'; return 1; }
    done
    if [ -n "$_IA_SHAPING_USERS" ]; then
        value="$_IA_SHAPING_USERS"
        [[ "$value" =~ ^[1-9][0-9]{0,5}$ ]] && (( value >= 2 && value <= 100000 )) || {
            log_error '--shaping-users: целое число 2..100000'; return 1; }
    fi
    if [ -n "$_IA_SHAPING_RESERVE" ]; then
        value="$_IA_SHAPING_RESERVE"
        [[ "$value" =~ ^(0|[1-9][0-9]?)$ ]] && (( value <= 90 )) || {
            log_error '--shaping-reserve: целое число 0..90'; return 1; }
    fi
    if [ -n "$_IA_SHAPING_IP" ]; then
        value="$_IA_SHAPING_IP"
        [[ "$value" =~ ^(0\.[0-9]{1,6}|[1-9][0-9]{0,5}(\.[0-9]{1,6})?)$ ]] \
            && awk -v ip="$value" -v total="$_IA_SHAPING_TOTAL" \
                'BEGIN { exit !(ip >= 0.1 && ip <= total) }' || {
            log_error '--shaping-ip: от 0.1 Мбит/с до общего потолка'; return 1; }
    fi
    [ "${#_IA_SHAPING_PROFILES[@]}" -le 1000 ] && [ "${#_IA_SHAPING_IPS[@]}" -le 100 ] || {
        log_error 'Слишком много исключений шейпера'; return 1; }
    for name in "${_IA_SHAPING_PROFILES[@]}"; do
        [[ "$name" =~ ^[A-Za-z0-9_.-]{1,64}$ ]] || {
            log_error "Недопустимое имя профиля шейпера: $name"; return 1; }
        known=false
        if [ "${#_IA_SECRETS[@]}" -eq 0 ]; then
            [ "$name" = default ] && known=true
        else
            for secret in "${_IA_SECRETS[@]}"; do
                [ "$name" = "$(_ia_secret_label "$secret")" ] && known=true
            done
        fi
        [ "$known" = true ] || { log_error "Профиля $name нет среди --secret"; return 1; }
    done
    for value in "${_IA_SHAPING_IPS[@]}"; do
        shaping_valid_ipv4_cidr "$value" || {
            log_error "--shaping-exempt-ip: некорректный IPv4/CIDR $value"; return 1; }
    done
}

# Проверка всего разом до первого изменения на сервере: половину установки
# откатывать некому, а ошибка в аргументе — обычное дело.
_ia_dc_restart_validate() {
    local _ok=0
    case "$_IA_DC_RESTART" in
        ""|on|off|yes|no|true|false) ;;
        *) [[ "$_IA_DC_RESTART" =~ ^[0-9]+$ ]] && [ "$_IA_DC_RESTART" -ge 1 ] && [ "$_IA_DC_RESTART" -le 100 ] || {
               log_error "--dc-restart: on, off или порог покрытия 1..100"; _ok=1; } ;;
    esac
    if [ -n "$_IA_DC_RESTART_COOLDOWN" ]; then
        [[ "$_IA_DC_RESTART_COOLDOWN" =~ ^[0-9]+$ ]] && [ "$_IA_DC_RESTART_COOLDOWN" -ge 1 ] && [ "$_IA_DC_RESTART_COOLDOWN" -le 1440 ] || {
            log_error "--dc-restart-cooldown: число минут 1..1440"; _ok=1; }
    fi
    return $_ok
}

_install_args_validate() {
    local _ok=true

    case "${_IA_PROXY_MODE:-}" in
        ""|mtproto|web|combined) ;;
        *) log_error "--proxy-mode: mtproto, web или combined"; _ok=false ;;
    esac
    if [ "$_IA_PROXY_MODE" = "web" ] || [ "$_IA_PROXY_MODE" = "combined" ]; then
        _IA_WEB="yes"
    fi

    if [ -n "$_IA_PORT" ] && ! validate_port "$_IA_PORT"; then
        log_error "--port: 1..65535"; _ok=false
    fi
    local _p
    for _p in "$_IA_METRICS_PORT" "$_IA_API_PORT" "$_IA_SELFMASK_BACKEND_PORT"; do
        [ -n "$_p" ] || continue
        validate_port "$_p" || { log_error "Порт '${_p}': 1..65535"; _ok=false; }
    done

    if [ "${_IA_IPV6:-}" = true ]; then
        if [ "${_IA_ENGINE_KIND:-}" = mtdd ] && [[ "${_IA_LISTEN_IP:-all}" != all ]]; then
            log_error "mtdd с IPv6 требует --listen-ip all"; _ok=false
        fi
        if [ "${1:-}" != preview ]; then
            proxy_ipv6_check true "${_IA_ENGINE_KIND:-telemt}" "" || _ok=false
        fi
    fi
    if [ -n "$_IA_LISTEN_IP" ]; then
        local _bind_err
        [ "$_IA_LISTEN_IP" = all ] || { _bind_err=$(_validate_proxy_bind_ip "$_IA_LISTEN_IP" "${1:-}") || { log_error "--listen-ip: $_bind_err"; _ok=false; }; }
        if [ "${_IA_MODE:-manager}" = reanimator ]; then
            log_error "--listen-ip доступен в режиме manager: reanimator не управляет listener движка"; _ok=false
        fi
    fi
    if [ -n "$_IA_SERVER_IPS" ] && ! _validate_server_ips "$_IA_SERVER_IPS" >/dev/null; then
        log_error "--server-ips: all или IPv4 через запятую, получили '${_IA_SERVER_IPS}'"; _ok=false
    fi
    if [ -n "$_IA_HOST" ] && ! validate_ip_literal "$_IA_HOST" && ! validate_domain "$_IA_HOST"; then
        log_error "--host: IPv4 или домен, получили '${_IA_HOST}'"; _ok=false
    fi
    if [ -n "$_IA_SNI" ] && ! validate_domain "$_IA_SNI"; then
        log_error "--sni: домен, получили '${_IA_SNI}'"; _ok=false
    fi
    if [ -n "$_IA_AD_TAG" ] && ! [[ "$_IA_AD_TAG" =~ ^[0-9a-fA-F]{32}$ ]]; then
        log_error "--ad-tag: 32 hex-символа"; _ok=false
    fi
    if [ -n "$_IA_TGBOT_TOKEN" ] || [ -n "$_IA_TGBOT_ADMIN" ]; then
        if [ -z "$_IA_TGBOT_TOKEN" ] || [ -z "$_IA_TGBOT_ADMIN" ]; then
            log_error "--tgbot-token и --tgbot-admin задаются только вместе"
            _ok=false
        elif ! _tgbot_validate_token "$_IA_TGBOT_TOKEN"; then
            log_error "--tgbot-token: ожидается токен вида 1234567890:AAH..."
            _ok=false
        elif ! [[ "$_IA_TGBOT_ADMIN" =~ ^[1-9][0-9]{0,19}$ ]]; then
            log_error "--tgbot-admin: нужен положительный числовой Telegram ID"
            _ok=false
        fi
    fi
    _ia_shaping_validate || _ok=false
    if [ -n "$_IA_MASK" ]; then
        case "${_IA_MASK,,}" in on|off|yes|no|true|false) ;; *) log_error "--mask: on или off"; _ok=false ;; esac
    fi
    if [ -n "$_IA_SNI_POLICY" ]; then
        case "$_IA_SNI_POLICY" in
            mask|drop|accept|reject_handshake) ;;
            *) log_error "--sni-policy: mask, drop, accept или reject_handshake"; _ok=false ;;
        esac
    fi
    if [ -n "$_IA_ENGINE_URL" ]; then
        _binengine_url_valid "$_IA_ENGINE_URL" || {
            log_error "--engine-url: нужна ссылка https://… на бинарник telemt или архив .tar.gz"; _ok=false; }
        [ "$_IA_ENGINE" != "docker" ] || { log_error "--engine-url ставит бинарный движок, а задан --engine docker"; _ok=false; }
        [ -z "$_IA_ENGINE_VERSION" ] || { log_error "--engine-url и --engine-version вместе не имеют смысла"; _ok=false; }
        _IA_ENGINE="binary"
    fi
    _ia_dc_restart_validate || _ok=false
    if [ -n "$_IA_ENGINE_SHA256" ]; then
        [[ "$_IA_ENGINE_SHA256" =~ ^[0-9a-f]{64}$ ]] || { log_error "--engine-sha256: 64 шестнадцатеричных символа"; _ok=false; }
        [ -n "$_IA_ENGINE_URL" ] || { log_error "--engine-sha256 без --engine-url"; _ok=false; }
    fi
    if [ -n "$_IA_ENGINE_VERSION" ] && [ "$_IA_ENGINE" = "docker" ]; then
        log_error "--engine-version имеет смысл только с --engine binary"
        _ok=false
    fi
    if [ -n "$_IA_SERVICE_NAME" ] && [ "$_IA_ENGINE" = "docker" ]; then
        log_error "--service-name имеет смысл только с --engine binary"
        _ok=false
    fi
    if [ "${1:-}" != preview ] && [ "$_IA_ENGINE" = "binary" ] && ! command -v systemctl &>/dev/null; then
        log_error "--engine binary: движок работает службой systemd, а systemd на этой машине нет"
        _ok=false
    fi
    if [ "${1:-}" != preview ] && [ "$_IA_ENGINE" = "binary" ] && ! binengine_arch >/dev/null 2>&1; then
        log_error "--engine binary: под архитектуру $(uname -m) сборок telemt нет"
        _ok=false
    fi
    # Лимит меряется ядрами этой машины: 4 на одноядерной docker не примет и
    # уронит контейнер уже после установки. Ловим здесь, а не там.
    if [ -n "$_IA_CPUS" ]; then
        local _cores; _cores=$(nproc 2>/dev/null || echo 1)
        if [ "${1:-}" = preview ]; then
            [[ $_IA_CPUS =~ ^[0-9]+(\.[0-9]+)?$ ]] && awk -v v="$_IA_CPUS" 'BEGIN{exit !(v>=0.01)}' || {
                log_error "--cpus: укажите число от 0.01"; _ok=false; }
        elif ! awk -v v="$_IA_CPUS" -v c="$_cores" 'BEGIN{exit !(v+0>0 && v+0<=c+0)}' 2>/dev/null; then
            log_error "--cpus ${_IA_CPUS}: на этой машине ядер ${_cores}, допустимо от 0.01 до ${_cores}"
            _ok=false
        fi
    fi
    if [ -n "$_IA_MEMORY" ] && ! [[ "${_IA_MEMORY//[[:space:]]/}" =~ ^[0-9]+[kKmMgG]?[bB]?$ ]]; then
        log_error "--memory: число с суффиксом k, m или g — например 512m или 1g"
        _ok=false
    fi

    local _s _label _key _labels=" "
    local _IMP_L _IMP_K _IMP_CR _IMP_EN _IMP_MC _IMP_MI _IMP_Q _IMP_EX _IMP_N _IMP_AT _IMP_RT
    for _s in "${_IA_SECRETS[@]}"; do
        _label=$(_ia_secret_label "$_s")
        if [[ "$_labels" == *" ${_label} "* ]]; then
            log_error "Пользователь ${_label} задан дважды"; _ok=false
        fi
        _labels+="${_label} "
        if [[ "$_s" == *"|"* ]]; then
            _secret_parse_line "$_s" \
                || { log_error "--user '${_s%%|*}': формат «метка|ключ|…» как в secrets.conf, ключ — 32 hex"; _ok=false; }
            continue
        fi
        _key="${_s##*:}"; _label="${_s%:*}"
        [ "$_label" = "$_s" ] && _label="default"
        if [ "${1:-}" != preview ] && _owner=$(_secret_key_owner "$_key"); then
            log_warn "${_label}: ключ уже у '${_owner}' — пропущен"; continue
        fi
        if ! [[ "$_key" =~ ^[0-9a-fA-F]{32}$ ]]; then
            log_error "--secret: ключ — 32 hex-символа, формат «метка:ключ» или просто ключ"; _ok=false
        fi
        if [ "${_IA_TARGET:-}" = mtdd ]; then
            :   # своё правило меток у mtdd проверяет _install_args_validate_mtdd
        elif ! [[ "$_label" =~ ^[a-zA-Z0-9_-]+$ ]]; then
            log_error "--secret '${_s}': в метке только буквы, цифры, дефис и подчёркивание"; _ok=false
        fi
    done

    if [ -n "$_IA_SELFMASK_DOMAIN" ] && ! validate_domain "$_IA_SELFMASK_DOMAIN"; then
        log_error "--selfmask: домен, получили '${_IA_SELFMASK_DOMAIN}'"; _ok=false
    fi
    if [ "$_IA_SELFMASK_CERT" = external ]; then
        if [ -z "$_IA_SELFMASK_DOMAIN" ] || [ -z "$_IA_SELFMASK_CERT_DIR" ]; then
            log_error "Для external нужны --selfmask и --selfmask-cert-dir"; _ok=false
        elif [ "${1:-}" != preview ]; then
            _selfmask_external_validate "$_IA_SELFMASK_CERT_DIR" "$_IA_SELFMASK_DOMAIN" || _ok=false
        fi
    elif [ -n "$_IA_SELFMASK_CERT_DIR" ]; then
        log_error "--selfmask-cert-dir требует --selfmask-cert external"; _ok=false
    fi
    if [ -n "$_IA_NGX_CONN$_IA_NGX_FILES" ]; then
        if [ "${_IA_FRONT:-nginx}" != nginx ] || { [ -z "$_IA_SELFMASK_DOMAIN" ] && [ "$_IA_WEB" != yes ]; }; then
            log_error "Лимиты nginx требуют --front nginx и Selfmask или WEB"; _ok=false
        fi
        _selfmask_nginx_limits_valid "$_IA_NGX_CONN" "$_IA_NGX_FILES" || _ok=false
    fi
    if [ -n "$_IA_SELFMASK_CERT" ]; then
        case "$_IA_SELFMASK_CERT" in
            letsencrypt|selfsigned|external) ;;
            *) log_error "--selfmask-cert: letsencrypt, selfsigned или external"; _ok=false ;;
        esac
        if [ "$_IA_SELFMASK_CERT" = "selfsigned" ] && [ -z "$_IA_SELFMASK_DOMAIN" ] \
           && [ "$_IA_WEB" = "yes" ]; then
            log_error "WEB-клиент проверяет сертификат: без Selfmask нужен Let's Encrypt"
            _ok=false
        fi
    fi
    if [ -n "$_IA_SELFMASK_BACKEND_PORT" ] && [ -z "$_IA_SELFMASK_DOMAIN" ]; then
        log_error "--selfmask-backend-port применяется только вместе с --selfmask"
        _ok=false
    fi
    if [ -n "$_IA_WEB_DOMAIN" ] && ! validate_domain "$_IA_WEB_DOMAIN"; then
        log_error "--web-domain: домен, получили '${_IA_WEB_DOMAIN}'"; _ok=false
    fi
    if [ -n "$_IA_WEB_PATH" ] && ! _web_base_path_valid "$_IA_WEB_PATH"; then
        log_error "--web-path: до 128 символов, сегменты из латиницы, цифр, - и _ через /"; _ok=false
    fi
    if [ -n "$_IA_MTDD_HTTP2$_IA_MTDD_RTC" ] && { [ "$_IA_ENGINE_KIND" != mtdd ] || [ "$_IA_WEB" != yes ]; }; then
        log_error "--mtdd-http2 и --mtdd-rtc требуют --engine mtdd --web yes"; _ok=false
    fi
    if [ -n "$_IA_WEB_CARRIER" ]; then
        case "$_IA_WEB_CARRIER" in
            https|https-lanes|websocket|websocket-lanes) ;;
            *) log_error "--web-carrier: https, https-lanes, websocket или websocket-lanes"; _ok=false ;;
        esac
    fi
    if [ -n "$_IA_WEB_CARRIERS" ] && [ "${_IA_ENGINE_KIND:-}" = mtdd ]; then
        _mtdd_carriers_valid "$_IA_WEB_CARRIERS" || { log_error "Неверный список --web-carriers для mtdd"; _ok=false; }
    elif [ -n "$_IA_WEB_CARRIERS" ] \
       && ! [[ "$_IA_WEB_CARRIERS" =~ ^(https|https-lanes|websocket|websocket-lanes)(,(https|https-lanes|websocket|websocket-lanes)){0,3}$ ]]; then
        log_error "--web-carriers: список из https, https-lanes, websocket, websocket-lanes через запятую"; _ok=false
    fi
    if [ -n "$_IA_WEB_LAYOUT" ]; then
        case "$_IA_WEB_LAYOUT" in
            shared|split) ;;
            *) log_error "--web-layout: shared или split"; _ok=false ;;
        esac
    fi
    if [ -n "$_IA_WEB_FRONTEND" ]; then
        case "$_IA_WEB_FRONTEND" in
            nginx|haproxy|haproxy-nginx) ;;
            *) log_error "--web-frontend: nginx, haproxy или haproxy-nginx"; _ok=false ;;
        esac
    fi
    if [ -n "$_IA_API_LISTEN$_IA_API_ALLOW$_IA_API_TLS" ] && [ "$_IA_API" != "yes" ]; then
        log_error "Параметры API заданы без --api yes"; _ok=false
    fi
    [ -z "$_IA_API_LISTEN" ] || _api_validate_listen "$_IA_API_LISTEN" \
        || { log_error "--api-listen: адрес:порт, например 0.0.0.0:9190"; _ok=false; }
    [ -z "$_IA_API_ALLOW" ] || _api_validate_allow "$_IA_API_ALLOW" \
        || { log_error "--api-allow: IP или подсети через запятую"; _ok=false; }
    case "$_IA_API_TLS" in ""|off) ;;
        selfmask) [ -n "$_IA_SELFMASK_DOMAIN" ] || { log_error "--api-tls selfmask требует --selfmask"; _ok=false; } ;;
        *) log_error "--api-tls: off или selfmask"; _ok=false ;;
    esac
    if [ -n "$_IA_FRONT" ]; then
        case "$_IA_FRONT" in
            nginx|caddy|haproxy) ;;
            *) log_error "--front: nginx, caddy или haproxy"; _ok=false ;;
        esac
        [ -n "$_IA_SELFMASK_DOMAIN" ] || [ "$_IA_WEB" = "yes" ] \
            || { log_error "--front задан без Selfmask и WEB"; _ok=false; }
        case "$_IA_WEB_FRONTEND" in
            haproxy|haproxy-nginx)
                [ "$_IA_FRONT" = "nginx" ] \
                    || { log_error "--web-frontend ${_IA_WEB_FRONTEND} работает только с --front nginx"; _ok=false; } ;;
        esac
    fi
    if [ -n "$_IA_WEB_HAPROXY_CERT" ] \
       && [[ ! "$_IA_WEB_HAPROXY_CERT" =~ ^/[A-Za-z0-9_./+-]+$ ]]; then
        log_error "--web-haproxy-cert: нужен безопасный абсолютный путь без пробелов"; _ok=false
    fi
    if [ -n "$_IA_WEB_HAPROXY_CERT" ] && [ "$_IA_WEB_FRONTEND" != "haproxy" ]; then
        log_error "--web-haproxy-cert применяется только с --web-frontend haproxy"; _ok=false
    fi
    if [ "$_IA_WEB_FRONTEND" = "haproxy" ] && [ -n "$_IA_SELFMASK_DOMAIN" ]; then
        log_error "внешний HAProxy нельзя включить вместе с Selfmask на публичном :443"; _ok=false
    fi
    if [ -n "$_IA_WEB_SECRET_MODE" ]; then
        case "$_IA_WEB_SECRET_MODE" in
            plain|dd) ;;
            *) log_error "--web-secret-mode: plain или dd (ee движок в WEB не принимает)"; _ok=false ;;
        esac
    fi
    if [ -n "$_IA_WEB_DECOY" ]; then
        case "$_IA_WEB_DECOY" in
            empty|site|mekodoom|upstream) ;;
            *) log_error "--web-decoy: empty, site, mekodoom или upstream"; _ok=false ;;
        esac
    fi
    if [ -n "$_IA_WEB_DECOY_UPSTREAM" ] \
       && ! _validate_web_upstream "$_IA_WEB_DECOY_UPSTREAM" >/dev/null 2>&1; then
        log_error "--web-decoy-upstream: http://частный-IP[:порт] либо DNS-имя с --web-decoy-resolve startup"; _ok=false
    fi
    if [ -n "$_IA_WEB_DECOY_UPSTREAM" ] && [ "$_IA_WEB_DECOY" != "upstream" ]; then
        log_error "--web-decoy-upstream применяется только с --web-decoy upstream"; _ok=false
    fi
    if [ "$_IA_WEB_DECOY" = "upstream" ] && [ -z "$_IA_WEB_DECOY_UPSTREAM" ]; then
        log_error "--web-decoy upstream требует --web-decoy-upstream URL"; _ok=false
    fi
    if [ "$_IA_WEB_DECOY" = "empty" ] && [ -n "$_IA_SELFMASK_TEMPLATE" ]; then
        log_error "--selfmask-template не применяется с --web-decoy empty"; _ok=false
    fi
    if [ -n "$_IA_WEB_PORT" ] && ! validate_port "$_IA_WEB_PORT"; then
        log_error "--web-port: 1..65535, получили '${_IA_WEB_PORT}'"; _ok=false
    fi
    if [ "$_IA_WEB" = "yes" ] && [ -z "$_IA_WEB_DOMAIN" ] && [ -z "$_IA_SELFMASK_DOMAIN" ]; then
        log_error "--web yes требует --web-domain <домен> либо --selfmask <домен>"; _ok=false
    fi
    if [ -n "$_IA_WEB_HOSTS" ]; then
        local WEB_DOMAIN="${_IA_WEB_DOMAIN:-web.${_IA_SELFMASK_DOMAIN}}"
        _validate_web_hosts "$_IA_WEB_HOSTS" || { log_error '--web-hosts: некорректный список'; _ok=false; }
    fi
    case "$_IA_WEB_DECOY_RESOLVE" in ''|never|startup) ;; *) log_error '--web-decoy-resolve: never или startup'; _ok=false ;; esac
    if [ "$_IA_WEB" != "yes" ] && { [ -n "$_IA_WEB_DOMAIN" ] || [ -n "$_IA_WEB_HOSTS" ] || [ -n "$_IA_WEB_DECOY_RESOLVE" ] || [ -n "$_IA_WEB_CARRIER" ] || [ -n "$_IA_WEB_CARRIERS" ] || \
       [ -n "$_IA_WEB_LAYOUT" ] || [ -n "$_IA_WEB_PORT" ] || [ -n "$_IA_WEB_SECRET_MODE" ] || [ -n "$_IA_WEB_DNS_CHECK" ] || \
       [ -n "$_IA_WEB_FRONTEND" ] || [ -n "$_IA_WEB_HAPROXY_CERT" ] || \
       [ -n "$_IA_WEB_DECOY" ] || [ -n "$_IA_WEB_DECOY_UPSTREAM" ] || [ -n "$_IA_WEB_PATH" ]; }; then
        log_error "Параметры WEB заданы без --web yes"; _ok=false
    fi
    _install_args_validate_mgr_mtdd || _ok=false
    _install_args_validate_mtdd_options || _ok=false
    _install_args_validate_zapret2 || _ok=false

    if [ -n "$_IA_SELFMASK_CERT" ] || [ -n "$_IA_SELFMASK_EMAIL" ] || \
       [ -n "$_IA_SELFMASK_TEMPLATE" ] || [ -n "$_IA_SELFMASK_BACKEND_PORT" ]; then
        [ -n "$_IA_SELFMASK_DOMAIN" ] || [ "$_IA_WEB" = "yes" ] || {
            log_error "Параметры сайта/сертификата заданы без Selfmask или WEB"; _ok=false; }
    fi

    [ "$_ok" = "true" ]
}

# Разбор размера байтов: число, 5K / 5KB / 2.6K (1K = 1024).
_ia_parse_bytes() {
    local _raw="${1// /}"
    _raw="${_raw/,/.}"
    if [[ "$_raw" =~ ^[0-9]+$ ]]; then
        printf '%d' "$((10#$_raw))"
        return 0
    fi
    if [[ "$_raw" =~ ^([0-9]+(\.[0-9]+)?)[kK]([bB])?$ ]]; then
        awk -v v="${BASH_REMATCH[1]}" 'BEGIN { printf "%d", int(v * 1024 + 0.5) }'
        return 0
    fi
    return 1
}

_install_args_validate_zapret2() {
    local _any="${_IA_ZAPRET2_PROFILE}${_IA_ZAPRET2_WIN}${_IA_ZAPRET2_ACK_WIN}${_IA_ZAPRET2_SPLIT}${_IA_ZAPRET2_RELEASE}${_IA_ZAPRET2_PAWS}${_IA_ZAPRET2_NOTS}${_IA_ZAPRET2_FB}${_IA_ZAPRET2_IOS}${_IA_ZAPRET2_IOS_MSS}${_IA_ZAPRET2_QUEUE_BYTES}"
    [ -n "$_any" ] || return 0
    if [ "$_FIX_ANS_ZAPRET2" = "n" ]; then
        log_error "Параметры --zapret2-* несовместимы с --zapret2 no"
        return 1
    fi
    local _prof="${_IA_ZAPRET2_PROFILE:-${ZAPRET2_DEFAULT_PROFILE:-v3.1}}"
    if [ "$_prof" = v6 ]; then
        [ "$_any" = v6 ] || { log_error "Профиль Zapret2 v6 не принимает дополнительные параметры"; return 1; }
        return 0
    fi
    if [ -n "$_IA_ZAPRET2_IOS" ] || [ -n "$_IA_ZAPRET2_IOS_MSS" ]; then
        zapret2_validate_ios "${_IA_ZAPRET2_IOS:-split}" "${_IA_ZAPRET2_IOS_MSS:-92}" || {
            log_error "--zapret2-ios: bypass|exclude|split|normal, --zapret2-ios-mss: 64..1460"
            return 1
        }
    fi
    if [ -n "$_IA_ZAPRET2_QUEUE_BYTES" ]; then
        local _qin="${_IA_ZAPRET2_QUEUE_BYTES%%,*}" _qout="${_IA_ZAPRET2_QUEUE_BYTES#*,}"
        [ "$_IA_ZAPRET2_QUEUE_BYTES" = "$_qin" ] && _qout="$_qin"
        zapret2_validate_v3_bytes "$_qin" && zapret2_validate_v3_bytes "$_qout" || {
            log_error "--zapret2-queue-bytes: IN[,OUT] в диапазоне 0..1048576"
            return 1
        }
    fi
    local _pmin="" _pmax=""
    if [ -n "$_IA_ZAPRET2_PAWS" ]; then
        if [[ "$_IA_ZAPRET2_PAWS" == *-* ]]; then
            _pmin=$(_ia_parse_bytes "${_IA_ZAPRET2_PAWS%%-*}") || { log_error "--zapret2-paws: некорректный минимум"; return 1; }
            _pmax=$(_ia_parse_bytes "${_IA_ZAPRET2_PAWS#*-}") || { log_error "--zapret2-paws: некорректный максимум"; return 1; }
        else
            _pmin=$(_ia_parse_bytes "$_IA_ZAPRET2_PAWS") || { log_error "--zapret2-paws: число байт или суффикс K (напр. 5K, 2.6K)"; return 1; }
            _pmax="$_pmin"
        fi
    fi
    case "$_prof" in
        v1)
            [ -z "$_IA_ZAPRET2_WIN" ] || { [[ "$_IA_ZAPRET2_WIN" =~ ^[0-9]+$ ]] && [ "$_IA_ZAPRET2_WIN" -ge 10 ] && [ "$_IA_ZAPRET2_WIN" -le 65535 ]; } || { log_error "--zapret2-win для v1: 10..65535"; return 1; }
            [ -z "$_IA_ZAPRET2_ACK_WIN" ] || { [[ "$_IA_ZAPRET2_ACK_WIN" =~ ^[0-9]+$ ]] && [ "$_IA_ZAPRET2_ACK_WIN" -ge 1 ] && [ "$_IA_ZAPRET2_ACK_WIN" -le 65535 ]; } || { log_error "--zapret2-ack-win для v1: 1..65535"; return 1; }
            [ -z "$_IA_ZAPRET2_SPLIT" ] || { [[ "$_IA_ZAPRET2_SPLIT" =~ ^[0-9]+$ ]] && [ "$_IA_ZAPRET2_SPLIT" -ge 1 ] && [ "$_IA_ZAPRET2_SPLIT" -le 65535 ]; } || { log_error "--zapret2-split для v1: 1..65535"; return 1; }
            ;;
        v2)
            local _w="${_IA_ZAPRET2_WIN:-$ZAPRET2_DEFAULT_V2_WIN}" _l="${_IA_ZAPRET2_SPLIT:-$ZAPRET2_DEFAULT_V2_LEN}" _r="${_IA_ZAPRET2_RELEASE:-$ZAPRET2_DEFAULT_V2_RELEASE}"
            zapret2_validate_v2 "$_w" "$_l" && zapret2_validate_v2_extra "$_r" || {
                log_error "Параметры Zapret2 v2: 1 <= split < win <= 1400, release 1..65535"
                return 1
            }
            ;;
        v3.1)
            local _h="${_IA_ZAPRET2_WIN:-$ZAPRET2_DEFAULT_V31_HOLD}" _t="${_pmin:-$ZAPRET2_DEFAULT_V31_TOTAL}"
            local _c="${_IA_ZAPRET2_SPLIT:-$ZAPRET2_DEFAULT_V31_CHOP}" _r="${_IA_ZAPRET2_RELEASE:-$ZAPRET2_DEFAULT_V31_SH_LIMIT}"
            local _nt="${_IA_ZAPRET2_NOTS:-$ZAPRET2_DEFAULT_V31_NOTS}" _fb="${_IA_ZAPRET2_FB:-$ZAPRET2_DEFAULT_V31_FB}"
            zapret2_validate_v31 "$_h" "$_t" "$ZAPRET2_DEFAULT_V31_SEG" "$_c" "$_r" "$ZAPRET2_DEFAULT_V31_OTHER_FRAGMENT" "$_nt" "$ZAPRET2_DEFAULT_V31_SHORTCH" \
                "$ZAPRET2_DEFAULT_V31_IN_BYTES" "$ZAPRET2_DEFAULT_V31_OUT_BYTES" "$_fb" "$ZAPRET2_DEFAULT_V31_FB_FAIL" \
                "$ZAPRET2_DEFAULT_V31_FB_STALL" "$ZAPRET2_DEFAULT_V31_FB_GRACE" "$ZAPRET2_DEFAULT_V31_FB_FWIN" "$ZAPRET2_DEFAULT_V31_FB_TTL" \
                "$ZAPRET2_DEFAULT_V31_FB_BURST" "$ZAPRET2_DEFAULT_V31_FB_BWIN" "$ZAPRET2_DEFAULT_V31_FB_WIN" "$ZAPRET2_DEFAULT_V31_FB_MID" \
                "$ZAPRET2_DEFAULT_V31_FB_BMID" "$ZAPRET2_DEFAULT_V31_FB_RESET" || {
                log_error "Параметры Zapret2 v3.1: win 100..4000, paws 0 или 512..200000, split 0 или 32..1460, release 512..65535, nots badsum|badack|badseq|datanoack|chop, fb 0|1"
                return 1
            }
            ;;
        v3)
            local _h="${_IA_ZAPRET2_WIN:-$ZAPRET2_DEFAULT_V3_HOLD}" _t="${_pmin:-$ZAPRET2_DEFAULT_V3_TOTAL}" _c="${_IA_ZAPRET2_SPLIT:-$ZAPRET2_DEFAULT_V3_CHOP}"
            zapret2_validate_v3 "$_h" "$_t" "$_c" || {
                log_error "Параметры Zapret2 v3: win 100..4000, paws 0 или 512..200000, split 0 или 32..1460"
                return 1
            }
            ;;
        v4)
            local _w="${_IA_ZAPRET2_WIN:-$ZAPRET2_DEFAULT_V4_WIN}" _a="${_IA_ZAPRET2_ACK_WIN:-$ZAPRET2_DEFAULT_V4_ACK_WIN}"
            local _s="${_IA_ZAPRET2_SPLIT:-$ZAPRET2_DEFAULT_V4_SPLIT}" _r="${_IA_ZAPRET2_RELEASE:-$ZAPRET2_DEFAULT_V4_RELEASE}"
            local _mn="${_pmin:-$ZAPRET2_DEFAULT_V4_TOTAL_MIN}" _mx="${_pmax:-$ZAPRET2_DEFAULT_V4_TOTAL_MAX}"
            zapret2_validate_v4 "$_w" "$_a" "$_s" "$_r" "$ZAPRET2_DEFAULT_V4_IN_BYTES" "$ZAPRET2_DEFAULT_V4_OUT_BYTES" "$_mn" "$_mx" || {
                log_error "Параметры Zapret2 v4: win 2..65535, ack 1..65535, split 0 или 32..1460, release 1..65535, paws 0 или 512..200000"
                return 1
            }
            ;;
        v5)
            local _s="${_IA_ZAPRET2_SPLIT:-$ZAPRET2_DEFAULT_V5_SH_CHOP}" _r="${_IA_ZAPRET2_RELEASE:-$ZAPRET2_DEFAULT_V5_SH_LIMIT}"
            zapret2_validate_v5 "$ZAPRET2_DEFAULT_V5_BURST" "$ZAPRET2_DEFAULT_V5_BURST_WINDOW" "$ZAPRET2_DEFAULT_V5_WINDOW" \
                "$ZAPRET2_DEFAULT_V5_IDLE_RESET_MID" "$ZAPRET2_DEFAULT_V5_BURST_MID" "$ZAPRET2_DEFAULT_V5_IDLE_RESET" \
                "$_s" "$_r" "$ZAPRET2_DEFAULT_V5_OTHER_FRAGMENT" "$ZAPRET2_DEFAULT_V5_IN_BYTES" "$ZAPRET2_DEFAULT_V5_OUT_BYTES" || {
                log_error "Параметры Zapret2 v5: split 0 или 32..1460, release 512..65535"
                return 1
            }
            ;;
    esac
    return 0
}

_install_args_apply_zapret2_settings() {
    local _any="${_IA_ZAPRET2_PROFILE}${_IA_ZAPRET2_WIN}${_IA_ZAPRET2_ACK_WIN}${_IA_ZAPRET2_SPLIT}${_IA_ZAPRET2_RELEASE}${_IA_ZAPRET2_PAWS}${_IA_ZAPRET2_NOTS}${_IA_ZAPRET2_FB}${_IA_ZAPRET2_IOS}${_IA_ZAPRET2_IOS_MSS}${_IA_ZAPRET2_QUEUE_BYTES}"
    [ -n "$_any" ] || return 0
    load_nft_settings 2>/dev/null || true
    [ -n "$_IA_ZAPRET2_PROFILE" ] && ZAPRET2_PROFILE="$_IA_ZAPRET2_PROFILE"
    local _pmin="" _pmax=""
    if [ -n "$_IA_ZAPRET2_PAWS" ]; then
        if [[ "$_IA_ZAPRET2_PAWS" == *-* ]]; then
            _pmin=$(_ia_parse_bytes "${_IA_ZAPRET2_PAWS%%-*}")
            _pmax=$(_ia_parse_bytes "${_IA_ZAPRET2_PAWS#*-}")
        else
            _pmin=$(_ia_parse_bytes "$_IA_ZAPRET2_PAWS")
            _pmax="$_pmin"
        fi
    fi
    case "$ZAPRET2_PROFILE" in
        v6) ;;
        v1)
            [ -n "$_IA_ZAPRET2_WIN" ] && ZAPRET2_WIN_SYNACK="$_IA_ZAPRET2_WIN"
            [ -n "$_IA_ZAPRET2_ACK_WIN" ] && ZAPRET2_WIN_ACK="$_IA_ZAPRET2_ACK_WIN"
            [ -n "$_IA_ZAPRET2_SPLIT" ] && ZAPRET2_SPLIT_LEN="$_IA_ZAPRET2_SPLIT"
            ;;
        v2)
            [ -n "$_IA_ZAPRET2_WIN" ] && ZAPRET2_V2_WIN="$_IA_ZAPRET2_WIN"
            [ -n "$_IA_ZAPRET2_SPLIT" ] && ZAPRET2_V2_LEN="$_IA_ZAPRET2_SPLIT"
            [ -n "$_IA_ZAPRET2_RELEASE" ] && ZAPRET2_V2_RELEASE="$_IA_ZAPRET2_RELEASE"
            ;;
        v3.1)
            [ -n "$_IA_ZAPRET2_WIN" ] && ZAPRET2_V31_HOLD="$_IA_ZAPRET2_WIN"
            [ -n "$_pmin" ] && ZAPRET2_V31_TOTAL="$_pmin"
            [ -n "$_IA_ZAPRET2_SPLIT" ] && ZAPRET2_V31_CHOP="$_IA_ZAPRET2_SPLIT"
            [ -n "$_IA_ZAPRET2_RELEASE" ] && ZAPRET2_V31_SH_LIMIT="$_IA_ZAPRET2_RELEASE"
            [ -n "$_IA_ZAPRET2_NOTS" ] && ZAPRET2_V31_NOTS="$_IA_ZAPRET2_NOTS"
            [ -n "$_IA_ZAPRET2_FB" ] && ZAPRET2_V31_FB="$_IA_ZAPRET2_FB"
            ;;
        v3)
            [ -n "$_IA_ZAPRET2_WIN" ] && ZAPRET2_V3_HOLD="$_IA_ZAPRET2_WIN"
            [ -n "$_pmin" ] && ZAPRET2_V3_TOTAL="$_pmin"
            [ -n "$_IA_ZAPRET2_SPLIT" ] && ZAPRET2_V3_CHOP="$_IA_ZAPRET2_SPLIT"
            ;;
        v4)
            [ -n "$_IA_ZAPRET2_WIN" ] && ZAPRET2_V4_WIN="$_IA_ZAPRET2_WIN"
            [ -n "$_IA_ZAPRET2_ACK_WIN" ] && ZAPRET2_V4_ACK_WIN="$_IA_ZAPRET2_ACK_WIN"
            [ -n "$_IA_ZAPRET2_SPLIT" ] && ZAPRET2_V4_SPLIT="$_IA_ZAPRET2_SPLIT"
            [ -n "$_IA_ZAPRET2_RELEASE" ] && ZAPRET2_V4_RELEASE="$_IA_ZAPRET2_RELEASE"
            [ -n "$_pmin" ] && { ZAPRET2_V4_TOTAL_MIN="$_pmin"; ZAPRET2_V4_TOTAL_MAX="$_pmax"; }
            ;;
        v5)
            [ -n "$_IA_ZAPRET2_SPLIT" ] && ZAPRET2_V5_SH_CHOP="$_IA_ZAPRET2_SPLIT"
            [ -n "$_IA_ZAPRET2_RELEASE" ] && ZAPRET2_V5_SH_LIMIT="$_IA_ZAPRET2_RELEASE"
            ;;
    esac
    if [ -n "$_IA_ZAPRET2_IOS" ]; then
        case "$ZAPRET2_PROFILE" in
            v3.1) ZAPRET2_V31_IOS="$_IA_ZAPRET2_IOS" ;;
            v4)   ZAPRET2_V4_IOS="$_IA_ZAPRET2_IOS" ;;
            v5)   ZAPRET2_V5_IOS="$_IA_ZAPRET2_IOS" ;;
            *)    ZAPRET2_IOS="$_IA_ZAPRET2_IOS" ;;
        esac
    fi
    if [ -n "$_IA_ZAPRET2_IOS_MSS" ]; then
        case "$ZAPRET2_PROFILE" in
            v3.1) ZAPRET2_V31_IOS_MSS="$_IA_ZAPRET2_IOS_MSS" ;;
            v4)   ZAPRET2_V4_IOS_MSS="$_IA_ZAPRET2_IOS_MSS" ;;
            v5)   ZAPRET2_V5_IOS_MSS="$_IA_ZAPRET2_IOS_MSS" ;;
            *)    ZAPRET2_IOS_MSS="$_IA_ZAPRET2_IOS_MSS" ;;
        esac
    fi
    if [ -n "$_IA_ZAPRET2_QUEUE_BYTES" ]; then
        local _qin="${_IA_ZAPRET2_QUEUE_BYTES%%,*}" _qout="${_IA_ZAPRET2_QUEUE_BYTES#*,}"
        [ "$_IA_ZAPRET2_QUEUE_BYTES" = "$_qin" ] && _qout="$_qin"
        case "$ZAPRET2_PROFILE" in
            v3.1) ZAPRET2_V31_IN_BYTES="$_qin"; ZAPRET2_V31_OUT_BYTES="$_qout" ;;
            v4)   ZAPRET2_V4_IN_BYTES="$_qin"; ZAPRET2_V4_OUT_BYTES="$_qout" ;;
            v5)   ZAPRET2_V5_IN_BYTES="$_qin"; ZAPRET2_V5_OUT_BYTES="$_qout" ;;
            *)    ZAPRET2_V3_IN_BYTES="$_qin"; ZAPRET2_V3_OUT_BYTES="$_qout" ;;
        esac
    fi
    save_nft_settings
}

_ia_media_dcs_json() {
    local _raw="${1// /}" _d _seen="," _out=""
    case "${_raw,,}" in
        all|clear|-|"[]") printf '[]'; return 0 ;;
    esac
    local -a _arr=()
    IFS=',' read -ra _arr <<< "$_raw"
    for _d in "${_arr[@]}"; do
        [[ "$_d" =~ ^-[1-5]$ ]] || { log_error "Медиа-DC: только -1..-5 через запятую (получили '${_d}')"; return 1; }
        [[ "$_seen" == *",${_d},"* ]] && { log_error "Медиа-DC повторяется: ${_d}"; return 1; }
        _seen+="${_d},"
        _out+="${_out:+,}${_d}"
    done
    printf '[%s]' "$_out"
}

# Проверяем mtdd до установки зависимостей и изменения службы.
_install_args_validate_mtdd_options() {
    _IA_MTDD_PAIRS=(); _IA_MTDD_RESTART=false
    if [ -n "$_IA_TARGET" ] && [ "$_IA_MODE" != reanimator ]; then
        log_error '--target применяется только с --mode reanimator'; return 1
    fi
    local _has_media="${_IA_MTDD_MEDIA_USER}${_IA_MTDD_MEDIA_TOTAL}${_IA_MTDD_MEDIA_BURST}${_IA_MTDD_MEDIA_DCS}${_IA_MTDD_MEDIA_UP_USER}${_IA_MTDD_MEDIA_UP_TOTAL}${_IA_MTDD_MEDIA_UP_BURST}${_IA_MTDD_MEDIA_UP_DCS}"
    [ -n "${_has_media}${_IA_MTDD_NET_OPT}" ] || [ ${#_IA_MTDD_TUNE[@]} -gt 0 ] || return 0
    if ! { [ "$_IA_MODE" = manager ] && [ "$_IA_ENGINE_KIND" = mtdd ]; } \
       && ! { [ "$_IA_MODE" = reanimator ] && [ "$_IA_TARGET" = mtdd ]; }; then
        log_error 'Параметры --mtdd-media-*, --mtdd-tune и --mtdd-net-opt требуют движок mtdd'; return 1
    fi
    local -a _pairs=("${_IA_MTDD_TUNE[@]}")
    local _scope _v _key _pair _entry _err _json
    for _scope in user total; do
        if [ "$_scope" = user ]; then _v="$_IA_MTDD_MEDIA_USER"; else _v="$_IA_MTDD_MEDIA_TOTAL"; fi
        [ -n "$_v" ] || continue
        if ! [[ "$_v" =~ ^[0-9]{1,6}([.,][0-9]{1,3})?$ ]] \
           || ! awk -v v="${_v/,/.}" 'BEGIN { exit !(v <= 100000) }'; then
            log_error "--mtdd-media-${_scope}-mbps: 0–100000 Мбит/с, до 3 знаков после точки/запятой"; return 1
        fi
        _v=$(_mtdd_mbit_to_kbps "$_v") || return 1
        _pairs+=("shaping.media_download.${_scope}_kbps=${_v}")
    done
    if [ -n "$_IA_MTDD_MEDIA_BURST" ]; then
        [[ "$_IA_MTDD_MEDIA_BURST" =~ ^[0-9]+$ ]] && { [ "$_IA_MTDD_MEDIA_BURST" -eq 0 ] || { [ "$_IA_MTDD_MEDIA_BURST" -ge 16 ] && [ "$_IA_MTDD_MEDIA_BURST" -le 1048576 ]; }; } || {
            log_error '--mtdd-media-burst-kib: 0 или 16..1048576 КиБ'; return 1
        }
        _pairs+=("shaping.media_download.burst_kib=${_IA_MTDD_MEDIA_BURST}")
    fi
    if [ -n "$_IA_MTDD_MEDIA_DCS" ]; then
        _v=$(_ia_media_dcs_json "$_IA_MTDD_MEDIA_DCS") || return 1
        _pairs+=("shaping.media_download.dcs=${_v}")
    fi
    for _scope in user total; do
        if [ "$_scope" = user ]; then _v="$_IA_MTDD_MEDIA_UP_USER"; else _v="$_IA_MTDD_MEDIA_UP_TOTAL"; fi
        [ -n "$_v" ] || continue
        if ! [[ "$_v" =~ ^[0-9]{1,6}([.,][0-9]{1,3})?$ ]] \
           || ! awk -v v="${_v/,/.}" 'BEGIN { exit !(v <= 100000) }'; then
            log_error "--mtdd-media-upload-${_scope}-mbps: 0–100000 Мбит/с, до 3 знаков после точки/запятой"; return 1
        fi
        _v=$(_mtdd_mbit_to_kbps "$_v") || return 1
        _pairs+=("shaping.media_upload.${_scope}_kbps=${_v}")
    done
    if [ -n "$_IA_MTDD_MEDIA_UP_BURST" ]; then
        [[ "$_IA_MTDD_MEDIA_UP_BURST" =~ ^[0-9]+$ ]] && { [ "$_IA_MTDD_MEDIA_UP_BURST" -eq 0 ] || { [ "$_IA_MTDD_MEDIA_UP_BURST" -ge 16 ] && [ "$_IA_MTDD_MEDIA_UP_BURST" -le 1048576 ]; }; } || {
            log_error '--mtdd-media-upload-burst-kib: 0 или 16..1048576 КиБ'; return 1
        }
        _pairs+=("shaping.media_upload.burst_kib=${_IA_MTDD_MEDIA_UP_BURST}")
    fi
    if [ -n "$_IA_MTDD_MEDIA_UP_DCS" ]; then
        _v=$(_ia_media_dcs_json "$_IA_MTDD_MEDIA_UP_DCS") || return 1
        _pairs+=("shaping.media_upload.dcs=${_v}")
    fi
    local -A _seen=()
    local _has_legacy_dl=false _has_shaping_dl=false
    for _pair in "${_pairs[@]}"; do
        [[ "$_pair" == *=* ]] || { log_error '--mtdd-tune: ключ=значение'; return 1; }
        _key="${_pair%%=*}"; _v="${_pair#*=}"
        _entry=$(_mtdd_expert_find "$_key") || { log_error "Параметра ${_key} нет в каталоге mtdd"; return 1; }
        [ -z "${_seen[$_key]:-}" ] || { log_error "Параметр ${_key} задан несколько раз"; return 1; }
        _seen[$_key]=1
        case "$_key" in
            media_user_rate_kbps|media_total_rate_kbps) _has_legacy_dl=true ;;
            shaping.media_download.*) _has_shaping_dl=true ;;
        esac
        if [ "$_has_legacy_dl" = true ] && [ "$_has_shaping_dl" = true ]; then
            log_error "Нельзя одновременно задавать media_*_rate_kbps и shaping.media_download.* / --mtdd-media-*"
            return 1
        fi
        if [ "$_IA_MODE" = manager ] && { _mtdd_mgr_is_managed_key "$_key" || _mtdd_expert_managed "$_key"; }; then
            log_error "${_key} задаёт MTProxyL; используйте параметры установки прокси"; return 1
        fi
        _expert_parse "$_entry"
        case "$EXPERT_P_TYPE" in
            u32|u64) [[ "$_v" =~ ^[0-9]{1,14}$ ]] || { log_error "${_key}: требуется целое число в диапазоне каталога"; return 1; } ;;
        esac
        _err=""
        if [ "$EXPERT_P_TYPE" != list ] || [ -n "$_v" ]; then
            _err=$(_expert_validate "$EXPERT_P_VALIDATOR" "$_v" 2>&1)
        fi
        [ -z "$_err" ] || { log_error "${_key}: ${_err}"; return 1; }
        _json=$(_mtdd_expert_json "$EXPERT_P_TYPE" "$_v") || return 1
        _IA_MTDD_PAIRS+=("${_key}=${_json}")
        [ "$EXPERT_P_HOT" = '✔' ] || _IA_MTDD_RESTART=true
    done
    return 0
}

_install_args_apply_mtdd_options() {
    [ ${#_IA_MTDD_PAIRS[@]} -gt 0 ] || return 0
    mtdd_config_set "${_IA_MTDD_PAIRS[@]}" || return 1
    # Manager запустит движок ниже, Reanimator применяет конфиг цели сейчас.
    if [ "$_IA_MODE" = reanimator ]; then
        if [ "$_IA_MTDD_RESTART" = true ]; then mtdd_restart || return 1
        else mtdd_reload || return 1; fi
    fi
    log_success 'Настройки mtdd и медиа-лимиты сохранены'
}

# Порт: что просили; иначе прежний из настроек (его держит наш же контейнер и
# освободит при пересоздании); иначе первый свободный, но не занятый нами же.
_install_args_pick_port() {
    local _want="$1" _current="$2" _from="$3" _taken="$4"
    if [ -n "$_want" ]; then echo "$_want"; return 0; fi
    if [ -n "$_current" ] && [ "$_current" != "$_taken" ]; then echo "$_current"; return 0; fi
    local _p; _p=$(find_free_metrics_port "$_from" 9199 2>/dev/null) || _p="$_from"
    if [ -n "$_taken" ] && [ "$_p" = "$_taken" ]; then
        _p=$(find_free_metrics_port "$((_taken + 1))" 9199 2>/dev/null) || _p="$((_taken + 1))"
    fi
    echo "${_p:-$_from}"
}

run_installer_args() {
    check_root

    _install_args_parse "$@"
    case $? in
        0) ;;
        2) return 0 ;;
        *) echo ""; log_info "Справка: mtproxyl install --help"; return 1 ;;
    esac
    if [ "$_IA_MODE" = "reanimator" ]; then
        [ -z "${_IA_IPV6:-}" ] || { log_error "--ipv6 доступен только в Manager"; return 1; }
        [ -z "$_IA_MTDD_WEB_DIRECT" ] || { log_error '--mtdd-web-direct доступен только в Manager'; return 1; }
        run_installer_args_mtdd
        return
    fi
    # Без --engine установка поверх mtdd остаётся на mtdd — с его проверками.
    [ -z "$_IA_ENGINE_KIND" ] && [ -z "$_IA_ENGINE" ] && [ -f "$SETTINGS_FILE" ] \
        && [ "${ENGINE_KIND:-telemt}" = "mtdd" ] && _IA_ENGINE_KIND="mtdd"
    _install_args_validate || { echo ""; log_info "Справка: mtproxyl install --help"; return 1; }

    if [ -f "${INSTALL_DIR}/mtproxyl.sh" ] && [ -f "$SETTINGS_FILE" ] && [ "$_IA_FORCE" != "true" ]; then
        log_error "MTProxyL уже установлен — переустановка поверх только с --force"
        return 1
    fi

    # Дальше вопросов не будет: мастер фиксов и Selfmask читают готовые ответы.
    MTPROXYL_NONINTERACTIVE="true"
    MTPROXYL_MODE="manager"
    PROXY_MODE="${_IA_PROXY_MODE:-mtproto}"
    [ -z "$_IA_PROXY_MODE" ] && [ "$_IA_WEB" = "yes" ] && PROXY_MODE="combined"
    WEB_ENABLED="false"

    show_banner
    draw_header "УСТАНОВКА АРГУМЕНТАМИ"
    echo ""
    log_info "Режим: manager, вопросов не будет"
    echo ""

    _install_args_deps || return 1
    # Подкачка до движка: на машине с гигабайтом памяти сборка и запуск иначе
    # упираются в OOM, и установка выглядит зависшей.
    offer_swap_if_low_ram

    if [ "$_IA_ENGINE_KIND" = "mtdd" ]; then
        _install_args_engine_mtdd || return 1
    else
    ENGINE_KIND="telemt"; mtdd_mgr_ctx
    # Без --engine на существующей установке остаёмся на том же движке:
    # молча вернуть контейнер тому, кто ушёл на бинарник, — не то, о чём просили.
    if [ -n "$_IA_ENGINE" ]; then
        ENGINE_BACKEND="$_IA_ENGINE"
    elif [ ! -f "$SETTINGS_FILE" ]; then
        # Новая установка — бинарник, если он здесь вообще возможен.
        if command -v systemctl &>/dev/null && binengine_arch >/dev/null 2>&1; then
            ENGINE_BACKEND="binary"
        else
            ENGINE_BACKEND="docker"
        fi
    fi
    ENGINE_BACKEND="${ENGINE_BACKEND:-binary}"
    ENGINE_VERSION=""
    if [ "$ENGINE_BACKEND" = "binary" ] && [ -n "$_IA_SERVICE_NAME" ]; then
        if [ "$_IA_SERVICE_NAME" = "random" ]; then
            [ "${ENGINE_SERVICE_NAMING:-}" = "random" ] && [ -n "${ENGINE_SERVICE_NAME:-}" ] \
                || ENGINE_SERVICE_NAME=$(binengine_random_name)
        fi
        ENGINE_SERVICE_NAMING="$_IA_SERVICE_NAME"
    fi
    if [ "$ENGINE_BACKEND" = "binary" ]; then
        binengine_resolve_naming
        log_info "Служба движка: ${ENGINE_SERVICE}"
    fi
    if [ "$ENGINE_BACKEND" = "binary" ] && [ -n "$_IA_ENGINE_URL" ]; then
        log_info "Движок: свой бинарник telemt"
        binengine_install_custom "$_IA_ENGINE_URL" "$_IA_ENGINE_SHA256" || return 1
    elif [ "$ENGINE_BACKEND" = "binary" ]; then
        log_info "Движок: бинарник MTProxyL-Telemt, без Docker"
        binengine_fetch "${_IA_ENGINE_VERSION:-latest}" || return 1
        ENGINE_VERSION=$(binengine_version)
    else
        log_info "Движок: Docker-образ"
        [ -n "$_IA_ENGINE_VERSION" ] && log_warn "--engine-version не применяется к Docker-движку"
        install_docker || return 1
        wait_for_docker || return 1
    fi
    fi

    PROXY_PORT="${_IA_PORT:-${PROXY_PORT:-443}}"
    [ -z "${_IA_IPV6:-}" ] || PROXY_IPV6="$_IA_IPV6"
    case "$_IA_LISTEN_IP" in
        all) PROXY_BIND_IP="" ;;
        "") [ -f "$SETTINGS_FILE" ] || PROXY_BIND_IP="" ;;
        *) PROXY_BIND_IP="$_IA_LISTEN_IP" ;;
    esac
    if ! is_port_available "$PROXY_PORT" "${PROXY_BIND_IP:-}" 2>/dev/null; then
        log_warn "Порт ${PROXY_PORT} уже занят — движок может не подняться"
        show_port_listener "$PROXY_PORT" 2>/dev/null || true
    fi
    # Прежние порты берём в расчёт только у существующей установки: на чистой
    # машине это просто значения по умолчанию, и держаться за них незачем.
    local _prev_metrics="" _prev_api=""
    if [ -f "$SETTINGS_FILE" ]; then
        _prev_metrics="${PROXY_METRICS_PORT:-}"; _prev_api="${PROXY_API_PORT:-}"
    fi
    PROXY_METRICS_PORT=$(_install_args_pick_port "$_IA_METRICS_PORT" "$_prev_metrics" 9090 "$PROXY_PORT")
    PROXY_API_PORT=$(_install_args_pick_port "$_IA_API_PORT" "$_prev_api" 9091 "$PROXY_METRICS_PORT")
    if [ "$PROXY_API_PORT" = "$PROXY_METRICS_PORT" ] || [ "$PROXY_API_PORT" = "$PROXY_PORT" ]; then
        log_error "Порт API (${PROXY_API_PORT}) совпадает с портом прокси или метрик"
        return 1
    fi
    log_success "Порты: прокси ${PROXY_PORT}, метрики ${PROXY_METRICS_PORT}, API ${PROXY_API_PORT}"

    if [ -n "$_IA_HOST" ]; then
        CUSTOM_IP="$_IA_HOST"
        log_success "В ссылках: ${CUSTOM_IP}"
    else
        CUSTOM_IP=""
        log_info "В ссылках: определяем адрес сам ($(CUSTOM_IP="" get_public_ip 2>/dev/null || echo "?"))"
    fi
    SERVER_IPS="$_IA_SERVER_IPS"
    [ -z "$SERVER_IPS" ] || log_success "Адреса прокси: $(server_ips | paste -sd, - | sed 's/,/, /g')"

    PROXY_DOMAIN="${_IA_SNI:-${PROXY_DOMAIN:-autoscout24.ru}}"
    local -a _cert_args=()
    if [ "$_IA_SELFMASK_CERT" = external ]; then _cert_args+=("$_IA_SELFMASK_CERT_DIR/fullchain.pem"); fi
    auto_set_fake_cert_len "$PROXY_DOMAIN" "${_cert_args[@]}" 2>/dev/null || \
        log_warn "Не удалось снять TLS cert length с '${PROXY_DOMAIN}', оставляем ${FAKE_CERT_LEN:-2048}"
    log_success "FakeTLS домен: ${PROXY_DOMAIN}"

    case "${_IA_MASK,,}" in
        off|no|false) MASKING_ENABLED="false" ;;
        on|yes|true)  MASKING_ENABLED="true" ;;
    esac
    [ -n "$_IA_SNI_POLICY" ] && UNKNOWN_SNI_ACTION="$_IA_SNI_POLICY"
    [ -n "$_IA_AD_TAG" ] && AD_TAG="$_IA_AD_TAG"
    # Лимиты берутся только из аргументов: при установке поверх старой (--force)
    # донашивать чужие значения — верный способ получить контейнер, который
    # docker на этой машине запустить откажется.
    PROXY_CPUS="$_IA_CPUS"
    PROXY_MEMORY="$_IA_MEMORY"
    case "$_IA_DC_RESTART" in
        on|yes|true) DC_RESTART_ENABLED="true" ;;
        off|no|false) DC_RESTART_ENABLED="false" ;;
        "") ;;
        *) DC_RESTART_ENABLED="true"; DC_RESTART_THRESHOLD="$_IA_DC_RESTART" ;;
    esac
    [ -n "$_IA_DC_RESTART_COOLDOWN" ] && DC_RESTART_COOLDOWN="$_IA_DC_RESTART_COOLDOWN"

    _install_args_secrets
    _install_args_nginx_limits

    mkdir -p "$INSTALL_DIR" "$CONFIG_DIR" "$STATS_DIR" "$BACKUP_DIR"
    chmod 700 "$CONFIG_DIR" "$STATS_DIR" "$BACKUP_DIR"
    chmod "${_INSTALL_DIR_MODE:-711}" "$INSTALL_DIR"
    save_settings
    save_secrets
    if mtdd_mgr_active; then
        _install_args_apply_mtdd_options || return 1
    fi
    ln -sf "${INSTALL_DIR}/mtproxyl.sh" /usr/local/bin/mtproxyl

    _install_args_apply_zapret2_settings
    run_fix_arsenal_wizard

    mtdd_net_install_wizard "$_IA_MTDD_NET_OPT" || return 1

    install_autostart_unit
    engine_clear_other_carrier

    echo ""
    draw_header "ЗАПУСК ПРОКСИ"
    echo ""
    if [ "$_IA_WEB" != "yes" ]; then
    run_proxy_container || {
        log_error "Не удалось запустить прокси"
        if mtdd_mgr_active; then
            echo -e "  ${DIM}Проверьте: journalctl -u ${MTDD_MGR_SERVICE} -n 50${NC}"
        elif engine_is_binary; then
            echo -e "  ${DIM}Проверьте: journalctl -u ${ENGINE_SERVICE} -n 50${NC}"
        else
            echo -e "  ${DIM}Проверьте: docker logs mtproxyl${NC}"
        fi
    }
    fi

    _install_args_autostart

    if [ -n "$_IA_FRONT" ]; then
        FRONT_SERVER="$_IA_FRONT"
        save_settings >/dev/null 2>&1 || true
    fi

    _install_args_sites || return 1

    if [ "$_IA_GEOIP" = "yes" ]; then
        echo ""
        geoip_install || log_warn "База GeoIP не установлена — поставьте позже: меню «Дополнения»"
    fi

    if [ "$_IA_API" = "yes" ]; then
        echo ""
        draw_header "API УПРАВЛЕНИЯ"
        [ -n "$_IA_API_LISTEN" ] && API_LISTEN="$_IA_API_LISTEN"
        [ -n "$_IA_API_ALLOW" ] && API_ALLOW="${_IA_API_ALLOW// /}"
        [ -n "$_IA_API_TLS" ] && API_TLS="$_IA_API_TLS"
        api_enable || log_warn "API не включён — включите позже: mtproxyl api on"
    fi

    if [ -n "${_IA_BLOCK_ACTION}" ]; then
        IPBLOCK_ACTION="${_IA_BLOCK_ACTION}"
    fi
    if [ -n "${_IA_BLOCK_FILE}" ] || [ -n "${_IA_BLOCK_LIST}" ]; then
        local _bl_tmp; _bl_tmp=$(_mktemp "${INSTALL_DIR}" 2>/dev/null || mktemp)
        if [ -n "${_IA_BLOCK_FILE}" ]; then
            if [ -r "${_IA_BLOCK_FILE}" ]; then
                cat "${_IA_BLOCK_FILE}" >> "$_bl_tmp"
            else
                log_warn "Файл со списком блокировок не читается: ${_IA_BLOCK_FILE}"
            fi
        fi
        if [ -n "${_IA_BLOCK_LIST}" ]; then
            printf '%s\n' "${_IA_BLOCK_LIST//,/$'\n'}" >> "$_bl_tmp"
        fi
        IPBLOCK_ENABLED="true"
        if ipblock_import "$_bl_tmp" replace; then
            ipblock_install_unit
        else
            IPBLOCK_ENABLED="false"
        fi
        save_settings
        rm -f "$_bl_tmp"
    fi

    local _shaping_failed=false
    if ! _install_args_shaping; then
        log_warn 'Шейпинг не применён; проверьте mtproxyl shaping status --json'
        _shaping_failed=true
    fi

    if [ -n "$_IA_TGBOT_TOKEN" ]; then
        echo ""
        draw_header "TELEGRAM-БОТ"
        if ! tgbot_install --token "$_IA_TGBOT_TOKEN" --admin "$_IA_TGBOT_ADMIN"; then
            log_warn "Telegram-бот не установлен — повторите: mtproxyl tgbot install"
        fi
    fi


    load_settings; load_secrets
    show_install_summary
    [ "$_shaping_failed" = false ]
}

_install_args_shaping_config() {
    local cfg profiles ips
    if [ "$_IA_SHAPING_MODE" = off ]; then
        shaping_config | jq -c '.enabled=false'
        return
    fi
    profiles=$(printf '%s\n' "${_IA_SHAPING_PROFILES[@]}" | jq -Rsc '[split("\n")[] | select(length > 0)] | unique') || return 1
    ips=$(printf '%s\n' "${_IA_SHAPING_IPS[@]}" | jq -Rsc '[split("\n")[] | select(length > 0)] | unique') || return 1
    cfg=$(shaping_default_config) || return 1
    cfg=$(printf '%s\n' "$cfg" | jq -c --arg mode "$_IA_SHAPING_MODE" \
        --arg channel "${_IA_SHAPING_CHANNEL:-1000}" --arg reserve "${_IA_SHAPING_RESERVE:-10}" \
        --arg users "${_IA_SHAPING_USERS:-10}" --arg total "${_IA_SHAPING_TOTAL:-900}" \
        --arg ip "${_IA_SHAPING_IP:-90}" --argjson profiles "$profiles" --argjson ips "$ips" \
        '.enabled=true | .mode=$mode | .channel_mbps=($channel|tonumber) |
         .reserve_percent=($reserve|tonumber) | .expected_users=($users|tonumber) |
         .manual_total_mbps=($total|tonumber) | .manual_ip_mbps=($ip|tonumber) |
         .profile_exempt=$profiles | .ip_exempt=$ips') || return 1
    shaping_validate_config "$cfg" || return 1
    printf '%s\n' "$cfg"
}

_install_args_shaping() {
    local cfg
    if [ -z "$_IA_SHAPING_MODE" ]; then
        if [ "$(shaping_config | jq -r '.enabled' 2>/dev/null)" = true ]; then
            shaping_restore
        fi
        return
    fi
    if [ "$_IA_SHAPING_MODE" = off ] \
       && [ "$(shaping_config | jq -r '.enabled' 2>/dev/null)" != true ] \
       && [ ! -f "$SHAPING_TC_FILE" ]; then
        return 0
    fi
    cfg=$(_install_args_shaping_config) || return 1
    printf '%s\n' "$cfg" | shaping_apply
}

# Пакеты те же, что у интерактивной установки: без них не соберётся ни ссылка,
# ни конфиг движка.
_install_args_deps() {
    log_info "Проверка зависимостей..."
    local missing=()
    command -v curl &>/dev/null || missing+=("curl")
    command -v awk &>/dev/null || missing+=("awk")
    command -v openssl &>/dev/null || missing+=("openssl")
    command -v jq &>/dev/null || missing+=("jq")
    command -v nano &>/dev/null || command -v vim &>/dev/null || missing+=("nano")
    if [ -n "$_IA_SHAPING_MODE" ] && [ "$_IA_SHAPING_MODE" != off ]; then
        local os; os=$(detect_os)
        command -v ip >/dev/null && command -v tc >/dev/null || {
            [ "$os" = rhel ] && missing+=("iproute") || missing+=("iproute2"); }
        command -v flock >/dev/null || missing+=("util-linux")
    fi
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
}

# Секреты из аргументов сохраняем как есть — в этом весь смысл переезда:
# у клиентов ссылки не меняются.
# Метка из --secret «метка:ключ» / «ключ» или из --user «метка|ключ|…».
_ia_secret_label() {
    local _s="$1"
    if [[ "$_s" == *"|"* ]]; then echo "${_s%%|*}"; return 0; fi
    [ "${_s%:*}" = "$_s" ] && echo default || echo "${_s%:*}"
}

_install_args_secrets() {
    SECRETS_LABELS=(); SECRETS_KEYS=(); SECRETS_CREATED=(); SECRETS_ENABLED=()
    SECRETS_MAX_CONNS=(); SECRETS_MAX_IPS=(); SECRETS_QUOTA=(); SECRETS_EXPIRES=(); SECRETS_NOTES=()
    SECRETS_ADTAG=(); SECRETS_RATE=()

    local _s _label _key _owner _now; _now=$(date +%s)
    local _IMP_L _IMP_K _IMP_CR _IMP_EN _IMP_MC _IMP_MI _IMP_Q _IMP_EX _IMP_N _IMP_AT _IMP_RT
    if [ ${#_IA_SECRETS[@]} -eq 0 ]; then
        _IA_SECRETS=("default:$(generate_secret)")
        log_info "Секрет не задан — сгенерировали новый"
    fi
    for _s in "${_IA_SECRETS[@]}"; do
        if [[ "$_s" == *"|"* ]] && _secret_parse_line "$_s"; then
            if _owner=$(_secret_key_owner "$_IMP_K"); then
                log_warn "${_IMP_L}: ключ уже у '${_owner}' — пропущен"; continue
            fi
            SECRETS_LABELS+=("$_IMP_L"); SECRETS_KEYS+=("${_IMP_K,,}")
            SECRETS_CREATED+=("$_IMP_CR"); SECRETS_ENABLED+=("$_IMP_EN")
            SECRETS_MAX_CONNS+=("$_IMP_MC"); SECRETS_MAX_IPS+=("$_IMP_MI")
            SECRETS_QUOTA+=("$_IMP_Q"); SECRETS_EXPIRES+=("$_IMP_EX"); SECRETS_NOTES+=("$_IMP_N")
            SECRETS_ADTAG+=("$_IMP_AT"); SECRETS_RATE+=("$_IMP_RT")
            continue
        fi
        _key="${_s##*:}"; _label="${_s%:*}"
        [ "$_label" = "$_s" ] && _label="default"
        if _owner=$(_secret_key_owner "$_key"); then
            log_warn "${_label}: ключ уже у '${_owner}' — пропущен"; continue
        fi
        SECRETS_LABELS+=("$_label"); SECRETS_KEYS+=("${_key,,}")
        SECRETS_CREATED+=("$_now"); SECRETS_ENABLED+=("true")
        SECRETS_MAX_CONNS+=("0"); SECRETS_MAX_IPS+=("0")
        SECRETS_QUOTA+=("0"); SECRETS_EXPIRES+=("0"); SECRETS_NOTES+=("")
        SECRETS_ADTAG+=(""); SECRETS_RATE+=("")
    done
    log_success "Секретов перенесено: ${#SECRETS_LABELS[@]}"
}

_install_args_autostart() {
    command -v systemctl &>/dev/null && install_ip_history_timer
    install_availability_timer
    dc_install_watch || log_warn "Таймер перезапуска при падении DC не поставлен"
}

# Selfmask с готовыми параметрами: мастер опроса пропускается, всё остальное
# (nginx, сертификат, патч настроек) делается тем же кодом, что и вручную.
_install_args_nginx_limits() {
    [ -n "$_IA_NGX_CONN$_IA_NGX_FILES" ] || return 0
    NGINX_WORKER_CONNECTIONS="${_IA_NGX_CONN:-1024}"
    NGINX_WORKER_RLIMIT_NOFILE="${_IA_NGX_FILES:-65536}"
    if [ "$NGINX_WORKER_CONNECTIONS" -gt "$NGINX_WORKER_RLIMIT_NOFILE" ]; then
        NGINX_WORKER_RLIMIT_NOFILE="$NGINX_WORKER_CONNECTIONS"
    fi
}

_install_args_selfmask() {
    echo ""
    draw_header "SELFMASK"
    echo ""
    load_selfmask_settings 2>/dev/null || true
    SELFMASK_DOMAIN="${_IA_SELFMASK_DOMAIN,,}"
    SELFMASK_CERT_DIR="$_IA_SELFMASK_CERT_DIR"
    SELFMASK_CERT_MODE="${_IA_SELFMASK_CERT:-letsencrypt}"
    [ -n "$_IA_SELFMASK_TEMPLATE" ] && SELFMASK_SITE_SOURCE="$_IA_SELFMASK_TEMPLATE"
    [ -n "$_IA_SELFMASK_BACKEND_PORT" ] && SELFMASK_NGINX_BACKEND_PORT="$_IA_SELFMASK_BACKEND_PORT"
    if [ "$SELFMASK_CERT_MODE" = "letsencrypt" ]; then
        # Почта необязательна: без неё сертификат выпускается так же, просто
        # Let's Encrypt не пришлёт напоминание об истечении.
        SELFMASK_CERT_EMAIL="${_IA_SELFMASK_EMAIL}"
        # A-запись переезжает руками владельца домена, и до неё Let's Encrypt
        # не выпишет сертификат. Отказ здесь честнее сломанной установки.
        if ! _selfmask_check_dns "$SELFMASK_DOMAIN" >/dev/null 2>&1; then
            log_error "DNS ${SELFMASK_DOMAIN} пока смотрит не на этот сервер"
            log_info "Переведите A-запись и повторите: mtproxyl selfmask setup"
            log_info "Либо ставьте с --selfmask-cert selfsigned — там A-запись не нужна"
            return 1
        fi
    fi
    # При combined публичный вход появится только после запуска WEB и own_tls.
    if [ "$_IA_MTDD_OWN_TLS" = on ]; then
        selfmask_setup --defer-verify
    else
        selfmask_setup
    fi
}

_install_args_sites() {
    if [ "$_IA_MTDD_OWN_TLS" = off ] && [ "${MTDD_OWN_TLS:-false}" = true ]; then
        mtdd_own_tls_command off || return 1
    fi
    if [ -n "$_IA_SELFMASK_DOMAIN" ]; then
        if ! _install_args_selfmask; then
            if [ "$_IA_MTDD_OWN_TLS" = on ]; then
                log_error 'Не удалось настроить Selfmask для --mtdd-own-tls yes'
                return 1
            fi
            [ "$_IA_SELFMASK_CERT" != external ] || return 1
            log_warn "Selfmask не настроен — остальное установлено"
        fi
    fi

    if [ "$_IA_WEB" = "yes" ]; then
        _install_args_web || {
            log_error "Установка остановлена: WEB Proxy не поднялся"
            return 1
        }
    fi

    if [ "$_IA_MTDD_OWN_TLS" = on ]; then
        mtdd_own_tls_command on || { log_error 'Не удалось включить свой TLS mtdd для Selfmask'; return 1; }
        _selfmask_setup_finish || return 1
    fi
}

# WEB переиспользует Selfmask, если тот включён, либо поднимает сайт сам.
_install_args_web() {
    echo ""
    draw_header "WEB PROXY"
    echo ""
    WEB_LAYOUT="${_IA_WEB_LAYOUT:-shared}"
    if [ -z "$_IA_WEB_LAYOUT" ] && mtproto_is_enabled && [ "${PROXY_PORT:-443}" != 443 ]; then
        WEB_LAYOUT="split"
        log_info "MTProto: :${PROXY_PORT}, WEB: :443 — автоматически выбрана раскладка split"
    fi
    WEB_FRONTEND="${_IA_WEB_FRONTEND:-nginx}"
    [ -n "$_IA_WEB_DNS_CHECK" ] && WEB_DNS_CHECK="$_IA_WEB_DNS_CHECK"
    WEB_HAPROXY_CERT="${_IA_WEB_HAPROXY_CERT:-}"
    case "${_IA_WEB_DECOY:-}" in
        site) WEB_DECOY_MODE="static_directory" ;;
        mekodoom) WEB_DECOY_MODE="mekodoom" ;;
        upstream) WEB_DECOY_MODE="http_upstream" ;;
        empty) WEB_DECOY_MODE="empty" ;;
        *) [ -n "$_IA_SELFMASK_TEMPLATE" ] && WEB_DECOY_MODE="static_directory" || WEB_DECOY_MODE="empty" ;;
    esac
    WEB_DECOY_UPSTREAM="${_IA_WEB_DECOY_UPSTREAM:-}"
    [ -n "$_IA_WEB_DOMAIN" ]      && WEB_DOMAIN="$_IA_WEB_DOMAIN"
    [ -n "$_IA_WEB_HOSTS" ]       && WEB_HOSTS="$_IA_WEB_HOSTS"
    [ -n "$_IA_WEB_DECOY_RESOLVE" ] && WEB_DECOY_RESOLVE="$_IA_WEB_DECOY_RESOLVE"
    [ -n "$_IA_WEB_CARRIER" ]     && WEB_CARRIER="$_IA_WEB_CARRIER"
    [ -z "$_IA_MTDD_HTTP2" ] || WEB_MTDD_HTTP2="$_IA_MTDD_HTTP2"
    if [ -n "$_IA_MTDD_RTC" ]; then
        WEB_MTDD_RTC="$_IA_MTDD_RTC"
        case "$_IA_MTDD_RTC" in off|auto) ;; *) WEB_CARRIERS=websocket,https,webrtc ;; esac
    fi
    [ -n "$_IA_WEB_CARRIERS" ]    && WEB_CARRIERS="$_IA_WEB_CARRIERS"
    [ -n "$_IA_WEB_SECRET_MODE" ] && WEB_SECRET_MODE="$_IA_WEB_SECRET_MODE"
    [ -n "$_IA_WEB_PATH" ]        && WEB_BASE_PATH="$_IA_WEB_PATH"
    if [ -n "$_IA_WEB_PORT" ]; then
        # В shared совместного режима WEB делит публичный порт с MTProto.
        if web_is_only_mode || [ "$WEB_LAYOUT" = "split" ]; then
            WEB_PUBLIC_PORT="$_IA_WEB_PORT"
        else
            log_warn "--web-port осмыслен для WEB-only и --web-layout split, значение не применено"
        fi
    fi
    if [ "${SELFMASK_ENABLED:-false}" != "true" ]; then
        SELFMASK_CERT_MODE="${_IA_SELFMASK_CERT:-letsencrypt}"
        SELFMASK_CERT_EMAIL="${_IA_SELFMASK_EMAIL}"
        [ -n "$_IA_SELFMASK_TEMPLATE" ] && SELFMASK_SITE_SOURCE="$_IA_SELFMASK_TEMPLATE"
    fi
    local _old_direct="${MTDD_WEB_DIRECT:-false}"
    if [ -n "$_IA_MTDD_WEB_DIRECT" ]; then MTDD_WEB_DIRECT="$_IA_MTDD_WEB_DIRECT"; fi
    MTDD_WEB_DIRECT_PREVIOUS="$_old_direct" web_enable
}

# ── Реаниматор с mtdd аргументами ──────────────────────────────
# У mtdd собственные upstream, SNI-политика и порты API/метрик в
# MTProxyL — такие ключи отклоняем явно, а не пропускаем молча.
# Manager на mtdd: то, чего у mtdd нет, — ошибка, а не тихо пропущенный флаг.
_IA_MGR_MTDD_DENY_RE='^--(engine-url|engine-sha256|sni-policy|dc-restart|dc-restart-cooldown)$'

_ia_mtdd_version_validate() {
    local _v="${_IA_ENGINE_VERSION:-}"
    [ -n "$_v" ] || return 0
    case "$_v" in latest|main|dev) ;; *) _mtdd_valid_version "$_v" || { log_error "--engine-version: latest, main, dev или X.Y.Z"; return 1; } ;; esac
    [ -z "$_IA_MTDD_CHANNEL" ] || [ "${_IA_MTDD_CHANNEL#v}" = "${_v#v}" ] || { log_error "--engine-version и --mtdd-channel задают разные сборки"; return 1; }
}

_install_args_validate_mgr_mtdd() {
    if [ -n "$_IA_MTDD_OWN_TLS" ] && { [ "$_IA_MODE" != manager ] || [ "$_IA_ENGINE_KIND" != mtdd ]; }; then
        log_error '--mtdd-own-tls доступен только в Manager с --engine mtdd'
        return 1
    fi
    if [ "$_IA_ENGINE_KIND" != "mtdd" ]; then
        [ -z "$_IA_MTDD_WEB_DIRECT" ] || { log_error '--mtdd-web-direct требует --engine mtdd'; return 1; }
        # Реаниматор ставит mtdd с каналом без --engine — это его ключ.
        [ "$_IA_MODE" = reanimator ] || [ -z "$_IA_MTDD_CHANNEL" ] || { log_error "--mtdd-channel без --engine mtdd"; return 1; }
        return 0
    fi
    if [ "$_IA_MTDD_OWN_TLS" = on ]; then
        if [ -z "$_IA_SELFMASK_DOMAIN" ] || [ "$_IA_PROXY_MODE" = web ] || [[ "${_IA_MASK,,}" =~ ^(off|no|false)$ ]]; then
            log_error '--mtdd-own-tls yes требует --selfmask <домен> и MTProto с включённой маскировкой'
            return 1
        fi
        if [ -n "$_IA_SNI" ] && [ "${_IA_SNI,,}" != "${_IA_SELFMASK_DOMAIN,,}" ]; then
            log_error '--mtdd-own-tls yes требует одинаковые домены --sni и --selfmask'
            return 1
        fi
        if [ "$_IA_WEB" = yes ] && [ "${_IA_MTDD_WEB_DIRECT:-${MTDD_WEB_DIRECT:-false}}" != true ]; then
            log_error 'Для --mtdd-own-tls yes вместе с WEB укажите --mtdd-web-direct yes'
            return 1
        fi
        if [ "${PANEL_SELFMASK_ENABLED:-false}" = true ]; then
            log_error 'Для --mtdd-own-tls yes сначала отключите путь панели через Selfmask'
            return 1
        fi
    fi
    if [ "$_IA_MTDD_WEB_DIRECT" = true ]; then
        if [ "$_IA_WEB" != yes ] ||
           [ "${_IA_WEB_LAYOUT:-shared}" != shared ] || [ "${_IA_WEB_FRONTEND:-nginx}" != nginx ] ||
           [ "${_IA_PORT:-443}" != 443 ] || [ "${_IA_WEB_PORT:-443}" != 443 ] ||
           { [ "${_IA_PROXY_MODE:-}" != web ] && [[ "${_IA_MASK,,}" =~ ^(off|no|false)$ ]]; }; then
            log_error '--mtdd-web-direct yes требует WEB, управляемый frontend, shared, порт 443 и маскировку'
            return 1
        fi
    fi
    _ia_mtdd_version_validate || return 1
    local _ok=true _k _s _r _a _b _why
    [ -z "$_IA_ENGINE" ] || { log_error "--engine задан дважды: ${_IA_ENGINE} и mtdd"; _ok=false; }
    for _k in "${_IA_SEEN[@]}"; do
        [[ "$_k" =~ $_IA_MGR_MTDD_DENY_RE ]] && { log_error "${_k}: у mtdd этого нет"; _ok=false; }
    done
    # Тег необязателен: без него mtdd работает без спонсорского канала.
    local _tag="${_IA_AD_TAG:-${AD_TAG:-}}"
    if [ -n "$_tag" ] && { ! [[ "$_tag" =~ ^[0-9a-fA-F]{32}$ ]] || [ "$_tag" = "00000000000000000000000000000000" ]; }; then
        log_error "--ad-tag: 32 hex от @MTProxybot, не из одних нулей"; _ok=false
    fi
    _why=$(mtdd_mgr_unsupported_reason)
    [ -z "$_why" ] || { log_error "--engine mtdd: ${_why}"; _ok=false; }
    for _s in "${_IA_SECRETS[@]}"; do
        [[ "$_s" == *"|"* ]] || continue
        _r=$(cut -d'|' -f11 <<< "$_s")
        [ -n "$_r" ] || continue
        IFS=: read -r _a _b <<< "$_r"
        if { [[ "${_a:-0}" =~ ^[0-9]+$ ]] && [ "${_a:-0}" -gt 0 ] && [ "$_a" -lt 8192 ]; } \
            || { [[ "${_b:-0}" =~ ^[0-9]+$ ]] && [ "${_b:-0}" -gt 0 ] && [ "$_b" -lt 8192 ]; }; then
            log_error "--user $(cut -d'|' -f1 <<< "$_s"): mtdd принимает скорость от 8192 бит/с"; _ok=false
        fi
    done
    [ "$_ok" = true ]
}

# Бинарник mtdd из релизов ugDeDe/mtdd и имя его службы.
_install_args_engine_mtdd() {
    local _ch="${_IA_ENGINE_VERSION:-${_IA_MTDD_CHANNEL:-main}}"
    [ -n "$_ch" ] || _ch=$(cat "$MTDD_CHANNEL_FILE" 2>/dev/null)
    case "$_ch" in latest) _ch=main ;; main|dev) ;; *) _mtdd_valid_version "$_ch" || return 1; _ch="${_ch#v}" ;; esac
    ENGINE_KIND="mtdd"
    # Docker не ставится: носитель telemt на случай возврата — бинарник.
    ENGINE_BACKEND="binary"
    mtdd_mgr_names; local _old_svc="$MTDD_MGR_SERVICE"
    # Имя службы: как у telemt — случайное у новой установки, прежнее у старой.
    case "$_IA_SERVICE_NAME" in
        random)   [ -n "${MTDD_SERVICE_NAME:-}" ] || MTDD_SERVICE_NAME=$(binengine_random_name) ;;
        standard) MTDD_SERVICE_NAME="" ;;
        "")       [ -f "$SETTINGS_FILE" ] || MTDD_SERVICE_NAME=$(binengine_random_name) ;;
    esac
    mtdd_mgr_ctx
    # Поверх установки: то, чего у mtdd нет, осталось бы включённым молча.
    local _b; _b=$(PROXY_MODE=mtproto WEB_ENABLED=false AD_TAG="${_IA_AD_TAG:-${AD_TAG:-}}" mtdd_mgr_switch_blockers)
    if [ -n "$_b" ]; then
        log_error "Поставить mtdd поверх этой установки нельзя:"
        sed 's/^/    • /' <<< "$_b"
        return 1
    fi
    log_info "Движок: mtdd (${_ch}) из релизов ${MTDD_REPO}, служба ${MTDD_MGR_SERVICE}"
    local _check=""
    [ "$_IA_MTDD_OWN_TLS" = on ] && _check=--own-tls
    mtdd_mgr_fetch "$_ch" "$_check" || return 1
    mtdd_mgr_drop_old_service "$_old_svc"
}

_IA_MTDD_DENY_RE='^--(engine|engine-url|engine-sha256|service-name|sni-policy|dc-restart|dc-restart-cooldown|api-port|metrics-port)$'

_install_args_validate_mtdd() {
    _ia_mtdd_version_validate || return 1
    local _ok=true _k _s _l
    [ "$_IA_TARGET" = "mtdd" ] || { log_error "Реаниматор аргументами ставит только mtdd: добавьте --target mtdd"; return 1; }
    for _k in "${_IA_SEEN[@]}"; do
        [[ "$_k" =~ $_IA_MTDD_DENY_RE ]] && { log_error "${_k}: у mtdd этого нет"; _ok=false; }
    done
    case "${_IA_PROXY_MODE:-mtproto}" in
        mtproto) ;;
        *) log_error "--proxy-mode ${_IA_PROXY_MODE}: у mtdd только MTProto"; _ok=false ;;
    esac
    [ "$_IA_AD_TAG" = "00000000000000000000000000000000" ] && { log_error "--ad-tag: тег из одних нулей mtdd не примет"; _ok=false; }
    for _s in "${_IA_SECRETS[@]}"; do
        _l=$(_ia_secret_label "$_s")
        _mtdd_valid_label "$_l" || { log_error "Метка '${_l}': у mtdd только латиница, цифры, _ . -, до 64 символов"; _ok=false; }
        # Этим именем свежая установка заводит служебного пользователя и потом его удаляет.
        if [ "$_l" = "mtproxyl-init" ] && ! mtdd_unit_exists; then
            log_error "Метка 'mtproxyl-init' занята установкой — выберите другую"; _ok=false
        fi
    done
    if [ "${1:-}" != preview ] && ! mtdd_unit_exists; then
        [ "$(uname -m)" = "x86_64" ] || { log_error "Сборки mtdd есть только для Linux x86_64, здесь $(uname -m)"; _ok=false; }
        command -v systemctl &>/dev/null || { log_error "mtdd ставится службой systemd, а systemd здесь нет"; _ok=false; }
    fi
    _install_args_validate "${1:-}" || _ok=false
    [ "$_ok" = true ]
}

# Ключи из аргументов — во временный файл формата secrets.conf, его съест
# mtdd_users_import. Первый пропускается по требованию (_skip_first=true).
_ia_mtdd_users_file() {
    local _skip_first="$1" _f _i _note
    _f=$(mktemp "${TMPDIR:-/tmp}/mtproxyl-ia-users.XXXXXX") || return 1
    chmod 600 "$_f"
    for _i in "${!SECRETS_LABELS[@]}"; do
        [ "$_skip_first" = true ] && [ "$_i" -eq 0 ] && continue
        _note="${SECRETS_NOTES[$_i]:-}"; _note="${_note//|/ }"
        echo "${SECRETS_LABELS[$_i]}|${SECRETS_KEYS[$_i]}|${SECRETS_CREATED[$_i]}|${SECRETS_ENABLED[$_i]}|${SECRETS_MAX_CONNS[$_i]:-0}|${SECRETS_MAX_IPS[$_i]:-0}|${SECRETS_QUOTA[$_i]:-0}|${SECRETS_EXPIRES[$_i]:-0}|${_note}|${SECRETS_ADTAG[$_i]:-}|${SECRETS_RATE[$_i]:-}" >> "$_f"
    done
    echo "$_f"
}

run_installer_args_mtdd() {
    _install_args_validate_mtdd install || { echo ""; log_info "Справка: mtproxyl install --help"; return 1; }
    if [ -f "${INSTALL_DIR}/mtproxyl.sh" ] && [ -f "$SETTINGS_FILE" ] && [ "$_IA_FORCE" != "true" ]; then
        log_error "MTProxyL уже установлен — переустановка поверх только с --force"
        return 1
    fi
    # Менеджер держит свой telemt на том же порту: ставить mtdd рядом —
    # получить два прокси, один из которых не поднимется.
    if [ -f "$SETTINGS_FILE" ] && [ "${MTPROXYL_MODE:-manager}" = "manager" ] && _own_install_exists 2>/dev/null; then
        log_error "Здесь стоит MTProxyL в режиме менеджера со своим telemt — mtdd поверх него не ставится"
        log_info "Сначала удалите менеджер (mtproxyl uninstall), потом повторите команду"
        return 1
    fi
    if ! mtdd_unit_exists && ! is_port_available "${_IA_PORT:-443}" 2>/dev/null; then
        log_error "Порт ${_IA_PORT:-443} уже занят — mtdd на нём не поднимется"
        show_port_listener "${_IA_PORT:-443}" 2>/dev/null || true
        return 1
    fi

    MTPROXYL_NONINTERACTIVE="true"
    MTPROXYL_MODE="reanimator"
    TOOLS_ONLY="false"
    PROXY_MODE="mtproto"
    WEB_ENABLED="false"

    show_banner
    draw_header "УСТАНОВКА АРГУМЕНТАМИ"
    echo ""
    log_info "Режим: reanimator, цель mtdd, вопросов не будет"
    echo ""

    _install_args_deps || return 1
    if ! command -v python3 &>/dev/null || ! command -v sha256sum &>/dev/null; then
        log_info "Установка: python3"
        case "$(detect_os)" in
            debian) _wait_apt; apt-get install -y -qq python3 coreutils ;;
            rhel)   yum install -y -q python3 coreutils ;;
            alpine) apk add --no-cache python3 coreutils ;;
        esac
        command -v python3 &>/dev/null || { log_error "Без python3 MTProxyL с mtdd не работает"; return 1; }
    fi

    mkdir -p "$INSTALL_DIR" "$CONFIG_DIR" "$STATS_DIR" "$BACKUP_DIR"
    chmod 700 "$CONFIG_DIR" "$STATS_DIR" "$BACKUP_DIR"
    chmod "${_INSTALL_DIR_MODE:-711}" "$INSTALL_DIR"

    # Ключи заданы явно — переносим их; не заданы — остаётся пользователь,
    # которого заведёт установщик mtdd со своим случайным ключом.
    local _have_keys=false
    [ ${#_IA_SECRETS[@]} -gt 0 ] && _have_keys=true
    if [ "$_have_keys" = true ]; then _install_args_secrets; fi
    # Пользователь установщика получает случайный ключ. Когда ключи заданы,
    # он служебный: заводим всех с их ключами и только потом его удаляем.
    local _first="admin" _placeholder=""
    if [ "$_have_keys" = true ]; then
        _placeholder="mtproxyl-init"
        _first="$_placeholder"
    fi

    local _fresh=false
    if mtdd_unit_exists; then
        log_info "mtdd уже установлен — не переставляем: заводим пользователей и фиксы"
        local _k
        for _k in "${_IA_SEEN[@]}"; do
            case "$_k" in --port|--sni|--domain|--host|--ip|--ad-tag|--tag|--mtdd-channel|--engine-version)
                log_warn "${_k}: у стоящего mtdd не меняется (mtproxyl tune / engine update)" ;; esac
        done
        run_target_detection >/dev/null 2>&1 || true
        _target_is_mtdd || { log_error "Служба ${MTDD_UNIT} есть, но цель не определилась"; return 1; }
        save_detect_settings
    else
        _fresh=true
        local -a _inst=(--domain "${_IA_SNI:-autoscout24.ru}"
                        --port "${_IA_PORT:-443}" --user "$_first" --yes)
        [ -n "$_IA_AD_TAG" ] && _inst+=(--ad-tag "${_IA_AD_TAG,,}")
        [ -n "$_IA_HOST" ] && _inst+=(--public-host "$_IA_HOST")
        install_original_mtdd --yes --channel "${_IA_ENGINE_VERSION:-${_IA_MTDD_CHANNEL:-main}}" -- "${_inst[@]}" || return 1
    fi
    # Порт фиксов — тот, что слушает найденный mtdd, а не значение по умолчанию.
    PROXY_PORT="${DETECTED_PORT:-${_IA_PORT:-${PROXY_PORT:-443}}}"
    CUSTOM_IP="${_IA_HOST:-${DETECTED_IP:-}}"
    PROXY_DOMAIN="$(mtdd_cfg_get tls_domain 2>/dev/null)"
    PROXY_DOMAIN="${PROXY_DOMAIN:-${_IA_SNI:-autoscout24.ru}}"
    SERVER_IPS="$_IA_SERVER_IPS"
    PROXY_CPUS="$_IA_CPUS"; PROXY_MEMORY="$_IA_MEMORY"
    _install_args_nginx_limits
    save_settings
    save_detect_settings
    backup_target_config "install" "true" || true

    mtdd_wait_api 20 >/dev/null 2>&1 || log_warn "API mtdd пока не отвечает — $(mtdd_api_unavailable_reason)"
    if [ "$_have_keys" = true ]; then
        local _f _missing="" _l _have
        _f=$(_ia_mtdd_users_file false) && { mtdd_users_import "$_f" || true; rm -f "$_f"; }
        _have=$(_mtdd_py users-tsv --no-links 2>/dev/null | cut -d'|' -f1)
        for _l in "${SECRETS_LABELS[@]}"; do
            grep -qxF "$_l" <<< "$_have" || _missing+=" ${_l}"
        done
        if [ -n "$_missing" ]; then
            log_warn "Не заведены:${_missing} — повторите: mtproxyl secret import <файл>"
        fi
        if [ "$_fresh" = true ] && [ -n "$_placeholder" ]; then
            if [ -z "$_missing" ] && grep -qxF "$_placeholder" <<< "$_have"; then
                mtdd_user_remove "$_placeholder" >/dev/null 2>&1 \
                    || log_warn "Служебный пользователь ${_placeholder} не удалён: mtproxyl secret remove ${_placeholder}"
            elif [ -n "$_missing" ]; then
                log_warn "Служебный пользователь ${_placeholder} оставлен, пока заведены не все"
            fi
        fi
    fi
    if [ -n "$_IA_MASK" ]; then
        case "${_IA_MASK,,}" in
            off|no|false) mtdd_config_set masking=false && mtdd_restart >/dev/null 2>&1 || true ;;
            *) mtdd_config_set masking=true && mtdd_restart >/dev/null 2>&1 || true ;;
        esac
    fi
    _install_args_apply_mtdd_options || return 1
    if [ "$_IA_WEB" = yes ]; then
        _install_args_web || return 1
    fi
    { [ -n "$_IA_CPUS" ] || [ -n "$_IA_MEMORY" ]; } && mtdd_apply_limits

    ln -sf "${INSTALL_DIR}/mtproxyl.sh" /usr/local/bin/mtproxyl
    _install_args_apply_zapret2_settings
    run_fix_arsenal_wizard
    mtdd_net_install_wizard "$_IA_MTDD_NET_OPT" || return 1
    command -v systemctl &>/dev/null && install_ip_history_timer
    install_availability_timer

    if [ -n "$_IA_SELFMASK_DOMAIN" ]; then
        if ! _install_args_selfmask; then
            [ "$_IA_SELFMASK_CERT" != external ] || return 1
            log_warn "Selfmask не настроен — остальное установлено"
        fi
    fi
    if [ "$_IA_GEOIP" = "yes" ]; then
        echo ""
        geoip_install || log_warn "База GeoIP не установлена — поставьте позже: меню «Дополнения»"
    fi
    if [ "$_IA_API" = "yes" ]; then
        echo ""
        draw_header "API УПРАВЛЕНИЯ"
        [ -n "$_IA_API_LISTEN" ] && API_LISTEN="$_IA_API_LISTEN"
        [ -n "$_IA_API_ALLOW" ] && API_ALLOW="${_IA_API_ALLOW// /}"
        [ -n "$_IA_API_TLS" ] && API_TLS="$_IA_API_TLS"
        api_enable || log_warn "API не включён — включите позже: mtproxyl api on"
    fi
    [ -n "${_IA_BLOCK_ACTION}" ] && IPBLOCK_ACTION="${_IA_BLOCK_ACTION}"
    if [ -n "${_IA_BLOCK_FILE}" ] || [ -n "${_IA_BLOCK_LIST}" ]; then
        local _bl_tmp; _bl_tmp=$(_mktemp "${INSTALL_DIR}" 2>/dev/null || mktemp)
        [ -n "${_IA_BLOCK_FILE}" ] && { cat "${_IA_BLOCK_FILE}" >> "$_bl_tmp" 2>/dev/null || log_warn "Файл со списком блокировок не читается: ${_IA_BLOCK_FILE}"; }
        [ -n "${_IA_BLOCK_LIST}" ] && printf '%s\n' "${_IA_BLOCK_LIST//,/$'\n'}" >> "$_bl_tmp"
        IPBLOCK_ENABLED="true"
        if ipblock_import "$_bl_tmp" replace; then ipblock_install_unit; else IPBLOCK_ENABLED="false"; fi
        save_settings
        rm -f "$_bl_tmp"
    fi
    local _shaping_failed=false
    if ! _install_args_shaping; then
        log_warn 'Шейпинг не применён; проверьте mtproxyl shaping status --json'
        _shaping_failed=true
    fi
    if [ -n "$_IA_TGBOT_TOKEN" ]; then
        echo ""
        draw_header "TELEGRAM-БОТ"
        tgbot_install --token "$_IA_TGBOT_TOKEN" --admin "$_IA_TGBOT_ADMIN" \
            || log_warn "Telegram-бот не установлен — повторите: mtproxyl tgbot install"
    fi

    echo ""
    echo -e "  ${BRIGHT_GREEN}${BOLD}УСТАНОВКА ЗАВЕРШЕНА${NC}"
    echo ""
    echo -e "  ${BOLD}Режим:${NC}  Reanimator, цель mtdd ($(mtdd_build_label 2>/dev/null || echo mtdd))"
    echo -e "  ${BOLD}Порт:${NC}   ${PROXY_PORT}, SNI ${PROXY_DOMAIN}"
    echo ""
    mtdd_users_list 2>/dev/null || true
    [ "$_shaping_failed" = false ]
}
