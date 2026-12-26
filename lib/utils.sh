#!/bin/bash
# MTProxyL — утилиты

log_info()    { echo -e "  ${BLUE}[i]${NC} $1"; }
log_success() { echo -e "  ${GREEN}[${SYM_CHECK}]${NC} $1"; }
log_warn()    { echo -e "  ${YELLOW}[${SYM_WARN}]${NC} $1" >&2; }
log_error()   { echo -e "  ${RED}[${SYM_CROSS}]${NC} $1" >&2; }

check_root() {
    if [ "$(id -u)" -ne 0 ]; then
        log_error "MTProxyL должен запускаться от root"
        exit 1
    fi
}

# Гвард для команд, бессмысленных/опасных в режиме reanimator
# (владение конфигом/движком, которого у reanimator-цели нет)
_require_manager_mode() {
    [ "${MTPROXYL_MODE:-manager}" = "manager" ] && return 0
    log_error "Команда недоступна в режиме reanimator (нет владения конфигом/движком цели)"
    return 1
}

# Гвард для операций, которые пишут в config.toml: в режиме супер эксперта
# конфиг ведёт пользователь, и любые правки менеджера всё равно были бы
# затёрты его файлом при следующем запуске.
_require_no_superexpert() {
    _superexpert_active 2>/dev/null || return 0
    log_error "Недоступно: включён режим супер эксперта — конфигом управляете вы"
    log_info "Правьте ${SUPEREXPERT_FILE} и перезапускайте прокси (или выключите режим)"
    return 1
}

detect_os() {
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        case "$ID" in
            ubuntu|debian|pop|linuxmint|kali|raspbian|devuan|neon|zorin|elementary)
                echo "debian"; return ;;
            centos|rhel|fedora|rocky|alma|almalinux|oracle|ol|amzn|cloudlinux|navylinux|circle)
                echo "rhel"; return ;;
            alpine) echo "alpine"; return ;;
        esac
        # ID неизвестен — опираемся на ID_LIKE, чтобы производные дистрибутивы
        # (AlmaLinux, Rocky, Mint и т.п.) не отваливались в "unknown".
        case " ${ID_LIKE:-} " in
            *" debian "*|*" ubuntu "*)              echo "debian"; return ;;
            *" rhel "*|*" fedora "*|*" centos "*)   echo "rhel";   return ;;
            *" alpine "*)                            echo "alpine"; return ;;
        esac
        echo "unknown"
    elif [ -f /etc/debian_version ]; then
        echo "debian"
    elif [ -f /etc/redhat-release ]; then
        echo "rhel"
    else
        echo "unknown"
    fi
}

# Экранирование строки для вставки в JSON-литерал.
# Нужно для машинного вывода (--json), который разбирает панель.
json_escape() {
    local _s="$1"
    _s="${_s//\\/\\\\}"
    _s="${_s//\"/\\\"}"
    _s="${_s//$'\t'/\\t}"
    _s="${_s//$'\r'/}"
    _s="${_s//$'\n'/\\n}"
    printf '%s' "$_s"
}

# Тот же результат, но в $_JSON_ESCAPE_OUT вместо stdout — для циклов, где
# "$(json_escape ...)" означает форк подшелла на каждый вызов.
_JSON_ESCAPE_OUT=""
json_escape_fast() {
    local _s="$1"
    _s="${_s//\\/\\\\}"
    _s="${_s//\"/\\\"}"
    _s="${_s//$'\t'/\\t}"
    _s="${_s//$'\r'/}"
    _s="${_s//$'\n'/\\n}"
    _JSON_ESCAPE_OUT="$_s"
}

# grep -c при нуле совпадений печатает 0 и выходит с кодом 1, поэтому
# «|| echo 0» дописывал второй ноль и получалось «0\n0».
count_lines() {
    local _n
    if [ $# -ge 2 ]; then
        _n=$(grep -c -- "$1" "$2" 2>/dev/null) || true
    else
        _n=$(grep -c -- "${1:-.}" 2>/dev/null) || true
    fi
    [[ "$_n" =~ ^[0-9]+$ ]] || _n=0
    echo "$_n"
}

format_bytes() {
    _fmt_bytes_v "$1"
    echo "$_FB_OUT"
}

# То же без форков, результат в _FB_OUT — для циклов по пользователям.
_fmt_bytes_v() {
    local _b="$1" _u _d _s _x
    [[ "$_b" =~ ^[0-9]+$ ]] || _b=0
    _b=$((10#$_b))
    if [ "$_b" -lt 1024 ]; then _FB_OUT="${_b} Б"; return; fi
    if [ "$_b" -lt 1048576 ]; then _u=1024; _d=10; _s="КБ"
    elif [ "$_b" -lt 1073741824 ]; then _u=1048576; _d=100; _s="МБ"
    else _u=1073741824; _d=100; _s="ГБ"; fi
    _x=$(( (_b * _d * 2 + _u) / (2 * _u) ))
    if [ "$_d" = 10 ]; then
        _FB_OUT="$(( _x / 10 )).$(( _x % 10 )) ${_s}"
    else
        printf -v _FB_OUT '%d.%02d %s' $(( _x / 100 )) $(( _x % 100 )) "$_s"
    fi
}

format_duration() {
    local secs=$1
    [[ "$secs" =~ ^-?[0-9]+$ ]] || secs=0
    [ "$secs" -lt 1 ] && { echo "0с"; return; }
    local days=$((secs / 86400))
    local hours=$(( (secs % 86400) / 3600 ))
    local mins=$(( (secs % 3600) / 60 ))
    if [ "$days" -gt 0 ]; then echo "${days}д ${hours}ч ${mins}м"
    elif [ "$hours" -gt 0 ]; then echo "${hours}ч ${mins}м"
    elif [ "$mins" -gt 0 ]; then echo "${mins}м"
    else echo "${secs}с"; fi
}

validate_port() {
    local port="$1"
    [[ "$port" =~ ^[0-9]+$ ]] && [ "$port" -ge 1 ] && [ "$port" -le 65535 ]
}

validate_domain() {
    local d="$1"
    [ -z "$d" ] && return 1
    [[ "$d" =~ ^[a-zA-Z0-9.-]+$ ]] && [[ "$d" =~ \. ]]
}

detect_tls_cert_len() {
    local domain="$1"
    [ -n "$domain" ] || return 1
    command -v openssl &>/dev/null || return 1

    local _pem=""
    if command -v timeout &>/dev/null; then
        _pem=$(timeout 8 openssl s_client -servername "$domain" -connect "${domain}:443" -showcerts </dev/null 2>/dev/null | \
            awk '/-----BEGIN CERTIFICATE-----/{p=1} p{print} /-----END CERTIFICATE-----/{exit}')
    else
        _pem=$(openssl s_client -servername "$domain" -connect "${domain}:443" -showcerts </dev/null 2>/dev/null | \
            awk '/-----BEGIN CERTIFICATE-----/{p=1} p{print} /-----END CERTIFICATE-----/{exit}')
    fi

    [ -n "$_pem" ] || return 1

    local _len
    _len=$(printf '%s\n' "$_pem" | openssl x509 -outform DER 2>/dev/null | wc -c | tr -d ' ')
    [[ "$_len" =~ ^[0-9]+$ ]] || return 1
    [ "$_len" -ge 512 ] && [ "$_len" -le 65535 ] || return 1

    echo "$_len"
}

# Смыть то, что осталось в буфере терминала. После ssh-copy-id с несколькими
# попытками пароля лишние Enter отвечали за пользователя на следующий вопрос,
# и он проскакивал незаметно.
drain_tty_input() {
    [ -t 0 ] || return 0
    local _junk
    while read -r -t 0.05 -n 256 _junk 2>/dev/null; do :; done
    return 0
}

# ── Swap на маленькой машине ──────────────────────────────────
# Сборка панели, docker и telemt на 1 ГБ без подкачки заканчиваются OOM:
# процесс убивает ядро, а установка выглядит зависшей.
SWAPFILE_PATH="/swapfile"
SWAPFILE_SIZE_MB=1024
# Порог в МиБ: у «гигабайтной» машины free показывает чуть меньше 1024.
LOW_RAM_THRESHOLD_MB=1024

total_ram_mb() {
    awk '/^MemTotal:/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 0
}

# Проверять «-s /proc/swaps» нельзя: у файлов procfs размер всегда нулевой,
# и подкачка выглядела выключенной, даже когда работала.
swap_active() {
    awk 'NR>1 {found=1} END {exit !found}' /proc/swaps 2>/dev/null
}

# Свободно на разделе, где будет лежать файл подкачки, в МиБ.
_swap_target_free_mb() {
    df -Pm "$(dirname "$SWAPFILE_PATH")" 2>/dev/null | awk 'NR==2 {print $4}'
}

create_swapfile() {
    local _mb="${1:-$SWAPFILE_SIZE_MB}"
    if [ -e "$SWAPFILE_PATH" ]; then
        log_warn "${SWAPFILE_PATH} уже существует — не трогаем"
        return 1
    fi
    local _free; _free=$(_swap_target_free_mb)
    # Запас: файл ровно по размеру свободного места оставит систему без диска.
    if [ -n "$_free" ] && [ "$_free" -lt $((_mb + 512)) ]; then
        log_error "На диске свободно ${_free} МБ — для файла подкачки ${_mb} МБ мало"
        return 1
    fi

    log_info "Создаём файл подкачки ${_mb} МБ в ${SWAPFILE_PATH}..."
    if ! fallocate -l "${_mb}M" "$SWAPFILE_PATH" 2>/dev/null; then
        # fallocate не работает на некоторых ФС — тогда медленно, но верно.
        dd if=/dev/zero of="$SWAPFILE_PATH" bs=1M count="$_mb" status=none 2>/dev/null || {
            log_error "Не удалось создать ${SWAPFILE_PATH}"
            rm -f "$SWAPFILE_PATH"
            return 1
        }
    fi
    chmod 600 "$SWAPFILE_PATH"
    if ! mkswap "$SWAPFILE_PATH" >/dev/null 2>&1 || ! swapon "$SWAPFILE_PATH" 2>/dev/null; then
        log_error "Подкачку включить не вышло — в контейнерах (OpenVZ, LXC) это запрещено"
        swapoff "$SWAPFILE_PATH" 2>/dev/null || true
        rm -f "$SWAPFILE_PATH"
        return 1
    fi
    grep -qF "$SWAPFILE_PATH" /etc/fstab 2>/dev/null || \
        echo "${SWAPFILE_PATH} none swap sw 0 0" >> /etc/fstab
    log_success "Подкачка включена: ${_mb} МБ, переживёт перезагрузку"
    return 0
}

# Предлагаем подкачку там, где памяти мало и её нет. Ответ по умолчанию — да:
# без неё установка на такой машине падает чаще, чем проходит.
offer_swap_if_low_ram() {
    local _ram; _ram=$(total_ram_mb)
    [ "${_ram:-0}" -gt 0 ] || return 0
    [ "$_ram" -le "$LOW_RAM_THRESHOLD_MB" ] || return 0
    if swap_active; then
        log_info "Памяти ${_ram} МБ, подкачка уже есть — хорошо"
        return 0
    fi

    echo ""
    log_warn "Памяти ${_ram} МБ и подкачки нет"
    echo -e "  ${DIM}Docker, движок и сборка панели на такой машине упираются в${NC}"
    echo -e "  ${DIM}нехватку памяти: ядро убивает процесс, а установка выглядит${NC}"
    echo -e "  ${DIM}зависшей. Файл подкачки ${SWAPFILE_SIZE_MB} МБ это лечит.${NC}"
    echo -en "  ${BOLD}Создать файл подкачки ${SWAPFILE_SIZE_MB} МБ? [Y/n]:${NC} "
    local _yn; _fix_read _yn ""
    [[ "$_yn" =~ ^[nN] ]] && { log_info "Пропускаем. Создать позже: mtproxyl swap on"; return 0; }
    create_swapfile "$SWAPFILE_SIZE_MB" || \
        log_warn "Продолжаем без подкачки — следите за памятью"
    return 0
}

swap_status() {
    local _ram; _ram=$(total_ram_mb)
    echo -e "  ${BOLD}Память:${NC}   ${_ram} МБ"
    if swap_active; then
        local _sw; _sw=$(awk 'NR>1 {s+=$3} END {printf "%d", s/1024}' /proc/swaps 2>/dev/null)
        echo -e "  ${BOLD}Подкачка:${NC} ${GREEN}есть${NC} ${DIM}(${_sw} МБ)${NC}"
        awk 'NR>1 {printf "    %s  %d МБ\n", $1, $3/1024}' /proc/swaps 2>/dev/null
    else
        echo -e "  ${BOLD}Подкачка:${NC} ${DIM}нет${NC}"
        [ "${_ram:-0}" -le "$LOW_RAM_THRESHOLD_MB" ] && \
            log_warn "Памяти мало — на такой машине установка может упереться в OOM"
    fi
}

swap_off_and_remove() {
    check_root
    swap_active || { log_info "Подкачка не включена"; return 0; }
    [ -f "$SWAPFILE_PATH" ] || { log_error "Файл ${SWAPFILE_PATH} не наш — выключайте сами"; return 1; }
    swapoff "$SWAPFILE_PATH" 2>/dev/null || { log_error "Выключить подкачку не вышло"; return 1; }
    sed -i "\|^${SWAPFILE_PATH} |d" /etc/fstab 2>/dev/null || true
    rm -f "$SWAPFILE_PATH"
    log_success "Подкачка выключена, файл удалён"
}

handle_swap_command() {
    case "${1:-status}" in
        status|"") swap_status ;;
        on|add)
            check_root
            swap_active && { log_info "Подкачка уже включена"; swap_status; return 0; }
            create_swapfile "${2:-$SWAPFILE_SIZE_MB}" ;;
        off|remove) swap_off_and_remove ;;
        *)
            echo -e "  ${BOLD}Файл подкачки:${NC}"
            echo -e "    ${GREEN}swap status${NC}     Память и подкачка сейчас"
            echo -e "    ${GREEN}swap on${NC} [МБ]    Создать и включить (по умолчанию ${SWAPFILE_SIZE_MB} МБ)"
            echo -e "    ${GREEN}swap off${NC}        Выключить и удалить ${SWAPFILE_PATH}"
            ;;
    esac
}

