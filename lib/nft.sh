#!/bin/bash
# MTProxyL — NFT SYN limiter + Zapret2 + iOS фиксы + Smart режим + доп. правила

NFT_CONF="${INSTALL_DIR}/nft-rules.conf"
NFT_SCRIPT_FILE="/usr/local/sbin/mtproxyl-syn-limit.sh"
NFT_SYSTEMD_UNIT="mtproxyl-syn-limit.service"
IOS_SYSCTL_FILE="/etc/sysctl.d/99-mtproxyl-keepalive.conf"
IOS2_NFT_TABLE="mtproxyl_ios2"

# Reanimator: watcher IP Docker-bridge цели (только DETECT_BRIDGE_STRATEGY=precise)
BRIDGE_WATCH_SCRIPT="/usr/local/sbin/mtproxyl-bridge-watch.sh"
BRIDGE_WATCH_UNIT="mtproxyl-bridge-watch.service"
BRIDGE_WATCH_INTERVAL="5"

# ── Значения по умолчанию ─────────────────────────────────────
NFT_ENABLED="false"
NFT_MODE="classic"
NFT_RATE="1/second"
NFT_BURST="1"
NFT_METER_TIMEOUT="60s"
NFT_TABLE="mtproxyl_limit"
NFT_SERVER_IP=""
NFT_OTHER_ACTION="icmp-host-unreachable"

# Базовая сетевая оптимизация
MEKO_OPT_FILE="/etc/sysctl.d/99-mtproxyl-meko-opt.conf"
MEKO_OPT_APPLIED="false"
MEKO_ORIG_KEEPALIVE_TIME=""
MEKO_ORIG_KEEPALIVE_INTVL=""
MEKO_ORIG_KEEPALIVE_PROBES=""
MEKO_ORIG_SOMAXCONN=""
MEKO_ORIG_TCP_MAX_SYN_BACKLOG=""
MEKO_ORIG_NETDEV_MAX_BACKLOG=""
MEKO_ORIG_TCP_FASTOPEN=""
MEKO_ORIG_FILE_MAX=""
MEKO_ORIG_DEFAULT_QDISC=""
MEKO_ORIG_TCP_CONGESTION=""

# Smart режим (By-MEKO)
NFT_REJECT_MODE="reset"
NFT_IOS_RATE="15/second"
NFT_IOS_BURST="30"
NFT_OTHER_RATE="54/minute"
NFT_OTHER_BURST="1"
NFT_IOS_LIMIT_ENABLED="false"
NFT_OTHER_LIMIT_ENABLED="true"
NFT_IOS_DETECT="fingerprint"

# Smart Limiter December 2026 (чистый nftables, 6-set state machine)
NFT_DEC2026_DEFAULT_ACTION="icmp-host-unreachable"
NFT_DEC2026_DEFAULT_BURST="3"
NFT_DEC2026_DEFAULT_BURST_WINDOW_MS="7100"
NFT_DEC2026_DEFAULT_WINDOW_MS="6100"
NFT_DEC2026_DEFAULT_IDLE_RESET_MID_MS="32000"
NFT_DEC2026_DEFAULT_BURST_MID="2"
NFT_DEC2026_DEFAULT_IDLE_RESET_MS="66000"
NFT_DEC2026_DEFAULT_IOS_MODE="bypass_mss"
NFT_DEC2026_DEFAULT_IOS_MSS="92"
NFT_DEC2026_DEFAULT_IOS_DETECT="fingerprint"

NFT_DEC2026_ACTION="$NFT_DEC2026_DEFAULT_ACTION"
NFT_DEC2026_BURST="$NFT_DEC2026_DEFAULT_BURST"
NFT_DEC2026_BURST_WINDOW_MS="$NFT_DEC2026_DEFAULT_BURST_WINDOW_MS"
NFT_DEC2026_WINDOW_MS="$NFT_DEC2026_DEFAULT_WINDOW_MS"
NFT_DEC2026_IDLE_RESET_MID_MS="$NFT_DEC2026_DEFAULT_IDLE_RESET_MID_MS"
NFT_DEC2026_BURST_MID="$NFT_DEC2026_DEFAULT_BURST_MID"
NFT_DEC2026_IDLE_RESET_MS="$NFT_DEC2026_DEFAULT_IDLE_RESET_MS"
NFT_DEC2026_IOS_MODE="$NFT_DEC2026_DEFAULT_IOS_MODE"
NFT_DEC2026_IOS_MSS="$NFT_DEC2026_DEFAULT_IOS_MSS"
NFT_DEC2026_IOS_DETECT="$NFT_DEC2026_DEFAULT_IOS_DETECT"

# iOS Fix v1
IOS_FIX_ENABLED="false"
IOS_KA_TIME="60"
IOS_KA_INTVL="15"
IOS_KA_PROBES="3"
IOS_ORIG_TIME=""
IOS_ORIG_INTVL=""
IOS_ORIG_PROBES=""

# iOS Fix v2
IOS2_FIX_ENABLED="false"
IOS2_EXTERNAL_PORT="4443"
IOS2_TARGET_PORT=""
IOS2_MSS="92"

# ── Zapret2 MTProto fix ───────────────────────────────────────
ZAPRET2_DIR="/opt/mtproxyl-zapret2"
ZAPRET2_ETC_DIR="/etc/mtproxyl-zapret2"
ZAPRET2_BIN="${ZAPRET2_DIR}/bin/nfqws2"
ZAPRET2_LUA_DIR="${ZAPRET2_DIR}/lua"
ZAPRET2_CONF="${ZAPRET2_ETC_DIR}/mtproto.conf"
ZAPRET2_LUA="${ZAPRET2_LUA_DIR}/mtproto.lua"
ZAPRET2_SERVICE="mtproxyl-zapret2.service"
ZAPRET2_START_SCRIPT="/usr/local/sbin/mtproxyl-zapret2-start.sh"
ZAPRET2_NFT_TABLE="MTProtoL"
ZAPRET2_RELEASE="v1.0.7"
ZAPRET2_RELEASE_SHA256="547a5dce3f4820721a425680ea3f7f3971b7e9c772b8c795dd2d623148da0928"
ZAPRET2_CACHE_DIR="${ZAPRET2_DIR}/cache"

zapret2_bundle_cache_file() {
    printf '%s/zapret2-%s.tar.gz\n' "$ZAPRET2_CACHE_DIR" "${1:-$ZAPRET2_RELEASE}"
}

zapret2_bundle_verified() {
    printf '%s  %s\n' "$ZAPRET2_RELEASE_SHA256" "$1" | sha256sum --check --status
}

zapret2_bundle_cached() {
    local _f; _f=$(zapret2_bundle_cache_file)
    [ -s "$_f" ] && zapret2_bundle_verified "$_f"
}

# Мимо очереди пропускаем только пакеты с данными. Если мимо пройдёт FIN,
# nfqws2 не увидит закрытия и будет считать соединение живым — а за NAT порт
# переиспользуется сразу, и новый SYN попадёт на устаревшее состояние.
ZAPRET2_BYPASS_MATCH="tcp flags & (fin | syn | rst | ack) == ack"

# У ядра на том же месте остаётся сокет в TIME_WAIT: на SYN со свежезакрытого
# кортежа оно отвечает ACK вместо нового соединения. Дефолт 2 — только
# loopback, нам нужен 1.
ZAPRET2_SYSCTL_FILE="/etc/sysctl.d/99-mtproxyl-zapret2.conf"
ZAPRET2_TW_REUSE_VALUE="1"
ZAPRET2_ORIG_TW_REUSE=""

# Оптимизация TCP-буфера под дробление ClientHello.
# При 16 МБ wscale выходит 9, гранулярность окна 512 байт, и win ACK = 2 даёт
# 1024 байта — меньше порога в 1400. На буфере крупнее дробление невозможно
# ни при каком win ACK.
ZAPRET2_WSCALE_OPT_FILE="/etc/sysctl.d/99-mtproxyl-wscale.conf"
ZAPRET2_WSCALE_OPT_BUF="16777216"
ZAPRET2_WSCALE_OPT_MEM="4096 131072 16777216"
# Значения по умолчанию держим одним набором: их же показывает и
# восстанавливает пункт «Сброс к дефолту», иначе сброс уводил настройки
# к значениям, которых нет ни у одной свежей установки.
ZAPRET2_DEFAULT_FWMARK="0x40000000"
ZAPRET2_DEFAULT_QNUM="200"
ZAPRET2_DEFAULT_OUT_RANGE="a"
ZAPRET2_DEFAULT_IN_RANGE="a"
ZAPRET2_DEFAULT_SPLIT_LEN="400"
ZAPRET2_DEFAULT_WIN_SYNACK="1400"
ZAPRET2_DEFAULT_WIN_ACK="10"
ZAPRET2_DEFAULT_V2_WIN="768"
ZAPRET2_DEFAULT_V2_LEN="256"
ZAPRET2_DEFAULT_V2_RELEASE="1400"
ZAPRET2_DEFAULT_IOS="exclude"
ZAPRET2_DEFAULT_IOS_MSS="92"
# Профиль для новой установки; v4 включается вручную.
ZAPRET2_DEFAULT_PROFILE="v3"
ZAPRET2_DEFAULT_V3_HOLD="500"
ZAPRET2_DEFAULT_V3_TOTAL="55296"
ZAPRET2_DEFAULT_V3_CHOP="92"
ZAPRET2_V3_RULES_REV=5
ZAPRET2_DEFAULT_V3_QUEUE_BYTES=12288
ZAPRET2_V4_PREV_PROFILE=v3
ZAPRET2_V4_IOS=split
ZAPRET2_V4_IOS_MSS=92
ZAPRET2_V4_RULES_REV=2
ZAPRET2_V4_SCHEMA_REV=2
ZAPRET2_DEFAULT_V4_WIN=500
ZAPRET2_DEFAULT_V4_ACK_WIN=512
ZAPRET2_DEFAULT_V4_SPLIT=92
ZAPRET2_DEFAULT_V4_RELEASE=8192
ZAPRET2_DEFAULT_V4_TOTAL_MIN=52224
ZAPRET2_DEFAULT_V4_TOTAL_MAX=57344
ZAPRET2_DEFAULT_V4_IN_BYTES=15360
ZAPRET2_DEFAULT_V4_OUT_BYTES=15360
ZAPRET2_V5_PREV_PROFILE=v3
ZAPRET2_V5_IOS=split
ZAPRET2_V5_IOS_MSS=92
ZAPRET2_V5_RULES_REV=1
ZAPRET2_DEFAULT_V5_BURST="3"
ZAPRET2_DEFAULT_V5_BURST_WINDOW="7100"
ZAPRET2_DEFAULT_V5_WINDOW="6100"
ZAPRET2_DEFAULT_V5_IDLE_RESET_MID="32000"
ZAPRET2_DEFAULT_V5_BURST_MID="2"
ZAPRET2_DEFAULT_V5_IDLE_RESET="66000"
ZAPRET2_DEFAULT_V5_SH_CHOP="92"
ZAPRET2_DEFAULT_V5_SH_LIMIT="8192"
ZAPRET2_DEFAULT_V5_OTHER_FRAGMENT="off"
ZAPRET2_DEFAULT_V5_IN_BYTES="15360"
ZAPRET2_DEFAULT_V5_OUT_BYTES="15360"
ZAPRET2_DEFAULT_PREV_PROFILE="v2"
# nobody:nogroup — под них nfqws2 сбрасывает привилегии. Без явного --uid он
# берёт своё значение по умолчанию и в LXC падает на setgroups.
ZAPRET2_DEFAULT_UID="65534"
ZAPRET2_DEFAULT_GID="65534"

ZAPRET2_FWMARK="$ZAPRET2_DEFAULT_FWMARK"
ZAPRET2_QNUM="$ZAPRET2_DEFAULT_QNUM"
ZAPRET2_OUT_RANGE="$ZAPRET2_DEFAULT_OUT_RANGE"
ZAPRET2_IN_RANGE="$ZAPRET2_DEFAULT_IN_RANGE"
ZAPRET2_SPLIT_LEN="$ZAPRET2_DEFAULT_SPLIT_LEN"
ZAPRET2_DEBUG="false"
ZAPRET2_DEBUG_LOG="/var/log/mtproxyl-nfqws2.log"
ZAPRET2_WIN_SYNACK="$ZAPRET2_DEFAULT_WIN_SYNACK"
ZAPRET2_WIN_ACK="$ZAPRET2_DEFAULT_WIN_ACK"
ZAPRET2_PROFILE="$ZAPRET2_DEFAULT_PROFILE"
ZAPRET2_V2_WIN="$ZAPRET2_DEFAULT_V2_WIN"
ZAPRET2_V2_LEN="$ZAPRET2_DEFAULT_V2_LEN"
ZAPRET2_V2_RELEASE="$ZAPRET2_DEFAULT_V2_RELEASE"
ZAPRET2_IOS="$ZAPRET2_DEFAULT_IOS"
ZAPRET2_IOS_MSS="$ZAPRET2_DEFAULT_IOS_MSS"
ZAPRET2_V3_HOLD="$ZAPRET2_DEFAULT_V3_HOLD"
ZAPRET2_V3_TOTAL="$ZAPRET2_DEFAULT_V3_TOTAL"
ZAPRET2_V3_CHOP="$ZAPRET2_DEFAULT_V3_CHOP"
ZAPRET2_V3_OTHER_FRAGMENT=on
ZAPRET2_V3_IN_BYTES="$ZAPRET2_DEFAULT_V3_QUEUE_BYTES"
ZAPRET2_V3_OUT_BYTES="$ZAPRET2_DEFAULT_V3_QUEUE_BYTES"
ZAPRET2_V4_WIN="$ZAPRET2_DEFAULT_V4_WIN"
ZAPRET2_V4_ACK_WIN="$ZAPRET2_DEFAULT_V4_ACK_WIN"
ZAPRET2_V4_SPLIT="$ZAPRET2_DEFAULT_V4_SPLIT"
ZAPRET2_V4_RELEASE="$ZAPRET2_DEFAULT_V4_RELEASE"
ZAPRET2_V4_TOTAL_MIN="$ZAPRET2_DEFAULT_V4_TOTAL_MIN"
ZAPRET2_V4_TOTAL_MAX="$ZAPRET2_DEFAULT_V4_TOTAL_MAX"
ZAPRET2_V4_IN_BYTES="$ZAPRET2_DEFAULT_V4_IN_BYTES"
ZAPRET2_V4_OUT_BYTES="$ZAPRET2_DEFAULT_V4_OUT_BYTES"
ZAPRET2_V5_BURST="$ZAPRET2_DEFAULT_V5_BURST"
ZAPRET2_V5_BURST_WINDOW="$ZAPRET2_DEFAULT_V5_BURST_WINDOW"
ZAPRET2_V5_WINDOW="$ZAPRET2_DEFAULT_V5_WINDOW"
ZAPRET2_V5_IDLE_RESET_MID="$ZAPRET2_DEFAULT_V5_IDLE_RESET_MID"
ZAPRET2_V5_BURST_MID="$ZAPRET2_DEFAULT_V5_BURST_MID"
ZAPRET2_V5_IDLE_RESET="$ZAPRET2_DEFAULT_V5_IDLE_RESET"
ZAPRET2_V5_SH_CHOP="$ZAPRET2_DEFAULT_V5_SH_CHOP"
ZAPRET2_V5_SH_LIMIT="$ZAPRET2_DEFAULT_V5_SH_LIMIT"
ZAPRET2_V5_OTHER_FRAGMENT="$ZAPRET2_DEFAULT_V5_OTHER_FRAGMENT"
ZAPRET2_V5_IN_BYTES="$ZAPRET2_DEFAULT_V5_IN_BYTES"
ZAPRET2_V5_OUT_BYTES="$ZAPRET2_DEFAULT_V5_OUT_BYTES"
ZAPRET2_PREV_PROFILE="$ZAPRET2_DEFAULT_PREV_PROFILE"
ZAPRET2_UID="$ZAPRET2_DEFAULT_UID"
ZAPRET2_GID="$ZAPRET2_DEFAULT_GID"
# Доп. порты/диапазоны для --filter-tcp, через запятую (напр. "8443,9000-9100").
# Порт прокси добавляется автоматически и здесь не нужен.
ZAPRET2_EXTRA_PORTS=""
# Основной порт. Пусто — берём порт прокси из конфига, как и раньше; задан —
# правила и фильтр nfqws2 идут по нему. Нужно там, где прокси слушает один
# порт, а до клиентов доходит другой (проброс, балансировщик, свой DNAT).
ZAPRET2_PORT=""
# Сузить правила до конкретного адреса сервера: без этого очередь ловит весь
# трафик на этом порту, включая чужой транзитный. По умолчанию выключено —
# правила для всех IP сервера; адрес задаётся в настройках zapret2.
ZAPRET2_FILTER_IP_ENABLED="false"
ZAPRET2_FILTER_IP=""
# Интерфейсы, чей трафик проходит мимо очереди: список через пробел, можно с
# «*». Туннели (AmneziaWG, WireGuard, OpenVPN) несут чужой HTTPS, и десинк по
# порту 443 ломает его вместе с нашим. Пусто — не исключаем ничего.
ZAPRET2_EXCLUDE_IFACES=""
ZAPRET2_DEFAULT_EXCLUDE_IFACES="awg* wg* tun*"
# Куда вешать правила очереди: auto — решаем сами (Docker bridge → forward,
# иначе pre/postrouting хоста), host и forward — выбор вручную. Ручной нужен
# там, где цель живёт в контейнере, а мы этого не увидели: чужой клиент
# прокси, свой compose, любая сборка мимо нашего определения.
ZAPRET2_HOOK="auto"
# Сколько экземпляров nfqws2: каждый однопоточный и занимает одно ядро.
# auto — по числу ядер (не больше 8), очереди QNUM..QNUM+N-1; ядро делит
# пакеты по хэшу адресов, оба направления соединения попадают в один.
ZAPRET2_INSTANCES="auto"
# Сколько пакетов соединения (в обе стороны) идёт в очередь. Стратегии нужны
# только первые: рукопожатие, начало данных клиента. Соединение, которое так
# и не отпустили (клиент прислал меньше 1400 байт — сканер, зонд, зависший
# клиент), иначе гнало бы в nfqws2 все свои пакеты. FIN/SYN/RST идут в
# очередь всегда — по ним nfqws2 закрывает свои записи. 0 — без потолка.
ZAPRET2_QUEUE_LIMIT="64"
ZAPRET2_APPLIED="false"
ZAPRET2_SERVICE_ENABLED="false"

# Доп. правила
declare -A NFT_EXTRA_PORT
declare -A NFT_EXTRA_IP
declare -A NFT_EXTRA_RATE
declare -A NFT_EXTRA_BURST
NFT_EXTRA_COUNT=0

# ── Сохранение / загрузка настроек ────────────────────────────
save_nft_settings() {
    mkdir -p "$INSTALL_DIR"
    # Пишем во временный файл рядом с целевым и подменяем одним mv: панель
    # опрашивает 'nft status --json' параллельно и не должна прочитать файл,
    # записанный наполовину.
    local _tmp
    _tmp=$(_mktemp "$INSTALL_DIR") || { log_error "Не удалось создать временный файл"; return 1; }
    cat > "$_tmp" << EOF
# MTProxyL NFT — настройки
NFT_ENABLED='${NFT_ENABLED}'
NFT_MODE='${NFT_MODE}'
NFT_RATE='${NFT_RATE}'
NFT_BURST='${NFT_BURST}'
NFT_METER_TIMEOUT='${NFT_METER_TIMEOUT}'
NFT_TABLE='${NFT_TABLE}'
NFT_SERVER_IP='${NFT_SERVER_IP}'
NFT_REJECT_MODE='${NFT_REJECT_MODE}'
NFT_IOS_RATE='${NFT_IOS_RATE}'
NFT_IOS_BURST='${NFT_IOS_BURST}'
NFT_OTHER_RATE='${NFT_OTHER_RATE}'
NFT_OTHER_BURST='${NFT_OTHER_BURST}'
NFT_IOS_LIMIT_ENABLED='${NFT_IOS_LIMIT_ENABLED}'
NFT_OTHER_LIMIT_ENABLED='${NFT_OTHER_LIMIT_ENABLED}'
NFT_IOS_DETECT='${NFT_IOS_DETECT}'
NFT_DEC2026_ACTION='${NFT_DEC2026_ACTION}'
NFT_DEC2026_BURST='${NFT_DEC2026_BURST}'
NFT_DEC2026_BURST_WINDOW_MS='${NFT_DEC2026_BURST_WINDOW_MS}'
NFT_DEC2026_WINDOW_MS='${NFT_DEC2026_WINDOW_MS}'
NFT_DEC2026_IDLE_RESET_MID_MS='${NFT_DEC2026_IDLE_RESET_MID_MS}'
NFT_DEC2026_BURST_MID='${NFT_DEC2026_BURST_MID}'
NFT_DEC2026_IDLE_RESET_MS='${NFT_DEC2026_IDLE_RESET_MS}'
NFT_DEC2026_IOS_MODE='${NFT_DEC2026_IOS_MODE}'
NFT_DEC2026_IOS_MSS='${NFT_DEC2026_IOS_MSS}'
NFT_DEC2026_IOS_DETECT='${NFT_DEC2026_IOS_DETECT}'
IOS_FIX_ENABLED='${IOS_FIX_ENABLED}'
IOS_KA_TIME='${IOS_KA_TIME}'
IOS_KA_INTVL='${IOS_KA_INTVL}'
IOS_KA_PROBES='${IOS_KA_PROBES}'
IOS_ORIG_TIME='${IOS_ORIG_TIME}'
IOS_ORIG_INTVL='${IOS_ORIG_INTVL}'
IOS_ORIG_PROBES='${IOS_ORIG_PROBES}'
IOS2_FIX_ENABLED='${IOS2_FIX_ENABLED}'
IOS2_EXTERNAL_PORT='${IOS2_EXTERNAL_PORT}'
IOS2_TARGET_PORT='${IOS2_TARGET_PORT}'
IOS2_MSS='${IOS2_MSS}'
NFT_OTHER_ACTION='${NFT_OTHER_ACTION}'
MEKO_OPT_APPLIED='${MEKO_OPT_APPLIED}'
MEKO_ORIG_KEEPALIVE_TIME='${MEKO_ORIG_KEEPALIVE_TIME}'
MEKO_ORIG_KEEPALIVE_INTVL='${MEKO_ORIG_KEEPALIVE_INTVL}'
MEKO_ORIG_KEEPALIVE_PROBES='${MEKO_ORIG_KEEPALIVE_PROBES}'
MEKO_ORIG_SOMAXCONN='${MEKO_ORIG_SOMAXCONN}'
MEKO_ORIG_TCP_MAX_SYN_BACKLOG='${MEKO_ORIG_TCP_MAX_SYN_BACKLOG}'
MEKO_ORIG_NETDEV_MAX_BACKLOG='${MEKO_ORIG_NETDEV_MAX_BACKLOG}'
MEKO_ORIG_TCP_FASTOPEN='${MEKO_ORIG_TCP_FASTOPEN}'
MEKO_ORIG_FILE_MAX='${MEKO_ORIG_FILE_MAX}'
MEKO_ORIG_DEFAULT_QDISC='${MEKO_ORIG_DEFAULT_QDISC}'
MEKO_ORIG_TCP_CONGESTION='${MEKO_ORIG_TCP_CONGESTION}'
NFT_EXTRA_COUNT='${NFT_EXTRA_COUNT}'
ZAPRET2_APPLIED='${ZAPRET2_APPLIED}'
ZAPRET2_SERVICE_ENABLED='${ZAPRET2_SERVICE_ENABLED}'
ZAPRET2_OUT_RANGE='${ZAPRET2_OUT_RANGE}'
ZAPRET2_IN_RANGE='${ZAPRET2_IN_RANGE}'
ZAPRET2_SPLIT_LEN='${ZAPRET2_SPLIT_LEN}'
ZAPRET2_WIN_SYNACK='${ZAPRET2_WIN_SYNACK}'
ZAPRET2_WIN_ACK='${ZAPRET2_WIN_ACK}'
ZAPRET2_PROFILE='${ZAPRET2_PROFILE}'
ZAPRET2_V4_PREV_PROFILE='${ZAPRET2_V4_PREV_PROFILE}'
ZAPRET2_V4_IOS='${ZAPRET2_V4_IOS}'
ZAPRET2_V4_IOS_MSS='${ZAPRET2_V4_IOS_MSS}'
ZAPRET2_V2_WIN='${ZAPRET2_V2_WIN}'
ZAPRET2_V2_LEN='${ZAPRET2_V2_LEN}'
ZAPRET2_V2_RELEASE='${ZAPRET2_V2_RELEASE}'
ZAPRET2_IOS='${ZAPRET2_IOS}'
ZAPRET2_IOS_MSS='${ZAPRET2_IOS_MSS}'
ZAPRET2_V3_HOLD='${ZAPRET2_V3_HOLD}'
ZAPRET2_V3_TOTAL='${ZAPRET2_V3_TOTAL}'
ZAPRET2_V3_CHOP='${ZAPRET2_V3_CHOP}'
ZAPRET2_V3_OTHER_FRAGMENT='${ZAPRET2_V3_OTHER_FRAGMENT}'
ZAPRET2_V3_IN_BYTES='${ZAPRET2_V3_IN_BYTES}'
ZAPRET2_V3_OUT_BYTES='${ZAPRET2_V3_OUT_BYTES}'
ZAPRET2_V4_SCHEMA_REV='${ZAPRET2_V4_SCHEMA_REV}'
ZAPRET2_V4_WIN='${ZAPRET2_V4_WIN}'
ZAPRET2_V4_ACK_WIN='$((ZAPRET2_V4_ACK_WIN / 128 > 0 ? ZAPRET2_V4_ACK_WIN / 128 : 1))'
ZAPRET2_V4_ACK_BYTES='${ZAPRET2_V4_ACK_WIN}'
ZAPRET2_V4_SPLIT='${ZAPRET2_V4_SPLIT}'
ZAPRET2_V4_RELEASE='${ZAPRET2_V4_RELEASE}'
ZAPRET2_V4_TOTAL_MIN='${ZAPRET2_V4_TOTAL_MIN}'
ZAPRET2_V4_TOTAL_MAX='${ZAPRET2_V4_TOTAL_MAX}'
ZAPRET2_V4_IN_BYTES='${ZAPRET2_V4_IN_BYTES}'
ZAPRET2_V4_OUT_BYTES='${ZAPRET2_V4_OUT_BYTES}'
ZAPRET2_V5_PREV_PROFILE='${ZAPRET2_V5_PREV_PROFILE}'
ZAPRET2_V5_IOS='${ZAPRET2_V5_IOS}'
ZAPRET2_V5_IOS_MSS='${ZAPRET2_V5_IOS_MSS}'
ZAPRET2_V5_BURST='${ZAPRET2_V5_BURST}'
ZAPRET2_V5_BURST_WINDOW='${ZAPRET2_V5_BURST_WINDOW}'
ZAPRET2_V5_WINDOW='${ZAPRET2_V5_WINDOW}'
ZAPRET2_V5_IDLE_RESET_MID='${ZAPRET2_V5_IDLE_RESET_MID}'
ZAPRET2_V5_BURST_MID='${ZAPRET2_V5_BURST_MID}'
ZAPRET2_V5_IDLE_RESET='${ZAPRET2_V5_IDLE_RESET}'
ZAPRET2_V5_SH_CHOP='${ZAPRET2_V5_SH_CHOP}'
ZAPRET2_V5_SH_LIMIT='${ZAPRET2_V5_SH_LIMIT}'
ZAPRET2_V5_OTHER_FRAGMENT='${ZAPRET2_V5_OTHER_FRAGMENT}'
ZAPRET2_V5_IN_BYTES='${ZAPRET2_V5_IN_BYTES}'
ZAPRET2_V5_OUT_BYTES='${ZAPRET2_V5_OUT_BYTES}'
ZAPRET2_PREV_PROFILE='${ZAPRET2_PREV_PROFILE}'
ZAPRET2_EXTRA_PORTS='${ZAPRET2_EXTRA_PORTS}'
ZAPRET2_PORT='${ZAPRET2_PORT}'
ZAPRET2_FILTER_IP_ENABLED='${ZAPRET2_FILTER_IP_ENABLED}'
ZAPRET2_FILTER_IP='${ZAPRET2_FILTER_IP}'
ZAPRET2_EXCLUDE_IFACES='${ZAPRET2_EXCLUDE_IFACES}'
ZAPRET2_QNUM='${ZAPRET2_QNUM}'
ZAPRET2_FWMARK='${ZAPRET2_FWMARK}'
ZAPRET2_ORIG_TW_REUSE='${ZAPRET2_ORIG_TW_REUSE}'
ZAPRET2_UID='${ZAPRET2_UID}'
ZAPRET2_GID='${ZAPRET2_GID}'
ZAPRET2_DEBUG='${ZAPRET2_DEBUG}'
ZAPRET2_HOOK='${ZAPRET2_HOOK}'
ZAPRET2_INSTANCES='${ZAPRET2_INSTANCES}'
ZAPRET2_QUEUE_LIMIT='${ZAPRET2_QUEUE_LIMIT}'
EOF
    local _i
    for _i in $(seq 1 "$NFT_EXTRA_COUNT"); do
        cat >> "$_tmp" << EOF
NFT_EXTRA_${_i}_PORT='${NFT_EXTRA_PORT[$_i]:-}'
NFT_EXTRA_${_i}_IP='${NFT_EXTRA_IP[$_i]:-}'
NFT_EXTRA_${_i}_RATE='${NFT_EXTRA_RATE[$_i]:-1/second}'
NFT_EXTRA_${_i}_BURST='${NFT_EXTRA_BURST[$_i]:-1}'
EOF
    done
    chmod 600 "$_tmp"
    mv "$_tmp" "$NFT_CONF"
}

load_nft_settings() {
    NFT_DEC2026_ACTION="$NFT_DEC2026_DEFAULT_ACTION"
    NFT_DEC2026_BURST="$NFT_DEC2026_DEFAULT_BURST"
    NFT_DEC2026_BURST_WINDOW_MS="$NFT_DEC2026_DEFAULT_BURST_WINDOW_MS"
    NFT_DEC2026_WINDOW_MS="$NFT_DEC2026_DEFAULT_WINDOW_MS"
    NFT_DEC2026_IDLE_RESET_MID_MS="$NFT_DEC2026_DEFAULT_IDLE_RESET_MID_MS"
    NFT_DEC2026_BURST_MID="$NFT_DEC2026_DEFAULT_BURST_MID"
    NFT_DEC2026_IDLE_RESET_MS="$NFT_DEC2026_DEFAULT_IDLE_RESET_MS"
    NFT_DEC2026_IOS_MODE="$NFT_DEC2026_DEFAULT_IOS_MODE"
    NFT_DEC2026_IOS_MSS="$NFT_DEC2026_DEFAULT_IOS_MSS"
    NFT_DEC2026_IOS_DETECT="$NFT_DEC2026_DEFAULT_IOS_DETECT"
    ZAPRET2_PROFILE="$ZAPRET2_DEFAULT_PROFILE"
    ZAPRET2_V4_IOS=split ZAPRET2_V4_IOS_MSS=92
    ZAPRET2_V4_SCHEMA_REV=2
    ZAPRET2_V4_WIN="$ZAPRET2_DEFAULT_V4_WIN"
    ZAPRET2_V4_ACK_WIN="$ZAPRET2_DEFAULT_V4_ACK_WIN"
    ZAPRET2_V4_SPLIT="$ZAPRET2_DEFAULT_V4_SPLIT"
    ZAPRET2_V4_RELEASE="$ZAPRET2_DEFAULT_V4_RELEASE"
    ZAPRET2_V4_TOTAL_MIN="$ZAPRET2_DEFAULT_V4_TOTAL_MIN"
    ZAPRET2_V4_TOTAL_MAX="$ZAPRET2_DEFAULT_V4_TOTAL_MAX"
    ZAPRET2_V4_IN_BYTES="$ZAPRET2_DEFAULT_V4_IN_BYTES"
    ZAPRET2_V4_OUT_BYTES="$ZAPRET2_DEFAULT_V4_OUT_BYTES"
    ZAPRET2_V5_PREV_PROFILE=v3
    ZAPRET2_V5_IOS=split ZAPRET2_V5_IOS_MSS=92
    ZAPRET2_V5_BURST="$ZAPRET2_DEFAULT_V5_BURST"
    ZAPRET2_V5_BURST_WINDOW="$ZAPRET2_DEFAULT_V5_BURST_WINDOW"
    ZAPRET2_V5_WINDOW="$ZAPRET2_DEFAULT_V5_WINDOW"
    ZAPRET2_V5_IDLE_RESET_MID="$ZAPRET2_DEFAULT_V5_IDLE_RESET_MID"
    ZAPRET2_V5_BURST_MID="$ZAPRET2_DEFAULT_V5_BURST_MID"
    ZAPRET2_V5_IDLE_RESET="$ZAPRET2_DEFAULT_V5_IDLE_RESET"
    ZAPRET2_V5_SH_CHOP="$ZAPRET2_DEFAULT_V5_SH_CHOP"
    ZAPRET2_V5_SH_LIMIT="$ZAPRET2_DEFAULT_V5_SH_LIMIT"
    ZAPRET2_V5_OTHER_FRAGMENT="$ZAPRET2_DEFAULT_V5_OTHER_FRAGMENT"
    ZAPRET2_V5_IN_BYTES="$ZAPRET2_DEFAULT_V5_IN_BYTES"
    ZAPRET2_V5_OUT_BYTES="$ZAPRET2_DEFAULT_V5_OUT_BYTES"
    ZAPRET2_IOS="$ZAPRET2_DEFAULT_IOS" ZAPRET2_IOS_MSS="$ZAPRET2_DEFAULT_IOS_MSS"
    ZAPRET2_V3_OTHER_FRAGMENT=on
    ZAPRET2_V3_IN_BYTES="$ZAPRET2_DEFAULT_V3_QUEUE_BYTES"
    ZAPRET2_V3_OUT_BYTES="$ZAPRET2_DEFAULT_V3_QUEUE_BYTES"
    [ -f "$NFT_CONF" ] || return 0
    local _have_ios_detect="false" _have_zapret2_profile="false"
    local _have_ios="false" _legacy_v2_ios="" _legacy_v2_ios_mss=""
    local _v4_ack_legacy="" _have_v4_ack_bytes=false _v4_schema_loaded=1
    while IFS= read -r _line; do
        [[ "$_line" =~ ^[[:space:]]*# ]] && continue
        [[ "$_line" =~ ^[[:space:]]*$ ]] && continue
        if [[ "$_line" =~ ^([A-Z_][A-Z0-9_]*)=\'([^\']*)\'$ ]]; then
            local _key="${BASH_REMATCH[1]}" _val="${BASH_REMATCH[2]}"
            case "$_key" in
                NFT_ENABLED|NFT_MODE|NFT_RATE|NFT_BURST|NFT_METER_TIMEOUT|\
                NFT_TABLE|NFT_SERVER_IP|\
                NFT_REJECT_MODE|NFT_IOS_RATE|NFT_IOS_BURST|\
                NFT_OTHER_RATE|NFT_OTHER_BURST|\
                NFT_IOS_LIMIT_ENABLED|NFT_OTHER_LIMIT_ENABLED|NFT_IOS_DETECT|\
                NFT_DEC2026_ACTION|NFT_DEC2026_BURST|NFT_DEC2026_BURST_WINDOW_MS|\
                NFT_DEC2026_WINDOW_MS|NFT_DEC2026_IDLE_RESET_MID_MS|NFT_DEC2026_BURST_MID|\
                NFT_DEC2026_IDLE_RESET_MS|NFT_DEC2026_IOS_MODE|NFT_DEC2026_IOS_MSS|\
                NFT_DEC2026_IOS_DETECT|\
                IOS_FIX_ENABLED|IOS_KA_TIME|IOS_KA_INTVL|IOS_KA_PROBES|\
                IOS_ORIG_TIME|IOS_ORIG_INTVL|IOS_ORIG_PROBES|\
                IOS2_FIX_ENABLED|IOS2_EXTERNAL_PORT|IOS2_TARGET_PORT|IOS2_MSS|\
                NFT_OTHER_ACTION|\
                MEKO_OPT_APPLIED|\
                MEKO_ORIG_KEEPALIVE_TIME|MEKO_ORIG_KEEPALIVE_INTVL|MEKO_ORIG_KEEPALIVE_PROBES|\
                MEKO_ORIG_SOMAXCONN|MEKO_ORIG_TCP_MAX_SYN_BACKLOG|MEKO_ORIG_NETDEV_MAX_BACKLOG|\
                MEKO_ORIG_TCP_FASTOPEN|MEKO_ORIG_FILE_MAX|\
                MEKO_ORIG_DEFAULT_QDISC|MEKO_ORIG_TCP_CONGESTION|\
                NFT_EXTRA_COUNT|\
                ZAPRET2_APPLIED|ZAPRET2_SERVICE_ENABLED|\
                ZAPRET2_OUT_RANGE|ZAPRET2_IN_RANGE|ZAPRET2_SPLIT_LEN|\
                ZAPRET2_WIN_SYNACK|ZAPRET2_WIN_ACK|ZAPRET2_EXTRA_PORTS|\
                ZAPRET2_V2_WIN|ZAPRET2_V2_LEN|ZAPRET2_V2_RELEASE|ZAPRET2_IOS|ZAPRET2_IOS_MSS|\
                ZAPRET2_V4_PREV_PROFILE|ZAPRET2_V4_IOS|ZAPRET2_V4_IOS_MSS|ZAPRET2_V4_WIN|ZAPRET2_V4_SPLIT|ZAPRET2_V4_RELEASE|ZAPRET2_V4_TOTAL_MIN|ZAPRET2_V4_TOTAL_MAX|ZAPRET2_V4_IN_BYTES|ZAPRET2_V4_OUT_BYTES|\
                ZAPRET2_V5_PREV_PROFILE|ZAPRET2_V5_IOS|ZAPRET2_V5_IOS_MSS|ZAPRET2_V5_BURST|ZAPRET2_V5_BURST_WINDOW|ZAPRET2_V5_WINDOW|ZAPRET2_V5_IDLE_RESET_MID|ZAPRET2_V5_BURST_MID|ZAPRET2_V5_IDLE_RESET|ZAPRET2_V5_SH_CHOP|ZAPRET2_V5_SH_LIMIT|ZAPRET2_V5_OTHER_FRAGMENT|ZAPRET2_V5_IN_BYTES|ZAPRET2_V5_OUT_BYTES|\
                ZAPRET2_V3_HOLD|ZAPRET2_V3_TOTAL|ZAPRET2_V3_CHOP|ZAPRET2_V3_OTHER_FRAGMENT|ZAPRET2_V3_IN_BYTES|ZAPRET2_V3_OUT_BYTES|ZAPRET2_PREV_PROFILE|\
                ZAPRET2_PORT|ZAPRET2_FILTER_IP_ENABLED|ZAPRET2_FILTER_IP|\
                ZAPRET2_EXCLUDE_IFACES|\
                ZAPRET2_QNUM|ZAPRET2_FWMARK|ZAPRET2_DEBUG|ZAPRET2_ORIG_TW_REUSE|\
                ZAPRET2_UID|ZAPRET2_GID|ZAPRET2_HOOK|ZAPRET2_INSTANCES|ZAPRET2_QUEUE_LIMIT)
                    printf -v "$_key" '%s' "$_val"
                    [ "$_key" = "NFT_IOS_DETECT" ] && _have_ios_detect="true"
                    [ "$_key" = "ZAPRET2_IOS" ] && _have_ios="true"
                    ;;
                ZAPRET2_V4_SCHEMA_REV)
                    [[ "$_val" =~ ^[0-9]+$ ]] && _v4_schema_loaded="$_val"
                    ;;
                ZAPRET2_V4_ACK_WIN)
                    _v4_ack_legacy="$_val"
                    ;;
                ZAPRET2_V4_ACK_BYTES)
                    ZAPRET2_V4_ACK_WIN="$_val" _have_v4_ack_bytes=true
                    ;;
                ZAPRET2_V2_IOS)
                    _legacy_v2_ios="$_val"
                    ;;
                ZAPRET2_V2_IOS_MSS)
                    _legacy_v2_ios_mss="$_val"
                    ;;
                ZAPRET2_PROFILE)
                    if [[ "$_val" == v1 || "$_val" == v2 || "$_val" == v3 || "$_val" == v4 || "$_val" == v5 ]]; then
                        ZAPRET2_PROFILE="$_val"
                        _have_zapret2_profile=true
                    fi
                    ;;
                NFT_EXTRA_*_PORT)
                    local _idx="${_key#NFT_EXTRA_}"; _idx="${_idx%_PORT}"
                    NFT_EXTRA_PORT[$_idx]="$_val" ;;
                NFT_EXTRA_*_IP)
                    local _idx="${_key#NFT_EXTRA_}"; _idx="${_idx%_IP}"
                    NFT_EXTRA_IP[$_idx]="$_val" ;;
                NFT_EXTRA_*_RATE)
                    local _idx="${_key#NFT_EXTRA_}"; _idx="${_idx%_RATE}"
                    NFT_EXTRA_RATE[$_idx]="$_val" ;;
                NFT_EXTRA_*_BURST)
                    local _idx="${_key#NFT_EXTRA_}"; _idx="${_idx%_BURST}"
                    NFT_EXTRA_BURST[$_idx]="$_val" ;;
            esac
        fi
    done < "$NFT_CONF"
    if [ "$_have_zapret2_profile" = false ] && [ "$ZAPRET2_APPLIED" = true ]; then ZAPRET2_PROFILE=v1; fi
    [[ "$NFT_EXTRA_COUNT" =~ ^[0-9]+$ ]] || NFT_EXTRA_COUNT=0
    # Совместимость со старыми конфигами без NFT_MODE
    case "$NFT_MODE" in
        classic|smart|smart_dec2026) ;;
        *) NFT_MODE="classic" ;;
    esac
    nft_dec2026_validate || {
        NFT_DEC2026_ACTION="$NFT_DEC2026_DEFAULT_ACTION"
        NFT_DEC2026_BURST="$NFT_DEC2026_DEFAULT_BURST"
        NFT_DEC2026_BURST_WINDOW_MS="$NFT_DEC2026_DEFAULT_BURST_WINDOW_MS"
        NFT_DEC2026_WINDOW_MS="$NFT_DEC2026_DEFAULT_WINDOW_MS"
        NFT_DEC2026_IDLE_RESET_MID_MS="$NFT_DEC2026_DEFAULT_IDLE_RESET_MID_MS"
        NFT_DEC2026_BURST_MID="$NFT_DEC2026_DEFAULT_BURST_MID"
        NFT_DEC2026_IDLE_RESET_MS="$NFT_DEC2026_DEFAULT_IDLE_RESET_MS"
        NFT_DEC2026_IOS_MODE="$NFT_DEC2026_DEFAULT_IOS_MODE"
        NFT_DEC2026_IOS_MSS="$NFT_DEC2026_DEFAULT_IOS_MSS"
        NFT_DEC2026_IOS_DETECT="$NFT_DEC2026_DEFAULT_IOS_DETECT"
    }
    [ "$NFT_REJECT_MODE" != "reset" ] && [ "$NFT_REJECT_MODE" != "drop" ] && NFT_REJECT_MODE="reset"
    case "$NFT_OTHER_ACTION" in
        reject|drop|icmp-host-unreachable) ;;
        *) NFT_OTHER_ACTION="icmp-host-unreachable" ;;
    esac

    [ "$NFT_IOS_LIMIT_ENABLED" != "true" ] && [ "$NFT_IOS_LIMIT_ENABLED" != "false" ] && NFT_IOS_LIMIT_ENABLED="true"
    [ "$NFT_OTHER_LIMIT_ENABLED" != "true" ] && [ "$NFT_OTHER_LIMIT_ENABLED" != "false" ] && NFT_OTHER_LIMIT_ENABLED="true"

    case "$NFT_IOS_DETECT" in
        fingerprint|ttl) ;;
        *)
            # Обратная совместимость: старые конфиги MTProxyL использовали TTL+Length
            if [ "$_have_ios_detect" != "true" ]; then
                NFT_IOS_DETECT="ttl"
            else
                NFT_IOS_DETECT="fingerprint"
            fi
            ;;
    esac

    # Старый ключ v2 IOS=on|off: on — только дробление ServerHello, off — общая обработка.
    if [ "$_have_ios" != "true" ] && [ -n "$_legacy_v2_ios" ]; then
        case "$_legacy_v2_ios" in
            on) ZAPRET2_IOS="split" ;;
            off) ZAPRET2_IOS="normal" ;;
        esac
        [ -n "$_legacy_v2_ios_mss" ] && ZAPRET2_IOS_MSS="$_legacy_v2_ios_mss"
    fi
    case "$ZAPRET2_IOS" in
        bypass|exclude|split|normal) ;;
        *) ZAPRET2_IOS="$ZAPRET2_DEFAULT_IOS" ;;
    esac
    if [[ ! "$ZAPRET2_IOS_MSS" =~ ^[0-9]+$ ]] || [ "$ZAPRET2_IOS_MSS" -lt 64 ] || [ "$ZAPRET2_IOS_MSS" -gt 1460 ]; then
        ZAPRET2_IOS_MSS="$ZAPRET2_DEFAULT_IOS_MSS"
    fi

    # Старые raw-настройки переводим из базового масштаба 7 в байты.
    if [ "$_have_v4_ack_bytes" = false ] && [[ "$_v4_ack_legacy" =~ ^[0-9]{1,5}$ ]]; then
        ZAPRET2_V4_ACK_WIN="$((10#$_v4_ack_legacy * 128))"
        [ "$ZAPRET2_V4_ACK_WIN" -le 65535 ] || ZAPRET2_V4_ACK_WIN=65535
    fi
    # Миграция прежних дефолтов v4 (1.8.15/1.8.16) на схему v4 rev 2.
    if [ "$_v4_schema_loaded" -lt 2 ] &&
       [ "$ZAPRET2_V4_WIN" = 1400 ] && [ "$ZAPRET2_V4_SPLIT" = 400 ] && [ "$ZAPRET2_V4_RELEASE" = 1400 ]; then
        ZAPRET2_V4_WIN="$ZAPRET2_DEFAULT_V4_WIN"
        [ "$ZAPRET2_V4_ACK_WIN" = 1280 ] && ZAPRET2_V4_ACK_WIN="$ZAPRET2_DEFAULT_V4_ACK_WIN"
        ZAPRET2_V4_SPLIT="$ZAPRET2_DEFAULT_V4_SPLIT"
        ZAPRET2_V4_RELEASE="$ZAPRET2_DEFAULT_V4_RELEASE"
        [ "$ZAPRET2_V4_IOS" = bypass ] && ZAPRET2_V4_IOS=split
    fi
    ZAPRET2_V4_SCHEMA_REV=2
    zapret2_validate_ios "$ZAPRET2_V4_IOS" "$ZAPRET2_V4_IOS_MSS" || {
        ZAPRET2_V4_IOS=split ZAPRET2_V4_IOS_MSS=92
    }
    zapret2_validate_v4 "$ZAPRET2_V4_WIN" "$ZAPRET2_V4_ACK_WIN" "$ZAPRET2_V4_SPLIT" "$ZAPRET2_V4_RELEASE" \
        "$ZAPRET2_V4_IN_BYTES" "$ZAPRET2_V4_OUT_BYTES" "$ZAPRET2_V4_TOTAL_MIN" "$ZAPRET2_V4_TOTAL_MAX" || {
        ZAPRET2_V4_WIN="$ZAPRET2_DEFAULT_V4_WIN"
        ZAPRET2_V4_ACK_WIN="$ZAPRET2_DEFAULT_V4_ACK_WIN"
        ZAPRET2_V4_SPLIT="$ZAPRET2_DEFAULT_V4_SPLIT"
        ZAPRET2_V4_RELEASE="$ZAPRET2_DEFAULT_V4_RELEASE"
        ZAPRET2_V4_TOTAL_MIN="$ZAPRET2_DEFAULT_V4_TOTAL_MIN"
        ZAPRET2_V4_TOTAL_MAX="$ZAPRET2_DEFAULT_V4_TOTAL_MAX"
        ZAPRET2_V4_IN_BYTES="$ZAPRET2_DEFAULT_V4_IN_BYTES"
        ZAPRET2_V4_OUT_BYTES="$ZAPRET2_DEFAULT_V4_OUT_BYTES"
    }

    zapret2_validate_v3 "$ZAPRET2_V3_HOLD" "$ZAPRET2_V3_TOTAL" "$ZAPRET2_V3_CHOP" || {
        ZAPRET2_V3_HOLD="$ZAPRET2_DEFAULT_V3_HOLD"
        ZAPRET2_V3_TOTAL="$ZAPRET2_DEFAULT_V3_TOTAL"
        ZAPRET2_V3_CHOP="$ZAPRET2_DEFAULT_V3_CHOP"
    }
    [ "$ZAPRET2_V3_OTHER_FRAGMENT" = off ] || ZAPRET2_V3_OTHER_FRAGMENT=on
    local _bytes_key
    for _bytes_key in ZAPRET2_V3_IN_BYTES ZAPRET2_V3_OUT_BYTES; do
        zapret2_validate_v3_bytes "${!_bytes_key}" || printf -v "$_bytes_key" '%s' "$ZAPRET2_DEFAULT_V3_QUEUE_BYTES"
    done
    case "$ZAPRET2_V4_PREV_PROFILE" in
        v1|v2|v3|v5) ;;
        *) ZAPRET2_V4_PREV_PROFILE=v3 ;;
    esac
    zapret2_validate_ios "$ZAPRET2_V5_IOS" "$ZAPRET2_V5_IOS_MSS" || {
        ZAPRET2_V5_IOS=split ZAPRET2_V5_IOS_MSS=92
    }
    zapret2_validate_v5 "$ZAPRET2_V5_BURST" "$ZAPRET2_V5_BURST_WINDOW" "$ZAPRET2_V5_WINDOW" \
        "$ZAPRET2_V5_IDLE_RESET_MID" "$ZAPRET2_V5_BURST_MID" "$ZAPRET2_V5_IDLE_RESET" \
        "$ZAPRET2_V5_SH_CHOP" "$ZAPRET2_V5_SH_LIMIT" "$ZAPRET2_V5_OTHER_FRAGMENT" \
        "$ZAPRET2_V5_IN_BYTES" "$ZAPRET2_V5_OUT_BYTES" || {
        ZAPRET2_V5_BURST="$ZAPRET2_DEFAULT_V5_BURST"
        ZAPRET2_V5_BURST_WINDOW="$ZAPRET2_DEFAULT_V5_BURST_WINDOW"
        ZAPRET2_V5_WINDOW="$ZAPRET2_DEFAULT_V5_WINDOW"
        ZAPRET2_V5_IDLE_RESET_MID="$ZAPRET2_DEFAULT_V5_IDLE_RESET_MID"
        ZAPRET2_V5_BURST_MID="$ZAPRET2_DEFAULT_V5_BURST_MID"
        ZAPRET2_V5_IDLE_RESET="$ZAPRET2_DEFAULT_V5_IDLE_RESET"
        ZAPRET2_V5_SH_CHOP="$ZAPRET2_DEFAULT_V5_SH_CHOP"
        ZAPRET2_V5_SH_LIMIT="$ZAPRET2_DEFAULT_V5_SH_LIMIT"
        ZAPRET2_V5_OTHER_FRAGMENT="$ZAPRET2_DEFAULT_V5_OTHER_FRAGMENT"
        ZAPRET2_V5_IN_BYTES="$ZAPRET2_DEFAULT_V5_IN_BYTES"
        ZAPRET2_V5_OUT_BYTES="$ZAPRET2_DEFAULT_V5_OUT_BYTES"
    }
    case "$ZAPRET2_V5_PREV_PROFILE" in
        v1|v2|v3|v4) ;;
        *) ZAPRET2_V5_PREV_PROFILE=v3 ;;
    esac
    case "$ZAPRET2_PREV_PROFILE" in
        v1|v2|v4|v5) ;;
        *) ZAPRET2_PREV_PROFILE="$ZAPRET2_DEFAULT_PREV_PROFILE" ;;
    esac
}

# ── Применить NFT правила после изменения настроек ────────────
prompt_apply_nft_rules() {
    echo ""
    local _yn; read_line _yn "  ${BOLD}Применить новые NFT-правила сейчас? [Y/n]:${NC} "
    if [[ ! "$_yn" =~ ^[nN] ]]; then
        apply_nft_rules || true
        [ "${NFT_ENABLED:-false}" = "true" ] && install_nft_service || true
    fi
}

# В WEB-only защищаем публичный frontend, а не резервный порт MTProto.
nft_default_port() {
    if web_is_only_mode 2>/dev/null; then web_public_port; else echo "${PROXY_PORT:-443}"; fi
}

# ── Генерация NFT скрипта ─────────────────────────────────────
generate_nft_script() {
    local _ip="${PROXY_BIND_IP:-}"
    if [ -n "$_ip" ]; then
        :
    elif server_ips_dynamic "${NFT_SERVER_IP:-}"; then
        _ip='$SERVER_SET'
    elif [ -n "${NFT_SERVER_IP:-}" ] && ! _ip=$(nft_addr_spec "$NFT_SERVER_IP"); then
        _ip=""
        log_warn "NFT: список адресов SERVER_IPS пуст — правило для всех IP сервера"
    fi
    local _port; _port=$(nft_default_port)
    local _timeout="${NFT_METER_TIMEOUT:-60s}"
    local _table="${NFT_TABLE:-mtproxyl_limit}"
    local _ios2_table="${IOS2_NFT_TABLE}"
    local _ios2_ext="${IOS2_EXTERNAL_PORT:-4443}"
    local _ios2_target="${IOS2_TARGET_PORT:-${PROXY_PORT:-443}}"
    local _ios2_mss="${IOS2_MSS:-92}"

    # IP match fragment
    local _ip_match=""
    [ -n "$_ip" ] && _ip_match="ip daddr ${_ip} "

    # Заголовок
    cat > "$NFT_SCRIPT_FILE" << NFTEOF
#!/bin/sh
set -eu
TABLE="${_table}"
IOS2_TABLE="${_ios2_table}"
nft delete table inet "\$TABLE" 2>/dev/null || true
nft delete table inet "\$IOS2_TABLE" 2>/dev/null || true
nft add table inet "\$TABLE"
nft "add chain inet \$TABLE input { type filter hook input priority 0; policy accept; }"
NFTEOF

    # SERVER_IPS=all: адреса — при запуске скрипта, а не на момент записи.
    # Пусто и при запуске — правило без привязки к адресу.
    if [ -z "${PROXY_BIND_IP:-}" ] && server_ips_dynamic "${NFT_SERVER_IP:-}"; then
        server_ips_sh SERVER_SET >> "$NFT_SCRIPT_FILE"
        _ip_match='${SERVER_SET:+ip daddr $SERVER_SET }'
    fi

    if [ "$NFT_MODE" = "smart_dec2026" ]; then
        _generate_smart_dec2026_rules "$_ip_match" "$_port"
    elif [ "$NFT_MODE" = "smart" ]; then
        _generate_smart_rules "$_ip_match" "$_port" "$_timeout"
    else
        _generate_classic_rules "$_ip_match" "$_port" "$_timeout"
    fi

    # Доп. правила (работают во всех режимах)
    local _i
    for _i in $(seq 1 "$NFT_EXTRA_COUNT"); do
        local _eport="${NFT_EXTRA_PORT[$_i]:-}"
        local _eip="${NFT_EXTRA_IP[$_i]:-}"
        local _erate="${NFT_EXTRA_RATE[$_i]:-1/second}"
        local _eburst="${NFT_EXTRA_BURST[$_i]:-1}"
        [ -z "$_eport" ] && continue

        local _extra_ip_match=""
        [ -n "$_eip" ] && _extra_ip_match="ip daddr ${_eip} "

        if [ "$NFT_MODE" = "smart_dec2026" ]; then
            _dec2026_emit_prerouting_rules "$_extra_ip_match" "$_eport" "extra_${_i}"
            continue
        fi

        local _extra_action="drop"
        if [ "$NFT_MODE" = "smart" ]; then
            case "${NFT_OTHER_ACTION:-icmp-host-unreachable}" in
                drop)
                    _extra_action="drop" ;;
                icmp-host-unreachable)
                    _extra_action="reject with icmp type host-unreachable" ;;
                *)
                    _extra_action="reject with tcp reset" ;;
            esac
        fi

        cat >> "$NFT_SCRIPT_FILE" << EXTRAEOF
nft "add rule inet \$TABLE input ${_extra_ip_match}tcp dport ${_eport} tcp flags & (syn | ack) == syn meter mtproxyl_syn_extra_${_i} { ip saddr timeout ${_timeout} limit rate over ${_erate} burst ${_eburst} packets } counter ${_extra_action} comment \\"mtproxyl_extra_${_i}\\""
EXTRAEOF
    done

    # iOS Fix v2 (только в classic режиме, smart не нуждается)
    if [ "${IOS2_FIX_ENABLED:-false}" = "true" ]; then
        cat >> "$NFT_SCRIPT_FILE" << IOS2EOF
nft add table inet "\$IOS2_TABLE"
nft "add chain inet \$IOS2_TABLE mangle_pre { type filter hook prerouting priority mangle; policy accept; }"
nft "add chain inet \$IOS2_TABLE nat_pre { type nat hook prerouting priority dstnat; policy accept; }"
IOS2EOF

        if [ -n "$_ip" ]; then
            cat >> "$NFT_SCRIPT_FILE" << IOS2IPEOF
nft "add rule inet \$IOS2_TABLE mangle_pre ${_ip_match}tcp dport ${_ios2_ext} tcp flags & (syn | rst) == syn tcp option maxseg size set ${_ios2_mss} counter comment \\"mtproxyl_ios2_mss\\""
nft "add rule inet \$IOS2_TABLE nat_pre ${_ip_match}tcp dport ${_ios2_ext} counter redirect to :${_ios2_target} comment \\"mtproxyl_ios2_redirect\\""
IOS2IPEOF
        else
            cat >> "$NFT_SCRIPT_FILE" << IOS2NIPEOF
nft "add rule inet \$IOS2_TABLE mangle_pre tcp dport ${_ios2_ext} tcp flags & (syn | rst) == syn tcp option maxseg size set ${_ios2_mss} counter comment \\"mtproxyl_ios2_mss\\""
nft "add rule inet \$IOS2_TABLE nat_pre tcp dport ${_ios2_ext} counter redirect to :${_ios2_target} comment \\"mtproxyl_ios2_redirect\\""
IOS2NIPEOF
        fi
    fi

    cat >> "$NFT_SCRIPT_FILE" << 'TAILEOF'
echo "MTProxyL: NFT правила применены"
nft list table inet "$TABLE" 2>/dev/null || true
nft list table inet "$IOS2_TABLE" 2>/dev/null || true
TAILEOF

    chmod +x "$NFT_SCRIPT_FILE"
}

# ── Генерация Classic правил ──────────────────────────────────
_generate_classic_rules() {
    local _ip_match="$1" _port="$2" _timeout="$3"
    local _rate="${NFT_RATE:-1/second}"
    local _burst="${NFT_BURST:-1}"

    cat >> "$NFT_SCRIPT_FILE" << CLASSICEOF
nft "add rule inet \$TABLE input ${_ip_match}tcp dport ${_port} tcp flags & (syn | ack) == syn meter mtproxyl_syn_main { ip saddr timeout ${_timeout} limit rate over ${_rate} burst ${_burst} packets } counter drop comment \\"mtproxyl_main\\""
CLASSICEOF
}

# ── Генерация Smart правил (By-MEKO) ─────────────────────────
_generate_smart_rules() {
    local _ip_match="$1" _port="$2" _timeout="$3"
    local _ios_rate="${NFT_IOS_RATE:-15/second}"
    local _ios_burst="${NFT_IOS_BURST:-30}"
    local _other_rate="${NFT_OTHER_RATE:-54/minute}"
    local _other_burst="${NFT_OTHER_BURST:-1}"
    local _ios_limit="${NFT_IOS_LIMIT_ENABLED:-true}"
    local _other_limit="${NFT_OTHER_LIMIT_ENABLED:-true}"
    local _ios_detect="${NFT_IOS_DETECT:-fingerprint}"

    local _ios_match
    if [ "$_ios_detect" = "ttl" ]; then
        _ios_match="ip ttl < 65 meta length 64"
    else
        _ios_match="@th,108,20 0x2ffff @th,160,16 0x204 @th,192,16 0x103 @th,224,24 0x10108 @th,320,32 0x4020000"
    fi

    if [ "$_ios_limit" = "true" ]; then
        cat >> "$NFT_SCRIPT_FILE" << SMART1EOF
nft "add rule inet \$TABLE input ${_ip_match}tcp dport ${_port} tcp flags & (syn | ack) == syn ${_ios_match} meter mtproxyl_ios { ip saddr timeout ${_timeout} limit rate ${_ios_rate} burst ${_ios_burst} packets } counter accept comment \\"mtproxyl_smart_ios_accept\\""
SMART1EOF

        cat >> "$NFT_SCRIPT_FILE" << SMART2EOF
nft "add rule inet \$TABLE input ${_ip_match}tcp dport ${_port} tcp flags & (syn | ack) == syn ${_ios_match} counter reject with tcp reset comment \\"mtproxyl_smart_ios_reject\\""
SMART2EOF
    else
        cat >> "$NFT_SCRIPT_FILE" << SMART1NOLIMEOF
nft "add rule inet \$TABLE input ${_ip_match}tcp dport ${_port} tcp flags & (syn | ack) == syn ${_ios_match} counter accept comment \\"mtproxyl_smart_ios_accept\\""
SMART1NOLIMEOF
    fi

    local _other_action_cmd
    case "${NFT_OTHER_ACTION:-icmp-host-unreachable}" in
        drop)
            _other_action_cmd="drop" ;;
        icmp-host-unreachable)
            _other_action_cmd="reject with icmp type host-unreachable" ;;
        *)
            _other_action_cmd="reject with tcp reset" ;;
    esac

    if [ "$_other_limit" = "true" ]; then
        cat >> "$NFT_SCRIPT_FILE" << SMART3EOF
nft "add rule inet \$TABLE input ${_ip_match}tcp dport ${_port} tcp flags & (syn | ack) == syn meter mtproxyl_other { ip saddr timeout ${_timeout} limit rate ${_other_rate} burst ${_other_burst} packets } counter accept comment \\"mtproxyl_smart_other_accept\\""
SMART3EOF

        cat >> "$NFT_SCRIPT_FILE" << SMART4EOF
nft "add rule inet \$TABLE input ${_ip_match}tcp dport ${_port} tcp flags & (syn | ack) == syn counter ${_other_action_cmd} comment \\"mtproxyl_smart_other_reject\\""
SMART4EOF
    else
        cat >> "$NFT_SCRIPT_FILE" << SMART3NOLIMEOF
nft "add rule inet \$TABLE input ${_ip_match}tcp dport ${_port} tcp flags & (syn | ack) == syn counter accept comment \\"mtproxyl_smart_other_accept\\""
SMART3NOLIMEOF
    fi
}

# ── Валидация параметров Smart Limiter December 2026 ──────────
nft_dec2026_validate() {
    case "${NFT_DEC2026_ACTION:-}" in
        icmp-host-unreachable|drop|reject) ;;
        *) return 1 ;;
    esac
    case "${NFT_DEC2026_IOS_MODE:-}" in
        bypass_mss|limit|bypass) ;;
        *) return 1 ;;
    esac
    case "${NFT_DEC2026_IOS_DETECT:-}" in
        fingerprint|ttl) ;;
        *) return 1 ;;
    esac
    local _b="${NFT_DEC2026_BURST:-}" _bw="${NFT_DEC2026_BURST_WINDOW_MS:-}" \
          _w="${NFT_DEC2026_WINDOW_MS:-}" _irm="${NFT_DEC2026_IDLE_RESET_MID_MS:-}" \
          _bm="${NFT_DEC2026_BURST_MID:-}" _ir="${NFT_DEC2026_IDLE_RESET_MS:-}" \
          _mss="${NFT_DEC2026_IOS_MSS:-}"
    [[ "$_b" =~ ^[0-9]+$ ]] && [ "$_b" -ge 1 ] && [ "$_b" -le 5 ] || return 1
    [[ "$_bw" =~ ^[0-9]+$ ]] && [ "$_bw" -ge 1000 ] && [ "$_bw" -le 60000 ] || return 1
    [[ "$_w" =~ ^[0-9]+$ ]] && [ "$_w" -ge 1000 ] && [ "$_w" -le 60000 ] || return 1
    [[ "$_irm" =~ ^[0-9]+$ ]] && [ "$_irm" -ge 0 ] && [ "$_irm" -le 300000 ] || return 1
    [[ "$_bm" =~ ^[0-9]+$ ]] && [ "$_bm" -ge 1 ] && [ "$_bm" -le 4 ] || return 1
    [[ "$_ir" =~ ^[0-9]+$ ]] && [ "$_ir" -ge 5000 ] && [ "$_ir" -le 600000 ] || return 1
    [[ "$_mss" =~ ^[0-9]+$ ]] && [ "$_mss" -ge 64 ] && [ "$_mss" -le 1460 ] || return 1
    if [ "$_irm" -gt 0 ]; then
        [ "$_ir" -gt "$_irm" ] || return 1
        if [ "$_b" -gt 1 ] && [ "$_bm" -ge "$_b" ]; then
            return 1
        fi
    fi
    return 0
}

# Правила prerouting (iOS bypass/MSS + пометка 0x20000000) для одного порта.
_dec2026_emit_prerouting_rules() {
    local _ip_match="$1" _port="$2" _tag="${3:-main}"
    local _ios_mode="${NFT_DEC2026_IOS_MODE:-$NFT_DEC2026_DEFAULT_IOS_MODE}"
    local _ios_mss="${NFT_DEC2026_IOS_MSS:-$NFT_DEC2026_DEFAULT_IOS_MSS}"
    local _ios_detect="${NFT_DEC2026_IOS_DETECT:-$NFT_DEC2026_DEFAULT_IOS_DETECT}"

    local _ios_match
    if [ "$_ios_detect" = "ttl" ]; then
        _ios_match="ip ttl < 65 meta length 64"
    else
        _ios_match="@th,108,20 0x2ffff @th,160,16 0x204 @th,192,16 0x103 @th,224,24 0x10108 @th,320,32 0x4020000"
    fi

    local _sfx=""
    [ "$_tag" != "main" ] && _sfx="_${_tag}"

    case "$_ios_mode" in
        bypass_mss)
            cat >> "$NFT_SCRIPT_FILE" << DEC2026IOSEOF
nft "add rule inet \$TABLE prerouting meta nfproto ipv4 ${_ip_match}tcp dport ${_port} tcp flags & (fin | syn | rst | ack) == syn ${_ios_match} tcp option maxseg size set ${_ios_mss} counter accept comment \\"mtproxyl_dec2026_ios_mss${_sfx}\\""
DEC2026IOSEOF
            ;;
        bypass)
            cat >> "$NFT_SCRIPT_FILE" << DEC2026IOSEOF
nft "add rule inet \$TABLE prerouting meta nfproto ipv4 ${_ip_match}tcp dport ${_port} tcp flags & (fin | syn | rst | ack) == syn ${_ios_match} counter accept comment \\"mtproxyl_dec2026_ios_bypass${_sfx}\\""
DEC2026IOSEOF
            ;;
        limit)
            ;;
    esac

    cat >> "$NFT_SCRIPT_FILE" << DEC2026MARKEOF
nft "add rule inet \$TABLE prerouting meta nfproto ipv4 ${_ip_match}tcp dport ${_port} tcp flags & (fin | syn | rst | ack) == syn meta mark set meta mark | 0x20000000 counter accept comment \\"mtproxyl_dec2026_mark_other${_sfx}\\""
DEC2026MARKEOF
}

# ── Генерация Smart Limiter December 2026 (6-set state machine) ─
_generate_smart_dec2026_rules() {
    local _ip_match="$1" _port="$2"
    local _action="${NFT_DEC2026_ACTION:-$NFT_DEC2026_DEFAULT_ACTION}"
    local _B="${NFT_DEC2026_BURST:-$NFT_DEC2026_DEFAULT_BURST}"
    local _BW="${NFT_DEC2026_BURST_WINDOW_MS:-$NFT_DEC2026_DEFAULT_BURST_WINDOW_MS}"
    local _W="${NFT_DEC2026_WINDOW_MS:-$NFT_DEC2026_DEFAULT_WINDOW_MS}"
    local _IRM="${NFT_DEC2026_IDLE_RESET_MID_MS:-$NFT_DEC2026_DEFAULT_IDLE_RESET_MID_MS}"
    local _M="${NFT_DEC2026_BURST_MID:-$NFT_DEC2026_DEFAULT_BURST_MID}"
    local _IR="${NFT_DEC2026_IDLE_RESET_MS:-$NFT_DEC2026_DEFAULT_IDLE_RESET_MS}"

    local _action_cmd
    case "$_action" in
        drop)   _action_cmd="drop" ;;
        reject) _action_cmd="reject with tcp reset" ;;
        *)      _action_cmd="reject with icmp type host-unreachable" ;;
    esac

    local _use_mid=0
    if [ "$_B" -ge 2 ] && [ "$_IRM" -gt 0 ] && [ "$_M" -ge 1 ] && [ "$_M" -lt "$_B" ]; then
        _use_mid=1
    fi

    # Динамические наборы и цепочки (prerouting до DNAT, input+forward для host и Docker bridge)
    cat >> "$NFT_SCRIPT_FILE" << DEC2026SETEOF
nft "add set inet \$TABLE syn_cool { type ipv4_addr; size 65536; flags dynamic, timeout; }"
DEC2026SETEOF

    local _k _n _j _upd _del
    if [ "$_B" -ge 2 ]; then
        for ((_k = 1; _k <= _B; _k++)); do
            cat >> "$NFT_SCRIPT_FILE" << DEC2026BEOF
nft "add set inet \$TABLE syn_b${_k} { type ipv4_addr; size 65536; flags dynamic, timeout; }"
DEC2026BEOF
        done
    fi
    if [ "$_use_mid" -eq 1 ]; then
        cat >> "$NFT_SCRIPT_FILE" << DEC2026MIDEOF
nft "add set inet \$TABLE syn_mid { type ipv4_addr; size 65536; flags dynamic, timeout; }"
DEC2026MIDEOF
        if [ "$_M" -ge 2 ]; then
            cat >> "$NFT_SCRIPT_FILE" << DEC2026MWEOF
nft "add set inet \$TABLE syn_mw { type ipv4_addr; size 65536; flags dynamic, timeout; }"
DEC2026MWEOF
        fi
    fi

    cat >> "$NFT_SCRIPT_FILE" << DEC2026CHAINEOF
nft "add chain inet \$TABLE syn_lim"
nft "add chain inet \$TABLE prerouting { type filter hook prerouting priority mangle; policy accept; }"
nft "add chain inet \$TABLE forward { type filter hook forward priority 0; policy accept; }"
DEC2026CHAINEOF

    # Правило 1: активный cooldown (meta l4proto tcp обязателен для reject with tcp reset в table inet)
    cat >> "$NFT_SCRIPT_FILE" << DEC2026R1EOF
nft "add rule inet \$TABLE syn_lim meta l4proto tcp ip saddr @syn_cool counter ${_action_cmd} comment \\"mtproxyl_dec2026_reject\\""
DEC2026R1EOF

    if [ "$_B" -eq 1 ]; then
        cat >> "$NFT_SCRIPT_FILE" << DEC2026B1EOF
nft "add rule inet \$TABLE syn_lim add @syn_cool { ip saddr timeout ${_W}ms } counter accept comment \\"mtproxyl_dec2026_burst1\\""
DEC2026B1EOF
    elif [ "$_use_mid" -eq 0 ]; then
        # Случай 2: BURST >= 2, без промежуточного сброса
        _upd=""
        for ((_n = 1; _n <= _B; _n++)); do
            _upd+="update @syn_b${_n} { ip saddr timeout ${_IR}ms } "
        done
        cat >> "$NFT_SCRIPT_FILE" << DEC2026P1EOF
nft "add rule inet \$TABLE syn_lim ip saddr @syn_b${_B} ${_upd}add @syn_cool { ip saddr timeout ${_W}ms } counter accept comment \\"mtproxyl_dec2026_paced\\""
DEC2026P1EOF

        _upd=""
        for ((_n = 1; _n <= _B - 1; _n++)); do
            _upd+="update @syn_b${_n} { ip saddr timeout ${_IR}ms } "
        done
        cat >> "$NFT_SCRIPT_FILE" << DEC2026P2EOF
nft "add rule inet \$TABLE syn_lim ip saddr @syn_b$((_B - 1)) ${_upd}add @syn_b${_B} { ip saddr timeout ${_IR}ms } add @syn_cool { ip saddr timeout ${_BW}ms } counter accept comment \\"mtproxyl_dec2026_burst${_B}\\""
DEC2026P2EOF

        for ((_k = _B - 2; _k >= 1; _k--)); do
            _upd=""
            for ((_n = 1; _n <= _k; _n++)); do
                _upd+="update @syn_b${_n} { ip saddr timeout ${_IR}ms } "
            done
            cat >> "$NFT_SCRIPT_FILE" << DEC2026PKEOF
nft "add rule inet \$TABLE syn_lim ip saddr @syn_b${_k} ${_upd}add @syn_b$((_k + 1)) { ip saddr timeout ${_IR}ms } counter accept comment \\"mtproxyl_dec2026_burst$((_k + 1))\\""
DEC2026PKEOF
        done

        cat >> "$NFT_SCRIPT_FILE" << DEC2026PFEOF
nft "add rule inet \$TABLE syn_lim add @syn_b1 { ip saddr timeout ${_IR}ms } counter accept comment \\"mtproxyl_dec2026_burst1\\""
DEC2026PFEOF
    else
        # Случай 3: BURST >= 2, ступенчатый сброс (K = B - M)
        local _K=$((_B - _M))

        # 2. Установившийся paced-режим
        _upd=""
        for ((_n = 1; _n <= _B; _n++)); do
            _upd+="update @syn_b${_n} { ip saddr timeout ${_IR}ms } "
        done
        cat >> "$NFT_SCRIPT_FILE" << DEC2026M1EOF
nft "add rule inet \$TABLE syn_lim ip saddr @syn_b${_B} ip saddr @syn_mid ${_upd}update @syn_mid { ip saddr timeout ${_IRM}ms } add @syn_cool { ip saddr timeout ${_W}ms } counter accept comment \\"mtproxyl_dec2026_paced\\""
DEC2026M1EOF

        # 3. Промежуточный сброс при истечении @syn_mid (j = B .. K+1)
        for ((_j = _B; _j >= _K + 1; _j--)); do
            if [ "$_M" -eq 1 ]; then
                _upd=""
                for ((_n = 1; _n <= _B; _n++)); do
                    _upd+="update @syn_b${_n} { ip saddr timeout ${_IR}ms } "
                done
                cat >> "$NFT_SCRIPT_FILE" << DEC2026M2AEOF
nft "add rule inet \$TABLE syn_lim ip saddr @syn_b${_j} ip saddr != @syn_mid ${_upd}add @syn_mid { ip saddr timeout ${_IRM}ms } add @syn_cool { ip saddr timeout ${_W}ms } counter accept comment \\"mtproxyl_dec2026_mid_from_b${_j}\\""
DEC2026M2AEOF
            else
                _upd=""
                for ((_n = 1; _n <= _K + 1; _n++)); do
                    _upd+="update @syn_b${_n} { ip saddr timeout ${_IR}ms } "
                done
                _del=""
                for ((_n = _K + 2; _n <= _j; _n++)); do
                    _del+="delete @syn_b${_n} { ip saddr } "
                done
                cat >> "$NFT_SCRIPT_FILE" << DEC2026M2BEOF
nft "add rule inet \$TABLE syn_lim ip saddr @syn_b${_j} ip saddr != @syn_mid ${_upd}${_del}add @syn_mid { ip saddr timeout ${_IRM}ms } add @syn_mw { ip saddr timeout ${_IR}ms } counter accept comment \\"mtproxyl_dec2026_mid_from_b${_j}\\""
DEC2026M2BEOF
            fi
        done

        # 4. Последний пакет всплеска после mid-reset (M >= 2)
        if [ "$_M" -ge 2 ]; then
            _upd=""
            for ((_n = 1; _n <= _B - 1; _n++)); do
                _upd+="update @syn_b${_n} { ip saddr timeout ${_IR}ms } "
            done
            cat >> "$NFT_SCRIPT_FILE" << DEC2026M3EOF
nft "add rule inet \$TABLE syn_lim ip saddr @syn_b$((_B - 1)) ip saddr @syn_mw ${_upd}add @syn_b${_B} { ip saddr timeout ${_IR}ms } update @syn_mid { ip saddr timeout ${_IRM}ms } delete @syn_mw { ip saddr } add @syn_cool { ip saddr timeout ${_W}ms } counter accept comment \\"mtproxyl_dec2026_mid_b${_M}\\""
DEC2026M3EOF
        fi

        # 5. Последний пакет первичного burst
        _upd=""
        for ((_n = 1; _n <= _B - 1; _n++)); do
            _upd+="update @syn_b${_n} { ip saddr timeout ${_IR}ms } "
        done
        cat >> "$NFT_SCRIPT_FILE" << DEC2026M4EOF
nft "add rule inet \$TABLE syn_lim ip saddr @syn_b$((_B - 1)) ${_upd}add @syn_b${_B} { ip saddr timeout ${_IR}ms } update @syn_mid { ip saddr timeout ${_IRM}ms } add @syn_cool { ip saddr timeout ${_BW}ms } counter accept comment \\"mtproxyl_dec2026_burst${_B}\\""
DEC2026M4EOF

        # 6. Промежуточные шаги первичного burst (k = B-2 .. 1)
        for ((_k = _B - 2; _k >= 1; _k--)); do
            _upd=""
            for ((_n = 1; _n <= _k; _n++)); do
                _upd+="update @syn_b${_n} { ip saddr timeout ${_IR}ms } "
            done
            cat >> "$NFT_SCRIPT_FILE" << DEC2026M5EOF
nft "add rule inet \$TABLE syn_lim ip saddr @syn_b${_k} ${_upd}add @syn_b$((_k + 1)) { ip saddr timeout ${_IR}ms } update @syn_mid { ip saddr timeout ${_IRM}ms } counter accept comment \\"mtproxyl_dec2026_burst$((_k + 1))\\""
DEC2026M5EOF
        done

        # 7. Первый SYN нового IP (или после > IDLE_RESET_MS тишины)
        cat >> "$NFT_SCRIPT_FILE" << DEC2026M6EOF
nft "add rule inet \$TABLE syn_lim add @syn_b1 { ip saddr timeout ${_IR}ms } update @syn_mid { ip saddr timeout ${_IRM}ms } counter accept comment \\"mtproxyl_dec2026_burst1\\""
DEC2026M6EOF
    fi

    # Prerouting + переходы из input и forward
    _dec2026_emit_prerouting_rules "$_ip_match" "$_port" "main"
    cat >> "$NFT_SCRIPT_FILE" << DEC2026JMPEOF
nft "add rule inet \$TABLE input meta nfproto ipv4 meta mark & 0x20000000 != 0 jump syn_lim comment \\"mtproxyl_dec2026_in\\""
nft "add rule inet \$TABLE forward meta nfproto ipv4 meta mark & 0x20000000 != 0 jump syn_lim comment \\"mtproxyl_dec2026_fwd\\""
DEC2026JMPEOF
}

# ── Применение / удаление правил ──────────────────────────────
ensure_nftables_installed() {
    command -v nft &>/dev/null && return 0

    log_info "nftables не установлен, устанавливаем..."
    _wait_apt 2>/dev/null || true
    if command -v apt-get &>/dev/null; then
        apt-get update -qq && apt-get install -y -qq nftables
    elif command -v yum &>/dev/null; then
        yum install -y -q nftables
    elif command -v dnf &>/dev/null; then
        dnf install -y -q nftables
    elif command -v apk &>/dev/null; then
        apk add --no-cache nftables
    else
        log_error "Не удалось установить nftables — установите вручную: apt install nftables"
        return 1
    fi
    command -v nft &>/dev/null || { log_error "nftables не установлен после попытки установки"; return 1; }
    log_success "nftables установлен"
}

apply_nft_rules() {
    if zapret2_in_effect 2>/dev/null; then
        log_error "Zapret2 активен — вместе с ним SYN-лимитер не работает"
        log_info "Сначала уберите zapret2: меню NFT → Zapret2 → удалить"
        return 1
    fi
    ensure_nftables_installed || return 1

    # Сначала прогон в пустом сетевом пространстве: скрипт снимает таблицу
    # целиком, и правило с ошибкой оставило бы сервер без рабочих.
    local _new; _new=$(_mktemp "$(dirname "$NFT_SCRIPT_FILE")") || return 1
    NFT_SCRIPT_FILE="$_new" generate_nft_script
    if unshare -n true 2>/dev/null && ! unshare -n /bin/sh "$_new" >/dev/null 2>&1; then
        rm -f "$_new"
        log_error "Новые NFT правила не прошли проверку — оставлены прежние"
        if [ "$NFT_MODE" = "smart_dec2026" ]; then
            log_info "Smart Limiter December 2026 требует ядро Linux >= 5.10 и nftables >= 1.0"
        fi
        return 1
    fi
    chmod 755 "$_new" && mv -f "$_new" "$NFT_SCRIPT_FILE" || { rm -f "$_new"; return 1; }
    if /bin/sh "$NFT_SCRIPT_FILE"; then
        log_success "NFT правила применены (режим: ${NFT_MODE})"
    else
        log_error "Не удалось применить NFT правила"
        return 1
    fi
}

# Лимитер и zapret2 фильтруют один и тот же трафик — работает только один.
nft_limiter_in_effect() {
    [ "${NFT_ENABLED:-false}" = "true" ] && return 0
    nft list table inet "${NFT_TABLE:-mtproxyl_limit}" &>/dev/null
}

# Уступаем zapret2: правила и служба снимаются, флаг гасим — иначе после
# перезагрузки лимитер возвращался и работал вместе с zapret2.
nft_limiter_yield() {
    nft_limiter_in_effect || return 0
    remove_nft_rules >/dev/null 2>&1 || true
    remove_nft_service >/dev/null 2>&1 || true
    NFT_ENABLED="false"
    save_nft_settings
    log_info "SYN-лимитер выключен — вместе с zapret2 он не работает"
}

zapret2_yield() {
    zapret2_is_running || zapret2_in_effect 2>/dev/null || return 0
    zapret2_stop >/dev/null 2>&1 || true
    ZAPRET2_APPLIED="false"
    ZAPRET2_SERVICE_ENABLED="false"
    save_nft_settings
    log_info "Zapret2 остановлен — вместе с лимитером он не работает"
}

remove_nft_rules() {
    nft delete table inet "${NFT_TABLE:-mtproxyl_limit}" 2>/dev/null || true
    nft delete table inet "${IOS2_NFT_TABLE}" 2>/dev/null || true
    log_success "NFT правила удалены"
}

# ── Systemd сервис ────────────────────────────────────────────
# ── Reanimator: watcher для точного bridge-режима ──────────────
_bridge_watch_needed() {
    [ "${MTPROXYL_MODE:-manager}" = "reanimator" ] && \
    [ "${DETECTED_NETWORK_MODE:-host}" = "bridge" ] && \
    [ "${DETECT_BRIDGE_STRATEGY:-simple}" = "precise" ]
}

mtproxyl_generate_bridge_watch_script() {
    cat > "$BRIDGE_WATCH_SCRIPT" << EOF
#!/bin/sh
set -eu

CONTAINER="${DETECTED_CONTAINER}"
NFT_SCRIPT="${NFT_SCRIPT_FILE}"
INTERVAL="${BRIDGE_WATCH_INTERVAL}"

LAST_IP=""

echo "MTProxyL reanimator: watching container \$CONTAINER (bridge precise mode)"

while true; do
    RUNNING="\$(docker inspect -f '{{.State.Running}}' "\$CONTAINER" 2>/dev/null || true)"

    if [ "\$RUNNING" = "true" ]; then
        IP="\$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{"\n"}}{{end}}' "\$CONTAINER" 2>/dev/null | awk 'NF {print; exit}')"

        if [ -n "\$IP" ] && [ "\$IP" != "\$LAST_IP" ]; then
            echo "Container IP changed: \${LAST_IP:-none} -> \$IP"
            if systemctl is-active mtproxyl-zapret2.service >/dev/null 2>&1 || systemctl is-enabled mtproxyl-zapret2.service >/dev/null 2>&1; then
                systemctl restart mtproxyl-zapret2.service || true
            elif [ -f "\$NFT_SCRIPT" ]; then
                /bin/sh "\$NFT_SCRIPT" || true
            fi
            LAST_IP="\$IP"
        fi
    else
        if [ -n "\$LAST_IP" ]; then
            echo "Container \$CONTAINER is not running"
            LAST_IP=""
        fi
    fi

    sleep "\$INTERVAL"
done
EOF
    chmod +x "$BRIDGE_WATCH_SCRIPT"
    log_success "Watcher-скрипт создан: ${BRIDGE_WATCH_SCRIPT}"
}

remove_bridge_watch_service() {
    systemctl disable --now "$BRIDGE_WATCH_UNIT" 2>/dev/null || true
    rm -f "/etc/systemd/system/${BRIDGE_WATCH_UNIT}"
    rm -f "$BRIDGE_WATCH_SCRIPT"
    systemctl daemon-reload 2>/dev/null || true
}

# Watcher нужен и для SYN limiter, и для zapret2: в bridge/precise IP
# контейнера может измениться после его перезапуска, и правила надо
# переналожить. Поэтому вынесено в отдельную функцию.
install_bridge_watch_service() {
    systemctl disable --now "$BRIDGE_WATCH_UNIT" 2>/dev/null || true
    rm -f "/etc/systemd/system/${BRIDGE_WATCH_UNIT}"

    _bridge_watch_needed || { systemctl daemon-reload 2>/dev/null || true; return 0; }

    mtproxyl_generate_bridge_watch_script

    cat > "/etc/systemd/system/${BRIDGE_WATCH_UNIT}" << EOF
[Unit]
Description=MTProxyL reanimator Docker bridge watcher
Requires=docker.service
After=docker.service network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${BRIDGE_WATCH_SCRIPT}
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable "$BRIDGE_WATCH_UNIT" 2>/dev/null
    systemctl restart "$BRIDGE_WATCH_UNIT" 2>/dev/null
    log_success "Установлена watcher-служба для точного Docker bridge-режима"
}

install_nft_service() {
    generate_nft_script
    local _table="${NFT_TABLE:-mtproxyl_limit}"
    local _ios2_table="${IOS2_NFT_TABLE}"

    install_bridge_watch_service

    cat > "/etc/systemd/system/${NFT_SYSTEMD_UNIT}" << SVCEOF
[Unit]
Description=MTProxyL inbound SYN limiter
After=network-online.target docker.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/bin/sh ${NFT_SCRIPT_FILE}
ExecStop=/bin/sh -c '/usr/sbin/nft delete table inet ${_table} 2>/dev/null || true; /usr/sbin/nft delete table inet ${_ios2_table} 2>/dev/null || true'
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
SVCEOF

    systemctl daemon-reload
    systemctl enable "$NFT_SYSTEMD_UNIT" 2>/dev/null
    systemctl restart "$NFT_SYSTEMD_UNIT" 2>/dev/null
    NFT_ENABLED="true"
    save_nft_settings
    log_success "Служба NFT limiter установлена и запущена (режим: ${NFT_MODE})"
}

remove_nft_service() {
    systemctl disable --now "$NFT_SYSTEMD_UNIT" 2>/dev/null || true
    rm -f "/etc/systemd/system/${NFT_SYSTEMD_UNIT}"
    rm -f "$NFT_SCRIPT_FILE"
    remove_bridge_watch_service
    systemctl daemon-reload 2>/dev/null || true
    NFT_ENABLED="false"
    save_nft_settings
    log_success "Служба NFT limiter удалена"
}

# ── Пресеты ───────────────────────────────────────────────────
apply_nft_preset() {
    case "$1" in
        # classic — единственный стандартный вариант лимитера (1/second
        # burst 1); всё остальное задаётся вручную. hard оставлен как
        # синоним для совместимости со старыми вызовами CLI.
        classic|hard) NFT_MODE="classic"; NFT_RATE="1/second"; NFT_BURST="1" ;;
        smart)
            NFT_MODE="smart"
            NFT_REJECT_MODE="reset"
            NFT_IOS_RATE="15/second"
            NFT_IOS_BURST="30"
            NFT_OTHER_RATE="54/minute"
            NFT_OTHER_BURST="1"
            NFT_IOS_LIMIT_ENABLED="false"
            NFT_OTHER_LIMIT_ENABLED="true"
            NFT_IOS_DETECT="fingerprint"
            NFT_OTHER_ACTION="icmp-host-unreachable"
            ;;
        smart_dec2026|dec2026)
            NFT_MODE="smart_dec2026"
            NFT_DEC2026_ACTION="$NFT_DEC2026_DEFAULT_ACTION"
            NFT_DEC2026_BURST="$NFT_DEC2026_DEFAULT_BURST"
            NFT_DEC2026_BURST_WINDOW_MS="$NFT_DEC2026_DEFAULT_BURST_WINDOW_MS"
            NFT_DEC2026_WINDOW_MS="$NFT_DEC2026_DEFAULT_WINDOW_MS"
            NFT_DEC2026_IDLE_RESET_MID_MS="$NFT_DEC2026_DEFAULT_IDLE_RESET_MID_MS"
            NFT_DEC2026_BURST_MID="$NFT_DEC2026_DEFAULT_BURST_MID"
            NFT_DEC2026_IDLE_RESET_MS="$NFT_DEC2026_DEFAULT_IDLE_RESET_MS"
            NFT_DEC2026_IOS_MODE="$NFT_DEC2026_DEFAULT_IOS_MODE"
            NFT_DEC2026_IOS_MSS="$NFT_DEC2026_DEFAULT_IOS_MSS"
            NFT_DEC2026_IOS_DETECT="$NFT_DEC2026_DEFAULT_IOS_DETECT"
            ;;
        *) log_error "Неизвестный пресет: $1"; return 1 ;;
    esac
    save_nft_settings
    if [ "$1" = "smart_dec2026" ] || [ "$1" = "dec2026" ]; then
        log_success "Пресет: Smart Limiter December 2026 (burst=${NFT_DEC2026_BURST}, burst_win=${NFT_DEC2026_BURST_WINDOW_MS}ms, win=${NFT_DEC2026_WINDOW_MS}ms, mid=${NFT_DEC2026_IDLE_RESET_MID_MS}ms/${NFT_DEC2026_BURST_MID}, idle=${NFT_DEC2026_IDLE_RESET_MS}ms, ios=${NFT_DEC2026_IOS_MODE})"
    elif [ "$1" = "smart" ]; then
        log_success "Пресет: Smart By-MEKO (iOS: ${NFT_IOS_RATE} burst ${NFT_IOS_BURST} / Other: ${NFT_OTHER_RATE} burst ${NFT_OTHER_BURST})"
    else
        log_success "Classic лимитер: rate=$NFT_RATE burst=$NFT_BURST"
    fi
}

# ── Smart Limiter December 2026: включение ────────────────────
enable_smart_dec2026_mode() {
    echo ""
    echo -e "  ${BOLD}Smart Limiter December 2026${NC}"
    echo ""
    echo -e "  ${DIM}Как работает:${NC}"
    echo -e "  ${DIM}  • Чистый nftables (6-set state machine), без NFQUEUE и userspace${NC}"
    echo -e "  ${DIM}  • Первые ${NFT_DEC2026_BURST} SYN без задержки, пауза ${NFT_DEC2026_BURST_WINDOW_MS}ms, далее 1 SYN / ${NFT_DEC2026_WINDOW_MS}ms${NC}"
    echo -e "  ${DIM}  • Ступенчатый сброс: ${NFT_DEC2026_BURST_MID} SYN после ${NFT_DEC2026_IDLE_RESET_MID_MS}ms тишины, полный после ${NFT_DEC2026_IDLE_RESET_MS}ms${NC}"
    echo -e "  ${DIM}  • iOS (${NFT_DEC2026_IOS_MODE}, MSS ${NFT_DEC2026_IOS_MSS}) — мимо лимитера, без iOS Fix v2${NC}"
    echo -e "  ${DIM}  • Рекомендуется для WEB Proxy; работает в host-network и Docker bridge${NC}"
    echo ""

    if [ "${IOS2_FIX_ENABLED:-false}" = "true" ]; then
        echo -e "  ${YELLOW}⚠ iOS Fix v2 сейчас активен (порт ${IOS2_EXTERNAL_PORT}).${NC}"
        echo -e "  ${YELLOW}  Smart Limiter December 2026 заменяет его — iOS Fix v2 будет отключён.${NC}"
        echo ""
    fi

    local _zapret_was_running="false"
    if zapret2_is_running || zapret2_in_effect 2>/dev/null; then
        _zapret_was_running="true"
        echo -e "  ${YELLOW}⚠ Zapret2 сейчас работает — Smart Limiter December 2026 его заменит и остановит.${NC}"
        echo ""
    fi

    local _yn; read_line _yn "  ${BOLD}Включить Smart Limiter December 2026? [Y/n]:${NC} "
    [[ "$_yn" =~ ^[nN] ]] && { log_info "Отменено"; return 0; }

    if [ "${IOS2_FIX_ENABLED:-false}" = "true" ]; then
        IOS2_FIX_ENABLED="false"
        nft delete table inet "${IOS2_NFT_TABLE}" 2>/dev/null || true
        log_info "iOS Fix v2 отключён (Smart Limiter December 2026 его заменяет)"
    fi

    [ "$_zapret_was_running" = "true" ] && zapret2_yield

    local _prev_mode="${NFT_MODE:-classic}"
    NFT_MODE="smart_dec2026"
    # Не затираем уже настроенные пользователем NFT_DEC2026_* — лишь проверяем целостность.
    if ! nft_dec2026_validate; then
        NFT_DEC2026_ACTION="$NFT_DEC2026_DEFAULT_ACTION"
        NFT_DEC2026_BURST="$NFT_DEC2026_DEFAULT_BURST"
        NFT_DEC2026_BURST_WINDOW_MS="$NFT_DEC2026_DEFAULT_BURST_WINDOW_MS"
        NFT_DEC2026_WINDOW_MS="$NFT_DEC2026_DEFAULT_WINDOW_MS"
        NFT_DEC2026_IDLE_RESET_MID_MS="$NFT_DEC2026_DEFAULT_IDLE_RESET_MID_MS"
        NFT_DEC2026_BURST_MID="$NFT_DEC2026_DEFAULT_BURST_MID"
        NFT_DEC2026_IDLE_RESET_MS="$NFT_DEC2026_DEFAULT_IDLE_RESET_MS"
        NFT_DEC2026_IOS_MODE="$NFT_DEC2026_DEFAULT_IOS_MODE"
        NFT_DEC2026_IOS_MSS="$NFT_DEC2026_DEFAULT_IOS_MSS"
        NFT_DEC2026_IOS_DETECT="$NFT_DEC2026_DEFAULT_IOS_DETECT"
    fi
    save_nft_settings
    if ! apply_nft_rules; then
        NFT_MODE="$_prev_mode"
        save_nft_settings
        log_error "Не удалось применить правила"
        if [ "$_zapret_was_running" = "true" ]; then
            log_info "Возвращаю Zapret2..."
            zapret2_start_existing || true
        fi
        return 1
    fi
    install_nft_service || true

    echo ""
    log_success "Smart Limiter December 2026 активирован"
}

# ── Smart режим: включение ────────────────────────────────────
enable_smart_mode() {
    echo ""
    echo -e "  ${BOLD}NFT Smart By-MEKO${NC}"
    echo ""
    echo -e "  ${DIM}Как работает:${NC}"
    echo -e "  ${DIM}  • iOS определяется по TCP fingerprint (точнее TTL, доступен как альтернатива)${NC}"
    echo -e "  ${DIM}  • iOS: лимит не действует вовсе — ложные срабатывания не бьют по iOS-клиентам${NC}"
    echo -e "  ${DIM}  • Остальные:    строгий лимит 54/minute burst 1${NC}"
    echo -e "  ${DIM}  • REJECT вместо DROP — клиент получает RST и${NC}"
    echo -e "  ${DIM}    переподключается мгновенно (3-8 сек вместо 10-20)${NC}"
    echo -e "  ${DIM}  • Один порт для всех клиентов — iOS Fix v2 не нужен${NC}"
    echo -e "  ${DIM}  • MSS (client_mss) не нужен${NC}"
    echo ""

    # Предупреждение если iOS Fix v2 активен
    if [ "${IOS2_FIX_ENABLED:-false}" = "true" ]; then
        echo -e "  ${YELLOW}⚠ iOS Fix v2 сейчас активен (порт ${IOS2_EXTERNAL_PORT}).${NC}"
        echo -e "  ${YELLOW}  Smart режим заменяет его — iOS Fix v2 будет отключён.${NC}"
        echo ""
    fi

    # Zapret2 и лимитер фильтруют один трафик — оставляем что-то одно.
    local _zapret_was_running="false"
    if zapret2_is_running || zapret2_in_effect 2>/dev/null; then
        _zapret_was_running="true"
        echo -e "  ${YELLOW}⚠ Zapret2 сейчас работает — Smart режим его заменит и остановит.${NC}"
        echo ""
    fi

    local _yn; read_line _yn "  ${BOLD}Включить Smart режим? [Y/n]:${NC} "
    [[ "$_yn" =~ ^[nN] ]] && { log_info "Отменено"; return 0; }

    # Отключаем iOS Fix v2 если был
    if [ "${IOS2_FIX_ENABLED:-false}" = "true" ]; then
        IOS2_FIX_ENABLED="false"
        nft delete table inet "${IOS2_NFT_TABLE}" 2>/dev/null || true
        log_info "iOS Fix v2 отключён (Smart режим его заменяет)"
    fi

    [ "$_zapret_was_running" = "true" ] && zapret2_yield

    apply_nft_preset smart
    save_nft_settings
    if ! apply_nft_rules; then
        log_error "Не удалось применить правила"
        # Симметрично откату в zapret2_install: если Smart не поднялся,
        # возвращаем то, что ради него остановили, а не оставляем сервер
        # вообще без защиты.
        if [ "$_zapret_was_running" = "true" ]; then
            log_info "Возвращаю Zapret2..."
            zapret2_start_existing || true
        fi
        return 1
    fi
    install_nft_service || true

    echo ""
    log_success "Smart режим активирован"
    echo ""
    echo -e "  ${BOLD}Что изменилось:${NC}"
    echo -e "    ${GREEN}${SYM_CHECK}${NC} iOS и Android на одном порту ${PROXY_PORT}"
    echo -e "    ${GREEN}${SYM_CHECK}${NC} REJECT вместо DROP — быстрый reconnect"
    echo -e "    ${GREEN}${SYM_CHECK}${NC} iOS Fix v2 / отдельный порт не нужен"
    echo -e "    ${GREEN}${SYM_CHECK}${NC} client_mss в конфиге не нужен"
    echo ""
}

# ── iOS Fix v1 — TCP keepalive ────────────────────────────────
ios_fix_apply() {
    echo ""
    echo -e "  ${BOLD}Фикс для iOS (вариант 1) — TCP keepalive${NC}"; echo ""
    echo -e "  ${DIM}Ускоряет обнаружение мёртвых сокетов через sysctl.${NC}"
    echo -e "  ${DIM}Подходит если iOS-клиенты после фона не могут переподключиться.${NC}"; echo ""

    local _cur_time _cur_intvl _cur_probes
    _cur_time=$(sysctl -n net.ipv4.tcp_keepalive_time 2>/dev/null)
    _cur_intvl=$(sysctl -n net.ipv4.tcp_keepalive_intvl 2>/dev/null)
    _cur_probes=$(sysctl -n net.ipv4.tcp_keepalive_probes 2>/dev/null)

    echo -e "  ${BOLD}Текущие значения ядра:${NC}"
    echo -e "    tcp_keepalive_time   = ${_cur_time:-?}  ${DIM}(дефолт: 7200)${NC}"
    echo -e "    tcp_keepalive_intvl  = ${_cur_intvl:-?}  ${DIM}(дефолт: 75)${NC}"
    echo -e "    tcp_keepalive_probes = ${_cur_probes:-?}  ${DIM}(дефолт: 9)${NC}"; echo ""

    echo -e "  ${BOLD}Параметры фикса (Enter = оставить текущее):${NC}"
    echo -en "    tcp_keepalive_time   [${IOS_KA_TIME}]: "
    local _t; read_line _t; [[ "$_t" =~ ^[0-9]+$ ]] && IOS_KA_TIME="$_t"
    echo -en "    tcp_keepalive_intvl  [${IOS_KA_INTVL}]: "
    local _i; read_line _i; [[ "$_i" =~ ^[0-9]+$ ]] && IOS_KA_INTVL="$_i"
    echo -en "    tcp_keepalive_probes [${IOS_KA_PROBES}]: "
    local _p; read_line _p; [[ "$_p" =~ ^[0-9]+$ ]] && IOS_KA_PROBES="$_p"

    local _detect=$(( IOS_KA_TIME + IOS_KA_INTVL * IOS_KA_PROBES ))
    echo ""
    echo -e "  ${DIM}Мёртвый коннект будет рваться за ~${_detect} сек${NC}"
    echo -e "  ${DIM}  ${IOS_KA_TIME}с тишины → проба каждые ${IOS_KA_INTVL}с × ${IOS_KA_PROBES} попыток → RST${NC}"; echo ""

    if [ -f "$IOS_SYSCTL_FILE" ]; then
        echo -e "  ${YELLOW}Файл ${IOS_SYSCTL_FILE} уже существует.${NC}"
        echo -en "  ${BOLD}Перезаписать? [Y/n]:${NC} "
    else
        echo -en "  ${BOLD}Применить фикс? [Y/n]:${NC} "
    fi
    local _confirm; read_line _confirm
    [[ "$_confirm" =~ ^[nN] ]] && { log_info "Отменено"; return 0; }

    # Сохраняем оригиналы если ещё не сохранены
    if [ -z "$IOS_ORIG_TIME" ]; then
        IOS_ORIG_TIME=$(sysctl -n net.ipv4.tcp_keepalive_time 2>/dev/null || echo "7200")
        IOS_ORIG_INTVL=$(sysctl -n net.ipv4.tcp_keepalive_intvl 2>/dev/null || echo "75")
        IOS_ORIG_PROBES=$(sysctl -n net.ipv4.tcp_keepalive_probes 2>/dev/null || echo "9")
        log_info "Сохранены оригинальные значения: time=${IOS_ORIG_TIME} intvl=${IOS_ORIG_INTVL} probes=${IOS_ORIG_PROBES}"
    fi

    cat > "$IOS_SYSCTL_FILE" << SYSEOF
# MTProxyL: iOS Fix v1 — TCP keepalive
net.ipv4.tcp_keepalive_time = ${IOS_KA_TIME}
net.ipv4.tcp_keepalive_intvl = ${IOS_KA_INTVL}
net.ipv4.tcp_keepalive_probes = ${IOS_KA_PROBES}
SYSEOF

    if sysctl --system &>/dev/null; then
        log_success "sysctl применён"
    else
        log_warn "sysctl --system вернул ошибку, применяем вручную"
        sysctl -w "net.ipv4.tcp_keepalive_time=${IOS_KA_TIME}" 2>/dev/null || true
        sysctl -w "net.ipv4.tcp_keepalive_intvl=${IOS_KA_INTVL}" 2>/dev/null || true
        sysctl -w "net.ipv4.tcp_keepalive_probes=${IOS_KA_PROBES}" 2>/dev/null || true
    fi

    local _new_time _new_intvl _new_probes
    _new_time=$(sysctl -n net.ipv4.tcp_keepalive_time 2>/dev/null)
    _new_intvl=$(sysctl -n net.ipv4.tcp_keepalive_intvl 2>/dev/null)
    _new_probes=$(sysctl -n net.ipv4.tcp_keepalive_probes 2>/dev/null)
    echo ""
    echo -e "  ${BOLD}Новые значения ядра:${NC}"
    echo -e "    tcp_keepalive_time   = ${_new_time}"
    echo -e "    tcp_keepalive_intvl  = ${_new_intvl}"
    echo -e "    tcp_keepalive_probes = ${_new_probes}"

    if [ "${_new_time}" = "${IOS_KA_TIME}" ] && [ "${_new_intvl}" = "${IOS_KA_INTVL}" ] && [ "${_new_probes}" = "${IOS_KA_PROBES}" ]; then
        log_success "iOS Fix v1 применён"
    else
        log_warn "Значения не совпадают с ожидаемыми — проверьте вручную"
    fi

    IOS_FIX_ENABLED="true"
    save_nft_settings
}

ios_fix_remove() {
    local force="${1:-false}"

    echo ""
    if [ ! -f "$IOS_SYSCTL_FILE" ]; then
        log_info "iOS Fix v1 не установлен"
        IOS_FIX_ENABLED="false"
        save_nft_settings
        return 0
    fi

    if [ "$force" != "true" ]; then
        echo -e "  ${BOLD}Откат фикса для iOS (вариант 1)${NC}"; echo ""
        echo -e "  ${DIM}Будет удалён: ${IOS_SYSCTL_FILE}${NC}"
        echo -e "  ${DIM}Значения ядра будут восстановлены к тем, которые были до применения фикса.${NC}"; echo ""
        local _confirm; read_line _confirm "  ${BOLD}Продолжить? [Y/n]:${NC} "
        [[ "$_confirm" =~ ^[nN] ]] && { log_info "Отменено"; return 0; }
    fi

    rm -f "$IOS_SYSCTL_FILE"

    local _rt="${IOS_ORIG_TIME:-7200}"
    local _ri="${IOS_ORIG_INTVL:-75}"
    local _rp="${IOS_ORIG_PROBES:-9}"

    log_info "Восстановление значений: time=${_rt} intvl=${_ri} probes=${_rp}"
    sysctl -w "net.ipv4.tcp_keepalive_time=${_rt}" &>/dev/null || true
    sysctl -w "net.ipv4.tcp_keepalive_intvl=${_ri}" &>/dev/null || true
    sysctl -w "net.ipv4.tcp_keepalive_probes=${_rp}" &>/dev/null || true
    sysctl --system &>/dev/null || true

    if [ "$force" != "true" ]; then
        local _time _intvl _probes
        _time=$(sysctl -n net.ipv4.tcp_keepalive_time 2>/dev/null)
        _intvl=$(sysctl -n net.ipv4.tcp_keepalive_intvl 2>/dev/null)
        _probes=$(sysctl -n net.ipv4.tcp_keepalive_probes 2>/dev/null)
        echo ""
        echo -e "  ${BOLD}Текущие значения ядра:${NC}"
        echo -e "    tcp_keepalive_time   = ${_time}"
        echo -e "    tcp_keepalive_intvl  = ${_intvl}"
        echo -e "    tcp_keepalive_probes = ${_probes}"
    fi

    log_success "iOS Fix v1 откачен (восстановлены: time=${_rt} intvl=${_ri} probes=${_rp})"
    IOS_FIX_ENABLED="false"
    IOS_ORIG_TIME=""; IOS_ORIG_INTVL=""; IOS_ORIG_PROBES=""
    save_nft_settings
}

# ── iOS Fix v2 — MSS + redirect ──────────────────────────────
_ios2_check_client_mss() {
    local _cfg; _cfg=$(engine_config_path)
    if [ -f "$_cfg" ] && grep -qE '^client_mss[[:space:]]*=' "$_cfg" 2>/dev/null; then
        echo ""
        echo -e "  ${RED}${BOLD}⚠ ВНИМАНИЕ!${NC}"
        echo -e "  ${RED}В конфиге обнаружен параметр client_mss${NC}"
        echo -e "  ${YELLOW}Fix v2 использует MSS через nftables.${NC}"
        echo -e "  ${YELLOW}client_mss в конфиге задаёт MSS на ВСЕ соединения — конфликт!${NC}"
        echo ""
        echo -e "  ${BOLD}Решение:${NC} уберите client_mss из конфига через:"
        echo -e "  ${CYAN}mtproxyl expert clear client_mss${NC}"
        echo -e "  ${CYAN}mtproxyl restart${NC}"
        echo ""
        local _proceed; read_line _proceed "  ${BOLD}Продолжить всё равно? [y/N]:${NC} "
        [[ "$_proceed" =~ ^[yY] ]] || return 1
    fi
    return 0
}

ios2_fix_apply() {
    # Предупреждение если Smart режим
    if [ "$NFT_MODE" = "smart" ]; then
        echo ""
        echo -e "  ${YELLOW}⚠ Smart режим активен — iOS Fix v2 не нужен.${NC}"
        echo -e "  ${DIM}Smart режим автоматически разделяет iOS и Android на одном порту.${NC}"
        echo ""
        local _force; read_line _force "  ${BOLD}Всё равно включить iOS Fix v2? [y/N]:${NC} "
        [[ "$_force" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }
    fi

    local _target="${IOS2_TARGET_PORT:-${PROXY_PORT:-443}}"
    [ -z "${PROXY_PORT:-}" ] && { log_error "Порт прокси не определён — запустите прокси хотя бы раз"; return 1; }
    [[ "${IOS2_EXTERNAL_PORT}" =~ ^[0-9]+$ ]] && [ "${IOS2_EXTERNAL_PORT}" -ge 1 ] && [ "${IOS2_EXTERNAL_PORT}" -le 65535 ] || { log_error "Некорректный iOS-порт"; return 1; }
    [ "${IOS2_EXTERNAL_PORT}" = "${_target}" ] && { log_error "iOS-порт не должен совпадать с основным"; return 1; }
    [[ "${IOS2_MSS}" =~ ^[0-9]+$ ]] && [ "${IOS2_MSS}" -ge 88 ] && [ "${IOS2_MSS}" -le 4096 ] || { log_error "MSS должен быть в диапазоне 88..4096"; return 1; }

    echo ""
    echo -e "  ${BOLD}Фикс для iOS вариант 2 (MSS + redirect)${NC}"; echo ""
    echo -e "  ${DIM}Создаёт отдельный порт для iOS-клиентов.${NC}"
    echo -e "  ${DIM}Входящий SYN получает MSS=${IOS2_MSS},${NC}"
    echo -e "  ${DIM}затем трафик редиректится на основной порт.${NC}"; echo ""
    echo -e "    Внешний порт iOS: ${BOLD}${IOS2_EXTERNAL_PORT}${NC}"
    echo -e "    Основной порт:    ${_target}"
    echo -e "    MSS:              ${IOS2_MSS}"; echo ""

    _ios2_check_client_mss || return 0

    local _confirm; read_line _confirm "  ${BOLD}Применить? [Y/n]:${NC} "
    [[ "$_confirm" =~ ^[nN] ]] && { log_info "Отменено"; return 0; }

    IOS2_FIX_ENABLED="true"
    IOS2_TARGET_PORT="${_target}"
    save_nft_settings
    apply_nft_rules || return 1
    [ "${NFT_ENABLED:-false}" = "true" ] && install_nft_service

    log_success "iOS Fix v2 применён: порт ${IOS2_EXTERNAL_PORT} → ${_target} (MSS=${IOS2_MSS})"
    echo ""
    echo -e "  ${BOLD}═══════════════════════════════════════════${NC}"
    echo -e "  ${BOLD}Инструкция для пользователей iOS:${NC}"
    echo -e "  ${DIM}───────────────────────────────────────────${NC}"
    echo -e "  Замените порт ${_target} на ${IOS2_EXTERNAL_PORT} в ссылке:"
    echo ""
    echo -e "  ${DIM}Было:${NC}  tg://proxy?server=IP&${RED}port=${_target}${NC}&secret=..."
    echo -e "  ${DIM}Стало:${NC} tg://proxy?server=IP&${GREEN}port=${IOS2_EXTERNAL_PORT}${NC}&secret=..."
    echo ""
    echo -e "  ${DIM}Secret и IP остаются прежними.${NC}"
    echo -e "  ${DIM}Android и Desktop — основной порт ${_target}.${NC}"
    echo -e "  ${BOLD}═══════════════════════════════════════════${NC}"
    echo ""
    echo -e "  ${YELLOW}${BOLD}⚠ Откройте порт ${IOS2_EXTERNAL_PORT} в фаерволе!${NC}"
}

ios2_fix_remove() {
    local force="${1:-false}"

    echo ""
    if [ "${IOS2_FIX_ENABLED:-false}" != "true" ]; then
        log_info "iOS Fix v2 не установлен"; return 0; fi

    if [ "$force" != "true" ]; then
        echo -e "  ${BOLD}Отключение iOS Fix v2${NC}"; echo ""
        echo -e "  ${DIM}Редирект ${IOS2_EXTERNAL_PORT} → ${IOS2_TARGET_PORT:-${PROXY_PORT:-443}} будет удалён.${NC}"; echo ""
        local _confirm; read_line _confirm "  ${BOLD}Продолжить? [Y/n]:${NC} "
        [[ "$_confirm" =~ ^[nN] ]] && { log_info "Отменено"; return 0; }
    fi

    IOS2_FIX_ENABLED="false"
    save_nft_settings
    apply_nft_rules || true
    [ "${NFT_ENABLED:-false}" = "true" ] && install_nft_service
    nft delete table inet "${IOS2_NFT_TABLE}" 2>/dev/null || true
    log_success "iOS Fix v2 отключён"
}

# ── Доп. правила ─────────────────────────────────────────────
nft_extra_add() {
    local _port="$1" _ip="${2:-}" _rate="${3:-1/second}" _burst="${4:-1}"
    [[ "$_port" =~ ^[0-9]+$ ]] && [ "$_port" -ge 1 ] && [ "$_port" -le 65535 ] || {
        log_error "Некорректный порт"; return 1; }
    NFT_EXTRA_COUNT=$((NFT_EXTRA_COUNT + 1))
    local _idx=$NFT_EXTRA_COUNT
    NFT_EXTRA_PORT[$_idx]="$_port"
    NFT_EXTRA_IP[$_idx]="$_ip"
    NFT_EXTRA_RATE[$_idx]="$_rate"
    NFT_EXTRA_BURST[$_idx]="$_burst"
    save_nft_settings
    log_success "Доп. правило #${_idx}: порт=${_port}$([ -n "$_ip" ] && echo " ip=${_ip}") rate=${_rate} burst=${_burst}"
}

nft_extra_remove() {
    local _idx="$1"
    [[ "$_idx" =~ ^[0-9]+$ ]] && [ "$_idx" -ge 1 ] && [ "$_idx" -le "$NFT_EXTRA_COUNT" ] || {
        log_error "Некорректный номер"; return 1; }
    local _i
    for _i in $(seq "$_idx" $((NFT_EXTRA_COUNT - 1))); do
        local _next=$((_i + 1))
        NFT_EXTRA_PORT[$_i]="${NFT_EXTRA_PORT[$_next]:-}"
        NFT_EXTRA_IP[$_i]="${NFT_EXTRA_IP[$_next]:-}"
        NFT_EXTRA_RATE[$_i]="${NFT_EXTRA_RATE[$_next]:-}"
        NFT_EXTRA_BURST[$_i]="${NFT_EXTRA_BURST[$_next]:-}"
    done
    unset "NFT_EXTRA_PORT[$NFT_EXTRA_COUNT]" "NFT_EXTRA_IP[$NFT_EXTRA_COUNT]"
    unset "NFT_EXTRA_RATE[$NFT_EXTRA_COUNT]" "NFT_EXTRA_BURST[$NFT_EXTRA_COUNT]"
    NFT_EXTRA_COUNT=$((NFT_EXTRA_COUNT - 1))
    save_nft_settings
    log_success "Доп. правило удалено"
}

# ── Базовая сетевая оптимизация ───────────────────────────────
meko_opt_status() {
    if [ -f "$MEKO_OPT_FILE" ]; then
        local _ka _ki _kp
        _ka=$(sysctl -n net.ipv4.tcp_keepalive_time 2>/dev/null)
        _ki=$(sysctl -n net.ipv4.tcp_keepalive_intvl 2>/dev/null)
        _kp=$(sysctl -n net.ipv4.tcp_keepalive_probes 2>/dev/null)
        echo -e "${GREEN}применена${NC} (keepalive: ${_ka}s/${_ki}s×${_kp}, BBR)"
    else
        echo -e "${DIM}не применена${NC}"
    fi
}

meko_opt_apply() {
    echo ""
    echo -e "  ${BRIGHT_CYAN}${BOLD}Базовая сетевая оптимизация${NC}"
    echo ""
    echo -e "  ${DIM}Применяет набор базовых sysctl-параметров сети:${NC}"
    echo ""
    echo -e "  ${BOLD}TCP keepalive${NC} — ускоряет обнаружение мёртвых сокетов:"
    echo -e "    tcp_keepalive_time   = ${YELLOW}45${NC}      ${DIM}(текущее: $(sysctl -n net.ipv4.tcp_keepalive_time 2>/dev/null), дефолт: 7200)${NC}"
    echo -e "    tcp_keepalive_intvl  = ${YELLOW}15${NC}      ${DIM}(текущее: $(sysctl -n net.ipv4.tcp_keepalive_intvl 2>/dev/null), дефолт: 75)${NC}"
    echo -e "    tcp_keepalive_probes = ${YELLOW}3${NC}       ${DIM}(текущее: $(sysctl -n net.ipv4.tcp_keepalive_probes 2>/dev/null), дефолт: 9)${NC}"
    echo ""
    echo -e "  ${BOLD}Сетевые очереди:${NC}"
    echo -e "    net.core.somaxconn           = ${YELLOW}65535${NC}   ${DIM}(текущее: $(sysctl -n net.core.somaxconn 2>/dev/null))${NC}"
    echo -e "    net.ipv4.tcp_max_syn_backlog  = ${YELLOW}65535${NC}   ${DIM}(текущее: $(sysctl -n net.ipv4.tcp_max_syn_backlog 2>/dev/null))${NC}"
    echo -e "    net.core.netdev_max_backlog   = ${YELLOW}65535${NC}   ${DIM}(текущее: $(sysctl -n net.core.netdev_max_backlog 2>/dev/null))${NC}"
    echo ""
    echo -e "  ${BOLD}Производительность:${NC}"
    echo -e "    net.ipv4.tcp_fastopen           = ${YELLOW}3${NC}       ${DIM}(текущее: $(sysctl -n net.ipv4.tcp_fastopen 2>/dev/null))${NC}"
    echo -e "    fs.file-max                     = ${YELLOW}2097152${NC} ${DIM}(текущее: $(sysctl -n fs.file-max 2>/dev/null))${NC}"
    echo -e "    net.core.default_qdisc          = ${YELLOW}fq${NC}      ${DIM}(текущее: $(sysctl -n net.core.default_qdisc 2>/dev/null))${NC}"
    echo -e "    net.ipv4.tcp_congestion_control = ${YELLOW}bbr${NC}     ${DIM}(текущее: $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null))${NC}"
    echo ""
    echo -e "  ${DIM}Все текущие значения будут сохранены для полного отката.${NC}"
    echo ""

    if [ -f "$MEKO_OPT_FILE" ]; then
        echo -e "  ${YELLOW}Оптимизация уже применена. Применить заново?${NC}"
        echo -en "  ${BOLD}Продолжить? [Y/n]:${NC} "
    else
        echo -en "  ${BOLD}Применить оптимизацию? [Y/n]:${NC} "
    fi
    local _confirm; read_line _confirm
    [[ "$_confirm" =~ ^[nN] ]] && { log_info "Отменено"; return 0; }

    if [ -z "$MEKO_ORIG_KEEPALIVE_TIME" ]; then
        MEKO_ORIG_KEEPALIVE_TIME=$(sysctl -n net.ipv4.tcp_keepalive_time 2>/dev/null || echo "7200")
        MEKO_ORIG_KEEPALIVE_INTVL=$(sysctl -n net.ipv4.tcp_keepalive_intvl 2>/dev/null || echo "75")
        MEKO_ORIG_KEEPALIVE_PROBES=$(sysctl -n net.ipv4.tcp_keepalive_probes 2>/dev/null || echo "9")
        MEKO_ORIG_SOMAXCONN=$(sysctl -n net.core.somaxconn 2>/dev/null || echo "4096")
        MEKO_ORIG_TCP_MAX_SYN_BACKLOG=$(sysctl -n net.ipv4.tcp_max_syn_backlog 2>/dev/null || echo "512")
        MEKO_ORIG_NETDEV_MAX_BACKLOG=$(sysctl -n net.core.netdev_max_backlog 2>/dev/null || echo "1000")
        MEKO_ORIG_TCP_FASTOPEN=$(sysctl -n net.ipv4.tcp_fastopen 2>/dev/null || echo "1")
        MEKO_ORIG_FILE_MAX=$(sysctl -n fs.file-max 2>/dev/null || echo "65536")
        MEKO_ORIG_DEFAULT_QDISC=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "pfifo_fast")
        MEKO_ORIG_TCP_CONGESTION=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "cubic")
        log_info "Сохранены оригинальные значения для отката"
    fi

    cat > "$MEKO_OPT_FILE" << 'SYSEOF'
# MTProxyL: базовая сетевая оптимизация
net.ipv4.tcp_keepalive_time = 45
net.ipv4.tcp_keepalive_intvl = 15
net.ipv4.tcp_keepalive_probes = 3
net.core.somaxconn = 65535
net.ipv4.tcp_max_syn_backlog = 65535
net.core.netdev_max_backlog = 65535
net.ipv4.tcp_fastopen = 3
fs.file-max = 2097152
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
SYSEOF

    if sysctl --system &>/dev/null; then
        log_success "sysctl применён"
    else
        log_warn "sysctl --system вернул ошибку, применяем вручную"
        sysctl -w net.ipv4.tcp_keepalive_time=45 2>/dev/null || true
        sysctl -w net.ipv4.tcp_keepalive_intvl=15 2>/dev/null || true
        sysctl -w net.ipv4.tcp_keepalive_probes=3 2>/dev/null || true
        sysctl -w net.core.somaxconn=65535 2>/dev/null || true
        sysctl -w net.ipv4.tcp_max_syn_backlog=65535 2>/dev/null || true
        sysctl -w net.core.netdev_max_backlog=65535 2>/dev/null || true
        sysctl -w net.ipv4.tcp_fastopen=3 2>/dev/null || true
        sysctl -w fs.file-max=2097152 2>/dev/null || true
        sysctl -w net.core.default_qdisc=fq 2>/dev/null || true
        sysctl -w net.ipv4.tcp_congestion_control=bbr 2>/dev/null || true
    fi

    echo ""
    echo -e "  ${BOLD}Применённые значения:${NC}"
    echo -e "    tcp_keepalive_time   = $(sysctl -n net.ipv4.tcp_keepalive_time 2>/dev/null)"
    echo -e "    tcp_keepalive_intvl  = $(sysctl -n net.ipv4.tcp_keepalive_intvl 2>/dev/null)"
    echo -e "    tcp_keepalive_probes = $(sysctl -n net.ipv4.tcp_keepalive_probes 2>/dev/null)"
    echo -e "    somaxconn            = $(sysctl -n net.core.somaxconn 2>/dev/null)"
    echo -e "    congestion_control   = $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)"

    MEKO_OPT_APPLIED="true"
    save_nft_settings
    echo ""
    log_success "Базовая сетевая оптимизация применена"
    echo -e "  ${DIM}Для отката: меню NFT → [11] Базовая сетевая оптимизация → Откатить${NC}"
}

meko_opt_remove() {
    echo ""
    if [ ! -f "$MEKO_OPT_FILE" ]; then
        log_info "Базовая сетевая оптимизация не установлена"
        MEKO_OPT_APPLIED="false"
        save_nft_settings
        return 0
    fi

    echo -e "  ${BOLD}Откат базовой сетевой оптимизации${NC}"; echo ""
    echo -e "  ${DIM}Будет удалён: ${MEKO_OPT_FILE}${NC}"
    echo -e "  ${DIM}Значения будут восстановлены к тем, что были до применения:${NC}"
    echo ""
    echo -e "    tcp_keepalive_time   → ${MEKO_ORIG_KEEPALIVE_TIME:-7200}"
    echo -e "    tcp_keepalive_intvl  → ${MEKO_ORIG_KEEPALIVE_INTVL:-75}"
    echo -e "    tcp_keepalive_probes → ${MEKO_ORIG_KEEPALIVE_PROBES:-9}"
    echo -e "    somaxconn            → ${MEKO_ORIG_SOMAXCONN:-4096}"
    echo -e "    tcp_max_syn_backlog  → ${MEKO_ORIG_TCP_MAX_SYN_BACKLOG:-512}"
    echo -e "    netdev_max_backlog   → ${MEKO_ORIG_NETDEV_MAX_BACKLOG:-1000}"
    echo -e "    tcp_fastopen         → ${MEKO_ORIG_TCP_FASTOPEN:-1}"
    echo -e "    file-max             → ${MEKO_ORIG_FILE_MAX:-65536}"
    echo -e "    default_qdisc        → ${MEKO_ORIG_DEFAULT_QDISC:-pfifo_fast}"
    echo -e "    congestion_control   → ${MEKO_ORIG_TCP_CONGESTION:-cubic}"
    echo ""
    local _confirm; read_line _confirm "  ${BOLD}Продолжить? [Y/n]:${NC} "
    [[ "$_confirm" =~ ^[nN] ]] && { log_info "Отменено"; return 0; }

    rm -f "$MEKO_OPT_FILE"
    sysctl -w "net.ipv4.tcp_keepalive_time=${MEKO_ORIG_KEEPALIVE_TIME:-7200}" &>/dev/null || true
    sysctl -w "net.ipv4.tcp_keepalive_intvl=${MEKO_ORIG_KEEPALIVE_INTVL:-75}" &>/dev/null || true
    sysctl -w "net.ipv4.tcp_keepalive_probes=${MEKO_ORIG_KEEPALIVE_PROBES:-9}" &>/dev/null || true
    sysctl -w "net.core.somaxconn=${MEKO_ORIG_SOMAXCONN:-4096}" &>/dev/null || true
    sysctl -w "net.ipv4.tcp_max_syn_backlog=${MEKO_ORIG_TCP_MAX_SYN_BACKLOG:-512}" &>/dev/null || true
    sysctl -w "net.core.netdev_max_backlog=${MEKO_ORIG_NETDEV_MAX_BACKLOG:-1000}" &>/dev/null || true
    sysctl -w "net.ipv4.tcp_fastopen=${MEKO_ORIG_TCP_FASTOPEN:-1}" &>/dev/null || true
    sysctl -w "fs.file-max=${MEKO_ORIG_FILE_MAX:-65536}" &>/dev/null || true
    sysctl -w "net.core.default_qdisc=${MEKO_ORIG_DEFAULT_QDISC:-pfifo_fast}" &>/dev/null || true
    sysctl -w "net.ipv4.tcp_congestion_control=${MEKO_ORIG_TCP_CONGESTION:-cubic}" &>/dev/null || true
    sysctl --system &>/dev/null || true

    MEKO_ORIG_KEEPALIVE_TIME=""; MEKO_ORIG_KEEPALIVE_INTVL=""; MEKO_ORIG_KEEPALIVE_PROBES=""
    MEKO_ORIG_SOMAXCONN=""; MEKO_ORIG_TCP_MAX_SYN_BACKLOG=""; MEKO_ORIG_NETDEV_MAX_BACKLOG=""
    MEKO_ORIG_TCP_FASTOPEN=""; MEKO_ORIG_FILE_MAX=""
    MEKO_ORIG_DEFAULT_QDISC=""; MEKO_ORIG_TCP_CONGESTION=""
    MEKO_OPT_APPLIED="false"
    save_nft_settings

    echo ""
    echo -e "  ${BOLD}Текущие значения после отката:${NC}"
    echo -e "    tcp_keepalive_time   = $(sysctl -n net.ipv4.tcp_keepalive_time 2>/dev/null)"
    echo -e "    tcp_keepalive_intvl  = $(sysctl -n net.ipv4.tcp_keepalive_intvl 2>/dev/null)"
    echo -e "    congestion_control   = $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)"
    echo ""
    log_success "Базовая сетевая оптимизация откачена"
}

# ── Полная очистка при удалении MTProxyL ──────────────────────
nft_full_cleanup() {
    remove_nft_rules 2>/dev/null || true
    remove_nft_service 2>/dev/null || true
    ios_fix_remove true 2>/dev/null || true
    ios2_fix_remove true 2>/dev/null || true
    zapret2_full_cleanup 2>/dev/null || true
    # Откат базовой сетевой оптимизации при удалении
    if [ -f "${MEKO_OPT_FILE}" ]; then
        rm -f "$MEKO_OPT_FILE"
        sysctl -w "net.ipv4.tcp_keepalive_time=${MEKO_ORIG_KEEPALIVE_TIME:-7200}" &>/dev/null || true
        sysctl -w "net.ipv4.tcp_keepalive_intvl=${MEKO_ORIG_KEEPALIVE_INTVL:-75}" &>/dev/null || true
        sysctl -w "net.ipv4.tcp_keepalive_probes=${MEKO_ORIG_KEEPALIVE_PROBES:-9}" &>/dev/null || true
        sysctl -w "net.core.somaxconn=${MEKO_ORIG_SOMAXCONN:-4096}" &>/dev/null || true
        sysctl -w "net.ipv4.tcp_max_syn_backlog=${MEKO_ORIG_TCP_MAX_SYN_BACKLOG:-512}" &>/dev/null || true
        sysctl -w "net.core.netdev_max_backlog=${MEKO_ORIG_NETDEV_MAX_BACKLOG:-1000}" &>/dev/null || true
        sysctl -w "net.ipv4.tcp_fastopen=${MEKO_ORIG_TCP_FASTOPEN:-1}" &>/dev/null || true
        sysctl -w "fs.file-max=${MEKO_ORIG_FILE_MAX:-65536}" &>/dev/null || true
        sysctl -w "net.core.default_qdisc=${MEKO_ORIG_DEFAULT_QDISC:-pfifo_fast}" &>/dev/null || true
        sysctl -w "net.ipv4.tcp_congestion_control=${MEKO_ORIG_TCP_CONGESTION:-cubic}" &>/dev/null || true
        sysctl --system &>/dev/null || true
        log_info "Базовая сетевая оптимизация откачена"
    fi
    rm -f "$NFT_CONF"
}

show_nft_drop_counter() {
    local _table="${NFT_TABLE:-mtproxyl_limit}"
    local _ios2_table="${IOS2_NFT_TABLE:-mtproxyl_ios2}"
    local _z_table="${ZAPRET2_NFT_TABLE:-MTProtoL}"

    local _limiter_active="false"
    local _zapret_active="false"
    local _ios2_active="false"

    nft list table inet "$_table" &>/dev/null 2>&1 && _limiter_active="true"
    nft list table ip "$_z_table" &>/dev/null 2>&1 && _zapret_active="true"
    nft list table inet "$_ios2_table" &>/dev/null 2>&1 && _ios2_active="true"

    if [ "$_limiter_active" != "true" ] && [ "$_zapret_active" != "true" ] && [ "$_ios2_active" != "true" ]; then
        log_warn "Активных NFT правил не найдено"
        return 1
    fi

    echo ""
    if [ "$_zapret_active" = "true" ] && [ "$_limiter_active" = "true" ]; then
        echo -e "  ${BOLD}Счётчики всех активных правил (Zapret2 + SYN limiter) (Ctrl+C для выхода):${NC}"
    elif [ "$_zapret_active" = "true" ]; then
        echo -e "  ${BOLD}Счётчик правил Zapret2 (Ctrl+C для выхода):${NC}"
    elif [ "$NFT_MODE" = "smart_dec2026" ]; then
        echo -e "  ${BOLD}Счётчик правил Smart Limiter December 2026 (Ctrl+C для выхода):${NC}"
    elif [ "$NFT_MODE" = "smart" ]; then
        echo -e "  ${BOLD}Счётчик правил Smart By-MEKO (Ctrl+C для выхода):${NC}"
    else
        echo -e "  ${BOLD}Счётчик правил Classic (Ctrl+C для выхода):${NC}"
    fi
    echo ""

    local _watch_script
    _watch_script=$(mktemp /tmp/mtproxyl-watch.XXXXXX.sh)
    chmod +x "$_watch_script"

    cat > "$_watch_script" << WATCHEOF
#!/bin/sh
TABLE="${_table}"
IOS2_TABLE="${_ios2_table}"
ZTABLE="${_z_table}"

_has_output="false"

if nft list table ip "\$ZTABLE" >/dev/null 2>&1; then
    echo "=== Zapret2 (ip \$ZTABLE) ==="
    nft list table ip "\$ZTABLE" 2>/dev/null | grep -E 'counter|queue|notrack|ct mark' | sed 's/^/  /'
    _has_output="true"
fi

if nft list table inet "\$TABLE" >/dev/null 2>&1; then
    [ "\$_has_output" = "true" ] && echo ""
    if nft list chain inet "\$TABLE" syn_lim >/dev/null 2>&1; then
        echo "=== Smart Limiter December 2026 (inet \$TABLE) ==="
        for _ch in prerouting input forward syn_lim; do
            if nft list chain inet "\$TABLE" "\$_ch" >/dev/null 2>&1; then
                echo "  -- chain \$_ch --"
                nft list chain inet "\$TABLE" "\$_ch" 2>/dev/null | grep -E 'counter|comment' | sed 's/^/    /'
            fi
        done
    else
        echo "=== SYN limiter (inet \$TABLE / chain input) ==="
        nft list chain inet "\$TABLE" input 2>/dev/null | grep -E 'counter|comment' | sed 's/^/  /'
    fi
    _has_output="true"
fi

if nft list table inet "\$IOS2_TABLE" >/dev/null 2>&1; then
    [ "\$_has_output" = "true" ] && echo ""
    echo "=== iOS Fix v2 (inet \$IOS2_TABLE) ==="
    nft list table inet "\$IOS2_TABLE" 2>/dev/null | grep -E 'counter|comment' | sed 's/^/  /'
fi
WATCHEOF

    watch -n 2 "/bin/sh $_watch_script"
    rm -f "$_watch_script"
}

# ══════════════════════════════════════════════════════════════
#  Zapret2 MTProto fix для MTProxyL
# ══════════════════════════════════════════════════════════════

# Кто держит NFQUEUE: во второй колонке /proc/net/netfilter/nfnetlink_queue
# лежит netlink portid, который у nfqws/nfqws2 совпадает с PID процесса.
zapret2_queue_holder() {
    local _q="${1:-200}" _portid _pid _comm
    _portid=$(awk -v q="$_q" '$1 == q { print $2; exit }' /proc/net/netfilter/nfnetlink_queue 2>/dev/null)
    [ -n "$_portid" ] || return 1
    _pid="$_portid"
    if [ -r "/proc/${_pid}/comm" ]; then
        _comm=$(tr -d '\n' < "/proc/${_pid}/comm" 2>/dev/null)
        echo "${_comm:-?} (pid ${_pid})"
    else
        echo "процесс с portid ${_portid}"
    fi
}

# Снимаем свой экземпляр zapret2 до проверки занятости очереди: иначе
# работающий nfqws2 держит свою же очередь и установка переезжает на другую.
zapret2_free_own_queue() {
    zapret2_has_residue || return 0
    log_info "Найден работающий/остаточный экземпляр zapret2 — останавливаем перед установкой"
    zapret2_stop
    # Процессы вне systemd (запуск руками, оборванная установка)
    if pgrep -x nfqws2 >/dev/null 2>&1 || pgrep -f "$ZAPRET2_BIN" >/dev/null 2>&1; then
        pkill -x nfqws2 2>/dev/null || true
        pkill -f "$ZAPRET2_BIN" 2>/dev/null || true
        sleep 1
    fi
}

zapret2_find_free_queue() {
    local _start="${1:-200}"
    local _end="${2:-299}"
    local _q

    modprobe nfnetlink_queue 2>/dev/null || true

    for ((_q=_start; _q<=_end; _q++)); do
        if ! awk -v q="$_q" '$1 == q { found=1 } END { exit found ? 0 : 1 }' /proc/net/netfilter/nfnetlink_queue 2>/dev/null; then
            echo "$_q"
            return 0
        fi
    done
    return 1
}

# Число экземпляров nfqws2 из ZAPRET2_INSTANCES.
zapret2_instance_count() {
    { [ "$ZAPRET2_PROFILE" = v3 ] || [ "$ZAPRET2_PROFILE" = v4 ] || [ "$ZAPRET2_PROFILE" = v5 ]; } && { echo 1; return 0; }
    local _n="${ZAPRET2_INSTANCES:-auto}"
    if [[ "$_n" =~ ^[0-9]+$ ]] && [ "$_n" -ge 1 ]; then
        [ "$_n" -le 16 ] || _n=16
        echo "$_n"; return 0
    fi
    _n=$(nproc 2>/dev/null || echo 1)
    [[ "$_n" =~ ^[0-9]+$ ]] && [ "$_n" -ge 1 ] || _n=1
    [ "$_n" -le 8 ] || _n=8
    echo "$_n"
}

# Правило потолка пакетов перед очередью; пусто — потолок выключен.
zapret2_limit_match() {
    [ "$ZAPRET2_PROFILE" != v3 ] && [ "$ZAPRET2_PROFILE" != v4 ] && [ "$ZAPRET2_PROFILE" != v5 ] || return 0
    local _l="${ZAPRET2_QUEUE_LIMIT:-64}"
    [[ "$_l" =~ ^[0-9]+$ ]] && [ "$_l" -gt 0 ] || return 0
    echo "tcp flags & (fin | syn | rst) == 0 ct packets > ${_l}"
}

zapret2_validate_v3_bytes() {
    [[ "$1" =~ ^[0-9]{1,7}$ ]] && [ "$((10#$1))" -le 1048576 ]
}

# Бюджет v3 по направлению: ноль отключает потолок, старые конфиги получают 12 КиБ.
zapret2_v3_bytes_match() {
    local _direction="$1" _limit
    case "$_direction" in
        original) _limit="${ZAPRET2_V3_IN_BYTES:-$ZAPRET2_DEFAULT_V3_QUEUE_BYTES}" ;;
        reply) _limit="${ZAPRET2_V3_OUT_BYTES:-$ZAPRET2_DEFAULT_V3_QUEUE_BYTES}" ;;
        *) return 1 ;;
    esac
    zapret2_validate_v3_bytes "$_limit" || _limit="$ZAPRET2_DEFAULT_V3_QUEUE_BYTES"
    _limit=$((10#$_limit))
    [ "$_limit" -gt 0 ] || return 0
    printf 'ct %s bytes 0-%s' "$_direction" "$_limit"
}

# Служебные флаги не ограничиваем бюджетом: nfqws2 должен видеть закрытие потока.
_zapret2_v3_queue_rules() {
    local _table="$1" _chain="$2" _base="$3" _direction="$4" _bytes="$5" _queue="$6"
    nft "add rule ip $_table $_chain ${_base}ct direction $_direction tcp flags & (syn | fin | rst) != 0 counter queue num $_queue bypass" || return 1
    nft "add rule ip $_table $_chain ${_base}ct direction $_direction tcp flags & (syn | fin | rst) == 0 ${_bytes:+$_bytes }counter queue num $_queue bypass"
}

# Очереди для nft: «200» или «200-203».
zapret2_queue_spec() {
    local _n; _n=$(zapret2_instance_count)
    if [ "$_n" -gt 1 ]; then echo "${ZAPRET2_QNUM}-$(( ZAPRET2_QNUM + _n - 1 ))"; else echo "$ZAPRET2_QNUM"; fi
}

# Занята ли хоть одна очередь из N подряд, начиная с $1.
zapret2_range_in_use() {
    local _q="${1:-200}" _n="${2:-$(zapret2_instance_count)}" _i
    for ((_i = 0; _i < _n; _i++)); do
        zapret2_queue_in_use "$(( _q + _i ))" && return 0
    done
    return 1
}

# Свободный ряд из N очередей: сначала 250..299, потом 201..249.
zapret2_find_free_range() {
    local _n="${1:-$(zapret2_instance_count)}" _q
    for _q in $(seq 250 $(( 299 - _n + 1 ))) $(seq 201 249); do
        zapret2_range_in_use "$_q" "$_n" || { echo "$_q"; return 0; }
    done
    return 1
}

# Конфиг экземпляра: нулевой — прежний mtproto.conf, остальные — mtproto-N.conf.
zapret2_instance_conf() {
    if [ "${1:-0}" -eq 0 ]; then echo "$ZAPRET2_CONF"; else echo "${ZAPRET2_CONF%.conf}-${1}.conf"; fi
}

zapret2_queue_in_use() {
    local _q="${1:-200}"
    modprobe nfnetlink_queue 2>/dev/null || true
    awk -v q="$_q" '$1 == q { found=1 } END { exit found ? 0 : 1 }' /proc/net/netfilter/nfnetlink_queue 2>/dev/null
}

# Работает ли zapret2 прямо сейчас. В отличие от zapret2_has_residue, который
# срабатывает и на пустой каталог от прошлой установки.
zapret2_is_running() {
    systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null 2>&1 && return 0
    nft list table ip "${ZAPRET2_NFT_TABLE}" &>/dev/null 2>&1 && return 0
    pgrep -f "$ZAPRET2_BIN" >/dev/null 2>&1 && return 0
    return 1
}

zapret2_has_residue() {
    nft list table ip "${ZAPRET2_NFT_TABLE}" &>/dev/null 2>&1 && return 0
    systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null 2>&1 && return 0
    systemctl is-enabled "$ZAPRET2_SERVICE" &>/dev/null 2>&1 && return 0
    [ -f "/etc/systemd/system/${ZAPRET2_SERVICE}" ] && return 0
    [ -f "/usr/local/sbin/mtproxyl-zapret2-start.sh" ] && return 0
    [ -d "$ZAPRET2_DIR" ] && return 0
    [ -d "$ZAPRET2_ETC_DIR" ] && return 0
    pgrep -f "$ZAPRET2_BIN" >/dev/null 2>&1 && return 0
    pgrep -x nfqws2 >/dev/null 2>&1 && return 0
    return 1
}

# Zapret2 в деле — это установлен И работает. Остановленный zapret2 рядом с
# включённым лимитером — обычная замена одного другим, и переносить надо
# лимитер, а не zapret2.
zapret2_in_effect() {
    [ "${ZAPRET2_APPLIED:-false}" = "true" ] || return 1
    systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null 2>&1 && return 0
    [ "${ZAPRET2_SERVICE_ENABLED:-false}" = "true" ]
}

zapret2_status() {
    if [ "${ZAPRET2_APPLIED:-false}" != "true" ]; then
        echo -e "${DIM}не установлен${NC}"
        return
    fi
    if ! [ -x "$ZAPRET2_BIN" ]; then
        echo -e "${YELLOW}бинарник не найден${NC}"
        return
    fi
    if systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null 2>&1; then
        local _dbg=""
        [ "${ZAPRET2_DEBUG:-false}" = "true" ] && _dbg=" ${YELLOW}debug${NC}"
        local _extra=""
        [ -n "${ZAPRET2_EXTRA_PORTS:-}" ] && _extra=" ports=$(zapret2_filter_ports)"
        local _br=""
        zapret2_is_bridge_target && _br=" forward/${DETECT_BRIDGE_STRATEGY:-simple}"
        [ "${ZAPRET2_HOOK:-auto}" = "auto" ] || _br="${_br} hook=${ZAPRET2_HOOK}"
        local _params="len=${ZAPRET2_SPLIT_LEN} win=${ZAPRET2_WIN_SYNACK}/${ZAPRET2_WIN_ACK}"
        [ "$ZAPRET2_PROFILE" != v2 ] || _params="len=${ZAPRET2_V2_LEN} win=${ZAPRET2_V2_WIN}"
        if [ "$ZAPRET2_PROFILE" = v5 ]; then
            echo -e "${GREEN}активен${NC} (v5 для WEB: burst=${ZAPRET2_V5_BURST}/${ZAPRET2_V5_BURST_WINDOW}ms win=${ZAPRET2_V5_WINDOW}ms sh=${ZAPRET2_V5_SH_CHOP} iOS=${ZAPRET2_V5_IOS}${_extra}${_br})${_dbg}"
            return
        fi
        if [ "$ZAPRET2_PROFILE" = v4 ]; then
            echo -e "${GREEN}активен${NC} (v4 экспериментальный: hold=${ZAPRET2_V4_WIN} ack=${ZAPRET2_V4_ACK_WIN} sh=${ZAPRET2_V4_SPLIT}${_extra}${_br})${_dbg}"
            return
        fi
        if [ "$ZAPRET2_PROFILE" = v3 ]; then
            _params="hold=${ZAPRET2_V3_HOLD} total=${ZAPRET2_V3_TOTAL} sh=${ZAPRET2_V3_CHOP}"
            echo -e "${GREEN}активен${NC} (v3 ${_params}${_extra}${_br})${_dbg}"
            return
        fi
        echo -e "${GREEN}активен${NC} (${ZAPRET2_PROFILE} out-range=${ZAPRET2_OUT_RANGE} ${_params}${_extra}${_br})${_dbg}"
    else
        echo -e "${YELLOW}установлен, остановлен${NC}"
    fi
}

zapret2_detect_arch() {
    local _arch
    _arch=$(uname -m)
    case "$_arch" in
        x86_64)  echo "amd64" ;;
        aarch64) echo "arm64" ;;
        arm64)   echo "arm64" ;;
        *)       echo "" ;;
    esac
}

zapret2_check_bundle_config() {
    local _stage="$1" _conf _line
    install -m 600 /dev/null "$_stage/check.conf" || return 1
    for _conf in "$ZAPRET2_CONF" "${ZAPRET2_CONF%.conf}-"*.conf; do
        [ -f "$_conf" ] || continue
        {
            printf '%s\n' --dry-run
            while IFS= read -r _line || [ -n "$_line" ]; do
                [[ "$_line" == --debug[=\ ]* ]] && continue
                printf '%s\n' "${_line//"@$ZAPRET2_LUA_DIR/zapret-"/"@$_stage/new/lua/zapret-"}"
            done < "$_conf"
        } > "$_stage/check.conf" || return 1
        "$_stage/new/bin/nfqws2" "@$_stage/check.conf" >/dev/null || return 1
    done
}

zapret2_download_bundle() (
    local _arch _force="${1:-}" _mode="${2:-}" _restart=false
    if [ "$_mode" != upgrade ]; then
        ensure_nftables_installed || return 1
    fi
    case "$(zapret2_detect_arch)" in
        amd64) _arch="linux-x86_64" ;;
        arm64) _arch="linux-arm64" ;;
        *) log_error "Неподдерживаемая архитектура: $(uname -m)"; return 1 ;;
    esac

    local _tar _stage _root="zapret2-${ZAPRET2_RELEASE}" _file _version_out
    _tar=$(zapret2_bundle_cache_file)
    mkdir -p "$ZAPRET2_CACHE_DIR" "$ZAPRET2_ETC_DIR" "$ZAPRET2_DIR/bin" "$ZAPRET2_LUA_DIR" || return 1
    exec 9>"$ZAPRET2_DIR/.bundle.lock" && flock -x 9 || return 1
    if [ "$_mode" = upgrade ]; then
        local _prefix _label _installed
        read -r _prefix _label _installed _ < <("$ZAPRET2_BIN" --version 2>&1)
        if [ "$_prefix" != github ] || [ "$_label" != version ] ||
           [[ ! "$_installed" =~ ^v[0-9]+(\.[0-9]+){2,3}$ ]]; then
            log_warn "Не удалось определить версию установленного Zapret2"
            return 1
        fi
        _version_gt "${ZAPRET2_RELEASE#v}" "${_installed#v}" || return 0
    fi
    _stage=$(mktemp -d "$ZAPRET2_DIR/.bundle.XXXXXX") || return 1
    trap 'rm -rf -- "$_stage"' EXIT
    chmod 711 "$_stage" || return 1

    if [ "$_force" = force ] || ! zapret2_bundle_cached; then
        log_info "Скачивание Zapret2 ${ZAPRET2_RELEASE} (${_arch})..."
        if ! curl -fsSL --max-time 120 -o "$_stage/bundle.tar.gz" \
                "https://github.com/bol-van/zapret2/releases/download/${ZAPRET2_RELEASE}/${_root}.tar.gz" ||
           ! zapret2_bundle_verified "$_stage/bundle.tar.gz"; then
            log_error "Не удалось скачать или проверить SHA256 архива Zapret2"
            return 1
        fi
        mv -f -- "$_stage/bundle.tar.gz" "$_tar" || return 1
    fi

    mkdir -p "$_stage/new/bin" "$_stage/new/lua" "$_stage/old/bin" "$_stage/old/lua" || return 1
    chmod 755 "$_stage/new" "$_stage/new/lua" || return 1
    tar -xzf "$_tar" -C "$_stage" "$_root/binaries/$_arch" "$_root/lua" || return 1
    local -a _files=(bin/nfqws2 bin/mdig bin/ip2net lua/zapret-lib.lua lua/zapret-antidpi.lua lua/zapret-auto.lua version)
    for _file in "${_files[@]}"; do
        case "$_file" in
            bin/*) install -m 755 "$_stage/$_root/binaries/$_arch/${_file##*/}" "$_stage/new/$_file" || return 1 ;;
            lua/*) install -m 644 "$_stage/$_root/$_file" "$_stage/new/$_file" || return 1 ;;
        esac
        if [ -e "$ZAPRET2_DIR/$_file" ] || [ -L "$ZAPRET2_DIR/$_file" ]; then
            cp -a -- "$ZAPRET2_DIR/$_file" "$_stage/old/$_file" || return 1
        fi
    done
    _version_out=$("$_stage/new/bin/nfqws2" --version 2>&1) || return 1
    if [[ "$_version_out" != "github version $ZAPRET2_RELEASE "* ]]; then
        log_error "Неожиданная версия nfqws2 в архиве Zapret2"
        return 1
    fi
    if [ "$_mode" = upgrade ] && ! zapret2_check_bundle_config "$_stage"; then
        log_error "Zapret2 ${ZAPRET2_RELEASE} отклонил текущую конфигурацию"
        return 1
    fi
    printf 'zapret2 %s (%s)\n' "$ZAPRET2_RELEASE" "$(date -u +%F)" > "$_stage/new/version" || return 1

    if [ "$_mode" = upgrade ] && systemctl is-active --quiet "$ZAPRET2_SERVICE"; then
        _restart=true
    fi
    local -a _applied=()
    for _file in "${_files[@]}"; do
        mv -fT -- "$_stage/new/$_file" "$ZAPRET2_DIR/$_file" || break
        _applied+=("$_file")
    done
    if [ "${#_applied[@]}" -eq "${#_files[@]}" ]; then
        if ! $_restart || { systemctl restart "$ZAPRET2_SERVICE" && sleep 1 &&
                            systemctl is-active --quiet "$ZAPRET2_SERVICE"; }; then
            log_success "Zapret2 ${ZAPRET2_RELEASE} установлен"
            return 0
        fi
    fi

    log_warn "Не удалось применить Zapret2 ${ZAPRET2_RELEASE}, возвращаем прежние файлы"
    local _restored=true
    for _file in "${_applied[@]}"; do
        if [ -e "$_stage/old/$_file" ] || [ -L "$_stage/old/$_file" ]; then
            mv -fT -- "$_stage/old/$_file" "$ZAPRET2_DIR/$_file" || _restored=false
        else
            rm -f -- "$ZAPRET2_DIR/$_file" || _restored=false
        fi
    done
    if ! $_restored; then
        trap - EXIT
        log_error "Не удалось восстановить часть файлов Zapret2. Резервная копия: $_stage/old"
    elif $_restart && ! systemctl restart "$ZAPRET2_SERVICE"; then
        log_error "Прежние файлы Zapret2 возвращены, но служба не запустилась"
    fi
    return 1
)

# Основной порт активного транспорта; явный ZAPRET2_PORT его перекрывает.
zapret2_main_port() {
    if [[ "${ZAPRET2_PORT:-}" =~ ^[0-9]+$ ]] && [ "$ZAPRET2_PORT" -ge 1 ] && [ "$ZAPRET2_PORT" -le 65535 ]; then
        echo "$ZAPRET2_PORT"
        return 0
    fi
    nft_default_port
}

# Совпадение по адресу сервера для правила nft: "ip saddr X " / "ip daddr X "
# или пусто, если фильтр выключен либо адрес не задан. Пробел на конце — часть
# строки правила, дальше подставляется остальное условие.
zapret2_ip_match() {
    local _dir="$1" _set
    if [ -n "${PROXY_BIND_IP:-}" ]; then printf 'ip %s %s ' "$_dir" "$PROXY_BIND_IP"; return 0; fi
    [ "${ZAPRET2_FILTER_IP_ENABLED:-false}" = "true" ] || return 0
    _set=$(nft_addr_spec "${ZAPRET2_FILTER_IP:-}") || return 0
    printf 'ip %s %s ' "$_dir" "$_set"
}

# Адрес, который реально стоит в заголовках наших пакетов. Публичный адрес
# для этого не годится: за NAT (Oracle, Hetzner cloud NAT) в пакет попадает
# частный, и правило с публичным не сработает ни разу — zapret2 будет
# «работать» вхолостую.
zapret2_detect_local_ip() {
    local _ip
    [ -n "${PROXY_BIND_IP:-}" ] && { echo "$PROXY_BIND_IP"; return 0; }
    _ip=$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]\+\).*/\1/p' | head -1)
    [ -n "$_ip" ] || _ip=$(hostname -I 2>/dev/null | tr ' ' '\n' | grep -E '^[0-9]+(\.[0-9]+){3}$' | head -1)
    zapret2_validate_ipv4 "${_ip:-}" || return 1
    echo "$_ip"
}

# Только IPv4 и только адрес: домен в правило подставить нельзя — nft его не
# разрешает, и вся таблица не применится.
zapret2_validate_ipv4() {
    local _ip="$1" _o
    [[ "$_ip" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
    for _o in "${BASH_REMATCH[@]:1:4}"; do
        [ "$_o" -le 255 ] || return 1
    done
    return 0
}

# Интерфейсы, которые сейчас есть на сервере и похожи на туннель. Нужны при
# установке: молча пустить чужой VPN-трафик через очередь — это сломать его.
zapret2_tunnel_ifaces_present() {
    local _if
    for _if in /sys/class/net/*; do
        _if="${_if##*/}"
        case "$_if" in
            awg*|wg*|tun*) printf '%s ' "$_if" ;;
        esac
    done
}

# Список портов для --filter-tcp: основной порт + ZAPRET2_EXTRA_PORTS.
# Формат nfqws2: port1[-port2] через запятую, количество не ограничено.
zapret2_filter_ports() {
    local _port; _port=$(zapret2_main_port)
    local _list="$_port"
    local _p
    if [ -n "${ZAPRET2_EXTRA_PORTS:-}" ]; then
        IFS=',' read -r -a _arr <<< "$ZAPRET2_EXTRA_PORTS"
        for _p in "${_arr[@]}"; do
            _p="${_p// /}"
            [ -z "$_p" ] && continue
            # не дублируем порт прокси
            [ "$_p" = "$_port" ] && continue
            _list="${_list},${_p}"
        done
    fi
    echo "$_list"
}

# Валидация одного элемента списка: порт или диапазон порт-порт
zapret2_validate_port_item() {
    local _item="${1// /}"
    if [[ "$_item" =~ ^([0-9]{1,5})-([0-9]{1,5})$ ]]; then
        local _a="${BASH_REMATCH[1]}" _b="${BASH_REMATCH[2]}"
        [ "$_a" -ge 1 ] && [ "$_a" -le 65535 ] && [ "$_b" -ge 1 ] && [ "$_b" -le 65535 ] && [ "$_a" -le "$_b" ]
        return $?
    fi
    if [[ "$_item" =~ ^[0-9]{1,5}$ ]]; then
        [ "$_item" -ge 1 ] && [ "$_item" -le 65535 ]
        return $?
    fi
    return 1
}

# Валидация всего списка ZAPRET2_EXTRA_PORTS
zapret2_validate_extra_ports() {
    local _spec="$1" _p
    [ -z "$_spec" ] && return 0
    IFS=',' read -r -a _arr <<< "$_spec"
    for _p in "${_arr[@]}"; do
        [ -z "${_p// /}" ] && continue
        zapret2_validate_port_item "$_p" || return 1
    done
    return 0
}

# Порты для NFT-правил: разворачиваем список в nft-синтаксис
# ("443" -> "443", "443,8443,9000-9100" -> "{ 443, 8443, 9000-9100 }")
zapret2_nft_port_spec() {
    local _list; _list=$(zapret2_filter_ports)
    case "$_list" in
        *,*) echo "{ ${_list//,/, } }" ;;
        *)   echo "$_list" ;;
    esac
}

zapret2_write_conf() {
    local _port; _port=$(zapret2_filter_ports)
    mkdir -p "$ZAPRET2_ETC_DIR"
    local _n _i _f
    _n=$(zapret2_instance_count)
    # Конфиги экземпляров, которых больше нет, — убираем.
    for _f in "${ZAPRET2_CONF%.conf}"-*.conf; do
        [ -e "$_f" ] || continue
        _i="${_f##*-}"; _i="${_i%.conf}"
        [[ "$_i" =~ ^[0-9]+$ ]] && [ "$_i" -ge "$_n" ] && rm -f "$_f"
    done
    for ((_i = 0; _i < _n; _i++)); do
        zapret2_write_instance_conf "$_i" "$_port" || return 1
    done
    log_success "Конфиг записан: ${ZAPRET2_CONF} (порты=${_port}, экземпляров nfqws2: ${_n})"
}

zapret2_v3_bridge_filter_ports() {
    local _ports="$1"
    if ! zapret2_is_bridge_target || [ -z "${DETECTED_CONTAINER:-}" ]; then
        printf '%s\n' "$_ports"
        return
    fi
    { docker inspect -f '{{range $port, $binds := .NetworkSettings.Ports}}{{range $binds}}{{printf "%s %s\n" $port .HostPort}}{{end}}{{end}}' \
        "$DETECTED_CONTAINER" 2>/dev/null || true; } | awk -v ports="$_ports" '
        BEGIN { n = split(ports, list, ","); printf "%s", ports }
        $1 ~ /^[0-9]+\/tcp$/ && $2 ~ /^[0-9]+$/ && !seen[$2] {
            sub(/\/tcp$/, "", $1)
            for (i = 1; i <= n; i++) {
                split(list[i], range, "-")
                if ($1 + 0 >= range[1] + 0 && $1 + 0 <= (range[2] == "" ? range[1] : range[2]) + 0) {
                    if ($1 != $2) printf ",%s", $2
                    seen[$2] = 1
                    break
                }
            }
        }
        END { printf "\n" }'
}

zapret2_write_instance_conf() {
    local _i="$1" _port="$2" _dst="${3:-}" _profile="${4:-$ZAPRET2_PROFILE}"
    local _debug_line="" _log="$ZAPRET2_DEBUG_LOG"
    local _out="$ZAPRET2_OUT_RANGE" _in="$ZAPRET2_IN_RANGE"
    local _conf _live _source _excludes _exclude_file _managed
    if [ "$_profile" = v2 ] || [ "$_profile" = v3 ] || [ "$_profile" = v4 ] || [ "$_profile" = v5 ]; then _out=a; _in=a; fi
    [ "$_i" -eq 0 ] || _log="${ZAPRET2_DEBUG_LOG%.log}-${_i}.log"
    [ "${ZAPRET2_DEBUG:-false}" = "true" ] && _debug_line="--debug=@${_log}"

    _live=$(zapret2_instance_conf "$_i")
    _conf="$_live"
    [ -n "$_dst" ] && _conf="$_dst"
    _exclude_file=$(zapret2_exclude_file)
    _managed="--ipset-exclude=$_exclude_file"
    _source="$_live"
    [ -f "$_source" ] || _source="$ZAPRET2_CONF"
    _excludes=$(awk -v managed="$_managed" '
        /^--new(=|$)/ {exit} /^--ipset-exclude(-ip)?=/ && $0 != managed {print}
    ' "$_source" 2>/dev/null || true)
    if [ -f "$_exclude_file" ]; then
        _excludes="${_excludes:+$_excludes$'\n'}$_managed"
    fi
    if [ "$_profile" = v3 ]; then
        local _hold="$ZAPRET2_V3_HOLD" _total="$ZAPRET2_V3_TOTAL" _chop="$ZAPRET2_V3_CHOP" _ios="split" _bridge="" _other_fragment=""
        if zapret2_is_bridge_target; then _bridge=":bridge=1"; fi
        [ "$ZAPRET2_V3_OTHER_FRAGMENT" != off ] || _other_fragment=":other_fragment=off"
        _port=$(zapret2_v3_bridge_filter_ports "$_port")
        case "$ZAPRET2_IOS" in
            bypass) _ios="bypass" ;;
            normal) _ios="all" ;;
        esac
        zapret2_validate_v3 "$_hold" "$_total" "$_chop" || {
            _hold="$ZAPRET2_DEFAULT_V3_HOLD"
            _total="$ZAPRET2_DEFAULT_V3_TOTAL"
            _chop="$ZAPRET2_DEFAULT_V3_CHOP"
        }
        cat > "$_conf" << EOF
--qnum $(( ZAPRET2_QNUM + _i ))
--fwmark=${ZAPRET2_FWMARK}
--server
${_debug_line}
--lua-init=@${ZAPRET2_LUA_DIR}/zapret-lib.lua
--lua-init=@${ZAPRET2_LUA_DIR}/mtproto.lua
--filter-tcp=${_port}
${_excludes}
--out-range=a
--in-range=a
--payload-disable=all
--lua-desync=paws:mode=ts:hold=${_hold}:total=${_total}:seg=1300:tsback=120000:seqoff=1073741824:sh=${_chop}:shlimit=8192:ios=${_ios}${_bridge}${_other_fragment}
--new
EOF
        return
    fi
    if [ "$_profile" = v5 ]; then
        local _burst="$ZAPRET2_V5_BURST" _bw="$ZAPRET2_V5_BURST_WINDOW" _win="$ZAPRET2_V5_WINDOW"
        local _irm="$ZAPRET2_V5_IDLE_RESET_MID" _bm="$ZAPRET2_V5_BURST_MID" _ir="$ZAPRET2_V5_IDLE_RESET"
        local _chop="$ZAPRET2_V5_SH_CHOP" _shlim="$ZAPRET2_V5_SH_LIMIT" _other="$ZAPRET2_V5_OTHER_FRAGMENT"
        local _ios="$ZAPRET2_V5_IOS" _bridge=""
        if zapret2_is_bridge_target; then
            _bridge=":bridge=1"
            _port=$(zapret2_v3_bridge_filter_ports "$_port")
        fi
        cat > "$_conf" << EOF
--qnum $(( ZAPRET2_QNUM + _i ))
--fwmark=${ZAPRET2_FWMARK}
--server
--uid=${ZAPRET2_UID}:${ZAPRET2_GID}
${_debug_line}
--lua-init=@${ZAPRET2_LUA_DIR}/zapret-lib.lua
--lua-init=@${ZAPRET2_LUA_DIR}/mtproto.lua
--filter-tcp=${_port}
${_excludes}
--out-range=a
--in-range=a
--payload-disable=all
--lua-desync=syn_limit:burst=${_burst}:burst_window=${_bw}:window=${_win}:idle_reset_mid=${_irm}:burst_mid=${_bm}:idle_reset=${_ir}:sh_chop=${_chop}:sh_limit=${_shlim}:ios=${_ios}:other_fragment=${_other}${_bridge}
--new
EOF
        return
    fi
    local _desync=lets_resend
    if [ "$_profile" = v4 ] && zapret2_is_bridge_target; then
        _desync=lets_resend:bridge=1
        _port=$(zapret2_v3_bridge_filter_ports "$_port")
    fi
    cat > "$_conf" << EOF
--qnum $(( ZAPRET2_QNUM + _i ))
--fwmark=${ZAPRET2_FWMARK}
--server
--uid=${ZAPRET2_UID}:${ZAPRET2_GID}
${_debug_line}
--lua-init=@${ZAPRET2_LUA_DIR}/zapret-lib.lua
--lua-init=@${ZAPRET2_LUA_DIR}/zapret-antidpi.lua
--lua-init=@${ZAPRET2_LUA_DIR}/mtproto.lua
--filter-tcp=${_port}
${_excludes}
--out-range=${_out}
--in-range=${_in}
--payload-disable=all
--lua-desync=${_desync}
--new
EOF
}

# Общий блок iOS для профилей v1/v2/v3. Отпечаток SYN отличает iOS от
# остальных клиентов, дробление ServerHello режет ответ на куски ios_mss.
# ios_mss = 0 — блок не активен, поток обрабатывается как обычный.
_zapret2_ios_lua() {
    local _mss="${1:-0}"
    cat << LUAEOF
local ios_mss, ios_limit = ${_mss}, 8192
local sequence_space = 4294967296

local function is_ios_syn(tcp)
    if tcp.th_win ~= 65535 or not tcp.options then return false end
    local o, n = tcp.options, #tcp.options
    if n == 8 and o[8].kind == 0 then n = 7 end
    return n == 7 and o[1].kind == 2 and o[2].kind == 1 and o[3].kind == 3 and
        o[4].kind == 1 and o[5].kind == 1 and o[6].kind == 8 and o[7].kind == 4
end

local function ios_client_data(ctx, state, tcp, payload)
    local offset = (tcp.th_seq - state.ack0) % sequence_space
    if state.hello_end then
        if state.ios_reply and offset >= state.hello_end and offset < sequence_space / 2 then
            instance_cutoff(ctx, nil)
        end
    elseif offset < 6 then
        -- Собираем первые шесть байт даже при разбитом заголовке TLS.
        local h = state.hello_header or {}
        state.hello_header = h
        for i = 1, math.min(#payload, 6 - offset) do h[offset + i] = payload:byte(i) end
        if h[1] and h[2] and h[3] and h[4] and h[5] and h[6] then
            local size = h[4] * 256 + h[5]
            if h[1] == 22 and h[2] == 3 and h[6] == 1 and size >= 4 and size <= 16384 then
                state.hello_end = 5 + size
            else
                instance_cutoff(ctx, nil)
            end
        end
    end
    return VERDICT_PASS
end

local function ios_server_data(ctx, desync, state, tcp, payload)
    if #payload == 0 then return VERDICT_PASS end
    if not state.ios_server_seq then return VERDICT_PASS end
    local offset = (tcp.th_seq - state.ios_server_seq) % sequence_space
    if not state.hello_end or offset >= ios_limit then
        instance_cutoff(ctx, nil)
        return VERDICT_PASS
    end
    state.ios_reply = true
    local limit = math.min(#payload, ios_limit - offset)
    if limit <= ios_mss then return VERDICT_PASS end
    -- Инъекции получают штатную метку nfqws2 и проходят мимо очереди.
    for off = 0, limit - 1, ios_mss do
        local piece = payload:sub(off + 1, math.min(off + ios_mss, limit))
        if not rawsend_payload_segmented(desync, piece, off) then return VERDICT_PASS end
    end
    if limit < #payload and not rawsend_payload_segmented(desync, payload:sub(limit + 1), limit) then
        return VERDICT_PASS
    end
    return VERDICT_DROP
end
LUAEOF
}

zapret2_write_lua() {
    local _dst="${1:-$ZAPRET2_LUA}"
    mkdir -p "$(dirname "$_dst")" || return 1
    if [ "$ZAPRET2_PROFILE" = v5 ]; then
        zapret2_write_v5_lua "$_dst"
        return
    fi
    if [ "$ZAPRET2_PROFILE" = v4 ]; then
        zapret2_write_v4_lua "$_dst"
        return
    fi
    if [ "$ZAPRET2_PROFILE" = v2 ]; then
        zapret2_write_v2_lua "$_dst"
        return
    fi
    if [ "$ZAPRET2_PROFILE" = v3 ]; then
        zapret2_write_paws_lua "$_dst"
        return
    fi
    local _ios_mss=0
    [ "$ZAPRET2_IOS" != split ] || _ios_mss="$ZAPRET2_IOS_MSS"
    cat > "$_dst" << LUAEOF
-- Zapret2 MTProto fix — MTProxyL
-- Серверный обход: disorder + badsum + window control
-- https://github.com/Liafanx/MTProxyL
$(_zapret2_ios_lua "$_ios_mss")

function lets_resend(ctx, desync)
    local dis = desync.dis
    local tcp = dis.tcp
    local payload = dis.payload or ""
    local state = desync.track and desync.track.lua_state
    if not tcp then return VERDICT_PASS end
    local flags = tcp.th_flags
    if bitand(flags, TH_FIN + TH_RST) ~= 0 then return VERDICT_PASS end

    -- Клиентский SYN: iOS обрабатываем только дроблением ServerHello.
    if state and not desync.outgoing and bitand(flags, TH_SYN + TH_ACK) == TH_SYN then
        state.ios = ios_mss > 0 and is_ios_syn(tcp)
        return VERDICT_PASS
    end

    if desync.outgoing then
        -- SYN+ACK: запоминаем ack и зажимаем окно
        if bitand(flags, TH_SYN + TH_ACK) == (TH_SYN + TH_ACK) then
            if not state then return VERDICT_PASS end
            state.ack0 = tcp.th_ack
            if state.ios then
                state.ios_server_seq = (tcp.th_seq + 1) % sequence_space
                return VERDICT_PASS
            end
            tcp.th_win = ${ZAPRET2_WIN_SYNACK}
            return VERDICT_MODIFY
        end
        if state and state.ios then return ios_server_data(ctx, desync, state, tcp, payload) end
        -- Пустые ACK: зажимаем окно, отпускаем после первого payload
        if bitand(flags, TH_SYN + TH_ACK) == TH_ACK then
            local ack0 = state and state.ack0
            if ack0 and (tcp.th_ack - ack0 >= ${ZAPRET2_WIN_SYNACK}) then
                instance_cutoff(ctx, true)
                desync.arg.fwmark = 0x40000
                rawsend_dissect_segmented(desync)
                return VERDICT_DROP
            end
            tcp.th_win = ${ZAPRET2_WIN_ACK}
            return VERDICT_MODIFY
        end
    elseif state and state.ios then
        if #payload == 0 then return VERDICT_PASS end
        return ios_client_data(ctx, state, tcp, payload)
    end

    -- Только первый data-пакет клиента
    if #payload == 0 or desync.track == nil or desync.track.pos.client.tcp.rseq ~= 1 then
        return VERDICT_PASS
    end

    -- Split на 3 части, средняя с badsum (disorder)
    local len = ${ZAPRET2_SPLIT_LEN}
    local first  = string.sub(payload, 1, len)
    local second = string.sub(payload, len + 1, 2 * len)
    local third  = string.sub(payload, 2 * len + 1)
    rawsend_payload_segmented(desync, first)
    rawsend_payload_segmented(desync, third, 2 * len)
    desync.arg["badsum"] = true
    rawsend_payload_segmented(desync, second, len)
    instance_cutoff(ctx, false)
    return VERDICT_DROP
end
LUAEOF
    [ "$?" -eq 0 ] || return 1
    if [ "$_dst" = "$ZAPRET2_LUA" ]; then log_success "Lua скрипт записан: ${ZAPRET2_LUA}"; fi
}

zapret2_write_v5_lua() {
    local _dst="${1:-$ZAPRET2_LUA}"
    cat > "$_dst" << 'LUAEOF'
-- Zapret2 MTProto fix v5 — безопасный SYN-лимитер + нарезка ServerHello (MTProxyL)
-- Рекомендуется для WEB Proxy: без зажима окна и модификации ClientHello.
local SEQ_SPACE = 4294967296

local ip_state = {}
local calls = 0
local pending, pending_count, sweep_at = {}, 0, 0

local function is_ios_syn(tcp)
	if tcp.th_win ~= 65535 or not tcp.options then return false end
	local o, n = tcp.options, #tcp.options
	if n == 8 and o[8].kind == 0 then n = 7 end
	return n == 7 and o[1].kind == 2 and o[2].kind == 1 and o[3].kind == 3 and
		o[4].kind == 1 and o[5].kind == 1 and o[6].kind == 8 and o[7].kind == 4
end

local function sweep_pending(now)
	if now < sweep_at then return end
	for key, entry in pairs(pending) do
		if entry.expires <= now then
			pending[key] = nil
			pending_count = pending_count - 1
		end
	end
	sweep_at = now + 5
end

-- В Docker bridge вход до DNAT и ответ после SNAT имеют разные ключи conntrack nfqws2.
local function register_bridge_flow(dis, state, use_bridge)
	if not use_bridge or not dis.ip or not state then return state end
	local tcp, now = dis.tcp, os.time()
	sweep_pending(now)
	if state.v5_flow then return state.v5_flow end
	local key = dis.ip.ip_src .. ":" .. tcp.th_sport .. ":" .. ((tcp.th_seq + 1) % SEQ_SPACE)
	if pending[key] then
		state.v5_flow = pending[key].flow
		return state.v5_flow
	end
	if pending_count >= 4096 then return state end
	local flow = {}
	pending[key] = { flow = flow, expires = now + 30 }
	pending_count = pending_count + 1
	state.v5_flow = flow
	return flow
end

local function lookup_bridge_flow(dis, state, use_bridge)
	if not use_bridge or not dis.ip or not state then return state end
	local tcp, now = dis.tcp, os.time()
	sweep_pending(now)
	local key = dis.ip.ip_dst .. ":" .. tcp.th_dport .. ":" .. tcp.th_ack
	local entry = pending[key]
	if entry and entry.expires > now and (not state.v5_flow or state.v5_flow == entry.flow) then
		pending[key] = nil
		pending_count = pending_count - 1
		state.v5_flow = entry.flow
	end
	return state.v5_flow or state
end

local function record_client_header(state, offset, payload)
	if state.hdr_done or offset >= 6 then return end
	local h = state.hdr or {}
	state.hdr = h
	for i = 1, math.min(#payload, 6 - offset) do
		h[offset + i] = payload:byte(i)
	end
	if h[1] and h[1] ~= 22 then
		state.hdr_done = true
		state.is_tls = false
		state.hdr = nil
		return
	end
	if h[1] and h[2] and h[3] and h[4] and h[5] and h[6] then
		state.hdr_done = true
		local size = h[4] * 256 + h[5]
		if h[1] == 22 and h[2] == 3 and h[6] == 1 and size >= 4 and size <= 16384 then
			state.is_tls = true
			state.hello_end = 5 + size
		else
			state.is_tls = false
		end
		state.hdr = nil
	end
end

local function chop_server_data(ctx, desync, state, tcp, payload, sh_chop, sh_limit)
	if #payload == 0 then return VERDICT_PASS end
	local offset = (tcp.th_seq - state.server_seq) % SEQ_SPACE
	if offset >= sh_limit then
		instance_cutoff(ctx, nil)
		return VERDICT_PASS
	end
	state.reply_chopped = true
	local limit = math.min(#payload, sh_limit - offset)
	if limit <= sh_chop then return VERDICT_PASS end
	for off = 0, limit - 1, sh_chop do
		local chunk = payload:sub(off + 1, math.min(off + sh_chop, limit))
		if not rawsend_payload_segmented(desync, chunk, off) then return VERDICT_PASS end
	end
	if limit < #payload and not rawsend_payload_segmented(desync, payload:sub(limit + 1), limit) then
		return VERDICT_PASS
	end
	return VERDICT_DROP
end

local function prune_old(now, idle_reset)
	local dead = {}
	local idle_ttl = math.max(idle_reset * 3, 90000)
	for ip, st in pairs(ip_state) do
		if now >= st.block_until and (now - st.last_pass) >= idle_ttl then
			dead[#dead + 1] = ip
		end
	end
	for i = 1, #dead do
		ip_state[dead[i]] = nil
	end
end

function syn_limit(ctx, desync)
	local dis = desync.dis
	local tcp = dis and dis.tcp
	if not tcp then return VERDICT_PASS end

	local arg = desync.arg or {}
	local sh_chop = tonumber(arg.sh_chop) or tonumber(arg.ios_chop) or 0
	local sh_limit = tonumber(arg.sh_limit) or 8192
	local ios_mode = arg.ios or "split"
	local other_fragment = arg.other_fragment == "on"
	local use_bridge = arg.bridge ~= nil and arg.bridge ~= "0" and arg.bridge ~= false
	local flags = tcp.th_flags
	local syn = bitand(flags, TH_SYN + TH_ACK)
	local raw_state = desync.track and desync.track.lua_state
	local flow_st = raw_state and (raw_state.v5_flow or raw_state) or nil

	-- Исходящие пакеты: нарезаем ServerHello только для помеченных потоков (chop).
	if desync.outgoing then
		if use_bridge and syn == TH_SYN + TH_ACK then
			flow_st = lookup_bridge_flow(dis, raw_state, use_bridge)
		end
		if sh_chop <= 0 or not flow_st or not flow_st.chop then
			instance_cutoff(ctx, nil)
			return VERDICT_PASS
		end
		if bitand(flags, TH_FIN + TH_RST) ~= 0 then
			return VERDICT_PASS
		end
		if syn == TH_SYN + TH_ACK then
			if not flow_st.ack0 then
				flow_st.ack0 = tcp.th_ack
				flow_st.server_seq = (tcp.th_seq + 1) % SEQ_SPACE
			end
			return VERDICT_PASS
		end
		if not flow_st.ack0 then return VERDICT_PASS end
		if not flow_st.hello_end then
			if flow_st.hdr_done then instance_cutoff(ctx, nil) end
			return VERDICT_PASS
		end
		return chop_server_data(ctx, desync, flow_st, tcp, dis.payload or "", sh_chop, sh_limit)
	end

	-- Входящие не-SYN пакеты: для потоков с нарезкой читаем заголовок ClientHello.
	if syn ~= TH_SYN then
		if sh_chop > 0 and flow_st and flow_st.chop then
			if bitand(flags, TH_FIN + TH_RST) ~= 0 then return VERDICT_PASS end
			local payload = dis.payload or ""
			if #payload == 0 or not flow_st.ack0 then return VERDICT_PASS end
			local offset = (tcp.th_seq - flow_st.ack0) % SEQ_SPACE
			if offset >= SEQ_SPACE / 2 then return VERDICT_PASS end
			if flow_st.hello_end then
				if flow_st.reply_chopped and offset >= flow_st.hello_end then
					instance_cutoff(ctx, nil)
				end
				return VERDICT_PASS
			end
			record_client_header(flow_st, offset, payload)
			if flow_st.hdr_done and not flow_st.is_tls then
				instance_cutoff(ctx, nil)
			end
			return VERDICT_PASS
		end
		instance_cutoff(ctx, nil)
		return VERDICT_PASS
	end

	-- Входящий SYN: обработка iOS по выбранному режиму.
	if is_ios_syn(tcp) then
		if ios_mode == "bypass" or ios_mode == "exclude" then
			instance_cutoff(ctx, nil)
			return VERDICT_PASS
		end
		if ios_mode == "split" then
			if sh_chop > 0 and raw_state then
				flow_st = register_bridge_flow(dis, raw_state, use_bridge)
				flow_st.chop = true
			else
				instance_cutoff(ctx, nil)
			end
			if b_debug then
				DLOG("syn_limit: iOS split (" .. tostring(sh_chop) .. "B)")
			end
			return VERDICT_PASS
		end
	end

	local ip
	if dis.ip then
		ip = ntop(dis.ip.ip_src)
	elseif dis.ip6 then
		ip = ntop(dis.ip6.ip6_src)
	else
		return VERDICT_PASS
	end

	local burst = tonumber(arg.burst) or 3
	local window = tonumber(arg.window) or 6100
	local burst_window = tonumber(arg.burst_window) or window
	local idle_reset = tonumber(arg.idle_reset) or 66000
	local idle_reset_mid = tonumber(arg.idle_reset_mid) or 0
	local burst_mid = tonumber(arg.burst_mid) or 2
	local now = clock_getfloattime() * 1000

	-- Повторный SYN уже пропущенного сокета (если потерялся SYN+ACK) — без штрафа.
	if raw_state and raw_state.syn_passed_seq == tcp.th_seq and raw_state.syn_passed_at and (now - raw_state.syn_passed_at) < 15000 then
		if other_fragment and sh_chop > 0 then
			flow_st = register_bridge_flow(dis, raw_state, use_bridge)
			flow_st.chop = true
		end
		return VERDICT_PASS
	end

	calls = calls + 1
	if calls % 512 == 0 then
		prune_old(now, idle_reset)
	end

	local st = ip_state[ip]
	if not st then
		st = { burst_left = burst, wave_burst = burst, last_pass = 0, block_until = 0 }
		ip_state[ip] = st
	elseif st.last_pass > 0 then
		local idle = now - st.last_pass
		if idle >= idle_reset then
			st.burst_left = burst
			st.wave_burst = burst
			st.block_until = 0
		elseif idle_reset_mid > 0 and idle >= idle_reset_mid then
			if st.burst_left < burst_mid then
				st.burst_left = burst_mid
				st.wave_burst = burst_mid
			end
			st.block_until = 0
		end
	end

	if now < st.block_until then
		if b_debug then
			DLOG("syn_limit: drop " .. ip .. " wait " .. string.format("%.0f", st.block_until - now) .. "ms")
		end
		return VERDICT_DROP
	end

	if raw_state then
		raw_state.syn_passed_seq = tcp.th_seq
		raw_state.syn_passed_at = now
		if other_fragment and sh_chop > 0 then
			flow_st = register_bridge_flow(dis, raw_state, use_bridge)
			flow_st.chop = true
		end
	end

	st.last_pass = now
	if st.burst_left > 0 then
		st.burst_left = st.burst_left - 1
		if st.burst_left == 0 then
			local cd = (st.wave_burst >= burst) and burst_window or window
			st.block_until = now + cd
		end
		if b_debug then
			DLOG("syn_limit: pass " .. ip .. " burst_left=" .. tostring(st.burst_left))
		end
		return VERDICT_PASS
	end

	st.block_until = now + window
	if b_debug then
		DLOG("syn_limit: pass " .. ip .. " paced 1 SYN -> next in " .. tostring(window) .. "ms")
	end
	return VERDICT_PASS
end
LUAEOF
    [ "$?" -eq 0 ] || return 1
    if [ "$_dst" = "$ZAPRET2_LUA" ]; then log_success "Lua скрипт записан: ${ZAPRET2_LUA}"; fi
}

zapret2_write_v4_lua() {
    local _dst="${1:-$ZAPRET2_LUA}"
    cat > "$_dst" << LUAEOF
local HOLD_WIN   = ${ZAPRET2_V4_WIN}
local ACK_WIN    = ${ZAPRET2_V4_ACK_WIN}
local SH_CHOP    = ${ZAPRET2_V4_SPLIT}
local SH_LIMIT   = ${ZAPRET2_V4_RELEASE}
local TOTAL_MIN  = ${ZAPRET2_V4_TOTAL_MIN}
local TOTAL_MAX  = ${ZAPRET2_V4_TOTAL_MAX}
local IOS_MODE   = "${ZAPRET2_V4_IOS}"
local IOS_CHOP   = ${ZAPRET2_V4_IOS_MSS}
LUAEOF
    cat >> "$_dst" << 'LUAEOF'
-- Zapret2 MTProto hybrid v4 (экспериментальный) — MTProxyL
-- 1) iOS (split): v3 split ServerHello без window clamp и PAWS.
-- 2) non-iOS: SYN+ACK win=HOLD_WIN -> 5-частный disorder+badsum ClientHello ->
--    по ACK>=hold_target PAWS-баннер TOTAL_MIN..TOTAL_MAX + открытие окна -> ServerHello chop.

local SEQ_SPACE = 4294967296
local SEG_MIN   = 1200
local SEG_MAX   = 1300
local TS_BACK   = 120000
local NO_TS_OFF = 0x40000000
local BANNER    = "SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.5\r\n"
local FILL      = "0123456789abcdef"

local pending, pending_count, sweep_at = {}, 0, 0

local function u32be(d, pos)
    return d:byte(pos) * 16777216 + d:byte(pos + 1) * 65536 + d:byte(pos + 2) * 256 + d:byte(pos + 3)
end

local function u32bin(v)
    v = v % SEQ_SPACE
    return string.char(math.floor(v / 16777216) % 256, math.floor(v / 65536) % 256,
        math.floor(v / 256) % 256, v % 256)
end

local function is_ios_syn(tcp)
    if tcp.th_win ~= 65535 or not tcp.options then return false end
    local o, n = tcp.options, #tcp.options
    if n == 8 and o[8].kind == 0 then n = 7 end
    return n == 7 and o[1].kind == 2 and o[2].kind == 1 and o[3].kind == 3 and
        o[4].kind == 1 and o[5].kind == 1 and o[6].kind == 8 and o[7].kind == 4
end

local function find_ts(tcp)
    for _, opt in ipairs(tcp.options or {}) do
        if opt.kind == 8 and opt.data and #opt.data >= 8 then
            return u32be(opt.data, 1), opt.data:sub(5, 8)
        end
    end
end

local function wscale(tcp)
    for _, opt in ipairs(tcp.options or {}) do
        if opt.kind == 3 and opt.data and #opt.data >= 1 then
            return math.min(14, opt.data:byte(1))
        end
    end
    return 0
end

-- В Docker bridge вход до DNAT и ответ после SNAT имеют разные ключи conntrack nfqws2.
local function flow_state(dis, state, outgoing, flags)
    local syn = bitand(flags, TH_SYN + TH_ACK)
    if syn ~= TH_SYN and syn ~= TH_SYN + TH_ACK then return state.v4_flow end
    local tcp, now = dis.tcp, os.time()
    if now >= sweep_at then
        for key, entry in pairs(pending) do
            if entry.expires <= now then pending[key], pending_count = nil, pending_count - 1 end
        end
        sweep_at = now + 5
    end
    if not outgoing and syn == TH_SYN then
        if state.v4_flow then return state.v4_flow end
        local key = dis.ip.ip_src .. ":" .. tcp.th_sport .. ":" .. ((tcp.th_seq + 1) % SEQ_SPACE)
        if pending[key] then
            state.v4_flow = pending[key].flow
            return state.v4_flow
        end
        if pending_count >= 4096 then return nil end
        local flow = {}
        pending[key] = {flow = flow, expires = now + 30}
        pending_count, state.v4_flow = pending_count + 1, flow
        return flow
    end
    if outgoing and syn == TH_SYN + TH_ACK then
        local key = dis.ip.ip_dst .. ":" .. tcp.th_dport .. ":" .. tcp.th_ack
        local entry = pending[key]
        if entry and entry.expires > now and (not state.v4_flow or state.v4_flow == entry.flow) then
            pending[key], pending_count, state.v4_flow = nil, pending_count - 1, entry.flow
        end
        return state.v4_flow
    end
end

local function banner_piece(off, len, rot)
    local s = off == 0 and BANNER or ""
    if #s >= len then return s:sub(1, len) end
    local need = len - #s
    local body = FILL:sub(rot + 1) .. FILL:sub(1, rot)
    local reps = math.ceil(need / #body)
    return s .. string.rep(body, reps):sub(1, need)
end

-- Отправляется на реальном исходящем ACK >= hold_target с родными заголовками и TS.
local function send_paws_banner(desync, state)
    if TOTAL_MAX <= 0 then return 0 end
    local dis = deepcopy(desync.dis)
    local tcp = dis.tcp
    local srv_ts, cli_ts_bin = find_ts(tcp)
    tcp.th_flags = TH_ACK
    tcp.th_win = math.max(1, math.floor(65535 / (2 ^ (state.server_shift or 0))))
    if state.client_ts and srv_ts and cli_ts_bin then
        tcp.options = {{kind = 1}, {kind = 1}, {kind = 8, data = u32bin(srv_ts - TS_BACK) .. cli_ts_bin}}
    else
        tcp.options = {}
        tcp.th_seq = (tcp.th_seq + NO_TS_OFF) % SEQ_SPACE
    end
    dis.payload = ""
    local fake = {
        dis = dis,
        arg = {},
        ifout = desync.ifout,
        fwmark = desync.fwmark,
        tcp_mss = desync.tcp_mss or 1400,
        outgoing = true,
        track = desync.track,
    }
    local target = math.random(TOTAL_MIN, TOTAL_MAX)
    local rot = math.random(0, #FILL - 1)
    local off, sent = 0, 0
    while off < target do
        local len = math.min(math.random(SEG_MIN, SEG_MAX), target - off)
        if not rawsend_payload_segmented(fake, banner_piece(off, len, rot), off) then break end
        off = off + len
        sent = sent + len
    end
    return sent
end

local function chop_server_data(ctx, desync, state, tcp, payload, chop)
    if #payload == 0 or not chop or chop <= 0 then return VERDICT_PASS end
    local offset = (tcp.th_seq - state.ios_server_seq) % SEQ_SPACE
    if offset >= SH_LIMIT then
        instance_cutoff(ctx, nil)
        return VERDICT_PASS
    end
    if state.ios then state.ios_reply = true end
    local limit = math.min(#payload, SH_LIMIT - offset)
    if limit <= chop then return VERDICT_PASS end
    for off = 0, limit - 1, chop do
        local chunk = payload:sub(off + 1, math.min(off + chop, limit))
        if not rawsend_payload_segmented(desync, chunk, off) then return VERDICT_PASS end
    end
    if limit < #payload and not rawsend_payload_segmented(desync, payload:sub(limit + 1), limit) then
        return VERDICT_PASS
    end
    return VERDICT_DROP
end

local function record_client_header(state, offset, payload)
    if state.hdr_done or offset >= 6 then return end
    local h = state.hdr or {}
    state.hdr = h
    for i = 1, math.min(#payload, 6 - offset) do
        h[offset + i] = payload:byte(i)
    end
    if h[1] and h[1] ~= 22 then
        state.hdr_done = true
        state.is_tls = false
        state.hdr = nil
        return
    end
    if h[1] and h[2] and h[3] and h[4] and h[5] and h[6] then
        state.hdr_done = true
        local size = h[4] * 256 + h[5]
        if h[1] == 22 and h[2] == 3 and h[6] == 1 and size >= 4 and size <= 16384 then
            state.is_tls = true
            state.hello_end = 5 + size
        else
            state.is_tls = false
        end
        state.hdr = nil
    end
end

local function split_badsum_5(desync, payload)
    local n = #payload
    local c1 = math.floor(n / 5)
    local c2 = math.floor(2 * n / 5)
    local c3 = math.floor(3 * n / 5)
    local c4 = math.floor(4 * n / 5)
    if not rawsend_payload_segmented(desync, payload:sub(1, c1), 0) then return false end
    if not rawsend_payload_segmented(desync, payload:sub(c2 + 1, c3), c2) then return false end
    if not rawsend_payload_segmented(desync, payload:sub(c3 + 1, c4), c3) then return false end
    if not rawsend_payload_segmented(desync, payload:sub(c4 + 1, n), c4) then return false end
    local old_badsum = desync.arg.badsum
    desync.arg.badsum = true
    local ok = rawsend_payload_segmented(desync, payload:sub(c1 + 1, c2), c1)
    desync.arg.badsum = old_badsum
    return ok
end

function lets_resend(ctx, desync)
    local dis, track = desync.dis, desync.track
    local tcp = dis.tcp
    if not tcp or not track or not track.lua_state then return VERDICT_PASS end
    local flags, payload = tcp.th_flags, dis.payload or ""
    if bitand(flags, TH_FIN + TH_RST) ~= 0 then return VERDICT_PASS end
    local state = track.lua_state
    if desync.arg and desync.arg.bridge and dis.ip then
        state = flow_state(dis, state, desync.outgoing, flags)
        if not state then return VERDICT_PASS end
    end

    local syn = bitand(flags, TH_SYN + TH_ACK)
    if not desync.outgoing and syn == TH_SYN then
        if not state.started then
            state.started = true
            state.ios = is_ios_syn(tcp)
            state.client_ts = find_ts(tcp) ~= nil
        end
        if state.ios and (IOS_MODE == "bypass" or IOS_MODE == "exclude") then
            instance_cutoff(ctx, nil)
        end
        return VERDICT_PASS
    end
    if state.ios and (IOS_MODE == "bypass" or IOS_MODE == "exclude") then return VERDICT_PASS end

    if desync.outgoing and syn == TH_SYN + TH_ACK then
        if not state.ack0 then
            state.ack0 = tcp.th_ack
            state.server_shift = wscale(tcp)
            state.ios_server_seq = (tcp.th_seq + 1) % SEQ_SPACE
        end
        if (state.ios and IOS_MODE == "split") or state.released then return VERDICT_PASS end
        tcp.th_win = HOLD_WIN
        return VERDICT_MODIFY
    end

    if not state.ack0 then return VERDICT_PASS end

    -- 1) iOS (split): поведение v3 — нарезка ServerHello без window clamp и PAWS.
    if state.ios and IOS_MODE == "split" then
        if desync.outgoing then
            if not state.hello_end then
                if state.hdr_done then instance_cutoff(ctx, nil) end
                return VERDICT_PASS
            end
            local chop = IOS_CHOP > 0 and IOS_CHOP or SH_CHOP
            return chop_server_data(ctx, desync, state, tcp, payload, chop)
        end
        if #payload == 0 then return VERDICT_PASS end
        local offset = (tcp.th_seq - state.ack0) % SEQ_SPACE
        if offset >= SEQ_SPACE / 2 then return VERDICT_PASS end
        if state.hello_end then
            if state.ios_reply and offset >= state.hello_end then
                instance_cutoff(ctx, nil)
            end
            return VERDICT_PASS
        end
        record_client_header(state, offset, payload)
        if state.hdr_done and not state.is_tls then
            instance_cutoff(ctx, nil)
        end
        return VERDICT_PASS
    end

    -- 2) non-iOS: удержание ACK -> PAWS-баннер при ack>=hold_target -> ServerHello chop.
    if desync.outgoing then
        if not state.released and bitand(flags, TH_ACK) ~= 0 then
            local acked = (tcp.th_ack - state.ack0) % SEQ_SPACE
            local target = state.hold_target or HOLD_WIN
            if state.split_done and acked < SEQ_SPACE / 2 and acked >= target then
                state.released = true
                send_paws_banner(desync, state)
            elseif acked < target or acked >= SEQ_SPACE / 2 then
                if #payload == 0 then
                    tcp.th_win = math.max(1, math.ceil(ACK_WIN / (2 ^ (state.server_shift or 0))))
                    return VERDICT_MODIFY
                end
                return VERDICT_PASS
            end
        end
        if state.released then
            return chop_server_data(ctx, desync, state, tcp, payload, SH_CHOP)
        end
        return VERDICT_PASS
    end

    -- 2) non-iOS: входящие данные — 5-частный disorder+badsum на первом окне.
    if #payload == 0 or state.split_done then return VERDICT_PASS end
    local offset = (tcp.th_seq - state.ack0) % SEQ_SPACE
    if offset >= SEQ_SPACE / 2 then return VERDICT_PASS end
    record_client_header(state, offset, payload)
    if not state.hold_target and state.hdr_done then
        if state.is_tls and state.hello_end then
            state.hold_target = math.min(HOLD_WIN, state.hello_end)
        else
            state.hold_target = math.min(HOLD_WIN, math.max(1, offset + #payload))
        end
    end
    if #payload < 20 then
        if state.hdr_done and not state.is_tls and (offset + #payload) >= (state.hold_target or 0) then
            state.split_done = true
            state.released = true
            instance_cutoff(ctx, false)
        end
        return VERDICT_PASS
    end
    if not state.hold_target then
        state.hold_target = math.min(HOLD_WIN, offset + #payload)
    end
    state.split_done = true
    if split_badsum_5(desync, payload) then
        instance_cutoff(ctx, false)
        return VERDICT_DROP
    end
    state.split_done = false
    return VERDICT_PASS
end
LUAEOF
}

zapret2_write_paws_lua() {
    local _dst="${1:-$ZAPRET2_LUA}" _hold _total _chop
    _hold="$ZAPRET2_V3_HOLD" _total="$ZAPRET2_V3_TOTAL" _chop="$ZAPRET2_V3_CHOP"
    zapret2_validate_v3 "$_hold" "$_total" "$_chop" || {
        _hold="$ZAPRET2_DEFAULT_V3_HOLD"
        _total="$ZAPRET2_DEFAULT_V3_TOTAL"
        _chop="$ZAPRET2_DEFAULT_V3_CHOP"
    }
    cat > "$_dst" << LUAEOF
-- Zapret2 MTProto fix v3 — MTProxyL
-- Профиль ios+all: обработка всех клиентов на этапе рукопожатия.
-- https://github.com/Liafanx/MTProxyL

local SEQ_SPACE = 4294967296
local DEF_HOLD = ${_hold}
local DEF_TOTAL = ${_total}
local DEF_SEG = 1300
local DEF_TSBACK = 120000
local DEF_SEQOFF = 0x40000000
local DEF_HOLDWIN = ${_hold}
local DEF_SH = ${_chop}
local DEF_SHLIMIT = 8192
local DEF_BANNER = "SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.5\r\n"
local TAIL_CAP = 8192
local bridge_pending = {}
local bridge_count, bridge_sweep_at = 0, 0

-- string.unpack в песочнице nfqws2 недоступен — считаем байты вручную.
local function u32be(d, pos)
	return d:byte(pos) * 16777216 + d:byte(pos + 1) * 65536 + d:byte(pos + 2) * 256 + d:byte(pos + 3)
end

local function u32bin(v)
	v = v % SEQ_SPACE
	return string.char(math.floor(v / 16777216) % 256,
		math.floor(v / 65536) % 256, math.floor(v / 256) % 256, v % 256)
end

local function is_ios_syn(tcp)
	if tcp.th_win ~= 65535 or not tcp.options then return false end
	local o, n = tcp.options, #tcp.options
	if n == 8 and o[8].kind == 0 then n = 7 end
	return n == 7 and o[1].kind == 2 and o[2].kind == 1 and o[3].kind == 3 and
		o[4].kind == 1 and o[5].kind == 1 and o[6].kind == 8 and o[7].kind == 4
end

local function bridge_state(dis, state, outgoing, flags)
	local tcp = dis.tcp
	local syn = bitand(flags, TH_SYN + TH_ACK)
	if syn ~= TH_SYN and syn ~= TH_SYN + TH_ACK then return state.bridge_flow end
	local now = os.time()
	if now >= bridge_sweep_at then
		for key, entry in pairs(bridge_pending) do
			if entry.expires <= now then
				bridge_pending[key], bridge_count = nil, bridge_count - 1
			end
		end
		bridge_sweep_at = now + 5
	end
	if not outgoing and syn == TH_SYN then
		if state.bridge_flow then return state.bridge_flow end
		local key = dis.ip.ip_src .. ":" .. tcp.th_sport .. ":" .. ((tcp.th_seq + 1) % SEQ_SPACE)
		local entry = bridge_pending[key]
		if entry then
			entry.flow = nil
			return nil
		end
		if bridge_count < 4096 then
			local flow = {}
			bridge_pending[key] = { flow = flow, expires = now + 30 }
			bridge_count = bridge_count + 1
			state.bridge_flow = flow
			return flow
		end
		return nil
	end
	if outgoing and syn == TH_SYN + TH_ACK then
		local key = dis.ip.ip_dst .. ":" .. tcp.th_dport .. ":" .. tcp.th_ack
		local entry = bridge_pending[key]
		local flow = entry and entry.expires > now and entry.flow
		if flow and (not state.bridge_flow or state.bridge_flow == flow) then
			bridge_pending[key], bridge_count = nil, bridge_count - 1
			state.bridge_flow = flow
		end
		return state.bridge_flow
	end
end

local function ts_shift(dis, delta)
	local tcp = dis.tcp
	if not tcp or not tcp.options then return false end
	local i = find_tcp_option(tcp.options, TCP_KIND_TS)
	if not i then return false end
	local d = tcp.options[i].data
	if not d or #d < 8 then return false end
	local tsval = u32be(d, 1)
	local tsecr = d:sub(5, 8)
	tcp.options[i].data = u32bin(tsval - delta) .. tsecr
	return true
end

local function piece(banner, off, len)
	local s = off == 0 and banner or ""
	if #s >= len then return s:sub(1, len) end
	local fill = "0123456789abcdef"
	local need = len - #s
	local reps = math.ceil(need / #fill)
	return s .. string.rep(fill, reps):sub(1, need)
end

local function fake_desync(desync, dis)
	return {
		dis = dis,
		arg = {},
		ifout = nil,
		fwmark = desync.fwmark,
		tcp_mss = desync.tcp_mss or 1400,
		outgoing = false,
		track = desync.track,
	}
end

local function send_fakes(desync, opt)
	local dis = deepcopy(desync.dis)
	local ok
	if opt.mode == "badseq" then
		dis.tcp.th_seq = (dis.tcp.th_seq + opt.seqoff) % SEQ_SPACE
		ok = true
	else
		ok = ts_shift(dis, opt.tsback)
	end
	if not ok then return 0 end
	dis.payload = ""
	local fake = {
		dis = dis,
		arg = {},
		ifout = desync.ifout,
		fwmark = desync.fwmark,
		tcp_mss = desync.tcp_mss or 1400,
		outgoing = true,
		track = desync.track,
	}
	local sent = 0
	for off = 0, opt.total - 1, opt.seg do
		local len = math.min(opt.seg, opt.total - off)
		if not rawsend_payload_segmented(fake, piece(opt.banner, off, len), off) then break end
		sent = sent + len
	end
	DLOG("paws: sent "..sent.." mode="..opt.mode.." ok="..tostring(ok).." seqoff="..opt.seqoff)
	return sent
end

local function flush_tail(desync, state)
	local list = state.paws_pending
	if not list then return 0 end
	local total = 0
	for i = 1, #list do
		local p = list[i]
		if rawsend_payload_segmented(fake_desync(desync, p.dis), p.dis.payload) then
			total = total + #p.dis.payload
		end
	end
	state.paws_pending = nil
	return total
end

local function stash(state, dis, payload, seq_off)
	if not state.paws_pending then state.paws_pending = {} end
	local used = state.paws_bytes or 0
	if used + #payload > TAIL_CAP then return false end
	local d = deepcopy(dis)
	d.payload = payload
	d.tcp.th_seq = (d.tcp.th_seq + seq_off) % SEQ_SPACE
	table.insert(state.paws_pending, { dis = d })
	state.paws_bytes = used + #payload
	return true
end

function paws(ctx, desync)
	local dis = desync.dis
	local tcp = dis.tcp
	local state = desync.track and desync.track.lua_state
	if not tcp or not state then return VERDICT_PASS end
	local flags = tcp.th_flags
	if bitand(flags, TH_FIN + TH_RST) ~= 0 then return VERDICT_PASS end
	-- DNAT меняет адрес/порт между forward и postrouting.
	if desync.arg.bridge and dis.ip then
		state = bridge_state(dis, state, desync.outgoing, flags)
		if not state then return VERDICT_PASS end
	end
	local payload = dis.payload or ""
	local hold = tonumber(desync.arg.hold) or DEF_HOLD
	local mode = desync.arg.mode or "ts"
	local ios_mode = desync.arg.ios or "all"
	local fragment_others = desync.arg.other_fragment ~= "off"
	if state.paws_ios and ios_mode == "bypass" then return VERDICT_PASS end

	if desync.outgoing then
		if bitand(flags, TH_SYN + TH_ACK) == TH_SYN + TH_ACK then
			if state.paws_ios and ios_mode ~= "all" then
				state.paws_sisn = tcp.th_seq
				state.paws_ok = true
				state.paws_ready = true
				DLOG("paws: ios chop only")
				return VERDICT_PASS
			end
			state.paws_client0 = tcp.th_ack
			state.paws_sisn = tcp.th_seq
			local has_ts = find_tcp_option(tcp.options, TCP_KIND_TS) ~= nil
			-- Клиентам без TCP-timestamps отправляем внеоконный вариант.
			local effmode = mode
			if mode ~= "chop" and mode ~= "badseq" and not has_ts then effmode = "badseq" end
			state.paws_effmode = effmode
			state.paws_ok = (effmode == "badseq") or (mode == "chop") or has_ts
			DLOG("paws: synack mode="..mode.." eff="..effmode.." ts="..tostring(has_ts))
			if mode == "chop" then state.paws_ready = true; return VERDICT_PASS end
			local hw = tonumber(desync.arg.holdwin) or DEF_HOLDWIN
			if state.paws_ok and hw > 0 then
				tcp.th_win = hw
				state.paws_holdwin = hw
				DLOG("paws: synack win "..hw)
				return VERDICT_MODIFY
			end
			return VERDICT_PASS
		end
		if state.paws_ok and not state.paws_ready and #payload == 0
				and bitand(flags, TH_ACK) ~= 0 then
			local acked = (tcp.th_ack - (state.paws_client0 or 0)) % SEQ_SPACE
			if state.paws_client0 and acked >= hold then
				send_fakes(desync, {
					mode = state.paws_effmode or mode,
					total = tonumber(desync.arg.total) or DEF_TOTAL,
					seg = tonumber(desync.arg.seg) or DEF_SEG,
					tsback = tonumber(desync.arg.tsback) or DEF_TSBACK,
					seqoff = tonumber(desync.arg.seqoff) or DEF_SEQOFF,
					banner = desync.arg.banner or DEF_BANNER,
				})
				state.paws_ready = true
				local sent = flush_tail(desync, state)
				DLOG("paws: tail flushed "..sent)
			end
			return VERDICT_PASS
		end
		if state.paws_ok and state.paws_ready and #payload > 0 and state.paws_sisn then
			local sh = tonumber(desync.arg.sh) or DEF_SH
			local lim = tonumber(desync.arg.shlimit) or DEF_SHLIMIT
			local offset = (tcp.th_seq - (state.paws_sisn + 1)) % SEQ_SPACE
			if sh > 0 and offset < lim and (fragment_others or state.paws_ios) then
				for off = 0, #payload - 1, sh do
					if not rawsend_payload_segmented(desync, payload:sub(off + 1, off + sh), off) then
						return VERDICT_PASS
					end
				end
				DLOG("paws: sh chopped "..#payload.." by "..sh.." at "..offset)
				return VERDICT_DROP
			end
		end
		return VERDICT_PASS
	end

	-- Отмечаем iOS для независимой настройки ответа.
	if (ios_mode ~= "all" or not fragment_others) and #payload == 0 and bitand(flags, TH_SYN + TH_ACK) == TH_SYN and is_ios_syn(tcp) then
		state.paws_ios = true
		DLOG("paws: ios client")
		return VERDICT_PASS
	end

	-- Входящие данные клиента.
	if #payload == 0 or not state.paws_client0 or not state.paws_ok then return VERDICT_PASS end
	if state.paws_ready then return VERDICT_PASS end
	local offset = (tcp.th_seq - state.paws_client0) % SEQ_SPACE
	if not state.paws_hold then
		if offset ~= 0 or #payload <= hold then return VERDICT_PASS end
		local head = payload:sub(1, hold)
		if not rawsend_payload_segmented(desync, head) then return VERDICT_PASS end
		if not stash(state, dis, payload:sub(hold + 1), hold) then return VERDICT_PASS end
		state.paws_hold = true
		DLOG("paws: hold "..hold.." of "..#payload)
		return VERDICT_DROP
	end
	if stash(state, dis, payload, 0) then return VERDICT_DROP end
	state.paws_ready = true
	flush_tail(desync, state)
	return VERDICT_PASS
end
LUAEOF
    [ "$?" -eq 0 ] || return 1
    if [ "$_dst" = "$ZAPRET2_LUA" ]; then log_success "Lua скрипт записан: ${ZAPRET2_LUA}"; fi
}

zapret2_validate_v2() {
    local _win="$1" _len="$2"
    [[ "$_win" =~ ^[1-9][0-9]{0,3}$ && "$_len" =~ ^[1-9][0-9]{0,3}$ ]] &&
        [ "$_win" -le 1400 ] && [ "$_len" -lt "$_win" ]
}

zapret2_validate_v2_extra() {
    local _release="$1" _ios="${2:-$ZAPRET2_IOS}" _mss="${3:-$ZAPRET2_IOS_MSS}"
    [[ "$_release" =~ ^[1-9][0-9]{0,4}$ ]] && [ "$_release" -le 65535 ] &&
        zapret2_validate_ios "$_ios" "$_mss"
}

zapret2_validate_ios() {
    case "$1" in bypass|exclude|split|normal) ;; *) return 1 ;; esac
    [[ "$2" =~ ^[1-9][0-9]{0,3}$ ]] && [ "$2" -ge 64 ] && [ "$2" -le 1460 ]
}

# Отпечаток SYN от iOS/macOS: окно 65535 и порядок опций MSS,NOP,WS,NOP,NOP,TS,SACK.
zapret2_ios_fingerprint() {
    printf %s "@th,108,20 0x2ffff @th,160,16 0x204 @th,192,16 0x103 @th,224,24 0x10108 @th,320,32 0x4020000"
}

# Параметры профиля v3: окно SYN+ACK, объём служебного потока, фрагмент ответа.
zapret2_validate_v3() {
    local _hold="$1" _total="$2" _chop="$3"
    [[ "$_hold" =~ ^[1-9][0-9]{0,3}$ ]] && [ "$_hold" -ge 100 ] && [ "$_hold" -le 4000 ] || return 1
    [[ "$_total" =~ ^[0-9]{1,6}$ ]] && [ "$_total" -le 200000 ] || return 1
    [[ "$_chop" =~ ^[0-9]{1,4}$ ]] && [ "$_chop" -le 1460 ] || return 1
    [ "$_total" -eq 0 ] || [ "$_total" -ge 2600 ] || return 1
    [ "$_chop" -eq 0 ] || [ "$_chop" -ge 32 ] || return 1
    return 0
}

zapret2_exclude_file() {
    printf '%s/zapret2-exclude.list\n' "$ZAPRET2_ETC_DIR"
}

zapret2_exclude_attached() {
    local _entry="--ipset-exclude=$(zapret2_exclude_file)" _conf
    grep -qxF -- "$_entry" "$ZAPRET2_CONF" || return 1
    for _conf in "${ZAPRET2_CONF%.conf}"-*.conf; do
        [ -f "$_conf" ] || continue
        grep -qxF -- "$_entry" "$_conf" || return 1
    done
}

zapret2_exclude_normalize() {
    local _input="$1" _ip="${1%%/*}" _prefix=32 _a _b _c _d _net
    zapret2_validate_ipv4 "$_ip" || return 1
    if [[ "$_input" == */* ]]; then
        _prefix="${_input#*/}"
        [[ "$_prefix" =~ ^[0-9]{1,2}$ ]] && [ "$_prefix" -le 32 ] || return 1
        _prefix=$((10#$_prefix))
    fi
    IFS=. read -r _a _b _c _d <<< "$_ip"
    _net=$(( (10#$_a << 24) | (10#$_b << 16) | (10#$_c << 8) | 10#$_d ))
    _net=$(( (_net >> (32 - _prefix)) << (32 - _prefix) ))
    printf '%d.%d.%d.%d' "$((_net >> 24))" "$((_net >> 16 & 255))" "$((_net >> 8 & 255))" "$((_net & 255))"
    [ "$_prefix" -eq 32 ] || printf '/%d' "$_prefix"
    printf '\n'
}

zapret2_exclude_change() (
    local _action="$1" _entry="$2" _file="$3" _tmp _lock
    mkdir -p "$ZAPRET2_ETC_DIR" || return 1
    exec {_lock}>"${_file}.lock" && flock -x "$_lock" || return 1
    if [ ! -e "$_file" ]; then
        [ "$_action" = add ] || return 0
        install -m 644 /dev/null "$_file" || return 1
    fi

    _tmp=$(mktemp "${_file}.XXXXXX") || return 1
    trap 'rm -f -- "$_tmp"' EXIT
    # Перед подключением файла к работающему nfqws2 сохраняем старое содержимое.
    awk -v entry="$_entry" -v action="$_action" '
        $0 == entry {if (action == "remove") next; found = 1}
        {print}
        END {if (action == "add" && !found) print entry}
    ' "$_file" > "$_tmp" || return 1
    if [ "$ZAPRET2_APPLIED" = true ] && ! zapret2_exclude_attached; then
        zapret2_set_profile "$ZAPRET2_PROFILE" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" || return 1
    fi
    if ! cmp -s "$_tmp" "$_file"; then
        chmod 644 "$_tmp" && mv -f "$_tmp" "$_file" || return 1
    fi
)

zapret2_exclude_command() {
    local _file _entry
    _file=$(zapret2_exclude_file)
    case "$#:${1:-list}" in
        0:list|1:list)
            if [ -r "$_file" ]; then awk 'NF && !/^[[:space:]]*#/' "$_file"; fi ;;
        2:add|2:remove)
            check_root
            _entry=$(zapret2_exclude_normalize "$2") || { log_error "Укажите IPv4-адрес или подсеть IPv4 в формате CIDR"; return 1; }
            zapret2_exclude_change "$1" "$_entry" "$_file" || { log_error "Не удалось сохранить исключения Zapret2"; return 1; }
            log_success "Исключения Zapret2 сохранены" ;;
        *) log_error "Использование: mtproxyl nft zapret2-exclude list|add <IPv4/CIDR>|remove <IPv4/CIDR>"; return 1 ;;
    esac
}

zapret2_write_v2_lua() {
    zapret2_validate_v2 "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" &&
        zapret2_validate_v2_extra "$ZAPRET2_V2_RELEASE" || return 1
    local _ios_mss=0
    [ "$ZAPRET2_IOS" != split ] || _ios_mss="$ZAPRET2_IOS_MSS"
    cat > "$1" << LUAEOF
-- Zapret2 MTProto fix v2 — MTProxyL
local win, len, release_at = ${ZAPRET2_V2_WIN}, ${ZAPRET2_V2_LEN}, ${ZAPRET2_V2_RELEASE}
$(_zapret2_ios_lua "$_ios_mss")

local function get_wscale(options)
    local i = find_tcp_option(options, TCP_KIND_SCALE)
    local data = i and options[i].data
    return math.min(data and data:byte(1) or 0, 14)
end

local function ack_window(shift)
    local unit = 2 ^ shift
    return math.max(math.floor(win / unit + 0.5), math.floor(len / unit) + 1)
end

local function is_ios_syn(tcp)
    if tcp.th_win ~= 65535 or not tcp.options then return false end
    local o, n = tcp.options, #tcp.options
    if n == 8 and o[8].kind == 0 then n = 7 end
    return n == 7 and o[1].kind == 2 and o[2].kind == 1 and o[3].kind == 3 and
        o[4].kind == 1 and o[5].kind == 1 and o[6].kind == 8 and o[7].kind == 4
end

local function ios_client_data(ctx, state, tcp, payload)
    local offset = (tcp.th_seq - state.ack0) % sequence_space
    if state.hello_end then
        if state.ios_reply and offset >= state.hello_end and offset < sequence_space / 2 then
            instance_cutoff(ctx, nil)
        end
    elseif offset < 6 then
        -- Собираем первые шесть байт даже при разбитом заголовке TLS.
        local h = state.hello_header or {}
        state.hello_header = h
        for i = 1, math.min(#payload, 6 - offset) do h[offset + i] = payload:byte(i) end
        if h[1] and h[2] and h[3] and h[4] and h[5] and h[6] then
            local size = h[4] * 256 + h[5]
            if h[1] == 22 and h[2] == 3 and h[6] == 1 and size >= 4 and size <= 16384 then
                state.hello_end = 5 + size
            else
                instance_cutoff(ctx, nil)
            end
        end
    end
    return VERDICT_PASS
end

local function ios_server_data(ctx, desync, state, tcp, payload)
    if #payload == 0 then return VERDICT_PASS end
    local offset = (tcp.th_seq - state.ios_server_seq) % sequence_space
    if not state.hello_end or offset >= ios_limit then
        instance_cutoff(ctx, nil)
        return VERDICT_PASS
    end
    state.ios_reply = true
    local limit = math.min(#payload, ios_limit - offset)
    if limit <= ios_mss then return VERDICT_PASS end
    -- Инъекции получают штатную метку nfqws2 и проходят мимо очереди.
    for off = 0, limit - 1, ios_mss do
        local piece = payload:sub(off + 1, math.min(off + ios_mss, limit))
        if not rawsend_payload_segmented(desync, piece, off) then return VERDICT_PASS end
    end
    if limit < #payload and not rawsend_payload_segmented(desync, payload:sub(limit + 1), limit) then
        return VERDICT_PASS
    end
    return VERDICT_DROP
end

function lets_resend(ctx, desync)
    local dis = desync.dis
    local tcp = dis.tcp
    local payload = dis.payload or ""
    local state = desync.track and desync.track.lua_state
    if not tcp or not state then return VERDICT_PASS end
    local flags = tcp.th_flags
    if bitand(flags, TH_FIN + TH_RST) ~= 0 then return VERDICT_PASS end
    if not desync.outgoing and bitand(flags, TH_SYN + TH_ACK) == TH_SYN then
        state.ios = ios_mss > 0 and is_ios_syn(tcp)
        return VERDICT_PASS
    end

    if desync.outgoing then
        if bitand(flags, TH_SYN + TH_ACK) == TH_SYN + TH_ACK then
            state.ack0 = tcp.th_ack
            state.broken_upto = 0
            if state.ios then
                state.ios_server_seq = (tcp.th_seq + 1) % sequence_space
                return VERDICT_PASS
            end
            state.win_ack = ack_window(get_wscale(tcp.options))
            -- На SYN+ACK масштаб объявляется, а поле окна передаётся в байтах.
            wsize_rewrite(dis, {wsize = math.min(win, tcp.th_win)})
            return VERDICT_MODIFY
        end
        if not state.ack0 or bitand(flags, TH_ACK) == 0 then return VERDICT_PASS end
        if state.ios then return ios_server_data(ctx, desync, state, tcp, payload) end
        if #payload > 0 or (tcp.th_ack - state.ack0) % sequence_space >= release_at then
            instance_cutoff(ctx, nil)
            return VERDICT_PASS
        end
        wsize_rewrite(dis, {wsize = math.min(state.win_ack, tcp.th_win)})
        return VERDICT_MODIFY
    end

    if not state.ack0 or #payload == 0 then return VERDICT_PASS end
    if state.ios then return ios_client_data(ctx, state, tcp, payload) end
    local offset = (tcp.th_seq - state.ack0) % sequence_space
    if offset >= release_at or offset < state.broken_upto then return VERDICT_PASS end
    if #payload <= len then return VERDICT_PASS end

    local first = payload:sub(1, len)
    local middle = payload:sub(len + 1, 2 * len)
    local tail = payload:sub(2 * len + 1)
    if not rawsend_payload_segmented(desync, first) then return VERDICT_PASS end
    if #tail > 0 and not rawsend_payload_segmented(desync, tail, 2 * len) then return VERDICT_PASS end
    local saved_badsum = desync.arg.badsum
    desync.arg.badsum = true
    local sent = rawsend_payload_segmented(desync, middle, len)
    desync.arg.badsum = saved_badsum
    if not sent then return VERDICT_PASS end

    state.broken_upto = offset + #payload
    return VERDICT_DROP
end
LUAEOF
}

_zapret2_validate_profile_lua() {
    local _candidate="$1" _config="$2" _source="$3" _line _found=false
    [ -r "$_source" ] || return 1
    {
        printf '%s\n' --dry-run
        while IFS= read -r _line || [ -n "$_line" ]; do
            case "$_line" in
                "--lua-init=@$ZAPRET2_LUA") _line="--lua-init=@$_candidate"; _found=true ;;
                --debug[=\ ]*) continue ;;
            esac
            printf '%s\n' "$_line"
        done < "$_source"
    } > "$_config" || return 1
    [ "$_found" = true ] && "$ZAPRET2_BIN" "@$_config" >/dev/null
}

zapret2_validate_v4() {
    local _value
    [ "$#" -eq 8 ] || return 1
    for _value in "$@"; do [[ "$_value" =~ ^[0-9]{1,7}$ ]] || return 1; done
    [ "$((10#$1))" -ge 2 ] && [ "$((10#$1))" -le 65535 ] &&
        [ "$((10#$2))" -ge 1 ] && [ "$((10#$2))" -le 65535 ] &&
        { [ "$((10#$3))" -eq 0 ] || { [ "$((10#$3))" -ge 32 ] && [ "$((10#$3))" -le 1460 ]; }; } &&
        [ "$((10#$4))" -ge 1 ] && [ "$((10#$4))" -le 65535 ] &&
        zapret2_validate_v3_bytes "$5" && zapret2_validate_v3_bytes "$6" &&
        [ "$((10#$7))" -le "$((10#$8))" ] &&
        { [ "$((10#$7)):$((10#$8))" = 0:0 ] ||
            { [ "$((10#$7))" -ge 2600 ] && [ "$((10#$8))" -le 200000 ]; }; }
}

zapret2_validate_v5() {
    [ "$#" -eq 11 ] || return 1
    local _v
    for _v in "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "${10}" "${11}"; do
        [[ "$_v" =~ ^[0-9]{1,7}$ ]] || return 1
    done
    case "$9" in on|off) ;; *) return 1 ;; esac
    local _b=$((10#$1)) _bw=$((10#$2)) _w=$((10#$3)) _irm=$((10#$4)) _bm=$((10#$5)) _ir=$((10#$6)) _sc=$((10#$7)) _sl=$((10#$8))
    [ "$_b" -ge 1 ] && [ "$_b" -le 4 ] &&
        [ "$_bw" -ge 4000 ] && [ "$_bw" -le 15000 ] &&
        [ "$_w" -ge 4000 ] && [ "$_w" -le 12000 ] &&
        { [ "$_irm" -eq 0 ] || { [ "$_irm" -ge 15000 ] && [ "$_irm" -le 60000 ]; }; } &&
        [ "$_bm" -ge 1 ] && [ "$_bm" -le "$_b" ] &&
        [ "$_ir" -ge 20000 ] && [ "$_ir" -le 120000 ] && [ "$_ir" -ge "$_irm" ] &&
        { [ "$_sc" -eq 0 ] || { [ "$_sc" -ge 32 ] && [ "$_sc" -le 1460 ]; }; } &&
        [ "$_sl" -ge 512 ] && [ "$_sl" -le 65535 ] &&
        zapret2_validate_v3_bytes "${10}" && zapret2_validate_v3_bytes "${11}"
}

zapret2_set_profile() (
    local _profile="$1" _win="$2" _len="$3"
    local _release="${4-$ZAPRET2_V2_RELEASE}" _ios="${5-$ZAPRET2_IOS}" _mss="${6-$ZAPRET2_IOS_MSS}"
    local _hold="${7-$ZAPRET2_V3_HOLD}" _total="${8-$ZAPRET2_V3_TOTAL}" _chop="${9-$ZAPRET2_V3_CHOP}"
    local _other_fragment="${10-$ZAPRET2_V3_OTHER_FRAGMENT}"
    local _v4_win="${11-$ZAPRET2_V4_WIN}" _v4_ack="${12-$ZAPRET2_V4_ACK_WIN}"
    local _v4_split="${13-$ZAPRET2_V4_SPLIT}" _v4_release="${14-$ZAPRET2_V4_RELEASE}"
    local _v4_in="${15-$ZAPRET2_V4_IN_BYTES}" _v4_out="${16-$ZAPRET2_V4_OUT_BYTES}"
    local _v4_min="${17-$ZAPRET2_V4_TOTAL_MIN}" _v4_max="${18-$ZAPRET2_V4_TOTAL_MAX}"
    local _reload=false _stage="" _running=false _out="$ZAPRET2_OUT_RANGE" _in="$ZAPRET2_IN_RANGE"
    local _file _name _live _updated=true _restore_failed=false _update_nft=false _exclude _first_next=""
    local _n_target _n_current _port _i _prev_profile
    local -a _changed=() _created=() _removed=()
    case "$_profile" in
        v1|v2|v3|v4|v5) ;;
        *) log_error "Неизвестный профиль Zapret2: $_profile"; return 1 ;;
    esac
    zapret2_validate_v2_extra "$_release" "$_ios" "$_mss" ||
        { log_error "Порог 1–65535 байт, режим iOS bypass|exclude|split|normal, MSS 64–1460 байт"; return 1; }
    if [ "$_profile" = v2 ]; then
        zapret2_validate_v2 "$_win" "$_len" || { log_error "Допустимо 1 ≤ len < win ≤ 1400"; return 1; }
        _out=a _in=a
    fi
    if [ "$_profile" = v3 ]; then
        zapret2_validate_v3 "$_hold" "$_total" "$_chop" ||
            { log_error "Окно 100–4000, объём 0 или 2600–200000, фрагмент 0 или 32–1460 байт"; return 1; }
        _out=a _in=a
    fi
    zapret2_validate_v4 "$_v4_win" "$_v4_ack" "$_v4_split" "$_v4_release" \
        "$_v4_in" "$_v4_out" "$_v4_min" "$_v4_max" || {
        log_error "Параметры v4: окно 2–65535, ACK 1–65535 байт, фрагмент 0 или 32–1460, предел 1–65535, бюджет 0–1048576, объём 0 или 2600–200000"
        return 1
    }
    if [ "$_profile" = v4 ]; then
        _out=a _in=a
        if [ "$_v4_win:$_v4_ack:$_v4_split:$_v4_release:$_v4_in:$_v4_out:$_v4_min:$_v4_max" != \
            "$ZAPRET2_V4_WIN:$ZAPRET2_V4_ACK_WIN:$ZAPRET2_V4_SPLIT:$ZAPRET2_V4_RELEASE:$ZAPRET2_V4_IN_BYTES:$ZAPRET2_V4_OUT_BYTES:$ZAPRET2_V4_TOTAL_MIN:$ZAPRET2_V4_TOTAL_MAX" ]; then
            _reload=true
        fi
        if [ "$ZAPRET2_APPLIED" = true ] && [ "$_v4_in:$_v4_out" != "$ZAPRET2_V4_IN_BYTES:$ZAPRET2_V4_OUT_BYTES" ]; then _update_nft=true; fi
    fi
    if [ "$_profile" = v5 ]; then
        zapret2_validate_v5 "$ZAPRET2_V5_BURST" "$ZAPRET2_V5_BURST_WINDOW" "$ZAPRET2_V5_WINDOW" \
            "$ZAPRET2_V5_IDLE_RESET_MID" "$ZAPRET2_V5_BURST_MID" "$ZAPRET2_V5_IDLE_RESET" \
            "$ZAPRET2_V5_SH_CHOP" "$ZAPRET2_V5_SH_LIMIT" "$ZAPRET2_V5_OTHER_FRAGMENT" \
            "$ZAPRET2_V5_IN_BYTES" "$ZAPRET2_V5_OUT_BYTES" || {
            log_error "Некорректные параметры профиля Zapret2 v5"
            return 1
        }
        _out=a _in=a _reload=true
    fi
    if [ "$_profile" != "$ZAPRET2_PROFILE" ] ||
        [ "$_release:$_ios:$_mss" != "$ZAPRET2_V2_RELEASE:$ZAPRET2_IOS:$ZAPRET2_IOS_MSS" ] ||
        { [ "$_profile" = v2 ] && [ "$_win:$_len" != "$ZAPRET2_V2_WIN:$ZAPRET2_V2_LEN" ]; } ||
        { [ "$_profile" = v3 ] &&
            [ "$_hold:$_total:$_chop:$_other_fragment" != "$ZAPRET2_V3_HOLD:$ZAPRET2_V3_TOTAL:$ZAPRET2_V3_CHOP:$ZAPRET2_V3_OTHER_FRAGMENT" ]; }; then
        _reload=true
    fi
    if [ "$ZAPRET2_APPLIED" = true ] &&
        { ! zapret2_nft_profile_current "$_profile" ||
            { [ "$_profile" != v3 ] && ! zapret2_nft_ios_current "$(case "$_profile" in v4) echo "$ZAPRET2_V4_IOS" ;; v5) echo "$ZAPRET2_V5_IOS" ;; *) echo "$_ios" ;; esac)"; }; }; then
        _reload=true
        _update_nft=true
    fi
    _exclude=$(zapret2_exclude_file)
    if [ "$ZAPRET2_APPLIED" = true ] && [ -f "$_exclude" ] && ! zapret2_exclude_attached; then
        _reload=true
    fi
    _prev_profile="$ZAPRET2_PREV_PROFILE"
    if [ "$_profile" != v3 ]; then
        _prev_profile="$_profile"
    elif [ "$ZAPRET2_PROFILE" != v3 ]; then
        _prev_profile="$ZAPRET2_PROFILE"
    fi
    if [ "$_profile" = v4 ] && [ "$ZAPRET2_PROFILE" != v4 ]; then
        ZAPRET2_V4_PREV_PROFILE="$ZAPRET2_PROFILE"
    fi
    if [ "$_profile" = v5 ] && [ "$ZAPRET2_PROFILE" != v5 ]; then
        ZAPRET2_V5_PREV_PROFILE="$ZAPRET2_PROFILE"
    fi
    ZAPRET2_V4_WIN="$((10#$_v4_win))" ZAPRET2_V4_ACK_WIN="$((10#$_v4_ack))"
    ZAPRET2_V4_SPLIT="$((10#$_v4_split))" ZAPRET2_V4_RELEASE="$((10#$_v4_release))"
    ZAPRET2_V4_IN_BYTES="$((10#$_v4_in))" ZAPRET2_V4_OUT_BYTES="$((10#$_v4_out))"
    ZAPRET2_V4_TOTAL_MIN="$((10#$_v4_min))" ZAPRET2_V4_TOTAL_MAX="$((10#$_v4_max))"
    ZAPRET2_PROFILE="$_profile" ZAPRET2_V2_WIN="$_win" ZAPRET2_V2_LEN="$_len"
    ZAPRET2_V2_RELEASE="$_release" ZAPRET2_IOS="$_ios" ZAPRET2_IOS_MSS="$_mss"
    ZAPRET2_V3_HOLD="$_hold" ZAPRET2_V3_TOTAL="$_total" ZAPRET2_V3_CHOP="$_chop"
    ZAPRET2_V3_OTHER_FRAGMENT="$_other_fragment"
    ZAPRET2_PREV_PROFILE="$_prev_profile"

    if [ "$ZAPRET2_APPLIED" = true ]; then
        _stage=$(mktemp -d "$ZAPRET2_LUA_DIR/.profile.XXXXXX") || return 1
        trap 'rm -rf -- "$_stage"' EXIT
        # Сравниваем стартовый скрипт целиком, чтобы подхватить смену порта, IP, очереди и профиля.
        if zapret2_write_nft_script "$_stage/next-start.sh" && bash -n "$_stage/next-start.sh"; then
            if [ ! -f "$ZAPRET2_START_SCRIPT" ] || ! cmp -s "$ZAPRET2_START_SCRIPT" "$_stage/next-start.sh"; then
                _update_nft=true
                _reload=true
            fi
        else
            log_error "Не удалось подготовить стартовый скрипт Zapret2"
            return 1
        fi
        if [ "$_reload" = false ] && { [ ! -f "$ZAPRET2_LUA" ] || ! cmp -s "$ZAPRET2_LUA" <(zapret2_write_lua /dev/stdout); }; then
            _reload=true
        fi
    fi

    if [ "$_reload" = true ] && [ "$ZAPRET2_APPLIED" = true ]; then
        if ! chmod 711 "$_stage" || ! zapret2_write_lua "$_stage/next.lua" ||
            ! chmod 644 "$_stage/next.lua"; then
            log_error "Проверка нового профиля Zapret2 не прошла"
            return 1
        fi
        _n_target=$(zapret2_instance_count)
        _port=$(zapret2_filter_ports)
        for ((_i = 0; _i < _n_target; _i++)); do
            _live=$(zapret2_instance_conf "$_i")
            _name="${_live##*/}"
            if ! zapret2_write_instance_conf "$_i" "$_port" "$_stage/next-$_name" "$_profile"; then
                log_error "Не удалось подготовить конфиг Zapret2"
                return 1
            fi
            [ -n "$_first_next" ] || _first_next="$_stage/next-$_name"
            if [ -f "$_live" ]; then
                if ! cmp -s "$_live" "$_stage/next-$_name"; then
                    cp -p "$_live" "$_stage/prev-$_name" || return 1
                    _changed+=("$_live")
                fi
            else
                _created+=("$_live")
            fi
        done
        for _file in "${ZAPRET2_CONF%.conf}"-*.conf; do
            [ -f "$_file" ] || continue
            _i="${_file##*-}"; _i="${_i%.conf}"
            [[ "$_i" =~ ^[0-9]+$ ]] && [ "$_i" -ge "$_n_target" ] || continue
            cp -p "$_file" "$_stage/prev-${_file##*/}" || return 1
            _removed+=("$_file")
        done
        if ! _zapret2_validate_profile_lua "$_stage/next.lua" "$_stage/check.conf" "$_first_next"; then
            log_error "Проверка нового профиля Zapret2 не прошла"
            return 1
        fi
        if [ "$_update_nft" = true ] && [ -f "$ZAPRET2_START_SCRIPT" ]; then
            cp -p "$ZAPRET2_START_SCRIPT" "$_stage/prev-start.sh" || return 1
        fi
        [ -f "$ZAPRET2_LUA" ] && cp -p "$ZAPRET2_LUA" "$_stage/previous.lua"
        systemctl is-active --quiet "$ZAPRET2_SERVICE" && _running=true
        mv -f "$_stage/next.lua" "$ZAPRET2_LUA" || return 1
    fi

    for _file in "${_changed[@]}"; do
        if ! cat "$_stage/next-${_file##*/}" > "$_file"; then _updated=false; break; fi
    done
    for _file in "${_created[@]}"; do
        if [ "$_updated" = true ] && ! cat "$_stage/next-${_file##*/}" > "$_file"; then _updated=false; fi
    done
    for _file in "${_removed[@]}"; do
        if [ "$_updated" = true ] && ! rm -f "$_file"; then _updated=false; fi
    done
    if [ "$_updated" = true ] && [ "$_update_nft" = true ] &&
        ! zapret2_replace_start_script "$_stage/next-start.sh"; then
        _updated=false
    fi
    if [ "$_updated" = true ] && [ "$_reload" = true ] && [ "$_running" = false ]; then
        nft delete table ip "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
    fi
    if [ "$_updated" = true ] && { [ "$_running" = false ] ||
        { systemctl restart "$ZAPRET2_SERVICE" && sleep 1 && systemctl is-active --quiet "$ZAPRET2_SERVICE"; }; } &&
        save_nft_settings; then
        if [ "$_profile" = v5 ]; then
            log_success "$(zapret2_v5_command status)"
        elif [ "$_profile" = v4 ]; then
            log_success "$(zapret2_v4_command status)"
        elif [ "$_profile" = v3 ]; then
            log_success "$(zapret2_v3_command status)"
        else
            log_success "$(zapret2_v2_command status)"
        fi
        return 0
    fi

    if [ -n "$_stage" ] && [ "$_reload" = true ]; then
        if [ -f "$_stage/previous.lua" ]; then
            mv -f "$_stage/previous.lua" "$ZAPRET2_LUA" || _restore_failed=true
        fi
        for _file in "${_changed[@]}"; do
            cat "$_stage/prev-${_file##*/}" > "$_file" || _restore_failed=true
        done
        for _file in "${_created[@]}"; do
            rm -f "$_file" || _restore_failed=true
        done
        for _file in "${_removed[@]}"; do
            cat "$_stage/prev-${_file##*/}" > "$_file" || _restore_failed=true
        done
        if [ "$_update_nft" = true ] && [ -f "$_stage/prev-start.sh" ]; then
            zapret2_replace_start_script "$_stage/prev-start.sh" || _restore_failed=true
        fi
        if [ "$_restore_failed" = true ]; then
            trap - EXIT
            log_error "Не удалось восстановить файлы Zapret2. Копии: $_stage"
            return 1
        fi
        if [ "$_running" = true ] &&
            ! { systemctl restart "$ZAPRET2_SERVICE" && sleep 1 && systemctl is-active --quiet "$ZAPRET2_SERVICE"; }; then
            nft delete table ip "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
            log_error "Прежний профиль восстановлен. Службу Zapret2 запустить не удалось"
            return 1
        fi
    fi
    log_error "Не удалось применить настройки Zapret2. Прежний профиль сохранён"
    return 1
)

zapret2_v2_command() {
    case "${1:-status}" in
        status)
            printf 'Zapret2 %s · v2 win=%s · len=%s · release-at=%s · iOS=%s · MSS=%s\n' \
                "$ZAPRET2_PROFILE" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" \
                "$ZAPRET2_V2_RELEASE" "$ZAPRET2_IOS" "$ZAPRET2_IOS_MSS"
            ;;
        on|off)
            check_root
            [ "$#" -eq 1 ] || { log_error "Использование: mtproxyl nft zapret2-v2 ${1}"; return 1; }
            local _profile=v1
            [ "$1" != on ] || _profile=v2
            zapret2_set_profile "$_profile" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN"
            ;;
        set)
            check_root
            if [ "$#" -lt 3 ] || [ "$#" -gt 4 ] || ! zapret2_validate_v2 "$2" "$3"; then
                log_error "Нужно 1 ≤ len < win ≤ 1400. Использование: mtproxyl nft zapret2-v2 set <win> <len> [release-at]"
                return 1
            fi
            zapret2_set_profile "$ZAPRET2_PROFILE" "$2" "$3" "${4-$ZAPRET2_V2_RELEASE}"
            ;;
        ios)
            check_root
            local _mode="$2"
            case "$_mode" in
                on) _mode=split ;;
                off) _mode=normal ;;
            esac
            if [ "$#" -lt 2 ] || [ "$#" -gt 3 ] || ! zapret2_validate_ios "$_mode" "${3-$ZAPRET2_IOS_MSS}"; then
                log_error "Использование: mtproxyl nft zapret2-v2 ios <on|off|bypass|exclude|split|normal> [mss]"
                return 1
            fi
            zapret2_ios_command set "$_mode" "${3-$ZAPRET2_IOS_MSS}"
            ;;
        *) log_error "Использование: mtproxyl nft zapret2-v2 status|on|off|set <win> <len> [release-at]|ios <on|off> [mss]"; return 1 ;;
    esac
}

zapret2_ios_command() {
    case "${1:-status}" in
        status)
            if [ "$ZAPRET2_PROFILE" = v5 ]; then
                printf 'iOS v5: %s · sh=%s\n' "$ZAPRET2_V5_IOS" "$ZAPRET2_V5_SH_CHOP"
            elif [ "$ZAPRET2_PROFILE" = v4 ]; then
                printf 'iOS v4: %s · MSS=%s\n' "$ZAPRET2_V4_IOS" "$ZAPRET2_V4_IOS_MSS"
            else
                printf 'iOS: %s · MSS=%s\n' "$ZAPRET2_IOS" "$ZAPRET2_IOS_MSS"
            fi
            ;;
        set)
            check_root
            if [ "$#" -lt 2 ] || [ "$#" -gt 3 ] ||
                ! zapret2_validate_ios "$2" "${3-$ZAPRET2_IOS_MSS}"; then
                log_error "Режим bypass|exclude|split|normal, MSS 64–1460. Использование: mtproxyl nft zapret2-ios set <режим> [mss]"
                return 1
            fi
            if [ "$ZAPRET2_PROFILE" = v5 ]; then
                (
                    ZAPRET2_V5_IOS="$2" ZAPRET2_V5_IOS_MSS="${3-$ZAPRET2_V5_IOS_MSS}"
                    zapret2_set_profile v5 "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN"
                )
            elif [ "$ZAPRET2_PROFILE" = v4 ]; then
                (
                    ZAPRET2_V4_IOS="$2" ZAPRET2_V4_IOS_MSS="${3-$ZAPRET2_V4_IOS_MSS}"
                    zapret2_set_profile v4 "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN"
                )
            else
                zapret2_set_profile "$ZAPRET2_PROFILE" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" \
                    "$ZAPRET2_V2_RELEASE" "$2" "${3-$ZAPRET2_IOS_MSS}"
            fi
            ;;
        *) log_error "Использование: mtproxyl nft zapret2-ios status|set <bypass|exclude|split|normal> [mss]"; return 1 ;;
    esac
}

zapret2_v5_command() {
    case "${1:-status}" in
        status)
            local _other_note="только iOS"
            [ "$ZAPRET2_V5_OTHER_FRAGMENT" != on ] || _other_note="всем"
            printf 'Zapret2 %s · v5 (для WEB) burst=%s · пауза=%s/%s мс · сброс=%s/%s мс (mid=%s) · sh=%s/%s (%s) · бюджет=%s/%s · iOS=%s\n' \
                "$ZAPRET2_PROFILE" "$ZAPRET2_V5_BURST" "$ZAPRET2_V5_BURST_WINDOW" "$ZAPRET2_V5_WINDOW" \
                "$ZAPRET2_V5_IDLE_RESET_MID" "$ZAPRET2_V5_IDLE_RESET" "$ZAPRET2_V5_BURST_MID" \
                "$ZAPRET2_V5_SH_CHOP" "$ZAPRET2_V5_SH_LIMIT" "$_other_note" \
                "$ZAPRET2_V5_IN_BYTES" "$ZAPRET2_V5_OUT_BYTES" "$ZAPRET2_V5_IOS"
            ;;
        on)
            check_root
            [ "$#" -eq 1 ] || { log_error "Использование: mtproxyl nft zapret2-v5 on"; return 1; }
            zapret2_set_profile v5 "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN"
            ;;
        off)
            check_root
            [ "$#" -eq 1 ] && [ "$ZAPRET2_PROFILE" = v5 ] || { log_error "Профиль v5 не включён"; return 1; }
            local _back="$ZAPRET2_V5_PREV_PROFILE"
            case "$_back" in v1|v2|v3|v4) ;; *) _back=v3 ;; esac
            zapret2_set_profile "$_back" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN"
            ;;
        set)
            check_root
            if [ "$#" -lt 8 ] || [ "$#" -gt 12 ]; then
                log_error "Использование: mtproxyl nft zapret2-v5 set <burst> <burst_window> <window> <idle_reset_mid> <burst_mid> <idle_reset> <sh_chop> [sh_limit] [other_fragment on|off] [in_bytes] [out_bytes]"
                return 1
            fi
            local _b="$2" _bw="$3" _w="$4" _irm="$5" _bm="$6" _ir="$7" _sc="$8"
            local _sl="${9-$ZAPRET2_V5_SH_LIMIT}" _of="${10-$ZAPRET2_V5_OTHER_FRAGMENT}"
            local _in="${11-$ZAPRET2_V5_IN_BYTES}" _out="${12-$ZAPRET2_V5_OUT_BYTES}"
            if ! zapret2_validate_v5 "$_b" "$_bw" "$_w" "$_irm" "$_bm" "$_ir" "$_sc" "$_sl" "$_of" "$_in" "$_out"; then
                log_error "Параметры v5: burst 1–4, burst_window 4000–15000, window 4000–12000, idle_reset_mid 0 или 15000–60000, burst_mid 1..burst, idle_reset 20000–120000 (>= mid), sh_chop 0 или 32–1460, sh_limit 512–65535, other_fragment on|off, бюджет 0–1048576"
                return 1
            fi
            ZAPRET2_V5_BURST="$((10#$_b))"
            ZAPRET2_V5_BURST_WINDOW="$((10#$_bw))"
            ZAPRET2_V5_WINDOW="$((10#$_w))"
            ZAPRET2_V5_IDLE_RESET_MID="$((10#$_irm))"
            ZAPRET2_V5_BURST_MID="$((10#$_bm))"
            ZAPRET2_V5_IDLE_RESET="$((10#$_ir))"
            ZAPRET2_V5_SH_CHOP="$((10#$_sc))"
            ZAPRET2_V5_SH_LIMIT="$((10#$_sl))"
            ZAPRET2_V5_OTHER_FRAGMENT="$_of"
            ZAPRET2_V5_IN_BYTES="$((10#$_in))"
            ZAPRET2_V5_OUT_BYTES="$((10#$_out))"
            if [ "$ZAPRET2_PROFILE" = v5 ]; then
                zapret2_set_profile v5 "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN"
            else
                save_nft_settings
                log_success "$(zapret2_v5_command status)"
            fi
            ;;
        *) log_error "Использование: mtproxyl nft zapret2-v5 status|on|off|set ..."; return 1 ;;
    esac
}

zapret2_v4_command() {
    case "${1:-status}" in
        status)
            printf 'Zapret2 %s · v4 (экспериментальный) hold=%s · ACK=%s байт · sh=%s/%s · бюджет=%s/%s · объём=%s–%s · iOS=%s\n' \
                "$ZAPRET2_PROFILE" "$ZAPRET2_V4_WIN" "$ZAPRET2_V4_ACK_WIN" "$ZAPRET2_V4_SPLIT" "$ZAPRET2_V4_RELEASE" \
                "$ZAPRET2_V4_IN_BYTES" "$ZAPRET2_V4_OUT_BYTES" "$ZAPRET2_V4_TOTAL_MIN" "$ZAPRET2_V4_TOTAL_MAX" "$ZAPRET2_V4_IOS"
            ;;
        on|off|set)
            check_root
            local _profile="$ZAPRET2_PROFILE"
            local _win="$ZAPRET2_V4_WIN" _ack="$ZAPRET2_V4_ACK_WIN" _len="$ZAPRET2_V4_SPLIT" _release="$ZAPRET2_V4_RELEASE"
            local _in="$ZAPRET2_V4_IN_BYTES" _out="$ZAPRET2_V4_OUT_BYTES" _min="$ZAPRET2_V4_TOTAL_MIN" _max="$ZAPRET2_V4_TOTAL_MAX"
            case "$1" in
                on) [ "$#" -eq 1 ] || return 1; _profile=v4 ;;
                off)
                    [ "$#" -eq 1 ] && [ "$ZAPRET2_PROFILE" = v4 ] || { log_error "Профиль v4 не включён"; return 1; }
                    _profile="$ZAPRET2_V4_PREV_PROFILE" ;;
                set)
                    [ "$#" -eq 7 ] || [ "$#" -eq 9 ] || { log_error "Использование: mtproxyl nft zapret2-v4 set <hold> <ACK байт> <sh_chop> <sh_limit> <бюджет вход> <бюджет выход> [объём min max]"; return 1; }
                    _win="$2" _ack="$3" _len="$4" _release="$5" _in="$6" _out="$7" _min="${8-$_min}" _max="${9-$_max}"
                    ;;
            esac
            zapret2_set_profile "$_profile" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" \
                "$ZAPRET2_V2_RELEASE" "$ZAPRET2_IOS" "$ZAPRET2_IOS_MSS" \
                "$ZAPRET2_V3_HOLD" "$ZAPRET2_V3_TOTAL" "$ZAPRET2_V3_CHOP" "$ZAPRET2_V3_OTHER_FRAGMENT" \
                "$_win" "$_ack" "$_len" "$_release" "$_in" "$_out" "$_min" "$_max"
            ;;
        *) log_error "Использование: mtproxyl nft zapret2-v4 status|on|off|set"; return 1 ;;
    esac
}

zapret2_v3_command() {
    case "${1:-status}" in
        status)
            local _fragment_note=""
            [ "$ZAPRET2_V3_OTHER_FRAGMENT" != off ] || _fragment_note=" · фрагментация остальных выкл."
            if [ "$ZAPRET2_PROFILE" = v3 ]; then
                printf 'Zapret2 v3 (ios+all) · окно=%s · поток=%s · фрагмент=%s · возврат=%s%s\n' \
                    "$ZAPRET2_V3_HOLD" "$ZAPRET2_V3_TOTAL" "$ZAPRET2_V3_CHOP" \
                    "$ZAPRET2_PREV_PROFILE" "$_fragment_note"
            else
                printf 'Zapret2 %s · параметры v3: окно=%s · поток=%s · фрагмент=%s%s\n' \
                    "$ZAPRET2_PROFILE" "$ZAPRET2_V3_HOLD" "$ZAPRET2_V3_TOTAL" \
                    "$ZAPRET2_V3_CHOP" "$_fragment_note"
            fi
            ;;
        on)
            check_root
            [ "$#" -eq 1 ] || { log_error "Использование: mtproxyl nft zapret2-v3 on"; return 1; }
            zapret2_set_profile v3 "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" \
                "$ZAPRET2_V2_RELEASE" "$ZAPRET2_IOS" "$ZAPRET2_IOS_MSS" \
                "$ZAPRET2_V3_HOLD" "$ZAPRET2_V3_TOTAL" "$ZAPRET2_V3_CHOP"
            ;;
        off)
            check_root
            [ "$#" -eq 1 ] || { log_error "Использование: mtproxyl nft zapret2-v3 off"; return 1; }
            [ "$ZAPRET2_PROFILE" = v3 ] ||
                { log_error "Профиль Zapret2 v3 не включён"; return 1; }
            local _back="$ZAPRET2_PREV_PROFILE"
            case "$_back" in v1|v2|v4|v5) ;; *) _back=v2 ;; esac
            zapret2_set_profile "$_back" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" \
                "$ZAPRET2_V2_RELEASE" "$ZAPRET2_IOS" "$ZAPRET2_IOS_MSS" \
                "$ZAPRET2_V3_HOLD" "$ZAPRET2_V3_TOTAL" "$ZAPRET2_V3_CHOP"
            ;;
        set)
            check_root
            local _other_fragment="${5-$ZAPRET2_V3_OTHER_FRAGMENT}"
            if [ "$#" -lt 4 ] || [ "$#" -gt 5 ] || ! zapret2_validate_v3 "$2" "$3" "$4"; then
                log_error "Использование: mtproxyl nft zapret2-v3 set <окно 100–4000> <поток 0 или 2600–200000> <фрагмент 0 или 32–1460> [фрагментация остальных on|off]"
                return 1
            fi
            case "$_other_fragment" in
                on|off) ;;
                *) log_error "Фрагментация ответа для остальных устройств: on или off"; return 1 ;;
            esac
            if [ "$ZAPRET2_PROFILE" = v3 ]; then
                zapret2_set_profile v3 "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" \
                    "$ZAPRET2_V2_RELEASE" "$ZAPRET2_IOS" "$ZAPRET2_IOS_MSS" "$2" "$3" "$4" "$_other_fragment"
            else
                ZAPRET2_V3_HOLD="$2" ZAPRET2_V3_TOTAL="$3" ZAPRET2_V3_CHOP="$4"
                ZAPRET2_V3_OTHER_FRAGMENT="$_other_fragment"
                save_nft_settings
                log_success "$(zapret2_v3_command status)"
            fi
            ;;
        *) log_error "Использование: mtproxyl nft zapret2-v3 status|on|off|set <окно> <поток> <фрагмент> [on|off]"; return 1 ;;
    esac
}

# Хвост стартового скрипта: один экземпляр — exec, как раньше; несколько —
# все в фоне, и падение любого перезапускает службу целиком.
zapret2_start_exec_lines() {
    local _n _i
    _n=$(zapret2_instance_count)
    if [ "$_n" -le 1 ]; then
        echo "exec ${ZAPRET2_BIN} @${ZAPRET2_CONF}"
        return 0
    fi
    for ((_i = 0; _i < _n; _i++)); do
        echo "${ZAPRET2_BIN} @$(zapret2_instance_conf "$_i") &"
    done
    echo 'trap '"'"'kill $(jobs -p) 2>/dev/null'"'"' TERM INT'
    echo 'wait -n'
    echo 'rc=$?'
    echo 'kill $(jobs -p) 2>/dev/null'
    echo 'wait'
    echo 'exit $(( rc ? rc : 1 ))'
}

zapret2_nft_profile_current() {
    [ -s "$ZAPRET2_START_SCRIPT" ] || return 1
    if [ "$1" = v5 ]; then
        grep -qxF "V5_RULES_REV=$ZAPRET2_V5_RULES_REV" "$ZAPRET2_START_SCRIPT" &&
            grep -qxF "V4_IN_MATCH=\"$(zapret2_v5_bytes_match original)\"" "$ZAPRET2_START_SCRIPT" &&
            grep -qxF "V4_OUT_MATCH=\"$(zapret2_v5_bytes_match reply)\"" "$ZAPRET2_START_SCRIPT" || return 1
    fi
    if [ "$1" = v4 ]; then
        grep -qxF "V4_RULES_REV=$ZAPRET2_V4_RULES_REV" "$ZAPRET2_START_SCRIPT" &&
            grep -qxF "V4_IN_MATCH=\"$(zapret2_v4_bytes_match original)\"" "$ZAPRET2_START_SCRIPT" &&
            grep -qxF "V4_OUT_MATCH=\"$(zapret2_v4_bytes_match reply)\"" "$ZAPRET2_START_SCRIPT" || return 1
    fi
    if [ "$1" = v3 ]; then
        grep -qxF "V3_RULES_REV=$ZAPRET2_V3_RULES_REV" "$ZAPRET2_START_SCRIPT" \
            && grep -qxF "V3_IN_MATCH=\"$(zapret2_v3_bytes_match original)\"" "$ZAPRET2_START_SCRIPT" \
            && grep -qxF "V3_OUT_MATCH=\"$(zapret2_v3_bytes_match reply)\"" "$ZAPRET2_START_SCRIPT" || return 1
    fi
    grep -qxF "PROFILE=$1" "$ZAPRET2_START_SCRIPT" && return 0
    [ "$1" = v1 ] && ! grep -q '^PROFILE=' "$ZAPRET2_START_SCRIPT"
}

zapret2_nft_ios_current() {
    [ -s "$ZAPRET2_START_SCRIPT" ] || return 1
    grep -qxF "IOS_MODE=\"$1\"" "$ZAPRET2_START_SCRIPT"
}

zapret2_replace_start_script() {
    local _tmp; _tmp=$(mktemp "${ZAPRET2_START_SCRIPT}.XXXXXX") || return 1
    if install -m 755 "$1" "$_tmp" && mv -f "$_tmp" "$ZAPRET2_START_SCRIPT"; then return 0; fi
    rm -f "$_tmp"
    return 1
}

# Один генератор правил для ручного применения и старта systemd.
_zapret2_v4_rules() {
    local _in_chain=prerouting _in_base="${DADDR}tcp dport $PORT "
    local _out_base="${SADDR}tcp sport $PORT " _cips="" _public=""
    if [ "$IS_BRIDGE" = true ]; then
        _in_chain=forward
        # Исходный публичный адрес сохраняется в conntrack после DNAT.
        _public="${DADDR/ip daddr/ct original ip daddr}"
        _in_base="${_public}tcp dport $PORT "
        _out_base="meta iif != 0 meta l4proto tcp ${_public}ct reply proto-src $PORT "
        if [ "$IS_PRECISE" = true ] && [ -n "$CONTAINER" ]; then
            local _try _tries="${V4_WAIT_CONTAINER:-1}"
            for ((_try = 0; _try < _tries; _try++)); do
                _cips=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{"\n"}}{{end}}' "$CONTAINER" 2>/dev/null | awk 'NF' | paste -sd ',' -) || true
                [ -z "$_cips" ] || break
                [ "$((_try + 1))" -ge "$_tries" ] || sleep 1
            done
            [ -n "$_cips" ] || { echo "Zapret2 v4: адрес контейнера не определён" >&2; return 1; }
            _in_base="ip daddr { $_cips } ${_in_base}"
            _out_base="ct reply ip saddr { $_cips } ${_out_base}"
        fi
    fi
    nft delete table ip "$TABLE" 2>/dev/null || true
    nft add table ip "$TABLE" || return 1
    nft "add chain ip $TABLE predefrag { type filter hook output priority -401; policy accept; }" || return 1
    nft "add rule ip $TABLE predefrag meta mark $COMBINED_MARK counter accept" || return 1
    nft "add rule ip $TABLE predefrag meta mark and $FWMARK != 0x00000000 counter notrack" || return 1
    nft "add chain ip $TABLE output { type route hook output priority mangle; policy accept; }" || return 1
    nft "add rule ip $TABLE output meta mark and $COMBINED_MARK == $COMBINED_MARK ct mark set $CT_MARK counter accept" || return 1

    nft "add chain ip $TABLE postrouting { type filter hook postrouting priority srcnat + 1; policy accept; }" || return 1
    iface_accept postrouting iifname || return 1
    iface_accept postrouting oifname || return 1
    if [ "$IOS_MODE" = bypass ] || [ "$IOS_MODE" = exclude ]; then
        nft "add rule ip $TABLE postrouting ${_out_base}ct mark and $IOS_MARK != 0 counter accept comment \"mtproxyl v4 ios reply\"" || return 1
    fi
    if [ "$IS_BRIDGE" != true ]; then
        nft "add rule ip $TABLE postrouting $BYPASS_MATCH ct mark $CT_MARK counter accept" || return 1
    fi
    if [ -n "$V4_OUT_MATCH" ]; then
        nft "add rule ip $TABLE postrouting ${_out_base}$V4_OUT_MATCH counter accept" || return 1
    fi
    nft "add rule ip $TABLE postrouting meta mark and $FWMARK == 0x00000000 ${_out_base}counter queue num $QNUM bypass" || return 1

    nft "add chain ip $TABLE $_in_chain { type filter hook $_in_chain priority mangle; policy accept; }" || return 1
    iface_accept "$_in_chain" iifname || return 1
    iface_accept "$_in_chain" oifname || return 1
    nft "add rule ip $TABLE $_in_chain ${_in_base}ct state invalid counter drop" || return 1
    if [ "$IOS_MODE" = bypass ] || [ "$IOS_MODE" = exclude ]; then
        nft "add rule ip $TABLE $_in_chain ${_in_base}$SYN_MATCH $IOS_FP counter ct mark set ct mark or $IOS_MARK" || return 1
        nft "add rule ip $TABLE $_in_chain ${_in_base}ct mark and $IOS_MARK != 0 counter accept comment \"mtproxyl v4 ios original\"" || return 1
    fi
    if [ "$IS_BRIDGE" != true ]; then
        nft "add rule ip $TABLE $_in_chain $BYPASS_MATCH ct mark $CT_MARK counter accept" || return 1
    fi
    if [ -n "$V4_IN_MATCH" ]; then
        nft "add rule ip $TABLE $_in_chain ${_in_base}$V4_IN_MATCH counter accept" || return 1
    fi
    nft "add rule ip $TABLE $_in_chain meta mark and $FWMARK == 0x00000000 ${_in_base}counter queue num $QNUM bypass" || return 1
}

zapret2_v4_bytes_match() {
    local _limit="$ZAPRET2_V4_IN_BYTES"
    [ "$1" != reply ] || _limit="$ZAPRET2_V4_OUT_BYTES"
    [ "$((10#$_limit))" -gt 0 ] || return 0
    printf 'ct %s bytes > %s' "$1" "$((10#$_limit))"
}

zapret2_v5_bytes_match() {
    local _limit="$ZAPRET2_V5_IN_BYTES"
    [ "$1" != reply ] || _limit="$ZAPRET2_V5_OUT_BYTES"
    [ "$((10#$_limit))" -gt 0 ] || return 0
    printf 'ct %s bytes > %s' "$1" "$((10#$_limit))"
}

zapret2_v5_apply_nft() (
    local TABLE="$ZAPRET2_NFT_TABLE" PORT QNUM FWMARK="$ZAPRET2_FWMARK"
    local CT_MARK="0x00040000" COMBINED_MARK BYPASS_MATCH="$ZAPRET2_BYPASS_MATCH"
    local IOS_MODE="$ZAPRET2_V5_IOS" IOS_MARK=0x00080000 IOS_FP SYN_MATCH
    local IS_BRIDGE=false IS_PRECISE=false CONTAINER="${DETECTED_CONTAINER:-}"
    local SADDR DADDR V4_IN_MATCH V4_OUT_MATCH
    printf -v COMBINED_MARK '0x%08x' "$(( FWMARK | CT_MARK ))"
    PORT=$(zapret2_nft_port_spec); QNUM=$(zapret2_queue_spec)
    IOS_FP=$(zapret2_ios_fingerprint)
    SYN_MATCH='tcp flags & (fin | syn | rst | ack) == syn'
    SADDR=$(zapret2_ip_match saddr); DADDR=$(zapret2_ip_match daddr)
    V4_IN_MATCH=$(zapret2_v5_bytes_match original); V4_OUT_MATCH=$(zapret2_v5_bytes_match reply)
    zapret2_is_bridge_target && IS_BRIDGE=true
    [ "${DETECT_BRIDGE_STRATEGY:-simple}" != precise ] || IS_PRECISE=true
    iface_accept() { _zapret2_iface_accept "$TABLE" "$1" "$2"; }
    _zapret2_v4_rules
)

zapret2_v4_apply_nft() (
    local TABLE="$ZAPRET2_NFT_TABLE" PORT QNUM FWMARK="$ZAPRET2_FWMARK"
    local CT_MARK="0x00040000" COMBINED_MARK BYPASS_MATCH="$ZAPRET2_BYPASS_MATCH"
    local IOS_MODE="$ZAPRET2_V4_IOS" IOS_MARK=0x00080000 IOS_FP SYN_MATCH
    local IS_BRIDGE=false IS_PRECISE=false CONTAINER="${DETECTED_CONTAINER:-}"
    local SADDR DADDR V4_IN_MATCH V4_OUT_MATCH
    printf -v COMBINED_MARK '0x%08x' "$(( FWMARK | CT_MARK ))"
    PORT=$(zapret2_nft_port_spec); QNUM=$(zapret2_queue_spec)
    IOS_FP=$(zapret2_ios_fingerprint)
    SYN_MATCH='tcp flags & (fin | syn | rst | ack) == syn'
    SADDR=$(zapret2_ip_match saddr); DADDR=$(zapret2_ip_match daddr)
    V4_IN_MATCH=$(zapret2_v4_bytes_match original); V4_OUT_MATCH=$(zapret2_v4_bytes_match reply)
    zapret2_is_bridge_target && IS_BRIDGE=true
    [ "${DETECT_BRIDGE_STRATEGY:-simple}" != precise ] || IS_PRECISE=true
    iface_accept() { _zapret2_iface_accept "$TABLE" "$1" "$2"; }
    _zapret2_v4_rules
)

zapret2_write_nft_script() {
    local _nft_script="$1"
    local _ct_mark="0x00040000"
    local _ios_mark="0x00080000" _ios_fp
    local _pre_ios="" _post_ios="" _fwd_ios=""
    _ios_fp=$(zapret2_ios_fingerprint)
    # В v3 обработка общая для всех клиентов: отдельные правила iOS не нужны.
    if [ "$ZAPRET2_PROFILE" != v3 ]; then
        case "$ZAPRET2_IOS" in
            bypass|exclude)
                _pre_ios=$(printf '%s\n' \
                    'nft "add rule ip $TABLE prerouting ${DADDR}tcp dport $PORT $SYN_MATCH $IOS_FP counter ct mark set $IOS_MARK"' \
                    'nft "add rule ip $TABLE prerouting ct mark $IOS_MARK counter accept"')
                _post_ios='nft "add rule ip $TABLE postrouting ct mark $IOS_MARK counter accept"'
                _fwd_ios=$(printf '%s\n' \
                    'nft "add rule ip $TABLE forward ${DADDR_MATCH}tcp dport $PORT $SYN_MATCH $IOS_FP counter ct mark set $IOS_MARK"' \
                    'nft "add rule ip $TABLE forward ${DADDR_MATCH}ct mark $IOS_MARK counter accept"' \
                    'nft "add rule ip $TABLE forward ${SADDR_MATCH}ct mark $IOS_MARK counter accept"')
                ;;
        esac
    fi
    local _combined_mark
    printf -v _combined_mark '0x%08x' "$(( ZAPRET2_FWMARK | _ct_mark ))"

    local _is_bridge="false"
    zapret2_is_bridge_target && _is_bridge="true"
    local _is_precise="false"
    [ "${DETECT_BRIDGE_STRATEGY:-simple}" = "precise" ] && _is_precise="true"

    local _z2_dyn="" _z2_sa _z2_da
    _z2_sa=$(zapret2_ip_match saddr); _z2_da=$(zapret2_ip_match daddr)
    if [ "${ZAPRET2_FILTER_IP_ENABLED:-false}" = "true" ] && server_ips_dynamic "${ZAPRET2_FILTER_IP:-}"; then
        _z2_dyn=$(server_ips_sh Z2_SET)
        _z2_sa='${Z2_SET:+ip saddr $Z2_SET }'; _z2_da='${Z2_SET:+ip daddr $Z2_SET }'
    fi

    cat > "$_nft_script" << NFTSTART || return 1
#!/bin/bash
set -e
${_z2_dyn}

TABLE="${ZAPRET2_NFT_TABLE}"
FWMARK="${ZAPRET2_FWMARK}"
PORT="$(zapret2_nft_port_spec)"
QNUM="$(zapret2_queue_spec)"
PROFILE=${ZAPRET2_PROFILE}
V3_RULES_REV=${ZAPRET2_V3_RULES_REV}
V4_RULES_REV=${ZAPRET2_V4_RULES_REV}
V5_RULES_REV=${ZAPRET2_V5_RULES_REV}
V4_IN_MATCH="$(if [ "$ZAPRET2_PROFILE" = v5 ]; then zapret2_v5_bytes_match original; else zapret2_v4_bytes_match original; fi)"
V4_OUT_MATCH="$(if [ "$ZAPRET2_PROFILE" = v5 ]; then zapret2_v5_bytes_match reply; else zapret2_v4_bytes_match reply; fi)"
V3_IN_MATCH="$(zapret2_v3_bytes_match original)"
V3_OUT_MATCH="$(zapret2_v3_bytes_match reply)"
CT_MARK="${_ct_mark}"
COMBINED_MARK="${_combined_mark}"
# iOS: exclude — мимо очереди, split — только дробление ServerHello,
# normal — общая обработка профиля; в v3 обрабатываются все клиенты.
IOS_MODE="$(case "$ZAPRET2_PROFILE" in v3) echo all ;; v4) echo "$ZAPRET2_V4_IOS" ;; v5) echo "$ZAPRET2_V5_IOS" ;; *) echo "$ZAPRET2_IOS" ;; esac)"
IOS_MARK="${_ios_mark}"
IOS_FP="${_ios_fp}"
# Мимо очереди — только пакеты с данными: FIN/SYN/RST нужны самому nfqws2,
# иначе его conntrack держит закрытые соединения живыми (см. lib/nft.sh).
BYPASS_MATCH="${ZAPRET2_BYPASS_MATCH}"
# v3: очередь только на новые рукопожатия и ответ на них.
SYN_MATCH="tcp flags & (fin | syn | rst | ack) == syn"
SYNACK_MATCH="tcp flags & (syn | ack) == syn,ack"
# Потолок пакетов соединения в очереди (ZAPRET2_QUEUE_LIMIT); пусто — нет.
LIMIT_MATCH="$(zapret2_limit_match)"
if [ "\$PROFILE" = v3 ]; then LIMIT_MATCH=""; fi
IS_BRIDGE="${_is_bridge}"
IS_PRECISE="${_is_precise}"
CONTAINER="${DETECTED_CONTAINER:-}"
# Адрес сервера в правилах: очередь берёт трафик только нашего прокси.
# Пусто — фильтра по IP нет.
SADDR="${_z2_sa}"
DADDR="${_z2_da}"
# Интерфейсы, чей трафик проходит мимо очереди (туннели VPN).
EXCLUDE_IFACES="${ZAPRET2_EXCLUDE_IFACES}"

# accept для исключённых интерфейсов — первым правилом цепочки.
iface_accept() {
    local _chain="\$1" _dir="\$2" _if
    [ -n "\$EXCLUDE_IFACES" ] || return 0
    for _if in \$EXCLUDE_IFACES; do
        [ -n "\$_if" ] || continue
        nft "add rule ip \$TABLE \$_chain \$_dir \"\$_if\" counter accept"
    done
}

# Файл в sysctl.d отрабатывает при загрузке, но параметр могли поменять
# руками — задаём его на каждый старт.
sysctl -w net.ipv4.tcp_tw_reuse=${ZAPRET2_TW_REUSE_VALUE} >/dev/null 2>&1 || true
$(declare -f _zapret2_enable_conntrack_accounting)
$(declare -f _zapret2_v3_queue_rules)
$([ "$ZAPRET2_PROFILE" != v4 ] && [ "$ZAPRET2_PROFILE" != v5 ] || declare -f _zapret2_v4_rules)
if [ "\$PROFILE" = v3 ] || [ "\$PROFILE" = v4 ] || [ "\$PROFILE" = v5 ]; then
    _zapret2_enable_conntrack_accounting || {
        echo "Zapret2: не удалось включить учёт пакетов conntrack" >&2
        exit 1
    }
fi

if [ "\$PROFILE" = v4 ] || [ "\$PROFILE" = v5 ]; then
    V4_WAIT_CONTAINER=30
    _zapret2_v4_rules
    $(zapret2_start_exec_lines)
    exit \$?
fi

nft delete table ip "\$TABLE" 2>/dev/null || true
nft add table ip "\$TABLE"

nft "add chain ip \$TABLE predefrag { type filter hook output priority -401; policy accept; }"
if [ "\$PROFILE" = v1 ]; then
    nft "add rule ip \$TABLE predefrag meta mark \$COMBINED_MARK counter accept"
    nft "add chain ip \$TABLE output { type route hook output priority mangle; policy accept; }"
    nft "add rule ip \$TABLE output meta mark and \$COMBINED_MARK == \$COMBINED_MARK ct mark set \$CT_MARK counter accept"
fi
nft "add rule ip \$TABLE predefrag meta mark and \$FWMARK != 0x00000000 counter notrack"

if [ "\$IS_BRIDGE" = "true" ]; then
    # Docker bridge: трафик до контейнера идёт через forward.
    DADDR_MATCH=""
    SADDR_MATCH=""
    REPLY_ADDR=""
    if [ "\$IS_PRECISE" = "true" ] && [ -n "\$CONTAINER" ]; then
        # Контейнер после перезагрузки может подняться позже нас —
        # ждём его IP до 30 секунд.
        CIP=""
        for i in \$(seq 1 30); do
            RUNNING="\$(docker inspect -f '{{.State.Running}}' "\$CONTAINER" 2>/dev/null || true)"
            if [ "\$RUNNING" = "true" ]; then
            CIP="\$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{"\n"}}{{end}}' "\$CONTAINER" 2>/dev/null | awk 'NF' | paste -sd ',' -)"
                [ -n "\$CIP" ] && break
            fi
            sleep 1
        done
        if [ -n "\$CIP" ]; then
            DADDR_MATCH="ip daddr { \$CIP } "
            SADDR_MATCH="ip saddr { \$CIP } "
            REPLY_ADDR="ct reply ip saddr { \$CIP } "
            echo "MTProxyL: zapret2 bridge precise mode, container IP \$CIP"
        else
            echo "MTProxyL: warning - container IP for \$CONTAINER not detected, applying without IP match" >&2
        fi
    fi

    nft "add chain ip \$TABLE forward { type filter hook forward priority mangle; policy accept; }"
    [ "\$PROFILE" = v3 ] || nft "add rule ip \$TABLE forward ct state invalid counter drop"
    iface_accept forward iifname
    iface_accept forward oifname
${_fwd_ios}
    if [ "\$PROFILE" = v3 ]; then
        nft "add rule ip \$TABLE forward \${DADDR_MATCH}tcp dport \$PORT ct state invalid counter drop"
        nft "add rule ip \$TABLE forward \${SADDR_MATCH}tcp sport \$PORT ct state invalid counter drop"
        _zapret2_v3_queue_rules "\$TABLE" forward "\${DADDR_MATCH}meta mark and \$FWMARK == 0x00000000 tcp dport \$PORT " original "\$V3_IN_MATCH" "\$QNUM"
        nft "add chain ip \$TABLE postrouting { type filter hook postrouting priority srcnat + 1; policy accept; }"
        iface_accept postrouting iifname
        iface_accept postrouting oifname
        _zapret2_v3_queue_rules "\$TABLE" postrouting "meta iif != 0 meta mark and \$FWMARK == 0x00000000 meta l4proto tcp \${REPLY_ADDR}ct reply proto-src \$PORT " reply "\$V3_OUT_MATCH" "\$QNUM"
    else
        [ "\$PROFILE" != v1 ] || nft "add rule ip \$TABLE forward \$BYPASS_MATCH ct mark \$CT_MARK counter accept"
        [ -z "\$LIMIT_MATCH" ] || nft "add rule ip \$TABLE forward \$LIMIT_MATCH counter accept"
        nft "add rule ip \$TABLE forward \${DADDR_MATCH}meta mark and \$FWMARK == 0x00000000 tcp dport \$PORT counter queue num \$QNUM bypass"
        nft "add rule ip \$TABLE forward \${SADDR_MATCH}meta mark and \$FWMARK == 0x00000000 tcp sport \$PORT counter queue num \$QNUM bypass"
    fi
else
    nft "add chain ip \$TABLE postrouting { type filter hook postrouting priority srcnat + 1; policy accept; }"
    iface_accept postrouting oifname
${_post_ios}
    if [ "\$PROFILE" = v3 ]; then
        _zapret2_v3_queue_rules "\$TABLE" postrouting "meta mark and \$FWMARK == 0x00000000 \${SADDR}tcp sport \$PORT " reply "\$V3_OUT_MATCH" "\$QNUM"
    else
        [ "\$PROFILE" != v1 ] || nft "add rule ip \$TABLE postrouting \$BYPASS_MATCH ct mark \$CT_MARK counter accept"
        [ -z "\$LIMIT_MATCH" ] || nft "add rule ip \$TABLE postrouting \$LIMIT_MATCH counter accept"
        nft "add rule ip \$TABLE postrouting meta mark and \$FWMARK == 0x00000000 \${SADDR}tcp sport \$PORT counter queue num \$QNUM bypass"
    fi

    nft "add chain ip \$TABLE prerouting { type filter hook prerouting priority mangle; policy accept; }"
    [ "\$PROFILE" = v3 ] || nft "add rule ip \$TABLE prerouting ct state invalid counter drop"
    iface_accept prerouting iifname
${_pre_ios}
    if [ "\$PROFILE" = v3 ]; then
        nft "add rule ip \$TABLE prerouting \${DADDR}tcp dport \$PORT ct state invalid counter drop"
        _zapret2_v3_queue_rules "\$TABLE" prerouting "meta mark and \$FWMARK == 0x00000000 \${DADDR}tcp dport \$PORT " original "\$V3_IN_MATCH" "\$QNUM"
    else
        [ "\$PROFILE" != v1 ] || nft "add rule ip \$TABLE prerouting \$BYPASS_MATCH ct mark \$CT_MARK counter accept"
        [ -z "\$LIMIT_MATCH" ] || nft "add rule ip \$TABLE prerouting \$LIMIT_MATCH counter accept"
        nft "add rule ip \$TABLE prerouting meta mark and \$FWMARK == 0x00000000 \${DADDR}tcp dport \$PORT counter queue num \$QNUM bypass"
    fi
fi

# Потолку нужен учёт пакетов conntrack; новые ядра включают его сами.
[ -z "\$LIMIT_MATCH" ] || sysctl -w net.netfilter.nf_conntrack_acct=1 >/dev/null 2>&1 || true

echo "MTProxyL: NFT table \$TABLE applied (ports=\$PORT qnum=\$QNUM bridge=\$IS_BRIDGE precise=\$IS_PRECISE ip=\${SADDR:-any} skip=\${EXCLUDE_IFACES:-none})"

$(zapret2_start_exec_lines)
NFTSTART
    chmod +x "$_nft_script"
}

zapret2_write_service() {
    local _nft_script="$ZAPRET2_START_SCRIPT"
    zapret2_write_nft_script "$_nft_script" || return 1

    # В bridge-режиме стартовый скрипт опрашивает docker inspect —
    # значит служба должна подниматься после docker.
    local _unit_after="network-online.target nftables.service"
    local _unit_wants="network-online.target"
    if zapret2_is_bridge_target; then
        _unit_after="${_unit_after} docker.service"
        _unit_wants="${_unit_wants} docker.service"
    fi

    cat > "/etc/systemd/system/${ZAPRET2_SERVICE}" << EOF
[Unit]
Description=MTProxyL Zapret2 MTProto fix
After=${_unit_after}
Wants=${_unit_wants}

[Service]
Type=simple
ExecStart=$_nft_script
ExecStop=/usr/sbin/nft delete table ip ${ZAPRET2_NFT_TABLE}
Restart=on-failure
RestartSec=2
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

    chmod 644 "/etc/systemd/system/${ZAPRET2_SERVICE}"
    systemctl daemon-reload
    systemctl reset-failed "${ZAPRET2_SERVICE}" 2>/dev/null || true
    log_success "Служба создана: ${ZAPRET2_SERVICE}"

    # В bridge/precise IP контейнера может смениться — watcher переналожит
    # правила (он перезапускает именно zapret2-службу, если она активна).
    install_bridge_watch_service
}

# true, если цель живёт в Docker bridge и трафик идёт через forward,
# а не через pre/postrouting хоста.
offer_disable_zapret2() {
    local _reason="${1:-SYN limiter}"
    nft list table ip "${ZAPRET2_NFT_TABLE:-MTProtoL}" &>/dev/null 2>&1 || \
        [ "${ZAPRET2_APPLIED:-false}" = "true" ] || return 0

    echo ""
    log_warn "Сейчас активен Zapret2 fix — вместе с ${_reason} он не работает"
    echo -e "  ${DIM}[1]${NC} Отключить Zapret2 и перейти на ${_reason} ${DIM}(рекомендуется)${NC}"
    echo -e "  ${DIM}[2]${NC} Оставить Zapret2, отменить переключение"
    local _c; _c=$(read_choice "выбор" "1")
    [ "$_c" = "1" ] || { log_info "Отменено — Zapret2 остаётся активным"; return 1; }

    zapret2_stop
    ZAPRET2_SERVICE_ENABLED="false"
    save_nft_settings
    log_success "Zapret2 отключён — можно включать ${_reason}"
    return 0
}


zapret2_is_bridge_target() {
    case "${ZAPRET2_HOOK:-auto}" in
        forward) return 0 ;;
        host)    return 1 ;;
    esac
    [ "${DETECTED_NETWORK_MODE:-host}" = "bridge" ] || [ "${NFT_HOOK:-input}" = "forward" ]
}

# Кладёт tcp_tw_reuse=1 и применяет сразу. Именно sysctl -w, а не --system:
# последний перечитал бы все файлы и откатил чужие правки на ходу.
zapret2_apply_sysctl() {
    if [ -z "$ZAPRET2_ORIG_TW_REUSE" ]; then
        ZAPRET2_ORIG_TW_REUSE=$(sysctl -n net.ipv4.tcp_tw_reuse 2>/dev/null || echo "2")
        save_nft_settings 2>/dev/null || true
    fi

    log_info "Параметры ядра: переиспользование портов за NAT"

    cat > "$ZAPRET2_SYSCTL_FILE" << SYSEOF
# MTProxyL: параметры ядра для zapret2
# Переиспользование сокета в TIME_WAIT: без этого клиенты за NAT, получившие
# недавно освободившийся порт, висят на SYN до таймаута.
net.ipv4.tcp_tw_reuse = ${ZAPRET2_TW_REUSE_VALUE}
SYSEOF
    chmod 644 "$ZAPRET2_SYSCTL_FILE"
    log_success "Записан ${ZAPRET2_SYSCTL_FILE}"

    local _now
    if sysctl -w "net.ipv4.tcp_tw_reuse=${ZAPRET2_TW_REUSE_VALUE}" &>/dev/null; then
        _now=$(sysctl -n net.ipv4.tcp_tw_reuse 2>/dev/null)
        if [ "$_now" = "$ZAPRET2_TW_REUSE_VALUE" ]; then
            if [ "$ZAPRET2_ORIG_TW_REUSE" = "$ZAPRET2_TW_REUSE_VALUE" ]; then
                log_success "net.ipv4.tcp_tw_reuse = ${_now} (уже было включено)"
            else
                log_success "net.ipv4.tcp_tw_reuse = ${_now} (было ${ZAPRET2_ORIG_TW_REUSE})"
            fi
            return 0
        fi
        log_warn "net.ipv4.tcp_tw_reuse = ${_now}, ожидалось ${ZAPRET2_TW_REUSE_VALUE}"
        log_warn "Значение задаёт другой файл — он читается после нашего"
        local _f
        while IFS= read -r _f; do
            [ -n "$_f" ] || continue
            echo -e "    ${DIM}задан в ${_f}${NC}"
        done <<< "$(_zapret2_sysctl_setters net.ipv4.tcp_tw_reuse "$ZAPRET2_SYSCTL_FILE")"
        return 1
    fi

    log_warn "Не удалось применить net.ipv4.tcp_tw_reuse — вступит в силу после перезагрузки"
    return 1
}

# Включена ли оптимизация буфера: файл на месте и значения в ядре наши.
zapret2_wscale_opt_applied() {
    [ -f "$ZAPRET2_WSCALE_OPT_FILE" ] || return 1
    local _r _t
    _r=$(sysctl -n net.core.rmem_max 2>/dev/null)
    _t=$(sysctl -n net.ipv4.tcp_rmem 2>/dev/null | awk '{print $3}')
    [ "$_r" = "$ZAPRET2_WSCALE_OPT_BUF" ] && [ "$_t" = "$ZAPRET2_WSCALE_OPT_BUF" ]
}

# Кто ещё задаёт этот ключ, кроме нашего файла.
_zapret2_sysctl_setters() {
    local _key="$1" _own="${2:-}"
    local _out
    _out=$(grep -rlE "^[[:space:]]*${_key//./\\.}[[:space:]]*=" \
        /etc/sysctl.conf /etc/sysctl.d /run/sysctl.d /usr/lib/sysctl.d \
        /usr/local/lib/sysctl.d 2>/dev/null | sort -u)
    [ -n "$_own" ] && _out=$(printf '%s\n' "$_out" | grep -vF "$_own")
    printf '%s\n' "$_out"
}

_ZAPRET2_WSCALE_KEYS="net.core.rmem_max net.core.wmem_max net.ipv4.tcp_rmem net.ipv4.tcp_wmem"

# Совпадают ли значения в ядре с нашими. Считаем по тем двум, от которых
# зависит wscale: приём определяет гранулярность окна.
_zapret2_wscale_in_effect() {
    _zapret2_wscale_mismatched >/dev/null
}

# Ключи, значение которых в ядре не наше. Печатает их через пробел.
# У триплетов сверяем максимум: середину ядро может подправить своё.
_zapret2_wscale_mismatched() {
    local _key _cur _bad=""
    for _key in $_ZAPRET2_WSCALE_KEYS; do
        _cur=$(sysctl -n "$_key" 2>/dev/null) || continue
        case "$_key" in
            *_max) [ "$_cur" = "$ZAPRET2_WSCALE_OPT_BUF" ] || _bad="${_bad}${_key} " ;;
            *)     [ "$(printf '%s' "$_cur" | awk '{print $3}')" = "$ZAPRET2_WSCALE_OPT_BUF" ] \
                       || _bad="${_bad}${_key} " ;;
        esac
    done
    printf '%s' "${_bad% }"
    [ -z "$_bad" ]
}

# Файлы, которые задают наши ключи и потому перебивают нас.
_zapret2_wscale_conflicts() {
    local _key
    for _key in $_ZAPRET2_WSCALE_KEYS; do
        _zapret2_sysctl_setters "$_key" "$ZAPRET2_WSCALE_OPT_FILE"
    done | grep -v '^[[:space:]]*$' | sort -u
}

# Закомментировать наши ключи в чужом файле, сохранив копию рядом.
_zapret2_wscale_disarm_file() {
    local _f="$1" _key _bak="${1}.mtproxyl-bak"
    [ -f "$_bak" ] || cp -a "$_f" "$_bak" 2>/dev/null || return 1
    for _key in $_ZAPRET2_WSCALE_KEYS; do
        sed -i -E "s|^([[:space:]]*${_key//./\\.}[[:space:]]*=.*)$|# отключено MTProxyL (zapret2): \1|" "$_f" 2>/dev/null || return 1
    done
    log_success "Правки в ${_f} (копия: ${_bak})"
}

zapret2_wscale_opt_apply() {
    cat > "$ZAPRET2_WSCALE_OPT_FILE" << EOF
# MTProxyL: TCP-буфер под дробление ClientHello (zapret2)
# 16 МБ дают wscale 9 и гранулярность окна 512 байт.
net.core.rmem_max = ${ZAPRET2_WSCALE_OPT_BUF}
net.core.wmem_max = ${ZAPRET2_WSCALE_OPT_BUF}
net.ipv4.tcp_rmem = ${ZAPRET2_WSCALE_OPT_MEM}
net.ipv4.tcp_wmem = ${ZAPRET2_WSCALE_OPT_MEM}
EOF
    chmod 644 "$ZAPRET2_WSCALE_OPT_FILE"
    sysctl --system &>/dev/null || true

    if _zapret2_wscale_in_effect; then
        log_success "Оптимизация применена: все 4 параметра, буфер ${ZAPRET2_WSCALE_OPT_BUF}, wscale 9"
        return 0
    fi

    # Наш файл лежит в /etc/sysctl.d, а он читается раньше /etc/sysctl.conf и
    # раньше файлов с более поздним именем — те и выигрывают. Переименованием
    # это не лечится: /etc/sysctl.conf читается последним всегда.
    log_warn "Не встали: $(_zapret2_wscale_mismatched)"

    local _conf; _conf=$(_zapret2_wscale_conflicts)
    if [ -n "$_conf" ]; then
        log_warn "Те же ключи заданы в других файлах, и они применяются после нашего:"
        local _f
        while IFS= read -r _f; do
            [ -n "$_f" ] && echo -e "    ${DIM}${_f}${NC}"
        done <<< "$_conf"
        echo ""
        echo -e "  ${DIM}Строки с этими ключами можно закомментировать — рядом останется копия.${NC}"
        local _yn; read_line _yn "  ${BOLD}Сделать это? [Y/n]:${NC} "
        if [[ ! "$_yn" =~ ^[nN] ]]; then
            while IFS= read -r _f; do
                [ -n "$_f" ] && _zapret2_wscale_disarm_file "$_f"
            done <<< "$_conf"
            sysctl --system &>/dev/null || true
            if _zapret2_wscale_in_effect; then
                log_success "Оптимизация применена: все 4 параметра, буфер ${ZAPRET2_WSCALE_OPT_BUF}, wscale 9"
                return 0
            fi
        fi
    fi

    # Не вышло с файлами — выставляем на ходу, чтобы заработало сейчас.
    local _key
    for _key in $_ZAPRET2_WSCALE_KEYS; do
        case "$_key" in
            *_max) sysctl -w "${_key}=${ZAPRET2_WSCALE_OPT_BUF}" &>/dev/null || true ;;
            *)     sysctl -w "${_key}=${ZAPRET2_WSCALE_OPT_MEM}" &>/dev/null || true ;;
        esac
    done

    if _zapret2_wscale_in_effect; then
        log_success "Буфер выставлен: все 4 параметра, ${ZAPRET2_WSCALE_OPT_BUF}, wscale 9"
        log_warn "Только до перезагрузки: чужой файл вернёт своё значение"
        [ -n "$_conf" ] && log_info "Уберите наши ключи из перечисленных выше файлов"
        return 0
    fi

    log_error "Не удалось выставить: $(_zapret2_wscale_mismatched)"
    log_info "Дробление ClientHello работать не будет — проверьте sysctl вручную"
    return 1
}

zapret2_wscale_opt_remove() {
    [ -f "$ZAPRET2_WSCALE_OPT_FILE" ] || return 0
    rm -f "$ZAPRET2_WSCALE_OPT_FILE"
    sysctl --system &>/dev/null || true
    log_success "Оптимизация TCP-буфера снята"
}

zapret2_remove_sysctl() {
    [ -f "$ZAPRET2_SYSCTL_FILE" ] || return 0
    rm -f "$ZAPRET2_SYSCTL_FILE"
    sysctl -w "net.ipv4.tcp_tw_reuse=${ZAPRET2_ORIG_TW_REUSE:-2}" &>/dev/null || true
    ZAPRET2_ORIG_TW_REUSE=""
    log_success "Параметры ядра zapret2 сняты"
}

# Правила «пропустить мимо очереди» для исключённых интерфейсов. Ставятся
# первыми в цепочке: до них трафик туннеля успевал попасть в очередь, и
# nfqws2 корёжил чужой HTTPS вместе с нашим.
_zapret2_iface_accept() {
    local _table="$1" _chain="$2" _dir="$3" _if
    [ -n "${ZAPRET2_EXCLUDE_IFACES:-}" ] || return 0
    for _if in $ZAPRET2_EXCLUDE_IFACES; do
        [ -n "$_if" ] || continue
        nft "add rule ip $_table $_chain $_dir \"$_if\" counter accept"
    done
}

# Сначала те же команды прогоняются в пустом сетевом пространстве: таблица
# снимается целиком, и правило с ошибкой оставило бы очередь без правил.
zapret2_apply_nft() {
    ensure_nftables_installed || return 1
    if unshare -n true 2>/dev/null; then
        local _rec; _rec=$(mktemp) || return 1
        (
            zapret2_apply_sysctl() { :; }
            zapret2_conntrack_acct() { :; }
            log_success() { :; }; log_info() { :; }; log_warn() { :; }
            nft() { [ "$1" = delete ] && return 0; { printf '%q ' nft "$@"; echo; } >> "$_rec"; }
            _zapret2_apply_nft_now
        ) >/dev/null 2>&1
        if ! unshare -n bash -e "$_rec" >/dev/null 2>&1; then
            rm -f "$_rec"
            log_error "Новые правила Zapret2 не прошли проверку — оставлены прежние"
            return 1
        fi
        rm -f "$_rec"
    fi
    _zapret2_apply_nft_now
}

_zapret2_apply_nft_now() {
    zapret2_apply_sysctl
    zapret2_conntrack_acct || return 1

    local _table="${ZAPRET2_NFT_TABLE}"
    local _fwmark="${ZAPRET2_FWMARK}"
    local _port; _port=$(zapret2_nft_port_spec)
    local _ct_mark="0x00040000"
    local _combined_mark
    local _ios_mark="0x00080000" _ios_fp _r
    _ios_fp=$(zapret2_ios_fingerprint)
    local _syn_match="tcp flags & (fin | syn | rst | ack) == syn"
    local _synack_match="tcp flags & (syn | ack) == syn,ack"

    printf -v _combined_mark '0x%08x' "$(( _fwmark | _ct_mark ))"

    if [ -z "${PROXY_PORT:-}" ] && [ -z "${ZAPRET2_PORT:-}" ]; then
        log_error "Порт не задан — невозможно применить NFT правила zapret2"
        return 1
    fi

    if [ "$ZAPRET2_PROFILE" = v5 ]; then zapret2_v5_apply_nft; return; fi
    if [ "$ZAPRET2_PROFILE" = v4 ]; then zapret2_v4_apply_nft; return; fi
    nft delete table ip "$_table" 2>/dev/null || true
    nft add table ip "$_table"

    nft "add chain ip $_table predefrag { type filter hook output priority -401; policy accept; }"
    if [ "$ZAPRET2_PROFILE" = v1 ]; then
        nft "add rule ip $_table predefrag meta mark ${_combined_mark} counter accept"
        nft "add chain ip $_table output { type route hook output priority mangle; policy accept; }"
        nft "add rule ip $_table output meta mark and ${_combined_mark} == ${_combined_mark} ct mark set ${_ct_mark} counter accept"
    fi
    nft "add rule ip $_table predefrag meta mark and $_fwmark != 0x00000000 counter notrack"

    if zapret2_is_bridge_target; then
        # Docker bridge: пакеты до контейнера проходят forward, а не
        # prerouting/postrouting хоста. В precise-режиме дополнительно
        # сужаем правило до IP контейнера (его отслеживает watcher).
        local _daddr_match="" _saddr_match="" _reply_addr=""
        if [ "${DETECT_BRIDGE_STRATEGY:-simple}" = "precise" ]; then
            # Адресов у контейнера столько, сколько сетей: берём все, иначе
            # правило промахнётся мимо той, через которую он реально ходит.
            local _cips
            _cips=$(_target_container_ips "$DETECTED_CONTAINER" 2>/dev/null | paste -sd ',' -)
            if [ -n "$_cips" ]; then
                _daddr_match="ip daddr { ${_cips} } "
                _saddr_match="ip saddr { ${_cips} } "
                _reply_addr="ct reply ip saddr { ${_cips} } "
                log_info "Zapret2 bridge/precise: адреса контейнера ${_cips}"
            else
                log_warn "Zapret2 bridge/precise: IP контейнера не определён — правила без фильтра по IP"
            fi
        fi

        nft "add chain ip $_table forward { type filter hook forward priority mangle; policy accept; }"
        [ "$ZAPRET2_PROFILE" = v3 ] || nft "add rule ip $_table forward ct state invalid counter drop"
        _zapret2_iface_accept "$_table" forward iifname
        _zapret2_iface_accept "$_table" forward oifname
        local -a _fwd_rules=()
        if [ "$ZAPRET2_PROFILE" != v3 ]; then
            case "$ZAPRET2_IOS" in
                bypass|exclude)
                    _fwd_rules+=("${_daddr_match}tcp dport ${_port} ${_syn_match} ${_ios_fp} counter ct mark set ${_ios_mark}")
                    _fwd_rules+=("${_daddr_match}ct mark ${_ios_mark} counter accept")
                    _fwd_rules+=("${_saddr_match}ct mark ${_ios_mark} counter accept")
                    ;;
            esac
        fi
        for _r in "${_fwd_rules[@]}"; do nft "add rule ip $_table forward $_r"; done
        if [ "$ZAPRET2_PROFILE" = v3 ]; then
            nft "add rule ip $_table forward ${_daddr_match}tcp dport ${_port} ct state invalid counter drop" || return 1
            nft "add rule ip $_table forward ${_saddr_match}tcp sport ${_port} ct state invalid counter drop" || return 1
            _zapret2_v3_queue_rules "$_table" forward "${_daddr_match}meta mark and $_fwmark == 0x00000000 tcp dport ${_port} " original "$(zapret2_v3_bytes_match original)" "$(zapret2_queue_spec)" || return 1
            nft "add chain ip $_table postrouting { type filter hook postrouting priority srcnat + 1; policy accept; }" || return 1
            _zapret2_iface_accept "$_table" postrouting iifname
            _zapret2_iface_accept "$_table" postrouting oifname
            _zapret2_v3_queue_rules "$_table" postrouting "meta iif != 0 meta mark and $_fwmark == 0x00000000 meta l4proto tcp ${_reply_addr}ct reply proto-src ${_port} " reply "$(zapret2_v3_bytes_match reply)" "$(zapret2_queue_spec)" || return 1
        else
            [ "$ZAPRET2_PROFILE" != v1 ] || nft "add rule ip $_table forward ${ZAPRET2_BYPASS_MATCH} ct mark ${_ct_mark} counter accept"
            [ -z "$(zapret2_limit_match)" ] || nft "add rule ip $_table forward $(zapret2_limit_match) counter accept"
            nft "add rule ip $_table forward ${_daddr_match}meta mark and $_fwmark == 0x00000000 tcp dport ${_port} counter queue num $(zapret2_queue_spec) bypass"
            nft "add rule ip $_table forward ${_saddr_match}meta mark and $_fwmark == 0x00000000 tcp sport ${_port} counter queue num $(zapret2_queue_spec) bypass"
        fi
        local _why="цель в Docker bridge"
        [ "${ZAPRET2_HOOK:-auto}" = "forward" ] && _why="цепочка задана вручную"
        log_success "NFT таблица ${_table} применена в forward, ${_why} (порты=${_port} qnum=$(zapret2_queue_spec) strategy=${DETECT_BRIDGE_STRATEGY:-simple})"
        return 0
    fi

    # Адрес сервера в правиле: очередь получает только трафик нашего прокси,
    # а не всё, что идёт через этот порт мимо нас.
    local _sa _da
    _sa=$(zapret2_ip_match saddr)
    _da=$(zapret2_ip_match daddr)

    local -a _pre_rules=() _post_rules=()
    if [ "$ZAPRET2_PROFILE" != v3 ]; then
        case "$ZAPRET2_IOS" in
            bypass|exclude)
                _pre_rules+=("${_da}tcp dport ${_port} ${_syn_match} ${_ios_fp} counter ct mark set ${_ios_mark}")
                _pre_rules+=("ct mark ${_ios_mark} counter accept")
                _post_rules+=("ct mark ${_ios_mark} counter accept")
                ;;
        esac
    fi

    nft "add chain ip $_table postrouting { type filter hook postrouting priority srcnat + 1; policy accept; }"
    _zapret2_iface_accept "$_table" postrouting oifname
    for _r in "${_post_rules[@]}"; do nft "add rule ip $_table postrouting $_r"; done
    if [ "$ZAPRET2_PROFILE" = v3 ]; then
        _zapret2_v3_queue_rules "$_table" postrouting "meta mark and $_fwmark == 0x00000000 ${_sa}tcp sport ${_port} " reply "$(zapret2_v3_bytes_match reply)" "$(zapret2_queue_spec)" || return 1
    else
        [ "$ZAPRET2_PROFILE" != v1 ] || nft "add rule ip $_table postrouting ${ZAPRET2_BYPASS_MATCH} ct mark ${_ct_mark} counter accept"
        [ -z "$(zapret2_limit_match)" ] || nft "add rule ip $_table postrouting $(zapret2_limit_match) counter accept"
        nft "add rule ip $_table postrouting meta mark and $_fwmark == 0x00000000 ${_sa}tcp sport ${_port} counter queue num $(zapret2_queue_spec) bypass"
    fi

    nft "add chain ip $_table prerouting { type filter hook prerouting priority mangle; policy accept; }"
    [ "$ZAPRET2_PROFILE" = v3 ] || nft "add rule ip $_table prerouting ct state invalid counter drop"
    _zapret2_iface_accept "$_table" prerouting iifname
    for _r in "${_pre_rules[@]}"; do nft "add rule ip $_table prerouting $_r"; done
    if [ "$ZAPRET2_PROFILE" = v3 ]; then
        nft "add rule ip $_table prerouting ${_da}tcp dport ${_port} ct state invalid counter drop" || return 1
        _zapret2_v3_queue_rules "$_table" prerouting "meta mark and $_fwmark == 0x00000000 ${_da}tcp dport ${_port} " original "$(zapret2_v3_bytes_match original)" "$(zapret2_queue_spec)" || return 1
    else
        [ "$ZAPRET2_PROFILE" != v1 ] || nft "add rule ip $_table prerouting ${ZAPRET2_BYPASS_MATCH} ct mark ${_ct_mark} counter accept"
        [ -z "$(zapret2_limit_match)" ] || nft "add rule ip $_table prerouting $(zapret2_limit_match) counter accept"
        nft "add rule ip $_table prerouting meta mark and $_fwmark == 0x00000000 ${_da}tcp dport ${_port} counter queue num $(zapret2_queue_spec) bypass"
    fi

    local _ip_note=" ip=все"
    [ -n "$_sa" ] && _ip_note=" ip=${ZAPRET2_FILTER_IP}"
    local _if_note=""
    [ -n "${ZAPRET2_EXCLUDE_IFACES:-}" ] && _if_note=" кроме: ${ZAPRET2_EXCLUDE_IFACES}"
    log_success "NFT таблица ${_table} применена (порты=${_port} qnum=$(zapret2_queue_spec)${_ip_note}${_if_note})"
}

zapret2_remove_nft() {
    nft delete table ip "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
    log_success "NFT таблица ${ZAPRET2_NFT_TABLE} удалена"
}

zapret2_start() {
    if [ ! -x "$ZAPRET2_BIN" ]; then
        log_error "Бинарник nfqws2 не найден: ${ZAPRET2_BIN}"
        return 1
    fi
    if nft_limiter_in_effect; then
        log_error "SYN-лимитер активен — вместе с ним zapret2 не запускается"
        log_info "Сначала выключите лимитер: меню NFT → выключить правила"
        return 1
    fi
    systemctl daemon-reload
    systemctl enable "$ZAPRET2_SERVICE" >/dev/null 2>&1 || true
    systemctl restart "$ZAPRET2_SERVICE" 2>/dev/null || true
    sleep 1
    if systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null; then
        ZAPRET2_SERVICE_ENABLED="true"
        save_nft_settings
        log_success "zapret2 запущен и добавлен в автозапуск"
    else
        log_error "zapret2 не запустился"
        journalctl -u "$ZAPRET2_SERVICE" -n 10 --no-pager 2>/dev/null || true
        return 1
    fi
}

zapret2_stop() {
    systemctl stop "$ZAPRET2_SERVICE" 2>/dev/null || true
    systemctl disable "$ZAPRET2_SERVICE" 2>/dev/null || true
    nft delete table ip "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
    ZAPRET2_SERVICE_ENABLED="false"
    save_nft_settings 2>/dev/null || true
    log_success "zapret2 остановлен"
}

zapret2_cleanup_failed_install() {
    systemctl stop "$ZAPRET2_SERVICE" 2>/dev/null || true
    systemctl disable "$ZAPRET2_SERVICE" 2>/dev/null || true

    pkill -9 -f "$ZAPRET2_BIN" 2>/dev/null || true
    pkill -9 -x nfqws2 2>/dev/null || true

    nft delete table ip "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
    zapret2_remove_sysctl
    zapret2_wscale_opt_remove

    rm -f "/etc/systemd/system/${ZAPRET2_SERVICE}"
    rm -f "/usr/local/sbin/mtproxyl-zapret2-start.sh"
    systemctl daemon-reload 2>/dev/null || true
    systemctl reset-failed "$ZAPRET2_SERVICE" 2>/dev/null || true

    ZAPRET2_APPLIED="false"
    ZAPRET2_SERVICE_ENABLED="false"
    save_nft_settings

    log_success "Следы неудачной установки zapret2 очищены"
}

zapret2_start_existing() {
    if [ ! -x "$ZAPRET2_BIN" ]; then
        log_error "Zapret2 не установлен — используйте [1] Установить"
        return 1
    fi

    # Лимитер снимаем так же, как при установке: обе защиты фильтруют один
    # трафик. Запуск уже установленного zapret2 этого не делал.
    local _restore_limiter="false" _restore_limiter_service="false"
    if nft_limiter_in_effect; then
        _restore_limiter="true"
        [ "${NFT_ENABLED:-false}" = "true" ] && _restore_limiter_service="true"

        echo ""
        echo -e "  ${YELLOW}⚠ SYN limiter активен — zapret2 его заменит.${NC}"
        nft_limiter_yield
    fi

    zapret2_write_lua || {
        _zapret2_restore_limiter "$_restore_limiter" "$_restore_limiter_service"
        return 1
    }
    zapret2_write_conf || {
        _zapret2_restore_limiter "$_restore_limiter" "$_restore_limiter_service"
        return 1
    }
    local _tmp_start
    _tmp_start=$(mktemp "${ZAPRET2_START_SCRIPT}.XXXXXX") || {
        _zapret2_restore_limiter "$_restore_limiter" "$_restore_limiter_service"
        return 1
    }
    if ! zapret2_write_nft_script "$_tmp_start" || ! bash -n "$_tmp_start" ||
        ! zapret2_replace_start_script "$_tmp_start"; then
        rm -f "$_tmp_start"
        _zapret2_restore_limiter "$_restore_limiter" "$_restore_limiter_service"
        return 1
    fi
    rm -f "$_tmp_start"
    zapret2_apply_nft || {
        _zapret2_restore_limiter "$_restore_limiter" "$_restore_limiter_service"
        return 1
    }
    systemctl daemon-reload
    systemctl enable "$ZAPRET2_SERVICE" >/dev/null 2>&1 || true
    systemctl restart "$ZAPRET2_SERVICE" 2>/dev/null || true
    sleep 1
    if systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null; then
        ZAPRET2_APPLIED="true"
        ZAPRET2_SERVICE_ENABLED="true"
        save_nft_settings
        log_success "zapret2 запущен"
    else
        nft delete table ip "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
        ZAPRET2_APPLIED="false"
        ZAPRET2_SERVICE_ENABLED="false"
        save_nft_settings
        log_error "zapret2 не запустился"
        journalctl -u "$ZAPRET2_SERVICE" -n 10 --no-pager 2>/dev/null || true
        # Симметрично откату в enable_smart_mode: если zapret2 не поднялся,
        # возвращаем то, что ради него сняли, а не оставляем сервер вообще
        # без защиты.
        _zapret2_restore_limiter "$_restore_limiter" "$_restore_limiter_service"
        return 1
    fi
}

# Возврат лимитера после неудачного запуска zapret2.
_zapret2_restore_limiter() {
    [ "${1:-false}" = "true" ] || return 0
    log_info "Возвращаю SYN limiter..."
    # zapret2 не поднялся — гасим его флаг, иначе лимитер не вернуть.
    ZAPRET2_SERVICE_ENABLED="false"
    [ "${2:-false}" = "true" ] && NFT_ENABLED="true"
    save_nft_settings
    apply_nft_rules >/dev/null 2>&1 || true
    if [ "${2:-false}" = "true" ]; then
        install_nft_service >/dev/null 2>&1 || true
    fi
}

zapret2_update_config() {
    if [ "${ZAPRET2_APPLIED:-false}" != "true" ]; then
        log_warn "Zapret2 не установлен"
        return 1
    fi

    zapret2_write_lua || { log_error "Не удалось записать Lua для Zapret2"; return 1; }
    # Останавливаем текущий экземпляр перед проверкой занятости NFQUEUE —
    # иначе он сам же держит свою очередь, и она ложно кажется занятой.
    systemctl stop "$ZAPRET2_SERVICE" 2>/dev/null || true
    pkill -x nfqws2 2>/dev/null || true

    # Проверяем занятость NFQUEUE и подбираем свободную
    if zapret2_range_in_use "${ZAPRET2_QNUM}"; then
        local _old_q="${ZAPRET2_QNUM}"
        local _new_q

        # сначала пробуем 250..299, потом 201..249
        _new_q=$(zapret2_find_free_range)

        local _holder; _holder=$(zapret2_queue_holder "$_old_q" 2>/dev/null)
        if [ -n "$_new_q" ]; then
            log_warn "NFQUEUE ${_old_q} занята${_holder:+: ${_holder}}"
            ZAPRET2_QNUM="$_new_q"
            save_nft_settings
            log_success "Автоматически выбрана свободная очередь: ${ZAPRET2_QNUM}"
        else
            log_error "Не удалось найти свободную NFQUEUE в диапазоне 201..299"
            log_info "Проверьте занятые очереди: cat /proc/net/netfilter/nfnetlink_queue"
            return 1
        fi
    fi

    zapret2_write_conf
    zapret2_write_service
    zapret2_apply_nft
    systemctl daemon-reload
    systemctl enable "$ZAPRET2_SERVICE" >/dev/null 2>&1 || true
    systemctl restart "$ZAPRET2_SERVICE" 2>/dev/null || true
    sleep 1
    if systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null; then
        ZAPRET2_SERVICE_ENABLED="true"
        save_nft_settings 2>/dev/null || true
        log_success "Конфигурация обновлена, zapret2 перезапущен"
    else
        nft delete table ip "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
        log_error "zapret2 не запустился после обновления"
        journalctl -u "$ZAPRET2_SERVICE" -n 10 --no-pager 2>/dev/null || true
        return 1
    fi
}

# Потолку пакетов/байтов нужен учёт conntrack: без него правило
# молча не срабатывает. Новые ядра включают учёт сами, старые — нет.
_zapret2_enable_conntrack_accounting() {
    modprobe nf_conntrack 2>/dev/null || true
    modprobe nfnetlink_queue 2>/dev/null || true
    sysctl -w net.netfilter.nf_conntrack_acct=1 >/dev/null
}

zapret2_conntrack_acct() {
    if [ "$ZAPRET2_PROFILE" = v3 ] || [ "$ZAPRET2_PROFILE" = v4 ] || [ "$ZAPRET2_PROFILE" = v5 ]; then
        _zapret2_enable_conntrack_accounting ||
            { log_error "Zapret2: не удалось включить учёт пакетов conntrack"; return 1; }
        return 0
    fi
    [ -n "$(zapret2_limit_match)" ] || return 0
    sysctl -w net.netfilter.nf_conntrack_acct=1 >/dev/null 2>&1 || true
}

# После обновления MTProxyL: работающий zapret2 со старой раскладкой
# очередей (один экземпляр на многоядерном сервере) пересобираем.
# Скрипт Lua от прошлой версии MTProxyL меняем на текущий: перезапуск без
# пересборки правил.
zapret2_refresh_lua() {
    local _tmp; _tmp=$(mktemp) || return 0
    if ! zapret2_write_lua "$_tmp"; then rm -f "$_tmp"; return 1; fi
    if cmp -s "$_tmp" "$ZAPRET2_LUA"; then rm -f "$_tmp"; return 0; fi
    if ! install -m 644 "$_tmp" "$ZAPRET2_LUA"; then rm -f "$_tmp"; return 1; fi
    rm -f "$_tmp"
    log_info "Zapret2: обновлён скрипт Lua"
    systemctl restart "$ZAPRET2_SERVICE" 2>/dev/null || true
}

zapret2_refresh_if_needed() {
    [ "${ZAPRET2_APPLIED:-false}" = "true" ] || return 0
    if [ -x "$ZAPRET2_BIN" ]; then
        zapret2_download_bundle "" upgrade || return 1
    fi
    if ! zapret2_nft_profile_current "$ZAPRET2_PROFILE" ||
        { [ -f "$(zapret2_exclude_file)" ] && ! zapret2_exclude_attached; }; then
        zapret2_set_profile "$ZAPRET2_PROFILE" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" || return 1
    fi
    systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null || return 0
    zapret2_conntrack_acct || return 1
    zapret2_refresh_lua || return 1
    local _script="$ZAPRET2_START_SCRIPT"
    grep -qxF "QNUM=\"$(zapret2_queue_spec)\"" "$_script" 2>/dev/null \
        && grep -qxF "LIMIT_MATCH=\"$(zapret2_limit_match)\"" "$_script" 2>/dev/null && return 0
    log_info "Zapret2: экземпляров nfqws2 — $(zapret2_instance_count), очереди $(zapret2_queue_spec)"
    zapret2_update_config
}

# Область действия правил при установке: туннели, которые трогать нельзя.
# Спрашивать про это нечего — они видны из системы, а поменять можно в
# настройках zapret2.
zapret2_autoconfigure_scope() {
    # Адрес сервера сами не подставляем: правила по умолчанию для всех IP.
    # Сузить до одного адреса можно в настройках zapret2.

    # Исключаем ровно те туннели, что есть сейчас, а не шаблоны на всё сразу:
    # маска awg* задевает и интерфейсы, которые появятся позже без ведома хозяина.
    if [ -z "${ZAPRET2_EXCLUDE_IFACES:-}" ]; then
        local _tun; _tun=$(zapret2_tunnel_ifaces_present)
        _tun="${_tun% }"
        if [ -n "$_tun" ]; then
            ZAPRET2_EXCLUDE_IFACES="$_tun"
            log_warn "Найдены туннели: ${_tun}"
            log_info "Их трафик пустим мимо очереди — иначе десинк сломает VPN"
            log_info "Список правится: меню NFT → Zapret2 → интерфейсы мимо очереди"
        fi
    fi
    save_nft_settings
}

zapret2_install() {
    echo ""
    echo -e "  ${BRIGHT_CYAN}${BOLD}Zapret2 MTProto fix${NC}"
    echo ""
    echo -e "  ${DIM}Серверный обход для MTProto прокси.${NC}"
    echo -e "  ${DIM}Метод: disorder + badsum + TCP window control.${NC}"
    echo -e "  ${DIM}Работает на сервере — клиент ничего не ставит.${NC}"
    echo ""
    echo -e "  ${BOLD}Текущие параметры:${NC}"
    echo -e "    Профиль:     ${ZAPRET2_PROFILE}"
    if [ "$ZAPRET2_PROFILE" = v3 ]; then
        echo -e "    окно:        ${ZAPRET2_V3_HOLD}"
        echo -e "    поток:       ${ZAPRET2_V3_TOTAL}"
        echo -e "    фрагмент:    ${ZAPRET2_V3_CHOP}"
    elif [ "$ZAPRET2_PROFILE" = v2 ]; then
        echo -e "    win:         ${ZAPRET2_V2_WIN}"
        echo -e "    len:         ${ZAPRET2_V2_LEN}"
    else
        echo -e "    out-range:   ${ZAPRET2_OUT_RANGE}"
        echo -e "    split len:   ${ZAPRET2_SPLIT_LEN}"
        echo -e "    win SYN+ACK: ${ZAPRET2_WIN_SYNACK}"
        echo -e "    win ACK:     ${ZAPRET2_WIN_ACK}"
    fi
    echo ""

    local _reinstall="false"
    if [ "${ZAPRET2_APPLIED:-false}" = "true" ] && [ -x "$ZAPRET2_BIN" ]; then
        echo -e "  ${YELLOW}Zapret2 уже установлен. Переустановить?${NC}"
        local _yn; read_line _yn "  ${BOLD}Продолжить? [Y/n]:${NC} "
        [[ "$_yn" =~ ^[nN] ]] && { log_info "Отменено"; return 0; }
        _reinstall="true"
    fi

    local _force=""
    if zapret2_bundle_cached; then
        echo -e "  ${DIM}Архив ${ZAPRET2_RELEASE} уже скачан — ставим из кэша.${NC}"
        local _yn_dl; read_line _yn_dl "  ${BOLD}Скачать заново? [y/N]:${NC} "
        [[ "$_yn_dl" =~ ^[yY] ]] && _force="force"
        echo -en "  ${BOLD}Установить zapret2? [Y/n]:${NC} "
    else
        echo -en "  ${BOLD}Скачать и установить zapret2? [Y/n]:${NC} "
    fi
    local _yn; read_line _yn
    [[ "$_yn" =~ ^[nN] ]] && { log_info "Отменено"; return 0; }

    zapret2_download_bundle "$_force" || return 1
    # Свой экземпляр снимаем до проверки очереди в любом случае: и при
    # переустановке, и когда настройки говорят «не установлен», а служба
    # или процесс от прошлой попытки ещё живы.
    zapret2_free_own_queue

    # Проверяем занятость NFQUEUE и подбираем свободную
    if zapret2_range_in_use "${ZAPRET2_QNUM}"; then
        local _old_q="${ZAPRET2_QNUM}"
        local _new_q

        _new_q=$(zapret2_find_free_range)

        if [ -n "$_new_q" ]; then
            log_warn "NFQUEUE ${_old_q} уже занята другим процессом"
            ZAPRET2_QNUM="$_new_q"
            save_nft_settings
            log_success "Автоматически выбрана свободная очередь: ${ZAPRET2_QNUM}"
        else
            log_error "Не удалось найти свободную NFQUEUE в диапазоне 201..299"
            log_info "Проверьте занятые очереди: cat /proc/net/netfilter/nfnetlink_queue"
            return 1
        fi
    fi

    local _restore_limiter="false"
    local _restore_limiter_service="false"

    # Отключаем SYN limiter если активен: одновременно с zapret2 он не работает
    if nft_limiter_in_effect; then
        _restore_limiter="true"
        [ "${NFT_ENABLED:-false}" = "true" ] && _restore_limiter_service="true"

        echo ""
        echo -e "  ${YELLOW}⚠ SYN limiter активен — zapret2 его заменит.${NC}"
        nft_limiter_yield
    fi

    zapret2_autoconfigure_scope

    zapret2_write_conf
    if ! zapret2_write_lua; then
        log_error "Не удалось записать Lua для Zapret2"
        zapret2_cleanup_failed_install || true
        _zapret2_restore_limiter "$_restore_limiter" "$_restore_limiter_service"
        return 1
    fi
    zapret2_write_service
    # До запуска: стартовый скрипт службы сам выставит tw_reuse, и прежнее
    # значение после него уже не узнать.
    zapret2_apply_sysctl

    if ! zapret2_start; then
        log_warn "zapret2 не запустился — выполняю откат"

        zapret2_cleanup_failed_install || true

        _zapret2_restore_limiter "$_restore_limiter" "$_restore_limiter_service"

        return 1
    fi

    ZAPRET2_APPLIED="true"
    ZAPRET2_SERVICE_ENABLED="true"
    save_nft_settings

    zapret2_check_wscale "false"

    echo ""
    log_success "Zapret2 MTProto fix установлен и запущен"
    echo ""
    echo -e "  ${BOLD}Что было сделано:${NC}"
    echo -e "    ${GREEN}${SYM_CHECK}${NC} nfqws2 установлен в ${ZAPRET2_DIR}"
    echo -e "    ${GREEN}${SYM_CHECK}${NC} Конфиг: ${ZAPRET2_CONF}"
    echo -e "    ${GREEN}${SYM_CHECK}${NC} Lua: ${ZAPRET2_LUA}"
    echo -e "    ${GREEN}${SYM_CHECK}${NC} Служба: ${ZAPRET2_SERVICE}"
    echo -e "    ${GREEN}${SYM_CHECK}${NC} NFT таблица ip ${ZAPRET2_NFT_TABLE}"
    echo -e "    ${GREEN}${SYM_CHECK}${NC} Параметры ядра: ${ZAPRET2_SYSCTL_FILE}"
    echo -e "      ${DIM}net.ipv4.tcp_tw_reuse = $(sysctl -n net.ipv4.tcp_tw_reuse 2>/dev/null)${NC}"
    if zapret2_wscale_opt_applied; then
        echo -e "    ${GREEN}${SYM_CHECK}${NC} Оптимизация TCP-буфера: ${ZAPRET2_WSCALE_OPT_FILE}"
    fi
}

zapret2_remove() {
    if [ "${ZAPRET2_APPLIED:-false}" != "true" ]; then
        log_info "Zapret2 не установлен"; return 0
    fi
    echo ""
    echo -e "  ${RED}${BOLD}Удаление Zapret2 MTProto fix${NC}"
    echo ""
    local _yn; read_line _yn "  ${BOLD}Продолжить? [y/N]:${NC} "
    [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }

    zapret2_stop
    zapret2_remove_sysctl
    zapret2_wscale_opt_remove
    systemctl disable "$ZAPRET2_SERVICE" 2>/dev/null || true
    rm -f "/etc/systemd/system/${ZAPRET2_SERVICE}"
    rm -f "/usr/local/sbin/mtproxyl-zapret2-start.sh"
    # Watcher bridge-режима живёт только ради правил zapret2
    remove_bridge_watch_service 2>/dev/null || true
    systemctl daemon-reload 2>/dev/null || true
    rm -f "$ZAPRET2_CONF"
    rm -f "$ZAPRET2_LUA"
    rm -rf "$ZAPRET2_DIR"
    rm -rf "$ZAPRET2_ETC_DIR"

    ZAPRET2_APPLIED="false"
    ZAPRET2_SERVICE_ENABLED="false"
    save_nft_settings

    log_success "Zapret2 MTProto fix удалён"
}

zapret2_check_wscale() {
    local _show_only="${1:-false}"
    local _max_allowed=1399

    if [ "$ZAPRET2_PROFILE" = v3 ]; then
        echo ""
        echo -e "  ${BOLD}=== Zapret2 v3 ===${NC}"
        echo -e "  Профиль v3 (ios+all): окно ${ZAPRET2_V3_HOLD}, поток ${ZAPRET2_V3_TOTAL}, фрагмент ${ZAPRET2_V3_CHOP}"
        echo -e "  ${DIM}Окно TCP и wscale для этого профиля не используются.${NC}"
        return 0
    fi

    local _rmem_max
    _rmem_max=$(sysctl -n net.core.rmem_max 2>/dev/null || echo "212992")
    local _tcp_rmem_max
    _tcp_rmem_max=$(sysctl -n net.ipv4.tcp_rmem 2>/dev/null | awk '{print $3}')
    [ -z "$_tcp_rmem_max" ] && _tcp_rmem_max="$_rmem_max"

    local _buf_size
    if [ "$_tcp_rmem_max" -gt "$_rmem_max" ]; then
        _buf_size="$_tcp_rmem_max"
    else
        _buf_size="$_rmem_max"
    fi

    local _wscale=0
    local _shifted="$_buf_size"
    while [ "$_shifted" -gt 65535 ] && [ "$_wscale" -lt 14 ]; do
        _wscale=$((_wscale + 1))
        _shifted=$((_buf_size >> _wscale))
    done

    local _scale=$((1 << _wscale))
    local _win_ack_rec=$(( _max_allowed / _scale ))
    [ "$_win_ack_rec" -lt 1 ] && _win_ack_rec=1
    local _real_win=$((_win_ack_rec * _scale))

    local _impossible="false"
    if [ $(( 1 * _scale )) -ge 1400 ]; then
        _impossible="true"
        _win_ack_rec=1
        _real_win=$(( 1 * _scale ))
    fi

    echo ""
    echo -e "  ${BOLD}=== Проверка TCP буфера / wscale ===${NC}"
    echo ""
    echo -e "  net.core.rmem_max:        ${_rmem_max}"
    echo -e "  net.ipv4.tcp_rmem (max):  ${_tcp_rmem_max}"
    echo -e "  Буфер для расчёта:        ${_buf_size}"
    echo ""
    echo -e "  Рассчитанный wscale:      ${_wscale}"
    echo -e "  2^wscale (гранулярность): ${_scale} байт"
    if [ "$ZAPRET2_PROFILE" = v5 ]; then
        echo -e "  Zapret2 v5 (для WEB):     окно TCP не зажимается, wscale не влияет"
        echo -e "  Параметры лимитера:       burst=${ZAPRET2_V5_BURST}, пауза=${ZAPRET2_V5_BURST_WINDOW}/${ZAPRET2_V5_WINDOW} мс, sh=${ZAPRET2_V5_SH_CHOP}/${ZAPRET2_V5_SH_LIMIT}, iOS=${ZAPRET2_V5_IOS}"
        return 0
    fi
    if [ "$ZAPRET2_PROFILE" = v4 ]; then
        local _raw=$(( (ZAPRET2_V4_ACK_WIN + _scale - 1) / _scale ))
        [ "$_raw" -ge 1 ] || _raw=1
        echo -e "  Zapret2 v4 (экспериментальный): окно SYN+ACK = ${ZAPRET2_V4_WIN} байт"
        echo -e "  Целевое окно ACK:         ${ZAPRET2_V4_ACK_WIN} байт"
        echo -e "  Оценка поля ACK:          ${_raw} → окно $((_raw * _scale)) байт"
        echo -e "  Окно в ACK рассчитывается по wscale из SYN+ACK для каждого соединения"
        return 0
    fi
    if [ "$ZAPRET2_PROFILE" = v2 ]; then
        zapret2_validate_v2 "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" ||
            { log_error "Допустимо 1 ≤ len < win ≤ 1400"; return 1; }
        local _raw=$(((ZAPRET2_V2_WIN + _scale / 2) / _scale))
        local _min_raw=$(( ZAPRET2_V2_LEN / _scale + 1 ))
        [ "$_raw" -ge "$_min_raw" ] || _raw="$_min_raw"
        echo -e "  Zapret2 v2: окно SYN+ACK = ${ZAPRET2_V2_WIN} байт"
        echo -e "  Оценка поля ACK:          ${_raw} → окно до $((_raw * _scale)) байт"
        echo -e "  Окно в ACK рассчитывается по wscale из SYN+ACK для каждого соединения"
        return 0
    fi
    echo -e "  Целевое окно:             < 1400 байт"
    echo ""

    local _current_win_ack="${ZAPRET2_WIN_ACK:-10}"
    local _current_real=$((_current_win_ack * _scale))

    echo -e "  Текущий win ACK:          ${_current_win_ack}  → реальное окно: ${_current_real} байт"
    echo -e "  Рекомендуемый win ACK:    ${_win_ack_rec}  → реальное окно: ${_real_win} байт"
    echo ""

    if [ "$_impossible" = "true" ]; then
        echo -e "  ${RED}⚠ КРИТИЧНО: 2^wscale = ${_scale} >= 1400 байт${NC}"
        echo -e "  ${RED}  Дробление ClientHello невозможно ни при каком win ACK${NC}"
        echo ""
        echo -e "  ${BOLD}Оптимизация: буфер ${ZAPRET2_WSCALE_OPT_BUF} → wscale 9, win ACK 2 (окно 1024)${NC}"
        echo -e "  ${DIM}Файл: ${ZAPRET2_WSCALE_OPT_FILE}${NC}"
        echo -e "  ${DIM}  net.core.rmem_max / wmem_max = ${ZAPRET2_WSCALE_OPT_BUF}${NC}"
        echo -e "  ${DIM}  net.ipv4.tcp_rmem / tcp_wmem = ${ZAPRET2_WSCALE_OPT_MEM}${NC}"

        if [ "$_show_only" = "true" ]; then
            echo ""
            echo -e "  ${DIM}Применить: меню Zapret2 → Проверка wscale / win ACK${NC}"
            return 0
        fi

        echo ""
        local _yn_opt; read_line _yn_opt "  ${BOLD}Применить оптимизацию? [Y/n]:${NC} "
        if [[ "$_yn_opt" =~ ^[nN] ]]; then
            log_info "Отменено — дробление ClientHello работать не будет"
            return 0
        fi
        zapret2_wscale_opt_apply || return 1

        # Буфер изменился — пересчитываем win ACK по новому wscale.
        echo ""
        zapret2_check_wscale "$_show_only"
        return 0
    elif [ "$_current_real" -ge 1400 ]; then
        echo -e "  ${RED}⚠ Реальное окно (${_current_real} байт) >= 1400 — дробление не работает!${NC}"
    elif [ "$_current_real" -lt 1400 ]; then
        echo -e "  ${GREEN}✓ Реальное окно (${_current_real} байт) < 1400 — дробление работает${NC}"
    fi

    if [ "$_impossible" != "true" ] && [ "$_show_only" != "true" ]; then
        if [ "$_current_real" -ge 1400 ] && [ "$_win_ack_rec" != "$_current_win_ack" ]; then
            echo ""
            echo -e "  ${BOLD}Необходимо изменить win ACK: ${_current_win_ack} → ${_win_ack_rec}${NC}"
            echo -en "  Применить? [Y/n]: "
            local _yn; _fix_read _yn ""
            if [[ ! "$_yn" =~ ^[nN] ]]; then
                ZAPRET2_WIN_ACK="$_win_ack_rec"
                save_nft_settings
                log_success "win ACK установлен: ${_win_ack_rec} (реальное окно: ${_real_win} байт)"
                zapret2_update_config
            fi
        elif [ "$_win_ack_rec" != "$_current_win_ack" ] && [ "$_current_real" -lt 1400 ]; then
            echo ""
            echo -e "  ${DIM}Текущее значение работает, но окно можно приблизить к пределу.${NC}"
            echo -e "  ${DIM}win ACK ${_current_win_ack} (${_current_real} байт) → ${_win_ack_rec} (${_real_win} байт)${NC}"
            echo -en "  Оптимизировать? [Y/n]: "
            local _yn; _fix_read _yn ""
            if [[ ! "$_yn" =~ ^[nN] ]]; then
                ZAPRET2_WIN_ACK="$_win_ack_rec"
                save_nft_settings
                log_success "win ACK установлен: ${_win_ack_rec}"
                zapret2_update_config
            fi
        fi
    fi
}

# ── Полная очистка zapret2 при удалении MTProxyL ──────────────
zapret2_full_cleanup() {
    if [ "${ZAPRET2_APPLIED:-false}" = "true" ] || systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null; then
        systemctl stop "$ZAPRET2_SERVICE" 2>/dev/null || true
        systemctl disable "$ZAPRET2_SERVICE" 2>/dev/null || true
        rm -f "/etc/systemd/system/${ZAPRET2_SERVICE}"
        rm -f "/usr/local/sbin/mtproxyl-zapret2-start.sh"
        systemctl daemon-reload 2>/dev/null || true
        zapret2_remove_nft
        zapret2_remove_sysctl
        zapret2_wscale_opt_remove
        rm -f "$ZAPRET2_CONF" "$ZAPRET2_LUA"
        rm -rf "$ZAPRET2_DIR" "$ZAPRET2_ETC_DIR"
        log_info "Zapret2 MTProto fix удалён"
    fi
    # Watcher нужен только правилам zapret2 в bridge-режиме: без этого он
    # оставался в systemd и продолжал переналагать правила несуществующей
    # таблицы.
    remove_bridge_watch_service 2>/dev/null || true
}

# ── Статусы для шапки ─────────────────────────────────────────
nft_status_line() {
    if nft list table inet "${NFT_TABLE:-mtproxyl_limit}" &>/dev/null; then
        if [ "$NFT_MODE" = "smart_dec2026" ]; then
            local _ip_info
            if [ -n "${NFT_SERVER_IP:-}" ]; then
                _ip_info=" ip=${NFT_SERVER_IP}"
            else
                _ip_info=" все IP"
            fi
            local _act_short="icmp"
            case "${NFT_DEC2026_ACTION:-icmp-host-unreachable}" in
                drop)   _act_short="drop" ;;
                reject) _act_short="rst" ;;
            esac
            local _ios_short="${NFT_DEC2026_IOS_MODE:-bypass_mss}"
            [ "$_ios_short" = "bypass_mss" ] && _ios_short="mss=${NFT_DEC2026_IOS_MSS:-92}"
            echo -e "${GREEN}Smart Limiter December 2026${NC} (burst:${NFT_DEC2026_BURST}/${NFT_DEC2026_BURST_WINDOW_MS}ms win:${NFT_DEC2026_WINDOW_MS}ms action:${_act_short} iOS:${_ios_short}${_ip_info})"
        elif [ "$NFT_MODE" = "smart" ]; then
            local _ip_info=""
            [ -n "${NFT_SERVER_IP:-}" ] && _ip_info=" ip=${NFT_SERVER_IP}"

            local _ios_info _other_info _action_info="" _detect_info
            if [ "${NFT_IOS_LIMIT_ENABLED:-true}" = "true" ]; then
                _ios_info="iOS:${NFT_IOS_RATE}/${NFT_IOS_BURST}"
            else
                _ios_info="iOS:unlimited"
            fi

            if [ "${NFT_OTHER_LIMIT_ENABLED:-true}" = "true" ]; then
                _other_info="Other:${NFT_OTHER_RATE}/${NFT_OTHER_BURST}"
                case "${NFT_OTHER_ACTION:-icmp-host-unreachable}" in
                    icmp-host-unreachable) _action_info=" action:icmp" ;;
                    drop) _action_info=" action:drop" ;;
                    *) _action_info=" action:rst" ;;
                esac
            else
                _other_info="Other:unlimited"
            fi

            if [ "${NFT_IOS_DETECT:-fingerprint}" = "ttl" ]; then
                _detect_info=" detect:ttl"
            else
                _detect_info=" detect:fp"
            fi

            echo -e "${GREEN}Smart By-MEKO${NC} (${_ios_info} ${_other_info}${_action_info}${_detect_info}${_ip_info})"
        else
            if [ -n "${NFT_SERVER_IP:-}" ]; then
                echo -e "${GREEN}Classic${NC} (${NFT_RATE} burst ${NFT_BURST} ip=${NFT_SERVER_IP})"
            else
                echo -e "${GREEN}Classic${NC} (${NFT_RATE} burst ${NFT_BURST} все IP)"
            fi
        fi
    else
        echo -e "${DIM}неактивно${NC}"
    fi
}

ios_fix_status_line() {
    if [ -f "$IOS_SYSCTL_FILE" ]; then
        local _t _i _p
        _t=$(sysctl -n net.ipv4.tcp_keepalive_time 2>/dev/null)
        _i=$(sysctl -n net.ipv4.tcp_keepalive_intvl 2>/dev/null)
        _p=$(sysctl -n net.ipv4.tcp_keepalive_probes 2>/dev/null)
        echo -e "${GREEN}v1 активен${NC} (${_t}/${_i}/${_p})"
    else
        echo -e "${DIM}не применён${NC}"
    fi
}

ios2_fix_status_line() {
    if [ "${IOS2_FIX_ENABLED:-false}" = "true" ]; then
        if [ "$NFT_MODE" = "smart" ] || [ "$NFT_MODE" = "smart_dec2026" ]; then
            echo -e "${YELLOW}v2 активен${NC} (${IOS2_EXTERNAL_PORT}→${IOS2_TARGET_PORT:-${PROXY_PORT:-443}}) ${DIM}[Smart делает это ненужным]${NC}"
        else
            echo -e "${GREEN}v2 активен${NC} (${IOS2_EXTERNAL_PORT}→${IOS2_TARGET_PORT:-${PROXY_PORT:-443}} mss=${IOS2_MSS})"
        fi
    else
        if [ "$NFT_MODE" = "smart" ] || [ "$NFT_MODE" = "smart_dec2026" ]; then
            echo -e "${DIM}не нужен (Smart режим)${NC}"
        else
            echo -e "${DIM}не применён${NC}"
        fi
    fi
}

# ── Настраиваемые параметры для внешней панели ───────────────────────────────
# Формат: КЛЮЧ|валидатор|описание, валидаторы из _expert_validate.
# Только то, что задаётся осознанно: производным состоянием управляют сами
# команды применения, правка извне рассинхронизировала бы его с ядром.
_NFT_SETTABLE=(
    "NFT_RATE|custom:_validate_nft_rate|Лимит SYN в classic-режиме"
    "NFT_BURST|range:1:65535|Всплеск в classic-режиме"
    "NFT_METER_TIMEOUT|custom:_validate_nft_timeout|Время жизни записи счётчика"
    "NFT_IOS_RATE|custom:_validate_nft_rate|Лимит SYN для iOS (Smart)"
    "NFT_IOS_BURST|range:1:65535|Всплеск для iOS (Smart)"
    "NFT_OTHER_RATE|custom:_validate_nft_rate|Лимит SYN для прочих (Smart)"
    "NFT_OTHER_BURST|range:1:65535|Всплеск для прочих (Smart)"
    "NFT_IOS_LIMIT_ENABLED|bool|Ограничивать iOS"
    "NFT_OTHER_LIMIT_ENABLED|bool|Ограничивать прочих"
    "NFT_IOS_DETECT|enum:fingerprint,ttl|Способ определения iOS"
    "NFT_OTHER_ACTION|enum:icmp-host-unreachable,reject,drop|Действие при превышении"
    "NFT_SERVER_IP|custom:_validate_nft_addr_list|Адреса назначения правил: IPv4, список через запятую или server (SERVER_IPS); пусто — все IP сервера"
    "NFT_REJECT_MODE|enum:reset,icmp|Вид отказа"
    "NFT_DEC2026_ACTION|enum:icmp-host-unreachable,drop,reject|Действие при превышении (Smart Limiter December 2026)"
    "NFT_DEC2026_BURST|range:1:5|Первичный всплеск SYN до cooldown (burst)"
    "NFT_DEC2026_BURST_WINDOW_MS|range:1000:60000|Окно cooldown после первичного burst (мс)"
    "NFT_DEC2026_WINDOW_MS|range:1000:60000|Окно cooldown в установившемся режиме (мс)"
    "NFT_DEC2026_IDLE_RESET_MID_MS|range:0:300000|Пауза тишины для мягкого сброса burst_mid (мс, 0 — выкл)"
    "NFT_DEC2026_BURST_MID|range:1:4|Размер всплеска после мягкого сброса (burst_mid)"
    "NFT_DEC2026_IDLE_RESET_MS|range:5000:600000|Пауза тишины для полного сброса состояния IP (мс)"
    "NFT_DEC2026_IOS_MODE|enum:bypass_mss,limit,bypass|Обработка iOS: bypass_mss (мимо + MSS), bypass (мимо), limit (лимитировать)"
    "NFT_DEC2026_IOS_MSS|range:64:1460|MSS для iOS в режиме bypass_mss (байт)"
    "NFT_DEC2026_IOS_DETECT|enum:fingerprint,ttl|Способ определения iOS (December 2026)"
    "IOS_KA_TIME|range:1:86400|tcp_keepalive_time (сек)"
    "IOS_KA_INTVL|range:1:3600|tcp_keepalive_intvl (сек)"
    "IOS_KA_PROBES|range:1:100|tcp_keepalive_probes"
    "IOS2_EXTERNAL_PORT|range:1:65535|Внешний порт iOS Fix v2"
    "IOS2_TARGET_PORT|custom:_validate_nft_optional_port|Целевой порт iOS Fix v2 (пусто = порт прокси)"
    "IOS2_MSS|range:1:65535|MSS для iOS Fix v2"
    "ZAPRET2_SPLIT_LEN|range:1:65535|Смещение разрыва ClientHello"
    "ZAPRET2_WIN_SYNACK|range:1:65535|Окно в SYN+ACK"
    "ZAPRET2_WIN_ACK|range:1:65535|Окно в ACK"
    "ZAPRET2_QNUM|range:0:65535|Номер первой очереди NFQUEUE"
    "ZAPRET2_INSTANCES|custom:_validate_zapret2_instances|Экземпляры nfqws2: auto (по ядрам) или 1..16"
    "ZAPRET2_QUEUE_LIMIT|range:0:100000|Пакетов соединения в очереди v1/v2 (0 — без потолка)"
    "ZAPRET2_V4_WIN|range:2:65535|Окно SYN+ACK v4 (HOLD_WIN), байт"
    "ZAPRET2_V4_ACK_WIN|range:1:65535|Целевое окно ACK v4 (ACK_WIN), байт (с учётом wscale)"
    "ZAPRET2_V4_SPLIT|range:0:1460|Фрагмент ServerHello v4 (SH_CHOP), байт (0 или 32..1460)"
    "ZAPRET2_V4_RELEASE|range:1:65535|Предел нарезки ServerHello v4 (SH_LIMIT), байт"
    "ZAPRET2_V4_TOTAL_MIN|range:0:200000|Минимальный объём PAWS v4, байт (0 или 2600..200000)"
    "ZAPRET2_V4_TOTAL_MAX|range:0:200000|Максимальный объём PAWS v4, байт (0 или 2600..200000)"
    "ZAPRET2_V4_IN_BYTES|range:0:1048576|Бюджет v4 клиент → сервер, байт (0 — без потолка)"
    "ZAPRET2_V4_OUT_BYTES|range:0:1048576|Бюджет v4 сервер → клиент, байт (0 — без потолка)"
    "ZAPRET2_V3_IN_BYTES|range:0:1048576|Бюджет v3 клиент → сервер, байт (0 — без потолка)"
    "ZAPRET2_V3_OUT_BYTES|range:0:1048576|Бюджет v3 сервер → клиент, байт (0 — без потолка)"
    "ZAPRET2_FWMARK|custom:_validate_nft_fwmark|fwmark для пропуска обработанных пакетов"
    "ZAPRET2_EXTRA_PORTS|custom:_validate_nft_ports|Дополнительные порты/диапазоны"
    "ZAPRET2_PORT|custom:_validate_nft_optional_port|Основной порт (пусто = порт прокси)"
    "ZAPRET2_FILTER_IP_ENABLED|bool|Сужать правила до адреса сервера"
    "ZAPRET2_FILTER_IP|custom:_validate_nft_addr_list|Адреса сервера для правил: IPv4, список через запятую или server (SERVER_IPS); пусто — без привязки"
    "ZAPRET2_EXCLUDE_IFACES|custom:_validate_nft_ifaces|Интерфейсы мимо очереди, через пробел (wg* tun*)"
    "ZAPRET2_HOOK|enum:auto,host,forward|Цепочка NFT: auto, host (pre/postrouting) или forward (цель в контейнере)"
    "ZAPRET2_UID|range:0:65535|UID, под который nfqws2 сбрасывает привилегии"
    "ZAPRET2_GID|range:0:65535|GID, под который nfqws2 сбрасывает привилегии"
    "ZAPRET2_DEBUG|bool|Подробный лог Zapret2"
)

# nftables принимает лимит в виде ЧИСЛО/ЕДИНИЦА.
_validate_nft_rate() {
    [[ "$1" =~ ^[0-9]+/(second|minute|hour|day)$ ]] && return 0
    echo "Формат: ЧИСЛО/second|minute|hour|day (например 15/second)"; return 1
}

_validate_nft_timeout() {
    [[ "$1" =~ ^[0-9]+(s|m|h)$ ]] && return 0
    echo "Формат: ЧИСЛО с суффиксом s/m/h (например 60s)"; return 1
}

# Пустое значение допустимо — оно означает «взять порт прокси».
_validate_nft_optional_port() {
    [ -z "$1" ] && return 0
    _validate_range "$1" 1 65535
}

_validate_zapret2_instances() {
    [ "$1" = "auto" ] && return 0
    [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 1 ] && [ "$1" -le 16 ] && return 0
    echo "auto или число 1..16"; return 1
}

_validate_nft_fwmark() {
    [[ "$1" =~ ^(0x[0-9a-fA-F]+|[0-9]+)$ ]] && return 0
    echo "Формат: десятичное число или 0x-шестнадцатеричное"; return 1
}

# Список портов и диапазонов через запятую: 443,8443,9000-9100
_validate_nft_ports() {
    [ -z "$1" ] && return 0
    local _p
    IFS=',' read -ra _arr <<< "$1"
    for _p in "${_arr[@]}"; do
        [[ "$_p" =~ ^[0-9]+(-[0-9]+)?$ ]] || {
            echo "Формат: порты и диапазоны через запятую (443,9000-9100)"; return 1; }
    done
    return 0
}

# Пусто — без привязки к IP. Домен не годится: в правило nft он не встанет.
_validate_nft_optional_ipv4() {
    [ -z "$1" ] && return 0
    zapret2_validate_ipv4 "$1" && return 0
    echo "Нужен IPv4-адрес, например 1.2.3.4 (домен подставить нельзя)"; return 1
}

# Имена интерфейсов через пробел, можно с «*»: wg0, tun*, awg*.
_validate_nft_ifaces() {
    [ -z "$1" ] && return 0
    [[ "$1" =~ ^[A-Za-z0-9_.*@:-]+([[:space:]]+[A-Za-z0-9_.*@:-]+)*$ ]] && return 0
    echo "Формат: имена интерфейсов через пробел, можно с '*' (например: wg* tun*)"; return 1
}

_nft_find_settable() {
    local _key="$1" _entry
    for _entry in "${_NFT_SETTABLE[@]}"; do
        [ "${_entry%%|*}" = "$_key" ] && { echo "$_entry"; return 0; }
    done
    return 1
}

# mtproxyl nft set <КЛЮЧ> <значение> — меняет только сохранённое значение.
# Правила ядра переприменяются отдельно (nft apply / nft smart).
nft_set_param() {
    local _key="$1" _val="$2" _entry
    if [ -z "$_key" ]; then
        log_error "Использование: mtproxyl nft set <ключ> <значение>"
        return 1
    fi
    if ! _entry=$(_nft_find_settable "$_key"); then
        log_error "Параметр '${_key}' недоступен для изменения"
        log_info "Список: mtproxyl nft settable"
        return 1
    fi
    local _rest="${_entry#*|}"
    local _validator="${_rest%%|*}"

    local _err
    if ! _err=$(_expert_validate "$_validator" "$_val" 2>&1); then
        log_error "Недопустимое значение для ${_key}: ${_err}"
        return 1
    fi

    if [[ "$_key" == NFT_DEC2026_* ]] && ! (
        printf -v "$_key" '%s' "$_val"
        nft_dec2026_validate
    ); then
        log_error "Несовместимые параметры Smart Limiter December 2026 (нужно IDLE_RESET_MS > IDLE_RESET_MID_MS и при BURST > 1: BURST_MID < BURST)"
        return 1
    fi
    if [[ "$_key" == ZAPRET2_V4_* ]] && ! (
        printf -v "$_key" '%s' "$_val"
        zapret2_validate_v4 "$ZAPRET2_V4_WIN" "$ZAPRET2_V4_ACK_WIN" "$ZAPRET2_V4_SPLIT" "$ZAPRET2_V4_RELEASE" \
            "$ZAPRET2_V4_IN_BYTES" "$ZAPRET2_V4_OUT_BYTES" "$ZAPRET2_V4_TOTAL_MIN" "$ZAPRET2_V4_TOTAL_MAX"
    ); then
        log_error "Несовместимые параметры v4; используйте mtproxyl nft zapret2-v4 set"
        return 1
    fi
    if [[ "$_key" == ZAPRET2_V4_* ]] && [ "$ZAPRET2_APPLIED" = true ]; then
        (
            printf -v "$_key" '%s' "$_val"
            zapret2_set_profile "$ZAPRET2_PROFILE" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN"
        )
        return $?
    fi
    printf -v "$_key" '%s' "$_val"
    save_nft_settings
    log_success "${_key} = ${_val}"
    # Цепочка меняет саму раскладку правил, а не число внутри них — оставить
    # её только в файле значило бы соврать про применённую настройку.
    if { [ "$_key" = "ZAPRET2_HOOK" ] || [ "$_key" = "ZAPRET2_INSTANCES" ] || [ "$_key" = "ZAPRET2_QUEUE_LIMIT" ] || [ "$_key" = "ZAPRET2_V3_IN_BYTES" ] || [ "$_key" = "ZAPRET2_V3_OUT_BYTES" ]; } && zapret2_is_running; then
        zapret2_update_config
        return 0
    fi
    log_info "Примените правила заново, чтобы значение вступило в силу"
}

# Список изменяемых параметров с текущими значениями (для UI панели).
nft_settable_json() {
    local _entry _key _validator _desc _first=1
    printf '['
    for _entry in "${_NFT_SETTABLE[@]}"; do
        _key="${_entry%%|*}"
        local _rest="${_entry#*|}"
        _validator="${_rest%%|*}"
        _desc="${_rest#*|}"
        [ $_first -eq 1 ] || printf ','
        _first=0
        printf '{"key":"%s","validator":"%s","description":"%s","value":"%s"}' \
            "$(json_escape "$_key")" "$(json_escape "$_validator")" \
            "$(json_escape "$_desc")" "$(json_escape "${!_key:-}")"
    done
    printf ']\n'
}

# Полное состояние NFT/iOS/Zapret2 одним документом.
nft_status_json() {
    local _syn_active="false" _zapret_active="false"
    local _ios="$ZAPRET2_IOS" _mss="$ZAPRET2_IOS_MSS"
    [ "$ZAPRET2_PROFILE" != v4 ] || { _ios="$ZAPRET2_V4_IOS"; _mss="$ZAPRET2_V4_IOS_MSS"; }
    [ "$ZAPRET2_PROFILE" != v5 ] || { _ios="$ZAPRET2_V5_IOS"; _mss="$ZAPRET2_V5_IOS_MSS"; }
    systemctl is-active "$NFT_SYSTEMD_UNIT" &>/dev/null && _syn_active="true"
    systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null && _zapret_active="true"

    printf '{"nft":{"enabled":%s,"mode":"%s","service_active":%s},' \
        "$([ "${NFT_ENABLED:-false}" = "true" ] && echo true || echo false)" \
        "$(json_escape "${NFT_MODE:-classic}")" "$_syn_active"
    printf '"ios_fix_v1":{"enabled":%s},"ios_fix_v2":{"enabled":%s},' \
        "$([ "${IOS_FIX_ENABLED:-false}" = "true" ] && echo true || echo false)" \
        "$([ "${IOS2_FIX_ENABLED:-false}" = "true" ] && echo true || echo false)"
    printf '"zapret2":{"applied":%s,"service_active":%s,"profile":"%s","v2_win":"%s","v2_len":"%s","v2_release_at":"%s","ios":"%s","ios_mss":"%s","ios_bypass_supported":true,"v2_ios":%s,"v2_ios_mss":"%s","v3_hold":"%s","v3_total":"%s","v3_chop":"%s","v3_other_fragment":"%s","v4_win":"%s","v4_ack_win":"%s","v4_split":"%s","v4_release":"%s","v4_total_min":"%s","v4_total_max":"%s","v4_in_bytes":"%s","v4_out_bytes":"%s","v5_burst":"%s","v5_burst_window":"%s","v5_window":"%s","v5_idle_reset_mid":"%s","v5_burst_mid":"%s","v5_idle_reset":"%s","v5_sh_chop":"%s","v5_sh_limit":"%s","v5_other_fragment":"%s","v5_in_bytes":"%s","v5_out_bytes":"%s"},' \
        "$([ "${ZAPRET2_APPLIED:-false}" = "true" ] && echo true || echo false)" \
        "$_zapret_active" "$(json_escape "$ZAPRET2_PROFILE")" \
        "$(json_escape "$ZAPRET2_V2_WIN")" "$(json_escape "$ZAPRET2_V2_LEN")" \
        "$(json_escape "$ZAPRET2_V2_RELEASE")" \
        "$(json_escape "$_ios")" "$(json_escape "$_mss")" \
        "$([ "$_ios" = split ] && echo true || echo false)" "$(json_escape "$_mss")" \
        "$(json_escape "$ZAPRET2_V3_HOLD")" "$(json_escape "$ZAPRET2_V3_TOTAL")" "$(json_escape "$ZAPRET2_V3_CHOP")" "$ZAPRET2_V3_OTHER_FRAGMENT" \
        "$(json_escape "$ZAPRET2_V4_WIN")" "$(json_escape "$ZAPRET2_V4_ACK_WIN")" "$(json_escape "$ZAPRET2_V4_SPLIT")" "$(json_escape "$ZAPRET2_V4_RELEASE")" "$(json_escape "$ZAPRET2_V4_TOTAL_MIN")" "$(json_escape "$ZAPRET2_V4_TOTAL_MAX")" "$(json_escape "$ZAPRET2_V4_IN_BYTES")" "$(json_escape "$ZAPRET2_V4_OUT_BYTES")" \
        "$(json_escape "$ZAPRET2_V5_BURST")" "$(json_escape "$ZAPRET2_V5_BURST_WINDOW")" "$(json_escape "$ZAPRET2_V5_WINDOW")" "$(json_escape "$ZAPRET2_V5_IDLE_RESET_MID")" "$(json_escape "$ZAPRET2_V5_BURST_MID")" "$(json_escape "$ZAPRET2_V5_IDLE_RESET")" "$(json_escape "$ZAPRET2_V5_SH_CHOP")" "$(json_escape "$ZAPRET2_V5_SH_LIMIT")" "$ZAPRET2_V5_OTHER_FRAGMENT" "$(json_escape "$ZAPRET2_V5_IN_BYTES")" "$(json_escape "$ZAPRET2_V5_OUT_BYTES")"
    printf '"meko_opt":{"applied":%s},' \
        "$([ "${MEKO_OPT_APPLIED:-false}" = "true" ] && echo true || echo false)"
    printf '"server_ips":%s,' "$(server_ips_show --json 2>/dev/null || echo null)"
    printf '"params":'
    nft_settable_json | tr -d '\n'
    printf '}\n'
}