# Длина leaf-сертификата из готового файла. При Selfmask сертификат уже лежит
# на диске, а спрашивать его у домена по сети бесполезно: на 443 этого адреса
# отвечает сам прокси, а не наш nginx, и замер всегда проваливался.
tls_cert_len_from_file() {
    local _file="$1"
    [ -f "$_file" ] || return 1
    command -v openssl &>/dev/null || return 1
    local _len
    _len=$(awk '/-----BEGIN CERTIFICATE-----/{p=1} p{print} /-----END CERTIFICATE-----/{exit}' "$_file" \
        | openssl x509 -outform DER 2>/dev/null | wc -c | tr -d ' ')
    [[ "$_len" =~ ^[0-9]+$ ]] || return 1
    [ "$_len" -ge 512 ] && [ "$_len" -le 65535 ] || return 1
    echo "$_len"
}

# Второй аргумент — путь к своему сертификату: если он есть, берём длину из
# него, а сеть не трогаем вовсе.
auto_set_fake_cert_len() {
    local domain="$1" _file="${2:-}"
    [ -n "$domain" ] || return 1
    local _old="${FAKE_CERT_LEN:-2048}"
    local _new=""
    if [ -n "$_file" ]; then
        _new=$(tls_cert_len_from_file "$_file" 2>/dev/null) || _new=""
    fi
    [ -n "$_new" ] || _new=$(detect_tls_cert_len "$domain" 2>/dev/null) || return 1
    [ -n "$_new" ] || return 1
    if [ "$_new" != "$_old" ]; then
        FAKE_CERT_LEN="$_new"
        log_info "Auto-detected TLS cert length for '${domain}': ${FAKE_CERT_LEN} bytes (was ${_old})"
    else
        log_info "TLS cert length for '${domain}': ${FAKE_CERT_LEN} bytes"
    fi
    return 0
}

parse_human_bytes() {
    local input="${1:-0}"
    input="${input^^}"
    local num unit
    if [[ "$input" =~ ^([0-9]+(\.[0-9]+)?)[[:space:]]*(B|K|KB|M|MB|G|GB|T|TB)?$ ]]; then
        num="${BASH_REMATCH[1]}"
        unit="${BASH_REMATCH[3]:-B}"
    elif [[ "$input" =~ ^[0-9]+$ ]]; then
        echo "$input"; return 0
    else
        echo "0"; return 1
    fi
    case "$unit" in
        B)        awk -v n="$num" 'BEGIN {printf "%d", n}' ;;
        K|KB)     awk -v n="$num" 'BEGIN {printf "%d", n * 1024}' ;;
        M|MB)     awk -v n="$num" 'BEGIN {printf "%d", n * 1048576}' ;;
        G|GB)     awk -v n="$num" 'BEGIN {printf "%d", n * 1073741824}' ;;
        T|TB)     awk -v n="$num" 'BEGIN {printf "%d", n * 1099511627776}' ;;
        *)        echo "0"; return 1 ;;
    esac
}

# Адрес сервера для ссылок и правил. IPv4 в приоритете: tg://-ссылка с голым
# IPv6 не открывается, а по цепочке через `||` сервис, ответивший пустотой с
# кодом 0, обрывал перебор — и адрес оставался пустым или приходил IPv6.
_is_public_ipv4() {
    local _a="${1:-}"
    validate_ip_literal "$_a" 2>/dev/null || return 1
    case "$_a" in
        127.*|0.*|10.*|192.168.*|169.254.*|100.6[4-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*|172.1[6-9].*|172.2[0-9].*|172.3[01].*)
            return 1 ;;
    esac
    return 0
}

get_public_ip() {
    if [ -n "${CUSTOM_IP}" ]; then
        echo "${CUSTOM_IP}"; return 0
    fi
    if [ -n "${PROXY_BIND_IP:-}" ]; then
        echo "$PROXY_BIND_IP"; return 0
    fi
    local _ip="" _dev="" _a=""
    # Сначала проверяем прямой публичный IPv4 на интерфейсе (1 мс вместо внешнего curl и мимо VPN/WARP).
    if command -v ip >/dev/null 2>&1; then
        read -r _dev _ip < <(ip -4 route get 1.1.1.1 2>/dev/null | awk '{
            d=""; s="";
            for (i=1; i<=NF; i++) {
                if ($i=="dev" && i<NF) d=$(i+1);
                if ($i=="src" && i<NF) s=$(i+1);
            }
            if (s!="") print d, s;
            exit
        }') || true
        case "$_dev" in
            lo|docker*|br-*|veth*|wg*|awg*|warp*|tun*|tap*|virbr*|cni*|flannel*) _ip="" ;;
        esac
        _is_public_ipv4 "$_ip" && { echo "$_ip"; return 0; }
        while IFS= read -r _a; do
            _is_public_ipv4 "$_a" && { echo "$_a"; return 0; }
        done < <(ip -4 -o addr show scope global 2>/dev/null             | awk '$2 !~ /^(lo|docker|br-|veth|wg|awg|warp|tun|tap|virbr|cni|flannel)/ {split($4,a,"/"); print a[1]}')
    fi
    # Сервер за NAT (нет публичного IPv4 на NIC) — спрашиваем внешние сервисы.
    local _svc
    for _svc in https://api.ipify.org https://ifconfig.me https://icanhazip.com; do
        _ip=$(curl -4 -s --connect-timeout 2 --max-time 3 "$_svc" 2>/dev/null | tr -d '[:space:]')
        validate_ip_literal "$_ip" && { echo "$_ip"; return 0; }
    done
    # IPv4 нет вовсе — отдаём IPv6: ссылка неудобна, но адрес верный.
    for _svc in https://api64.ipify.org https://ifconfig.me; do
        _ip=$(curl -s --connect-timeout 2 --max-time 3 "$_svc" 2>/dev/null | tr -d '[:space:]')
        [ -n "$_ip" ] && { echo "$_ip"; return 0; }
    done
    echo ""
}

# ── Несколько публичных IP ────────────────────────────────────
# SERVER_IPS — адреса, на которых работает прокси: пусто — один, как раньше;
# all — все публичные IPv4 с интерфейсов; иначе список через запятую.
# SERVER_IPS сужает правила и сверку A-записи; PROXY_BIND_IP задаёт listener
# и имеет приоритет над этим списком.

# Публичные IPv4 на интерфейсах сервера, мимо туннелей и мостов: адрес
# VPN или docker-сети прокси не обслуживает.
# Тот же отбор встраивается в скрипты правил (server_ips_sh) — держим одну копию.
_SERVER_IPS_AWK='$2 ~ /^(docker|br-|veth|virbr|wg|awg|tun|tap|warp|tailscale|zt|lxc|cni|flannel|cali|kube)/ { next }
{ split($4, a, "/"); ip = a[1]; if (split(ip, o, ".") != 4) next
  if (o[1] == 0 || o[1] == 10 || o[1] == 127 || o[1] >= 224) next
  if ((o[1] == 169 && o[2] == 254) || (o[1] == 192 && o[2] == 168)) next
  if ((o[1] == 172 && o[2] >= 16 && o[2] <= 31) || (o[1] == 100 && o[2] >= 64 && o[2] <= 127)) next
  if (!seen[ip]++) print ip }'

server_detect_public_ips() {
    ip -4 -o addr show scope global 2>/dev/null | awk "$_SERVER_IPS_AWK"
}

# Кусок sh для скриптов правил: при SERVER_IPS=all адреса определяются при
# каждом запуске (после перезагрузки их могло стать больше); не нашлось —
# берётся список на момент записи скрипта.
server_ips_sh() {
    local _var="$1" _fb
    _fb=$(server_ips | nft_addr_set)
    printf '%s=$(ip -4 -o addr show scope global 2>/dev/null | awk '"'"'%s'"'"' | paste -sd, - | sed "s/,/, /g")\n' "$_var" "$_SERVER_IPS_AWK"
    printf 'case "$%s" in *,*) %s="{ $%s }" ;; "") %s='"'"'%s'"'"' ;; esac\n' "$_var" "$_var" "$_var" "$_var" "$_fb"
}

# Правила берут адреса при запуске: «server» при SERVER_IPS=all.
server_ips_dynamic() { [ -z "${PROXY_BIND_IP:-}" ] && [ "${1:-}" = "server" ] && [ "${SERVER_IPS:-}" = "all" ]; }

# Выбранные адреса, по одному в строке; пусто — список не задан.
server_ips() {
    [ -n "${PROXY_BIND_IP:-}" ] && { printf '%s\n' "$PROXY_BIND_IP"; return 0; }
    case "${SERVER_IPS:-}" in
        "") return 0 ;;
        all) server_detect_public_ips ;;
        *) tr ',' '\n' <<< "$SERVER_IPS" | sed '/^$/d' ;;
    esac
}

_validate_server_ips() {
    [ -z "$1" ] || [ "$1" = "all" ] && return 0
    local _ip _seen=","
    if [[ "$1" =~ ^[0-9.]+(,[0-9.]+)*$ ]]; then
        for _ip in ${1//,/ }; do
            validate_ip_literal "$_ip" || break
            case "$_seen" in *",$_ip,"*) break ;; esac
            _seen+="$_ip,"
        done
        [ "$_seen" = ",${1}," ] && return 0
    fi
    echo "all, список IPv4 через запятую без повторов (1.2.3.4,1.2.3.5) или пусто"; return 1
}

# Список адресов для правила nft: «a» или «{ a, b }».
nft_addr_set() {
    local _l; _l=$(sed '/^$/d' | paste -sd, - | sed 's/,/, /g')
    [ -n "$_l" ] || return 1
    case "$_l" in *,*) printf '{ %s }' "$_l" ;; *) printf '%s' "$_l" ;; esac
}

# Адреса правила по настройке: server — SERVER_IPS; список или старая
# запись «{ a, b }» — как есть. Пусто — правило без привязки к адресу.
nft_addr_spec() {
    local _v="${1:-}"
    _v="${_v//[\{\} ]/}"
    case "$_v" in
        "") return 1 ;;
        server) server_ips | nft_addr_set ;;
        *) tr ',' '\n' <<< "$_v" | nft_addr_set ;;
    esac
}

_validate_nft_addr_list() {
    local _v="${1//[\{\} ]/}"
    [ -z "$_v" ] || [ "$_v" = "server" ] && return 0
    _validate_server_ips "$_v" >/dev/null && [ "$_v" != "all" ] && return 0
    echo "server (адреса из SERVER_IPS), IPv4 или список через запятую, либо пусто — все адреса"; return 1
}

# ── Публичные host/port для tg://-ссылок ───────────────────────
# [general.links] public_host/public_port — что идёт в ссылку, отдельно от
# того, где движок слушает. Источник зависит от режима.
proxy_link_host() {
    local _host=""
    if _superexpert_active 2>/dev/null; then
        _host=$(_toml_get_string_in_section "general.links" "public_host" "$SUPEREXPERT_FILE" 2>/dev/null)
    else
        _host=$(get_expert_override_value "general.links" "public_host" 2>/dev/null)
    fi
    [ -n "$_host" ] || _host=$(get_public_ip)
    echo "$_host"
}

# Хост для [general.links] public_host. В shared WEB движок видит loopback,
# поэтому при пустой настройке определяем публичный адрес сами.
proxy_public_host() {
    local _v="${CUSTOM_IP:-}"
    [ -n "$_v" ] || _v="${PROXY_BIND_IP:-}"
    if [ -z "$_v" ] && web_is_enabled 2>/dev/null && ! web_layout_is_split 2>/dev/null; then
        _v=$(get_public_ip)
    fi
    [ -n "$_v" ] || return 1
    case "$_v" in *:*) return 1 ;; esac   # IPv6
    printf '%s' "$_v"
}

proxy_link_port() {
    local _port=""
    if _superexpert_active 2>/dev/null; then
        _port=$(_toml_get_string_in_section "general.links" "public_port" "$SUPEREXPERT_FILE" 2>/dev/null)
        [ -n "$_port" ] || _port=$(_toml_get_string_in_section "server" "port" "$SUPEREXPERT_FILE" 2>/dev/null)
    else
        _port=$(get_expert_override_value "general.links" "public_port" 2>/dev/null)
    fi
    [ -n "$_port" ] || _port="${PROXY_PORT}"
    echo "$_port"
}

generate_secret() {
    openssl rand -hex 16 2>/dev/null || {
        head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' | head -c 32
    }
}

domain_to_hex() {
    printf '%s' "$1" | od -An -tx1 | tr -d ' \n'
}

build_faketls_secret() {
    local raw_secret="$1" domain="${2:-$PROXY_DOMAIN}"
    if [ "${MASKING_ENABLED:-true}" = "false" ]; then
        echo "dd${raw_secret}"
    else
        local domain_hex
        domain_hex=$(domain_to_hex "$domain")
        echo "ee${raw_secret}${domain_hex}"
    fi
}

# Какие виды ссылок движок принимает прямо сейчас — по одному имени в строке,
# в том же порядке, в каком telemt печатает их в журнале при запуске.
# У менеджера правду знает settings.conf: конфиг движка мы из него и
# генерируем. В режиме супер эксперта и у чужой цели конфиг ведём не мы,
# поэтому режимы читаем прямо из [general.modes]; ключа там нет — берём
# умолчание telemt (classic и secure выключены, tls включён).
engine_link_modes() {
    local _cfg="${1:-}"
    # У mtdd только FakeTLS: dd и classic он не принимает.
    declare -F engine_is_mtdd >/dev/null && engine_is_mtdd && { echo "tls"; return 0; }
    if [ -z "$_cfg" ] \
        && [ "${MTPROXYL_MODE:-manager}" = "manager" ] \
        && ! _superexpert_active 2>/dev/null; then
        [ "${MASKING_ENABLED:-true}" = "false" ] && echo "secure"
        echo "tls"
        return 0
    fi
    [ -n "$_cfg" ] || _cfg=$(_engine_config_path 2>/dev/null)
    local _c="" _s="" _t=""
    if [ -n "$_cfg" ] && [ -f "$_cfg" ]; then
        _c=$(_toml_get_string_in_section "general.modes" "classic" "$_cfg" 2>/dev/null)
        _s=$(_toml_get_string_in_section "general.modes" "secure"  "$_cfg" 2>/dev/null)
        _t=$(_toml_get_string_in_section "general.modes" "tls"     "$_cfg" 2>/dev/null)
    fi
    [ "$_c" = "true" ] && echo "classic"
    [ "$_s" = "true" ] && echo "secure"
    [ "$_t" != "false" ] && echo "tls"
    return 0
}

# Строки "вид|секрет" на один сырой секрет — по строке на каждый включённый
# вид ссылки. Пока маскировка была единственным переключателем, хватало
# одного секрета; с выключенной маскировкой движок принимает и dd, и ee, и
# показывать только один из них значило бы прятать половину рабочих ссылок.
# Дополнительные FakeTLS-домены из [censorship] tls_domains конфига движка.
# Движок принимает ee-ссылку с любым из них и печатает по ссылке на каждый.
engine_tls_extra_domains() {
    local _cfg="${1:-}"
    [ -n "$_cfg" ] || _cfg=$(_engine_config_path 2>/dev/null)
    [ -n "$_cfg" ] && [ -f "$_cfg" ] || return 0
    awk '
        /^[[:space:]]*\[/ {
            h = $0; gsub(/[[:space:]]/, "", h); sub(/#.*/, "", h)
            insec = (h == "[censorship]"); inarr = 0; next
        }
        insec && !inarr && /^[[:space:]]*tls_domains[[:space:]]*=/ {
            buf = $0; sub(/^[^=]*=/, "", buf); sub(/#.*/, "", buf)
            if (buf ~ /\]/) { print buf } else { inarr = 1 }
            next
        }
        inarr { line = $0; sub(/#.*/, "", line); buf = buf " " line; if (line ~ /\]/) { inarr = 0; print buf } }
    ' "$_cfg" | grep -oE "\"[^\"]+\"|'[^']+'" | tr -d "\"'"
}

# Строки «вид|секрет|домен». Домен пишется у ee-ссылок, только если доменов
# несколько: тогда по нему их и различают.
build_link_secrets() {
    local _raw="$1" _domain="${2:-$PROXY_DOMAIN}" _cfg="${3:-}"
    local _mode _has_dd="" _d _seen
    local -a _domains=()
    while read -r _mode; do
        case "$_mode" in
            classic) printf 'classic|%s\n' "$_raw" ;;
            secure)  _has_dd=1; printf 'secure|dd%s\n' "$_raw" ;;
            tls)
                # ee без домена — не ссылка, а обрубок. Отдаём вместо неё dd:
                # так вело себя и старое построение ссылок.
                if [ -z "$_domain" ]; then
                    [ -n "$_has_dd" ] || printf 'secure|dd%s\n' "$_raw"
                    continue
                fi
                _domains=("$_domain"); _seen=" ${_domain,,} "
                while IFS= read -r _d; do
                    [ -n "$_d" ] || continue
                    case "$_seen" in *" ${_d,,} "*) continue ;; esac
                    _seen+="${_d,,} "; _domains+=("$_d")
                done < <(engine_tls_extra_domains "$_cfg")
                for _d in "${_domains[@]}"; do
                    if [ "${#_domains[@]}" -gt 1 ]; then
                        printf 'tls|ee%s%s|%s\n' "$_raw" "$(domain_to_hex "$_d")" "$_d"
                    else
                        printf 'tls|ee%s%s\n' "$_raw" "$(domain_to_hex "$_d")"
                    fi
                done ;;
        esac
    done < <(engine_link_modes "$_cfg")
}

# Как называть вид ссылки в меню. Второй аргумент — домен ee-ссылки.
link_kind_title() {
    case "$1" in
        classic) echo "classic" ;;
        secure)  echo "dd · secure" ;;
        tls)     echo "ee · TLS${2:+ · $2}" ;;
        *)       echo "$1" ;;
    esac
}

_iso_to_epoch() {
    local ts="$1"
    [ -z "$ts" ] && { echo "0"; return; }
    local ts_clean="${ts%%.*}"
    # Дробную часть отрезаем вместе с суффиксом Z — возвращаем его обратно,
    # но только если он действительно потерялся: иначе получалось "...ZZ",
    # и date отказывался разбирать штамп без дробной части.
    [[ "$ts" == *Z ]] && [[ "$ts_clean" != *Z ]] && ts_clean="${ts_clean}Z"
    local epoch
    epoch=$(date -d "${ts_clean}" +%s 2>/dev/null) && [ "$epoch" -gt 0 ] 2>/dev/null && { echo "$epoch"; return; }
    local ts_bb="${ts_clean%Z}"
    epoch=$(date -D '%Y-%m-%dT%H:%M:%S' -d "${ts_bb}" +%s 2>/dev/null) && [ "$epoch" -gt 0 ] 2>/dev/null && { echo "$epoch"; return; }
    echo "0"
}

# Ожидание apt lock
_wait_apt() {
    local _waited=0
    while fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1; do
        [ $_waited -eq 0 ] && log_info "apt занят, ждём..."
        sleep 3; _waited=$((_waited + 3))
        [ $_waited -ge 60 ] && break
    done
}

# TUI helpers
_strlen() {
    local clean="$1"
    local esc=$'\033'
    clean="${clean//$'\\033'/$esc}"
    while [[ "$clean" == *"${esc}["* ]]; do
        local before="${clean%%${esc}\[*}"
        local rest="${clean#*${esc}\[}"
        local after="${rest#*m}"
        [ "$rest" = "$after" ] && break
        clean="${before}${after}"
    done
    echo "${#clean}"
}

# Дополнение по числу символов, а не байтов: printf %-Ns считает байты, и
# колонки с кириллицей разъезжаются.
_pad() {
    local _s="$1" _w="${2:-0}" _plain _len
    _plain="${_s//[$'\x80'-$'\xbf']/}"
    _len=${#_plain}
    if [ "$_len" -ge "$_w" ]; then
        printf '%s' "$_s"
    else
        printf '%s%*s' "$_s" $(( _w - _len )) ''
    fi
}

# То же без подшелла — результат в _PAD_OUT.
_pad_v() {
    local _plain="${1//[$'\x80'-$'\xbf']/}" _w="${2:-0}"
    if [ "${#_plain}" -ge "$_w" ]; then
        _PAD_OUT="$1"
    else
        printf -v _PAD_OUT '%s%*s' "$1" $(( _w - ${#_plain} )) ''
    fi
}

# Обрезка строки до N символов с многоточием (для колонок таблиц)
_ellipsis() {
    local _s="$1" _w="${2:-0}" _plain
    _plain="${_s//[$'\x80'-$'\xbf']/}"
    [ "${#_plain}" -le "$_w" ] && { printf '%s' "$_s"; return; }
    printf '%s…' "${_s:0:$(( _w - 1 ))}"
}

_repeat() {
    local char="$1" count="$2" str
    printf -v str '%*s' "$count" ''
    printf '%s' "${str// /$char}"
}

draw_line() {
    local width="${1:-$TERM_WIDTH}" char="${2:-$BOX_H}" color="${3:-$DIM}"
    echo -e "${color}$(_repeat "$char" "$width")${NC}"
}

draw_header() {
    local title="$1"
    echo ""
    echo -e "  ${BRIGHT_CYAN}${SYM_ARROW} ${BOLD}${title}${NC}"
    echo -e "  ${DIM}$(_repeat '─' $((${#title} + 2)))${NC}"
}

tui_section() {
    local title="$1" width="${2:-49}" pad
    pad=$(( width - ${#title} - 4 ))
    [ "$pad" -lt 3 ] && pad=3
    echo -e "  ${DIM}── ${title} $(_repeat '─' "$pad")${NC}"
}

# Добавить видимый пункт меню в массив действий (индекс 0 = back) и напечатать его по порядку.
tui_menu_item() {
    local -n _tui_arr="$1"
    local _act="$2" _color="$3" _label="$4"
    _tui_arr+=("$_act")
    local _idx=$((${#_tui_arr[@]} - 1))
    local _tag="[${_idx}]"
    if [ -n "$_color" ]; then
        printf '  %b%-4s%b %b
' "$_color" "$_tag" "$NC" "$_label"
    else
        printf '  %-4s %b
' "$_tag" "$_label"
    fi
}

# Обновить ширину терминала перед перерисовкой экрана или таблицы.
refresh_term_width() {
    local _c=""
    if [ -t 1 ] || [ -t 0 ]; then
        _c=$(tput cols 2>/dev/null || true)
    fi
    [[ "$_c" =~ ^[0-9]+$ ]] || _c="${COLUMNS:-80}"
    [[ "$_c" =~ ^[0-9]+$ ]] || _c=80
    [ "$_c" -lt 40 ] && _c=80
    TERM_COLS="$_c"
    TERM_WIDTH="$_c"
    [ "$TERM_WIDTH" -gt 80 ] && TERM_WIDTH=80
    return 0
}

# Одноразовое уведомление над приглашением ввода (не пропадает из-за clear_screen).
_TUI_NOTICE=""
tui_set_notice() { _TUI_NOTICE="${1:-}"; }
tui_show_notice() {
    [ -n "${_TUI_NOTICE:-}" ] || return 0
    echo -e "  ${YELLOW}${SYM_WARN} ${_TUI_NOTICE}${NC}"
    _TUI_NOTICE=""
}

# Вернуть имя действия по введённому номеру (0, q или пусто → back).
tui_menu_action() {
    local -n _tui_arr="$1"
    local _choice="${2:-}"
    if [ -z "$_choice" ] || [ "$_choice" = "0" ] || [ "$_choice" = "q" ] || [ "$_choice" = "Q" ]; then
        echo "back"
        return 0
    fi
    [[ "$_choice" =~ ^[1-9][0-9]*$ ]] || return 1
    [ "$_choice" -lt "${#_tui_arr[@]}" ] || return 1
    echo "${_tui_arr[$_choice]}"
}

draw_status() {
    local status="$1" label="${2:-}"
    case "$status" in
        running|up|true|enabled|active)
            echo -e "${BRIGHT_GREEN}${SYM_OK}${NC} ${GREEN}${label:-РАБОТАЕТ}${NC}" ;;
        stopped|down|false|disabled|inactive)
            echo -e "${BRIGHT_RED}${SYM_OK}${NC} ${RED}${label:-ОСТАНОВЛЕН}${NC}" ;;
        *)
            echo -e "${DIM}${SYM_OK}${NC} ${DIM}${label:-НЕИЗВЕСТНО}${NC}" ;;
    esac
}

press_any_key() {
    # Клавишу нажимать некому — при установке аргументами и из панели просто
    # идём дальше, иначе процесс встаёт до таймаута.
    if [ "${MTPROXYL_NONINTERACTIVE:-false}" = "true" ] || [ "${MTPROXYL_ASSUME_YES:-}" = "1" ] || [ ! -t 0 ]; then
        return 0
    fi
    echo ""
    echo -en "  ${DIM}Нажмите любую клавишу...${NC}"
    read -rsn1
    read -rn 256 -t 0.05 _ 2>/dev/null || true
    echo ""
}

# Чтение строки после приглашения из отдельного echo: на пустом вводе
# readline завершает строку одним \r, и следующий вывод затирает приглашение.
# Ответ на вопрос мастера. При установке аргументами читать некому — берём
# заранее заданный ответ и печатаем его, чтобы лог выглядел как диалог.
_fix_read() {
    local _var="$1" _preset="${2-}"
    if [ "${MTPROXYL_NONINTERACTIVE:-false}" = "true" ] && [ -n "$_preset" ]; then
        printf -v "$_var" '%s' "$_preset"
        echo "$_preset"
        return 0
    fi
    read_line "$_var"
}

# То же для меню с номерами: заготовленный ответ важнее значения по умолчанию.
_fix_read_choice() {
    local _prompt="$1" _default="${2:-}" _preset="${3-}"
    if [ "${MTPROXYL_NONINTERACTIVE:-false}" = "true" ] && [ -n "$_preset" ]; then
        echo "$_preset"
        return 0
    fi
    read_choice "$_prompt" "$_default"
}

# Цветовые последовательности закрываем \001..\002: иначе readline считает их
# видимыми символами, промахивается с шириной приглашения и при забое затирает
# его вместе с введённым символом.
_rl_prompt() {
    printf '%b' "$1" | awk 'BEGIN { ORS = "" } { gsub(/\033\[[0-9;]*m/, sprintf("%c&%c", 1, 2)); print }'
}

# Приглашение вторым аргументом отдаётся readline — тогда оно переживает
# забой и перерисовку строки. Без него приглашение печатает вызывающий код.
read_line() {
    local __var="$1" __prompt="${2-}" __ans=""
    # Неинтерактивный режим (панель, скрипты): подтверждения не спрашиваем.
    # Отдаём слово, которого ждут все подтверждающие ветки: 'yes' проходит
    # и строгие проверки [ "$_c" != "yes" ], и мягкие [[ =~ ^[yY] ]].
    if [ "${MTPROXYL_ASSUME_YES:-}" = "1" ]; then
        [ -n "$__prompt" ] && printf '%b' "$__prompt"
        printf -v "$__var" '%s' "yes"
        [ -n "$__prompt" ] && echo "yes"
        return 0
    fi
    # Установка аргументами: отвечать некому, а ждать ввода — значит зависнуть.
    # Пустой ответ равен нажатому Enter, то есть значению по умолчанию.
    if [ "${MTPROXYL_NONINTERACTIVE:-false}" = "true" ]; then
        [ -n "$__prompt" ] && printf '%b' "$__prompt"
        printf -v "$__var" '%s' ""
        echo "<по умолчанию>"
        return 0
    fi
    if [ -n "$__prompt" ]; then
        IFS= read -erp "$(_rl_prompt "$__prompt")" __ans || true
    else
        IFS= read -er __ans || true
        [ -z "$__ans" ] && [ -t 0 ] && echo ""
    fi
    printf -v "$__var" '%s' "$__ans"
}

read_choice() {
    local prompt="${1:-выбор}"
    local default="${2:-}"
    # В неинтерактивном режиме берём значение по умолчанию — оно везде
    # выставлено на рекомендуемый вариант.
    if [ "${MTPROXYL_ASSUME_YES:-}" = "1" ] || [ "${MTPROXYL_NONINTERACTIVE:-false}" = "true" ]; then
        echo "$default"
        return 0
    fi
    fix_tty_input
    # Сброс «набранного вперёд» имеет смысл только на терминале: из пайпа
    # это съело бы реальный ввод.
    [ -t 0 ] && { read -rn 256 -t 0.05 _ 2>/dev/null || true; }
    echo "" >&2
    local _p="  Введите ${prompt,,}"
    [ -n "$default" ] && _p+=" [${default}]"
    _p+=": "
    local choice
    read -erp "$_p" choice
    [ -z "$choice" ] && choice="$default"
    echo "$choice"
}

clear_screen() {
    refresh_term_width 2>/dev/null || true
    clear 2>/dev/null || printf '\033[2J\033[H'
    echo -e "${BRIGHT_CYAN}${BOLD}  MTProxyL${NC} ${DIM}v${VERSION}${NC} ${DIM}by LiafanX${NC}"
    echo -e "  ${DIM}$(_repeat '─' 30)${NC}"
}

fix_tty_input() {
    [ -t 0 ] || return 0
    # Запоминаем символ забоя: терминалы шлют либо ^? (0x7f), либо ^H (0x08),
    # а stty sane сбрасывает настройку пользователя.
    local _erase=""
    _erase=$(stty -a 2>/dev/null | sed -n 's/.*erase = \([^;]*\);.*/\1/p' | tr -d '[:space:]')
    stty sane 2>/dev/null || true
    stty iutf8 2>/dev/null || true
    case "$_erase" in
        '^H'|'^?') stty erase "$_erase" 2>/dev/null || true ;;
    esac
}

# ── Один изменяющий запуск за раз ─────────────────────────────
# Панель, бот, API и консоль правят одни и те же файлы по схеме «прочитать —
# изменить — записать»; без очереди одна правка затирала бы другую. Замок —
# каталог: его не унаследуют фоновые процессы, как унаследовали бы fd flock.
MTPROXYL_LOCK_DIR="${MTPROXYL_LOCK_DIR:-/run/mtproxyl.lock}"
_MTPROXYL_LOCK_OWNED=""

# none — только чтение; tick — таймер, при занятости пропускает; wait — ждёт.
cli_lock_kind() {
    local _c="${1:-}" _s="${2:-}" _a
    case "$_c" in
        ""|menu|help|--help|-h|version|update-check|status|info|health|doctor|builder|search|metrics|logs|connections|stats|egress|pq-check|report)
            echo none; return ;;
    esac
    case "$_c $_s" in
        "awg check"*) echo wait; return ;;
        "backup verify"|"web json"|"web settable"|"selfmask settable"|"certs menu") echo none; return ;;
    esac
    for _a in "$@"; do
        case "$_a" in --json|--tsv|--help) echo none; return ;; esac
    done
    case "$_c $_s" in
        "awg watch"|"dc watch"|"warp watch"|"donor reresolve"|"availability check"|"block hits-sample"|"ip-history flush")
            echo tick; return ;;
        "update --list"|"update list"|"update --check"|"traffic "|"secret "|"port "|"ip "|"ips "|"domain "|"secret api-view"*|"secret limits"*|"target-api snapshot")
            echo none; return ;;
    esac
    case "$_s" in
        status|list|show|link|links|qr|history|hits|details|export|cat|scan|key|logs|limits-show|help|--help|-h)
            echo none; return ;;
    esac
    echo wait
}

cli_lock() {
    local _wait="${1:-300}" _what="${2:-}" _pid _n=0 _age
    [ -n "${MTPROXYL_LOCK_HELD:-}" ] && return 0
    [ "$(id -u)" -eq 0 ] || return 0
    while ! mkdir "$MTPROXYL_LOCK_DIR" 2>/dev/null; do
        _pid=$(cat "${MTPROXYL_LOCK_DIR}/pid" 2>/dev/null)
        if [ -n "$_pid" ]; then
            kill -0 "$_pid" 2>/dev/null || { rm -rf "$MTPROXYL_LOCK_DIR"; continue; }
        else
            # Хозяин упал между mkdir и записью pid.
            _age=$(( $(date +%s) - $(stat -c %Y "$MTPROXYL_LOCK_DIR" 2>/dev/null || date +%s) ))
            [ "$_age" -gt 10 ] && { rm -rf "$MTPROXYL_LOCK_DIR"; continue; }
        fi
        if [ "$_n" -ge $((_wait * 2)) ]; then
            log_error "Занято другой операцией: mtproxyl $(cat "${MTPROXYL_LOCK_DIR}/cmd" 2>/dev/null) (PID ${_pid:-?})" >&2
            log_info "Повторите позже" >&2
            return 1
        fi
        [ "$_n" -eq 4 ] && log_info "Ждём завершения: mtproxyl $(cat "${MTPROXYL_LOCK_DIR}/cmd" 2>/dev/null)..." >&2
        sleep 0.5; _n=$((_n + 1))
    done
    echo "$$" > "${MTPROXYL_LOCK_DIR}/pid"
    # Аргументы могут содержать ключ пользователя или токен бота.
    _what=${_what%% *}
    printf '%s\n' "${_what:0:120}" > "${MTPROXYL_LOCK_DIR}/cmd"
    _MTPROXYL_LOCK_OWNED=1
    # Вложенные вызовы mtproxyl.sh из этой операции замок не ждут.
    export MTPROXYL_LOCK_HELD=$$
}

cli_unlock() {
    [ -n "$_MTPROXYL_LOCK_OWNED" ] || return 0
    [ "${BASHPID:-$$}" = "$$" ] || return 0
    [ "$(cat "${MTPROXYL_LOCK_DIR}/pid" 2>/dev/null)" = "$$" ] && rm -rf "$MTPROXYL_LOCK_DIR"
    _MTPROXYL_LOCK_OWNED=""
    unset MTPROXYL_LOCK_HELD
}

# ── Проверка обновлений ───────────────────────────────────────
_UPDATE_AVAILABLE=""

# Получить небольшой файл из GitHub Raw.
# Основной URL сохраняем прежним; refs/heads используется только как fallback.
_github_raw_fetch() {
    local _path="$1"
    local _timeout="${2:-15}"

    curl -fsS --max-time "$_timeout" \
        "${GITHUB_RAW}/${_path}" 2>/dev/null && return 0

    curl -fsS --max-time "$_timeout" \
        "${GITHUB_RAW_REFS}/${_path}" 2>/dev/null
}

# Скачать файл из GitHub Raw в указанный путь.
# Сначала исчерпываются retry обычного URL, только затем пробуем refs/heads.
_github_raw_download() {
    local _path="$1"
    local _dest="$2"
    local _timeout="${3:-30}"

    if curl -fsS --retry 3 --retry-delay 2 --max-time "$_timeout" \
        "${GITHUB_RAW}/${_path}" -o "$_dest" 2>/dev/null; then
        return 0
    fi

    : > "$_dest"
    log_warn "Основной GitHub Raw недоступен для ${_path}, пробуем refs/heads..."

    curl -fsS --retry 3 --retry-delay 2 --max-time "$_timeout" \
        "${GITHUB_RAW_REFS}/${_path}" -o "$_dest" 2>/dev/null
}

check_for_update() {
    local _remote_ver="" _cache="${INSTALL_DIR:-/opt/mtproxyl}/relay_stats/.update_check_${GITHUB_BRANCH:-main}"
    local _now="${EPOCHSECONDS:-$(date +%s)}" _ts=0 _cached=""
    local _need_refresh=1
    if [ -r "$_cache" ]; then
        IFS='|' read -r _ts _cached < "$_cache" 2>/dev/null || true
        [ -n "$_cached" ] && _remote_ver="$_cached"
        if [[ "$_ts" =~ ^[0-9]+$ ]] && [ $(( _now - _ts )) -lt 900 ]; then
            _need_refresh=0
        fi
    fi
    # Сетевой запрос к GitHub уводим в фон, чтобы запуск главного меню не подвисал на 3-4 с.
    if [ "$_need_refresh" -eq 1 ] && [ -d "$(dirname "$_cache")" ]; then
        (
            _v=$(_github_raw_fetch "version" 2 | tr -d '[:space:]')
            if [ -n "$_v" ]; then
                printf '%s|%s\n' "$_now" "$_v" > "${_cache}.tmp.$$" 2>/dev/null \
                    && mv -f "${_cache}.tmp.$$" "$_cache" 2>/dev/null || rm -f "${_cache}.tmp.$$" 2>/dev/null
            fi
        ) </dev/null >/dev/null 2>&1 &
    fi
    [ -z "$_remote_ver" ] && return 0
    # Только строго новее: на dev-сборке локальная версия обгоняет ветку, и
    # «доступно обновление 1.4.9 → 1.4.8» звалось бы откатом назад.
    if _version_gt "$_remote_ver" "$VERSION"; then
        _UPDATE_AVAILABLE="$_remote_ver"
    else
        _UPDATE_AVAILABLE=""
    fi
}

# 0, если $1 строго новее $2.
_version_gt() {
    [ -n "$1" ] || return 1
    [ "$1" = "$2" ] && return 1
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V 2>/dev/null | tail -1)" = "$1" ]
}

# Машинная проверка обновления для панели. Root не нужен: только запрос к
# github. Сетевой сбой — не ошибка команды, о нём говорит поле error.
update_check_json() {
    local _latest _err="" _avail="false"
    _latest=$(_github_raw_fetch "version" 8 | tr -d '[:space:]')
    if [ -z "$_latest" ]; then
        _err="не удалось получить номер версии с github.com"
    elif ! [[ "$_latest" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
        _err="github.com вернул не номер версии"
        _latest=""
    elif _version_gt "$_latest" "$VERSION"; then
        _avail="true"
    fi

    local _url=""
    [ -n "$_latest" ] && _url="https://github.com/${GITHUB_REPO}/releases/tag/v${_latest}"

    printf '{"current":"%s","latest":"%s","update_available":%s,"branch":"%s","release_url":"%s","error":"%s"}\n' \
        "$VERSION" "$_latest" "$_avail" "${GITHUB_BRANCH}" "$_url" "$_err"
}

# ── CLI-обработчики для быстрых команд ────────────────────────
handle_port_command() {
    local new_port="${1:-}"
    if [ -z "$new_port" ]; then
        echo -e "  ${BOLD}Порт:${NC} ${PROXY_PORT}"
        return 0
    fi
    _require_manager_mode || return 1
    _require_no_superexpert || return 1
    check_root
    if validate_port "$new_port"; then
        local _port_before="${PROXY_PORT}"
        if [ "$new_port" != "$_port_before" ] && ! is_port_available "$new_port" "${PROXY_BIND_IP:-}"; then
            log_error "Порт $new_port занят или недоступен. Настройки не изменены."
            return 1
        fi
        PROXY_PORT="$new_port"
        save_settings || return 1
        if is_proxy_running; then _change_restart "$new_port" || return 1; fi
        log_success "Порт: ${PROXY_PORT}"
        # Правила гео-блокировки прибиты к порту: после смены они остались
        # бы висеть на старом и не защищали новый.
        if [ -n "${BLOCKLIST_COUNTRIES:-}" ] && [ "$_port_before" != "$PROXY_PORT" ]; then
            log_info "Перенос правил гео-блокировки на порты $(geoblock_ports_label)..."
            geoblock_remove_all >/dev/null 2>&1 || true
            geoblock_reapply_all >/dev/null 2>&1 || true
            geoblock_rules_active && log_success "Гео-блокировка переприменена" \
                || log_warn "Гео-блокировку переприменить не удалось: mtproxyl geoblock reapply"
        fi
        # Zapret2 и SYN-лимитер тоже прибиты к порту: без переприменения они
        # защищали бы старый, а новый оставался бы открытым.
        if [ "$_port_before" != "$PROXY_PORT" ]; then
            # NFT_ENABLED и ZAPRET2_APPLIED живут в nft-rules.conf, а не в settings.conf.
            load_nft_settings 2>/dev/null || true
            if zapret2_in_effect 2>/dev/null; then
                log_info "Перенос правил zapret2 на порт ${PROXY_PORT}..."
                # Стартовый скрипт службы держит порт у себя и перетирает
                # правила при перезапуске — переписываем и его.
                zapret2_write_conf >/dev/null 2>&1 || true
                zapret2_write_service >/dev/null 2>&1 || true
                systemctl daemon-reload >/dev/null 2>&1 || true
                if systemctl restart "${ZAPRET2_SERVICE:-mtproxyl-zapret2.service}" >/dev/null 2>&1 \
                   && zapret2_apply_nft >/dev/null 2>&1; then
                    log_success "Zapret2 переприменён"
                else
                    log_warn "Zapret2 переприменить не удалось: mtproxyl zapret2 apply"
                fi
            fi
            if [ "${NFT_ENABLED:-false}" = "true" ]; then
                log_info "Перенос правил SYN-лимитера на порт ${PROXY_PORT}..."
                apply_nft_rules >/dev/null 2>&1 \
                    && log_success "SYN-лимитер переприменён" \
                    || log_warn "SYN-лимитер переприменить не удалось: mtproxyl nft apply"
            fi
        fi
    else
        log_error "Некорректный порт: ${new_port} (допустимо 1..65535)"
        return 1
    fi
}

handle_ip_command() {
    local new_ip="${1:-}"
    if [ -z "$new_ip" ]; then
        local current="${CUSTOM_IP:-$(get_public_ip 2>/dev/null)}"
        echo -e "  ${BOLD}IP:${NC} ${current}$([ -z "$CUSTOM_IP" ] && echo " ${DIM}(авто)${NC}")"
        return 0
    fi
    check_root
    case "$new_ip" in
        auto|clear|reset)
            CUSTOM_IP=""
            save_settings
            log_success "IP: авто ($(get_public_ip 2>/dev/null || echo '?'))"
            ;;
        *)
            CUSTOM_IP="$new_ip"
            save_settings
            log_success "IP: ${CUSTOM_IP}"
            ;;
    esac

    # Ссылки движок собирает из [general.links] public_host своего конфига:
    # без перегенерации смена IP меняла только то, что печатает CLI.
    if [ "${MTPROXYL_MODE:-manager}" = "manager" ] && ! _superexpert_active 2>/dev/null; then
        reload_proxy_config >/dev/null 2>&1 || true
    elif [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        log_info "В реаниматоре ссылки собирает цель — задайте у неё [general.links] public_host"
    fi
}

handle_domain_command() {
    local new_domain="${1:-}"
    if [ "${SELFMASK_ENABLED:-false}" = "true" ] && [ -n "$new_domain" ]; then
        log_warn "Selfmask активен. Домен управляется через 'mtproxyl selfmask setup'"
        return 1
    fi
    if [ -z "$new_domain" ]; then
        echo -e "  ${BOLD}Домен:${NC} ${PROXY_DOMAIN}"
        return 0
    fi
    _require_manager_mode || return 1
    _require_no_superexpert || return 1
    check_root
    if validate_domain "$new_domain"; then
        local _old_domain="$PROXY_DOMAIN"
        PROXY_DOMAIN="$new_domain"
        auto_set_fake_cert_len "$PROXY_DOMAIN" 2>/dev/null || \
            log_warn "Не удалось определить TLS cert length для '${PROXY_DOMAIN}', оставляем ${FAKE_CERT_LEN:-2048}"
        save_settings || return 1
        log_success "Домен: ${PROXY_DOMAIN}"
        # Предложить обновить mask backend
        if [ "$MASKING_ENABLED" = "true" ] && [ "$PROXY_DOMAIN" != "$_old_domain" ]; then
            local _cur_mask="${MASKING_HOST:-$_old_domain}"
            if [ "$_cur_mask" = "$_old_domain" ] || [ -z "$MASKING_HOST" ]; then
                local _mask_yn; read_line _mask_yn "  ${BOLD}Обновить mask backend на ${PROXY_DOMAIN}? [Y/n]:${NC} "
                if [[ ! "$_mask_yn" =~ ^[nN] ]]; then
                    MASKING_HOST="$PROXY_DOMAIN"
                    save_settings || return 1
                    log_success "Mask backend: ${MASKING_HOST}:${MASKING_PORT:-443}"
                fi
            fi
        fi
        if is_proxy_running; then
            _change_restart || return 1
        fi
    else
        log_error "Некорректный домен: ${new_domain}"
        return 1
    fi
}

handle_mask_backend() {
    local input="${1:-}"
    if [ "${SELFMASK_ENABLED:-false}" = "true" ] && [ -n "$input" ]; then
        log_warn "Selfmask активен. Локальный mask backend управляется через selfmask"
        return 1
    fi
    if [ -z "$input" ]; then
        echo -e "  ${BOLD}Mask backend:${NC} ${MASKING_HOST:-${PROXY_DOMAIN}}:${MASKING_PORT:-443}"
        return 0
    fi
    _require_manager_mode || return 1
    _require_no_superexpert || return 1
    check_root
    # Парсим host:port или только host
    local new_host new_port
    if [[ "$input" =~ ^(.+):([0-9]+)$ ]]; then
        new_host="${BASH_REMATCH[1]}"
        new_port="${BASH_REMATCH[2]}"
    else
        new_host="$input"
        new_port=""
    fi
    [ -n "$new_host" ] && MASKING_HOST="$new_host"
    if [ -n "$new_port" ]; then
        if validate_port "$new_port"; then
            MASKING_PORT="$new_port"
        else
            log_error "Некорректный порт: ${new_port}"
            return 1
        fi
    fi
    auto_set_fake_cert_len "${MASKING_HOST:-${PROXY_DOMAIN}}" 2>/dev/null || \
        log_warn "Не удалось определить TLS cert length для '${MASKING_HOST:-${PROXY_DOMAIN}}'"
    save_settings || return 1
    log_success "Mask backend: ${MASKING_HOST:-${PROXY_DOMAIN}}:${MASKING_PORT:-443}"
    if is_proxy_running; then
        _change_restart || return 1
    fi
}

handle_sni_policy() {
    local new_policy="${1:-}"
    if [ -z "$new_policy" ]; then
        echo -e "  ${BOLD}SNI-политика:${NC} ${UNKNOWN_SNI_ACTION}"
        return 0
    fi
    mtdd_mgr_active && { mtdd_unsupported "SNI-политика: чужой SNI mtdd отдаёт маскировке"; return 1; }
    check_root
    case "$new_policy" in
        mask|drop|accept|reject_handshake)
            UNKNOWN_SNI_ACTION="$new_policy"
            save_settings
            reload_proxy_config 2>/dev/null || true
            log_success "SNI-политика: ${UNKNOWN_SNI_ACTION}"
            ;;
        *)
            log_error "Допустимые значения: mask, drop, accept, reject_handshake"
            return 1
            ;;
    esac
}

validate_ip_literal() {
    local ip="$1"
    [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    local IFS='.'
    local -a octets=($ip)
    local o
    for o in "${octets[@]}"; do
        [ "$o" -ge 0 ] && [ "$o" -le 255 ] 2>/dev/null || return 1
    done
    return 0
}

show_cli_help() {
    echo ""
    echo -e "  ${BRIGHT_CYAN}${BOLD}MTProxyL${NC} ${DIM}v${VERSION}${NC} — Менеджер Telegram MTProto прокси"
    echo ""
    echo -e "  ${BOLD}Использование:${NC} mtproxyl <команда> [параметры]"
    echo ""
    echo -e "  ${BOLD}Прокси:${NC}         start | stop | restart | status [--json]"
    echo -e "  ${BOLD}Секреты:${NC}        secret add|remove|list|rotate|enable|disable|limits|setlimits|setrate|adtag|note|link|qr|clone|rename|export|import"
    echo -e "  ${BOLD}Настройки:${NC}      port | ip | ips | ipv6 | domain | mask-backend | config | settings list|set"
    echo -e "  ${BOLD}Движок:${NC}         engine status|list|update|rollback|rebuild|backend|kind | tune list|set|clear"
    echo -e "  ${BOLD}Сеть mtdd:${NC}      engine net-opt on|off|status ${DIM}(sysctl, fq и NAPI, по умолчанию выключено)${NC}"
    echo -e "  ${BOLD}Скорость:${NC}       shaping status|set|off|exempt"
    echo -e "  ${BOLD}Эксперт:${NC}        expert list|set|clear|edit"
    echo -e "  ${BOLD}Супер эксперт:${NC}  superexpert status|on|off|edit|show|write"
    echo -e "  ${BOLD}NFT:${NC}            nft apply|remove|service|drop|preset|smart|zapret2|zapret2-stop|zapret2-rm|zapret2-wscale"
    echo -e "  ${BOLD}Selfmask:${NC}       selfmask status|setup|apply|set|settable|verify|disable|menu"
    echo -e "  ${BOLD}Сертификаты:${NC}    certs status [--json]|check|renew [--force]|apply|repair-renew|menu"
    echo -e "  ${BOLD}Веб-панель:${NC}     panel status|install|restart|password|uninstall"
    echo -e "  ${BOLD}Телеграм-бот:${NC}   tgbot status|install|setup|start|stop|restart|logs|uninstall"
    echo -e "  ${BOLD}PQ проверка:${NC}    pq-check [домен[:порт]]"
    echo -e "  ${BOLD}Безопасность:${NC}   geoblock add|remove|mode|list | geoip status|install|remove | upstream list|add|remove | sni-policy"
    echo -e "  ${BOLD}Блокировка IP:${NC}  block status|on|add|del|list|import|export|hits|action"
    echo -e "  ${BOLD}WEB Proxy:${NC}      web status|enable|disable|mode|set|links|sync | front set"
    echo -e "  ${BOLD}Мониторинг:${NC}     traffic | connections | stats [reset] | metrics [live] | metrics engine [live] | logs | health | info"
    echo -e "  ${BOLD}Дата-центры:${NC}    dc status|threshold|autorestart"
    echo -e "  ${BOLD}Изменения:${NC}      changes [--json | confirm ID | undo ID]"
    echo -e "  ${BOLD}Поиск параметров:${NC} search <слово или ключ>"
    echo -e "  ${BOLD}Конструктор:${NC} builder [--help] — команда новой установки без запуска"
    echo -e "  ${BOLD}MTProxyL Doctor:${NC} doctor [--json] — проверка сервера без изменения настроек"
    echo -e "  ${BOLD}Для issue:${NC}      report [файл|--stdout] — сводка без IP и ключей"
    echo -e "  ${BOLD}История IP:${NC}     ip-history status|flush|on|off"
    echo -e "  ${BOLD}Доступность:${NC}    availability status|check|details|target|on|off|interval|token"
    echo -e "  ${BOLD}Telegram/WARP:${NC}  warp status|on socks|on iface|off|scan|location|endpoint|proto|mtu"
    echo -e "  ${BOLD}Донор (AWG):${NC}    donor status|setup <IP|домен>|manual <IP|домен>|host <IP|домен>|finish <ключ>|check|on|off|remove"
    echo -e "  ${BOLD}Свой AWG:${NC}       awg status|scan|import <файл>|list|on <имя|файл> [--replace]|order|timers|off|check|remove <имя>"
    echo -e "  ${BOLD}Выход:${NC}          egress [--json] — через что идёт трафик к Telegram"
    echo -e "  ${BOLD}Бэкапы:${NC}         backup [--encrypt] | backup verify [имя] | restore [--only users|upstreams|availability] <файл>"
    echo -e "  ${BOLD}API управления:${NC} api status|on|off|key|set"
    echo -e "  ${BOLD}Переезд:${NC}        migrate <[user@]хост[:порт]> [--dry-run] ${DIM}(только менеджер)${NC}"
    echo -e "  ${BOLD}Подкачка:${NC}       swap status|on [МБ]|off"
    echo -e "  ${BOLD}Reanimator:${NC}     mode [manager|reanimator] | detect | edit-config | target-config show|write\n                  install-telemt | uninstall-telemt\n                  install-mtdd [--channel main|dev] | uninstall-mtdd | media status|set|off\n  ${BOLD}VLESS:${NC}          vless on|off|status [--json] | link add|list|use|remove | sub set|refresh|off\n                  vless test [--json] | update | rollback | recover | config edit|reset\n  ${BOLD}mtdd:${NC}           media status|set|off | suspects [мин]|on|off|ban|block|unblock | metrics engine [live] | metrics ips [--json]\n                  adtag show|set <hex>|reset | events [--limit N] [--json]\n                  secret devices|setdevices <метка> | secret adtag <метка> <hex|remove>\n                  secret domain <метка> [домен|remove] | secret canary <метка> [on|off]"
    echo -e "  ${BOLD}Система:${NC}        install [аргументы] | menu | update-check | uninstall | version | help"
    echo -e "  ${BOLD}Обновление:${NC}     update [--version X.Y.Z | --rollback] [--yes] [--no-restart] | update --list"
    echo -e "  ${DIM}Установка без вопросов: mtproxyl install --help${NC}"
    echo ""
}

# ── Проверка доступности порта ────────────────────────────────
# Локальный IPv4 для публичных listener'ов. Пусто — все адреса.
_validate_proxy_bind_ip() {
    [ -z "$1" ] && return 0
    if ! validate_ip_literal "$1" || [[ "$1" = *:* ]] || [ "$1" = 0.0.0.0 ]; then
        echo "Локальный IPv4 либо пусто для всех адресов"; return 1
    fi
    [ "${2:-}" = preview ] && return 0
    local _addr
    _addr=$(ip -4 -o addr show 2>/dev/null | awk '{sub(/\/.*/, "", $4); print $4}')
    grep -Fxq "$1" <<< "$_addr" && return 0
    echo "IPv4 $1 не назначен интерфейсу сервера"; return 1
}

proxy_ipv6_addresses() {
    ip -6 -o addr show scope global 2>/dev/null | awk '!/ tentative | dadfailed / {split($4,a,"/");print a[1]}'
}

proxy_ipv6_label() {
    case "${1:-${PROXY_IPV6:-auto}}" in
        true)  echo "включена" ;;
        false) echo "выключена" ;;
        *)     echo "авто" ;;
    esac
}

proxy_ipv6_check() {
    [ "$1" = true ] || return 0
    if ! grep -q '[[:xdigit:]]' /proc/net/if_inet6 2>/dev/null; then
        log_error "IPv6 отключён в системе"; return 1
    fi
    if [ "$2" = mtdd ] && [ "${4:-public}" != front ]; then
        if [ -n "$3" ] || [ "$(cat /proc/sys/net/ipv6/bindv6only 2>/dev/null)" != 0 ]; then
            log_error "Для IPv4 и IPv6 на mtdd нужны все IPv4 и net.ipv6.bindv6only=0"; return 1
        fi
    fi
}

proxy_listen_endpoint() {
    printf '%s%s%s' "${PROXY_BIND_IP:-}" "${PROXY_BIND_IP:+:}" "$1"
}

# Конфликтующие сокеты: выбранный IPv4, wildcard и dual stack.
proxy_port_listeners() {
    local _port="$1" _ip="${2:-}" _out
    _out=$(ss -lntp "sport = :${_port}" 2>/dev/null) || return 0
    awk -v ip="$_ip" 'NR > 1 {a=$4; sub(/:[^:]*$/, "", a); gsub(/[\[\]]/, "", a);
        if (ip == "" || a == ip || a == "*" || a == "0.0.0.0" || a == "::" || a == "::ffff:" ip) print}' <<< "$_out"
}

is_port_available() {
    local port="$1" _ip="${2:-}"
    if [ -n "$_ip" ]; then
        python3 -I - "$_ip" "$port" <<'PY'
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
try:
    s.bind((sys.argv[1], int(sys.argv[2])))
except OSError:
    sys.exit(1)
finally:
    s.close()
PY
        return $?
    fi
    if command -v ss &>/dev/null; then
        ! ss -tln 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${port}$"
    elif command -v netstat &>/dev/null; then
        ! netstat -tln 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${port}$"
    else
        return 0
    fi
}

# Кто именно слушает порт — чтобы пользователь понимал, с чем конфликт
# (на сервере рядом может стоять свой telemt-бинарник, nginx, панель).
show_port_listener() {
    local _port="$1" _out=""
    if command -v ss &>/dev/null; then
        _out=$(ss -ltnp 2>/dev/null | awk -v p=":${_port}\$" '$4 ~ p {print}')
    elif command -v netstat &>/dev/null; then
        _out=$(netstat -ltnp 2>/dev/null | awk -v p=":${_port}\$" '$4 ~ p {print}')
    fi
    if [ -n "$_out" ]; then
        echo -e "  ${DIM}Порт занимает:${NC}"
        echo "$_out" | sed 's/^/    /'
    fi
    if command -v docker &>/dev/null; then
        local _dc
        _dc=$(docker ps --format '{{.Names}} {{.Ports}}' 2>/dev/null | grep -E "(^|[^0-9])${_port}->" || true)
        [ -n "$_dc" ] && { echo -e "  ${DIM}Docker-контейнеры на этом порту:${NC}"; echo "$_dc" | sed 's/^/    /'; }
    fi
}

find_free_metrics_port() {
    local start="${1:-9090}"
    local end="${2:-9199}"
    local p
    for ((p=start; p<=end; p++)); do
        if is_port_available "$p"; then
            echo "$p"
            return 0
        fi
    done
    return 1
}
