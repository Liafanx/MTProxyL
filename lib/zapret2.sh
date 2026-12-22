#!/bin/bash
# MTProxyL — Zapret2 MTProto fix (профили v1–v6, v3.1): CLI, конфиги, NFT и службы
[ -n "${_LIB_ZAPRET2_LOADED:-}" ] && return 0
_LIB_ZAPRET2_LOADED=1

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

# На nftables 1.0.2 без counter проверка проходит, а рабочее правило не разбирается.
zapret2_ipv6_enabled() {
    [ "${PROXY_IPV6:-auto}" = true ] && grep -q '[[:xdigit:]]' /proc/net/if_inet6 2>/dev/null
}

_ZAPRET2_JHASH_QUEUE_OK=""
_ZAPRET2_JHASH_QUEUE_V6=""
zapret2_jhash_queue_supported() {
    local _v6=""; zapret2_ipv6_enabled && _v6=1
    [ -n "$_ZAPRET2_JHASH_QUEUE_OK" ] && [ "$_ZAPRET2_JHASH_QUEUE_V6" = "$_v6" ] && { [ "$_ZAPRET2_JHASH_QUEUE_OK" = 1 ]; return; }
    local _probe='add table ip _z2_jhash_probe
add chain ip _z2_jhash_probe prerouting { type filter hook prerouting priority mangle; policy accept; }
add rule ip _z2_jhash_probe prerouting tcp dport 443 counter queue flags bypass to jhash ip saddr mod 2 seed 0x5a7e1234 map { 0 : 200, 1 : 201 }'
    if [ -n "$_v6" ]; then
        _probe+=$'\nadd table ip6 _z2_jhash_probe
add chain ip6 _z2_jhash_probe prerouting { type filter hook prerouting priority mangle; policy accept; }
add rule ip6 _z2_jhash_probe prerouting tcp dport 443 counter queue flags bypass to jhash ip6 saddr mod 2 seed 0x5a7e1234 map { 0 : 200, 1 : 201 }'
    fi
    _ZAPRET2_JHASH_QUEUE_V6="$_v6"
    if unshare -n nft -f - <<< "$_probe" >/dev/null 2>&1; then
        _ZAPRET2_JHASH_QUEUE_OK=1
        return 0
    fi
    # Fallback для сред без unshare (например, LXC): синтаксис nft -c + ядро >= 5.10.
    if nft -c -f - <<< "$_probe" >/dev/null 2>&1; then
        local _kver _maj _min
        _kver=$(uname -r 2>/dev/null || echo "0.0")
        _maj="${_kver%%.*}"; _min="${_kver#*.}"; _min="${_min%%[^0-9]*}"
        if [[ "$_maj" =~ ^[0-9]+$ ]] && [[ "$_min" =~ ^[0-9]+$ ]] &&
           { [ "$_maj" -gt 5 ] || { [ "$_maj" -eq 5 ] && [ "$_min" -ge 10 ]; }; }; then
            _ZAPRET2_JHASH_QUEUE_OK=1
            return 0
        fi
    fi
    _ZAPRET2_JHASH_QUEUE_OK=0
    return 1
}

# Число экземпляров nfqws2 из ZAPRET2_INSTANCES.
zapret2_instance_count() {
    local _n="${ZAPRET2_INSTANCES:-auto}"
    if [[ "$_n" =~ ^[0-9]+$ ]] && [ "$_n" -ge 1 ]; then
        [ "$_n" -le 16 ] || _n=16
    else
        _n=$(nproc 2>/dev/null || echo 1)
        [[ "$_n" =~ ^[0-9]+$ ]] && [ "$_n" -ge 1 ] || _n=1
        [ "$_n" -le 8 ] || _n=8
    fi
    if [ "$ZAPRET2_PROFILE" = v3 ] || [ "$ZAPRET2_PROFILE" = v3.1 ] || [ "$ZAPRET2_PROFILE" = v4 ] || [ "$ZAPRET2_PROFILE" = v5 ] || [ "$ZAPRET2_PROFILE" = v6 ]; then
        if [ "$_n" -gt 1 ] && ! zapret2_jhash_queue_supported; then
            echo 1; return 0
        fi
    fi
    echo "$_n"
}

# Правило потолка пакетов перед очередью; пусто — потолок выключен.
zapret2_limit_match() {
    [ "$ZAPRET2_PROFILE" != v3 ] && [ "$ZAPRET2_PROFILE" != v3.1 ] && [ "$ZAPRET2_PROFILE" != v4 ] && [ "$ZAPRET2_PROFILE" != v5 ] && [ "$ZAPRET2_PROFILE" != v6 ] || return 0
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

zapret2_v31_chop() {
    local chop="${ZAPRET2_V31_CHOP:-0}"
    if [ "${ZAPRET2_V31_IOS:-normal}" = split ] && [ "$chop" = 0 ]; then
        chop="${ZAPRET2_V31_IOS_MSS:-92}"
    fi
    printf '%s' "$chop"
}

zapret2_v31_bytes_match() {
    local _direction="$1" _limit _def _pkts
    case "$_direction" in
        original) _def="$ZAPRET2_DEFAULT_V31_IN_BYTES"; _limit="${ZAPRET2_V31_IN_BYTES:-$_def}" ;;
        reply)    _def="$ZAPRET2_DEFAULT_V31_OUT_BYTES"; _limit="${ZAPRET2_V31_OUT_BYTES:-$_def}" ;;
        *) return 1 ;;
    esac
    zapret2_validate_v3_bytes "$_limit" || _limit="$_def"
    _limit=$((10#$_limit))
    [ "$_limit" -gt 0 ] || return 0
    _pkts="${ZAPRET2_DEFAULT_V31_MAX_PKTS:-16}"
    # Явные бюджеты сохраняем. В iOS split размер берётся из MSS.
    if [ "$_limit" = "$_def" ] && [ "$(zapret2_v31_chop)" = 0 ]; then
        case "$_direction" in
            original) _limit=2560; _pkts=8 ;;
            reply)    _limit=512; _pkts=4 ;;
        esac
    fi
    printf 'ct %s bytes 0-%s ct %s packets 1-%s' "$_direction" "$_limit" "$_direction" "$_pkts"
}

# Одиночная очередь или IP-sticky jhash с общим seed для всех потоков одного клиента.
_zapret2_jhash_queue_expr() {
    local _direction="$1" _queue="$2" _fam="${3:-ip}"
    if [[ "$_queue" != *-* ]]; then
        printf 'queue num %s bypass' "$_queue"
        return 0
    fi
    local _first="${_queue%-*}" _last="${_queue#*-}" _cnt _i _map="" _hfield="saddr"
    _cnt=$(( _last - _first + 1 ))
    [ "$_direction" != "reply" ] || _hfield="daddr"
    for ((_i = 0; _i < _cnt; _i++)); do
        _map="${_map:+${_map}, }${_i} : $(( _first + _i ))"
    done
    printf 'queue flags bypass to jhash %s %s mod %s seed 0x5a7e1234 map { %s }' "$_fam" "$_hfield" "$_cnt" "$_map"
}

# Служебные флаги не ограничиваем бюджетом: nfqws2 должен видеть закрытие потока.
_zapret2_v3_queue_rules() {
    local _table="$1" _chain="$2" _base="$3" _direction="$4" _bytes="$5" _queue="$6" _fam="${7:-ip}"
    local _qact
    _qact=$(_zapret2_jhash_queue_expr "$_direction" "$_queue" "$_fam")
    nft "add rule $_fam $_table $_chain ${_base}ct direction $_direction tcp flags & (syn | fin | rst) != 0 counter ${_qact}" || return 1
    nft "add rule $_fam $_table $_chain ${_base}ct direction $_direction tcp flags & (syn | fin | rst) == 0 ${_bytes:+$_bytes }counter ${_qact}"
}

# Правила v3.1 для точного детектирования fake_acked по ct state invalid (DSCP 0x3f, ip и ip6).
_zapret2_v31_invalid_rules() {
    local _table="$1" _fwmark="$2" _daddr="$3" _port="$4" _queue="$5" _create_pre="${6:-false}" _fam="${7:-ip}"
    if [ "${ZAPRET2_V31_FB:-0}" = 1 ]; then
        local _qact
        _qact=$(_zapret2_jhash_queue_expr original "$_queue" "$_fam")
        if [ "$_create_pre" = "true" ]; then
            nft "add chain $_fam $_table prerouting { type filter hook prerouting priority mangle; policy accept; }" || return 1
            if declare -F iface_accept >/dev/null 2>&1; then
                iface_accept prerouting iifname "$_fam" || return 1
            else
                _zapret2_iface_accept "$_table" prerouting iifname "$_fam" || return 1
            fi
        fi
        nft "add rule $_fam $_table prerouting meta mark and $_fwmark == 0x00000000 ${_daddr}tcp dport $_port $_fam dscp 0x3f ct state != invalid $_fam dscp set 0" || return 1
        nft "add rule $_fam $_table prerouting meta mark and $_fwmark == 0x00000000 ${_daddr}tcp dport $_port ct state invalid tcp flags & (fin | syn | rst | ack) == ack limit rate 200/second $_fam dscp set 0x3f counter ${_qact}" || return 1
    fi
    nft "add chain $_fam $_table prerouting_invalid { type filter hook prerouting priority mangle + 1; policy accept; }" || return 1
    if declare -F iface_accept >/dev/null 2>&1; then
        iface_accept prerouting_invalid iifname "$_fam" || return 1
    else
        _zapret2_iface_accept "$_table" prerouting_invalid iifname "$_fam" || return 1
    fi
    nft "add rule $_fam $_table prerouting_invalid ${_daddr}tcp dport $_port ct state invalid counter drop"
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
    ! zapret2_have_instances && pgrep -f "$ZAPRET2_BIN" >/dev/null 2>&1 && return 0
    return 1
}

zapret2_has_residue() {
    nft list table ip "${ZAPRET2_NFT_TABLE}" &>/dev/null 2>&1 && return 0
    systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null 2>&1 && return 0
    systemctl is-enabled "$ZAPRET2_SERVICE" &>/dev/null 2>&1 && return 0
    [ -f "/etc/systemd/system/${ZAPRET2_SERVICE}" ] && return 0
    [ -f "/usr/local/sbin/mtproxyl-zapret2-start.sh" ] && return 0
    [ -f "$ZAPRET2_CONF" ] && return 0
    if ! zapret2_have_instances && [ -d "$ZAPRET2_DIR" ]; then return 0; fi
    ! zapret2_have_instances && pgrep -f "$ZAPRET2_BIN" >/dev/null 2>&1 && return 0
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
        if [ "$ZAPRET2_PROFILE" = v6 ]; then
            echo -e "${GREEN}активен${NC} (v6 seq0${_extra}${_br})${_dbg}"
            return
        fi
        if [ "$ZAPRET2_PROFILE" = v5 ]; then
            echo -e "${GREEN}активен${NC} (v5 для WEB: burst=${ZAPRET2_V5_BURST}/${ZAPRET2_V5_BURST_WINDOW}ms win=${ZAPRET2_V5_WINDOW}ms sh=${ZAPRET2_V5_SH_CHOP} iOS=${ZAPRET2_V5_IOS}${_extra}${_br})${_dbg}"
            return
        fi
        if [ "$ZAPRET2_PROFILE" = v4 ]; then
            echo -e "${GREEN}активен${NC} (v4 экспериментальный: hold=${ZAPRET2_V4_WIN} ack=${ZAPRET2_V4_ACK_WIN} sh=${ZAPRET2_V4_SPLIT}${_extra}${_br})${_dbg}"
            return
        fi
        if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
            local _fb_s="off"
            [ "$ZAPRET2_V31_FB" = 1 ] && _fb_s="on"
            _params="hold=${ZAPRET2_V31_HOLD} total=${ZAPRET2_V31_TOTAL} sh=${ZAPRET2_V31_CHOP} nots=${ZAPRET2_V31_NOTS} fb=${_fb_s} iOS=${ZAPRET2_V31_IOS}"
            echo -e "${GREEN}активен${NC} (v3.1 ${_params}${_extra}${_br})${_dbg}"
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
    for _conf in "$ZAPRET2_CONF" "${ZAPRET2_CONF%.conf}-"*.conf "$(zapret2_instances_dir)"/*/mtproto*.conf; do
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
    local _arch _force="${1:-}" _mode="${2:-}" _unit _profile _port
    local -a _restart=()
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

    if [ "$_mode" = upgrade ]; then
        if systemctl is-active --quiet "$ZAPRET2_SERVICE"; then _restart+=("$ZAPRET2_SERVICE"); fi
        for _profile in "$(zapret2_instances_dir)"/*/profile; do
            [ -f "$_profile" ] || continue
            _port=${_profile%/profile}; _port=${_port##*/}
            _unit=$(zapret2_instance_unit "$_port")
            if systemctl is-active --quiet "$_unit"; then _restart+=("$_unit"); fi
        done
    fi
    local -a _applied=()
    for _file in "${_files[@]}"; do
        mv -fT -- "$_stage/new/$_file" "$ZAPRET2_DIR/$_file" || break
        _applied+=("$_file")
    done
    if [ "${#_applied[@]}" -eq "${#_files[@]}" ]; then
        local _healthy=true
        for _unit in "${_restart[@]}"; do
            if ! systemctl restart "$_unit" || ! { sleep 1; systemctl is-active --quiet "$_unit"; }; then
                _healthy=false
                break
            fi
        done
        if [ "$_healthy" = true ]; then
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
    else
        for _unit in "${_restart[@]}"; do
            systemctl restart "$_unit" || log_error "Прежние файлы Zapret2 возвращены, но $_unit не запустилась"
        done
    fi
    return 1
)

# Основной порт активного транспорта; явный ZAPRET2_PORT его перекрывает.
zapret2_main_port() {
    nft_normalize_port "${ZAPRET2_PORT:-}" || nft_transport_port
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
zapret2_public_ports() {
    local _ports
    _ports=$(zapret2_filter_ports)
    if [ -n "${ZAPRET2_PORT:-}" ]; then printf '%s\n' "$_ports"; else zapret2_v3_bridge_filter_ports "$_ports"; fi
}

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
    local _list; _list=$(zapret2_public_ports)
    case "$_list" in
        *,*) echo "{ ${_list//,/, } }" ;;
        *)   echo "$_list" ;;
    esac
}

zapret2_write_conf() {
    local _port; _port=$(zapret2_worker_ports)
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

# В nfqws2 виден порт после DNAT, поэтому добавляем соответствующий порт контейнера.
zapret2_worker_ports() {
    local _ports _public _binding _host _internal
    _public=$(zapret2_public_ports)
    _ports=$_public
    if zapret2_is_bridge_target && [ -n "${DETECTED_CONTAINER:-}" ]; then
        while read -r _binding _host; do
            [[ "$_binding" =~ ^[0-9]+/tcp$ ]] || continue
            _internal="${_binding%/tcp}"
            if nft_overlapping_port "$_public" "$_host" >/dev/null &&
               ! nft_overlapping_port "$_ports" "$_internal" >/dev/null; then
                _ports+=",$_internal"
            fi
        done < <(docker inspect -f '{{range $p, $bs := .NetworkSettings.Ports}}{{range $bs}}{{printf "%s %s\n" $p .HostPort}}{{end}}{{end}}' "$DETECTED_CONTAINER" 2>/dev/null)
    fi
    printf '%s\n' "$_ports"
}

# Набор портов для prerouting в bridge-режиме (включает HostPort из docker inspect, если отличается от контейнерного).
zapret2_v3_bridge_nft_port_spec() {
    local _list
    _list=$(zapret2_public_ports)
    case "$_list" in
        *,*) echo "{ ${_list//,/, } }" ;;
        *)   echo "$_list" ;;
    esac
}

zapret2_write_instance_conf() {
    local _i="$1" _port="$2" _dst="${3:-}" _profile="${4:-$ZAPRET2_PROFILE}"
    local _debug_line="" _log="$ZAPRET2_DEBUG_LOG"
    local _out="$ZAPRET2_OUT_RANGE" _in="$ZAPRET2_IN_RANGE"
    local _conf _live _source _excludes _exclude_file _managed
    if [ "$_profile" = v2 ] || [ "$_profile" = v3 ] || [ "$_profile" = v3.1 ] || [ "$_profile" = v4 ] || [ "$_profile" = v5 ] || [ "$_profile" = v6 ]; then _out=a; _in=a; fi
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
    if [ "$_profile" = v3.1 ]; then
        local _hold="$ZAPRET2_V31_HOLD" _total="$ZAPRET2_V31_TOTAL" _seg="$ZAPRET2_V31_SEG"
        local _chop _shlim="$ZAPRET2_V31_SH_LIMIT" _nots="$ZAPRET2_V31_NOTS"
        local _shortch="$ZAPRET2_V31_SHORTCH" _fb="$ZAPRET2_V31_FB"
        local _ios="all" _bridge="" _other_fragment=""
        if zapret2_is_bridge_target; then _bridge=":bridge=1"; fi
        [ "$ZAPRET2_V31_OTHER_FRAGMENT" != off ] || _other_fragment=":other_fragment=off"
        case "$ZAPRET2_V31_IOS" in
            bypass|exclude) _ios="bypass" ;;
            split)          _ios="split" ;;
            *)              _ios="all" ;;
        esac
        _chop=$(zapret2_v31_chop)
        cat > "$_conf" << EOF
--qnum $(( ZAPRET2_QNUM + _i ))
--fwmark=${ZAPRET2_FWMARK}
--server
--uid=${ZAPRET2_UID}:${ZAPRET2_GID}
${_debug_line}
--lua-init=@${ZAPRET2_LUA_DIR}/zapret-lib.lua
--lua-init=@${ZAPRET2_LUA}
--filter-tcp=${_port}
${_excludes}
--out-range=a
--in-range=a
--payload-disable=all
--lua-desync=paws:mode=ts:iosmode=ts:nots=${_nots}:fake=ssh:hold=${_hold}:shortch=${_shortch}:holdwin=${_hold}:total=${_total}:seg=${_seg}:tsback=120000:seqoff=1073741824:sh=${_chop}:shlimit=${_shlim}:ios=${_ios}:fb=${_fb}:fb_fail=${ZAPRET2_V31_FB_FAIL}:fb_stall=${ZAPRET2_V31_FB_STALL}:fb_grace=${ZAPRET2_V31_FB_GRACE}:fb_fwin=${ZAPRET2_V31_FB_FWIN}:fb_ttl=${ZAPRET2_V31_FB_TTL}:fb_burst=${ZAPRET2_V31_FB_BURST}:fb_bwin=${ZAPRET2_V31_FB_BWIN}:fb_win=${ZAPRET2_V31_FB_WIN}:fb_mid=${ZAPRET2_V31_FB_MID}:fb_bmid=${ZAPRET2_V31_FB_BMID}:fb_reset=${ZAPRET2_V31_FB_RESET}${_bridge}${_other_fragment}
--new
EOF
        return
    fi
    if [ "$_profile" = v3 ]; then
        local _hold="$ZAPRET2_V3_HOLD" _total="$ZAPRET2_V3_TOTAL" _chop="$ZAPRET2_V3_CHOP" _ios="split" _bridge="" _other_fragment=""
        if zapret2_is_bridge_target; then _bridge=":bridge=1"; fi
        [ "$ZAPRET2_V3_OTHER_FRAGMENT" != off ] || _other_fragment=":other_fragment=off"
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
--lua-init=@${ZAPRET2_LUA}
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
        fi
        cat > "$_conf" << EOF
--qnum $(( ZAPRET2_QNUM + _i ))
--fwmark=${ZAPRET2_FWMARK}
--server
--uid=${ZAPRET2_UID}:${ZAPRET2_GID}
${_debug_line}
--lua-init=@${ZAPRET2_LUA_DIR}/zapret-lib.lua
--lua-init=@${ZAPRET2_LUA}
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
    local _desync=lets_resend _antidpi="--lua-init=@${ZAPRET2_LUA_DIR}/zapret-antidpi.lua"
    if [ "$_profile" = v6 ]; then
        _desync=seq0
        _antidpi=""
    fi
    if [ "$_profile" = v4 ] && zapret2_is_bridge_target; then
        _desync=lets_resend:bridge=1
    fi
    cat > "$_conf" << EOF
--qnum $(( ZAPRET2_QNUM + _i ))
--fwmark=${ZAPRET2_FWMARK}
--server
--uid=${ZAPRET2_UID}:${ZAPRET2_GID}
${_debug_line}
--lua-init=@${ZAPRET2_LUA_DIR}/zapret-lib.lua
${_antidpi}
--lua-init=@${ZAPRET2_LUA}
--filter-tcp=${_port}
${_excludes}
--out-range=${_out}
--in-range=${_in}
--payload-disable=all
--lua-desync=${_desync}
--new
EOF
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
    [ "$_total" -eq 0 ] || [ "$_total" -ge 512 ] || return 1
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
            { [ "$((10#$7))" -ge 512 ] && [ "$((10#$8))" -le 200000 ]; }; }
}

zapret2_validate_v31() {
    [ "$#" -eq 22 ] || return 1
    local _v
    for _v in "$1" "$2" "$3" "$4" "$5" "$8" "$9" "${10}" "${11}" "${12}" "${13}" "${14}" "${15}" "${16}" "${17}" "${18}" "${19}" "${20}" "${21}" "${22}"; do
        [[ "$_v" =~ ^[0-9]{1,7}$ ]] || return 1
    done
    case "$6" in on|off) ;; *) return 1 ;; esac
    case "$7" in badsum|badack|badseq|datanoack|chop) ;; *) return 1 ;; esac
    local _hold=$((10#$1)) _total=$((10#$2)) _seg=$((10#$3)) _chop=$((10#$4)) _shlim=$((10#$5))
    local _shortch=$((10#$8)) _fb=$((10#${11})) _fail=$((10#${12})) _stall=$((10#${13}))
    local _grace=$((10#${14})) _fwin=$((10#${15})) _ttl=$((10#${16}))
    local _b=$((10#${17})) _bw=$((10#${18})) _w=$((10#${19})) _mid=$((10#${20})) _bmid=$((10#${21})) _reset=$((10#${22}))
    [ "$_hold" -ge 100 ] && [ "$_hold" -le 4000 ] &&
        { [ "$_total" -eq 0 ] || { [ "$_total" -ge 512 ] && [ "$_total" -le 200000 ]; }; } &&
        [ "$_seg" -ge 512 ] && [ "$_seg" -le 1400 ] &&
        { [ "$_chop" -eq 0 ] || { [ "$_chop" -ge 32 ] && [ "$_chop" -le 1460 ]; }; } &&
        [ "$_shlim" -ge 512 ] && [ "$_shlim" -le 65535 ] &&
        { [ "$_shortch" -eq 0 ] || { [ "$_shortch" -ge 100 ] && [ "$_shortch" -le 1000 ]; }; } &&
        zapret2_validate_v3_bytes "$9" && zapret2_validate_v3_bytes "${10}" &&
        { [ "$_fb" -eq 0 ] || [ "$_fb" -eq 1 ]; } &&
        [ "$_fail" -ge 1 ] && [ "$_fail" -le 20 ] &&
        [ "$_stall" -ge 1000 ] && [ "$_stall" -le 60000 ] &&
        [ "$_grace" -ge 500 ] && [ "$_grace" -le 30000 ] &&
        [ "$_fwin" -ge 10000 ] && [ "$_fwin" -le 600000 ] &&
        [ "$_ttl" -ge 60 ] && [ "$_ttl" -le 86400 ] &&
        [ "$_b" -ge 1 ] && [ "$_b" -le 4 ] &&
        [ "$_bw" -ge 4000 ] && [ "$_bw" -le 15000 ] &&
        [ "$_w" -ge 4000 ] && [ "$_w" -le 12000 ] &&
        { [ "$_mid" -eq 0 ] || { [ "$_mid" -ge 15000 ] && [ "$_mid" -le 60000 ]; }; } &&
        [ "$_bmid" -ge 1 ] && [ "$_bmid" -le "$_b" ] &&
        [ "$_reset" -ge 20000 ] && [ "$_reset" -le 120000 ] && [ "$_reset" -ge "$_mid" ]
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

zapret2_set_profile() { nft_with_port_lock _zapret2_set_profile "$@"; }

_zapret2_set_profile() (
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
        v1|v2|v3|v3.1|v4|v5|v6) ;;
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
            { log_error "Окно 100–4000, объём 0 или 512–200000, фрагмент 0 или 32–1460 байт"; return 1; }
        _out=a _in=a
    fi
    if [ "$_profile" = v3.1 ]; then
        zapret2_validate_v31 "$ZAPRET2_V31_HOLD" "$ZAPRET2_V31_TOTAL" "$ZAPRET2_V31_SEG" "$ZAPRET2_V31_CHOP" \
            "$ZAPRET2_V31_SH_LIMIT" "$ZAPRET2_V31_OTHER_FRAGMENT" "$ZAPRET2_V31_NOTS" "$ZAPRET2_V31_SHORTCH" \
            "$ZAPRET2_V31_IN_BYTES" "$ZAPRET2_V31_OUT_BYTES" "$ZAPRET2_V31_FB" "$ZAPRET2_V31_FB_FAIL" \
            "$ZAPRET2_V31_FB_STALL" "$ZAPRET2_V31_FB_GRACE" "$ZAPRET2_V31_FB_FWIN" "$ZAPRET2_V31_FB_TTL" \
            "$ZAPRET2_V31_FB_BURST" "$ZAPRET2_V31_FB_BWIN" "$ZAPRET2_V31_FB_WIN" "$ZAPRET2_V31_FB_MID" \
            "$ZAPRET2_V31_FB_BMID" "$ZAPRET2_V31_FB_RESET" || {
            log_error "Некорректные параметры профиля Zapret2 v3.1"
            return 1
        }
        _out=a _in=a _reload=true
    fi
    zapret2_validate_v4 "$_v4_win" "$_v4_ack" "$_v4_split" "$_v4_release" \
        "$_v4_in" "$_v4_out" "$_v4_min" "$_v4_max" || {
        log_error "Параметры v4: окно 2–65535, ACK 1–65535 байт, фрагмент 0 или 32–1460, предел 1–65535, бюджет 0–1048576, объём 0 или 512–200000"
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
    if [ "$_profile" = v6 ]; then _out=a _in=a; fi
    if [ "$_profile" != "$ZAPRET2_PROFILE" ] ||
        [ "$_release:$_ios:$_mss" != "$ZAPRET2_V2_RELEASE:$ZAPRET2_IOS:$ZAPRET2_IOS_MSS" ] ||
        { [ "$_profile" = v2 ] && [ "$_win:$_len" != "$ZAPRET2_V2_WIN:$ZAPRET2_V2_LEN" ]; } ||
        { [ "$_profile" = v3 ] &&
            [ "$_hold:$_total:$_chop:$_other_fragment" != "$ZAPRET2_V3_HOLD:$ZAPRET2_V3_TOTAL:$ZAPRET2_V3_CHOP:$ZAPRET2_V3_OTHER_FRAGMENT" ]; }; then
        _reload=true
    fi
    if [ "$ZAPRET2_APPLIED" = true ] &&
        { ! zapret2_nft_profile_current "$_profile" ||
            { [ "$_profile" != v3 ] && [ "$_profile" != v3.1 ] && [ "$_profile" != v6 ] && ! zapret2_nft_ios_current "$(case "$_profile" in v4) echo "$ZAPRET2_V4_IOS" ;; v5) echo "$ZAPRET2_V5_IOS" ;; *) echo "$_ios" ;; esac)"; }; }; then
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
    if [ "$_profile" = v3.1 ] && [ "$ZAPRET2_PROFILE" != v3.1 ]; then
        ZAPRET2_V31_PREV_PROFILE="$ZAPRET2_PROFILE"
    fi
    if [ "$_profile" = v4 ] && [ "$ZAPRET2_PROFILE" != v4 ]; then
        ZAPRET2_V4_PREV_PROFILE="$ZAPRET2_PROFILE"
    fi
    if [ "$_profile" = v6 ] && [ "$ZAPRET2_PROFILE" != v6 ]; then
        ZAPRET2_V6_PREV_PROFILE="$ZAPRET2_PROFILE"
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
        _port=$(zapret2_worker_ports)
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
        if systemctl is-active --quiet "$ZAPRET2_SERVICE"; then
            if [ "${ZAPRET2_ADDITIONAL:-false}" != true ]; then
                zapret2_check_ports "$(zapret2_public_ports)" && zapret2_check_primary_queue || return 1
            fi
            _running=true
        fi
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
        nft delete table ip6 "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
    fi
    if [ "$_updated" = true ] && { [ "$_running" = false ] ||
        { systemctl restart "$ZAPRET2_SERVICE" && sleep 1 && systemctl is-active --quiet "$ZAPRET2_SERVICE"; }; } &&
        { [ "${ZAPRET2_ADDITIONAL:-false}" = true ] || save_nft_settings; }; then
        if [ "$_profile" = v3.1 ]; then
            log_success "$(zapret2_v31_command status)"
        elif [ "$_profile" = v6 ]; then
            log_success "$(zapret2_v6_command status)"
        elif [ "$_profile" = v5 ]; then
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
            nft delete table ip6 "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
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
    if [ "$ZAPRET2_PROFILE" = v6 ]; then
        log_info "В профиле v6 отдельный режим iOS не требуется"
        return 0
    fi
    case "${1:-status}" in
        status)
            if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
                printf 'iOS v3.1: %s · sh=%s\n' "$ZAPRET2_V31_IOS" "$ZAPRET2_V31_CHOP"
            elif [ "$ZAPRET2_PROFILE" = v5 ]; then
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
            if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
                (
                    ZAPRET2_V31_IOS="$2" ZAPRET2_V31_IOS_MSS="${3-$ZAPRET2_V31_IOS_MSS}"
                    zapret2_set_profile v3.1 "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN"
                )
            elif [ "$ZAPRET2_PROFILE" = v5 ]; then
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

zapret2_v6_command() {
    local _next=v6
    case "${1:-status}" in
        status)
            if [ "$ZAPRET2_PROFILE" = v6 ]; then
                echo "Zapret2 v6 выбран, дополнительных параметров нет"
            else
                echo "Zapret2 v6 выключен, выбран $ZAPRET2_PROFILE"
            fi
            return ;;
        on|off)
            check_root
            [ "$#" -eq 1 ] || { log_error "Профиль v6 не принимает параметры"; return 1; }
            if [ "$1" = off ]; then
                [ "$ZAPRET2_PROFILE" = v6 ] || { log_error "Профиль v6 не включён"; return 1; }
                case "$ZAPRET2_V6_PREV_PROFILE" in
                    v1|v2|v3|v3.1|v4|v5) _next="$ZAPRET2_V6_PREV_PROFILE" ;;
                    *) _next=v3.1 ;;
                esac
            fi
            zapret2_set_profile "$_next" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" ;;
        *) log_error "Использование: mtproxyl nft zapret2-v6 status|on|off"; return 1 ;;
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
            case "$_back" in v1|v2|v3|v3.1|v4|v6) ;; *) _back=v3.1 ;; esac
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

zapret2_v31_command() {
    case "${1:-status}" in
        status)
            local _fb_s="выкл"
            [ "$ZAPRET2_V31_FB" = 1 ] && _fb_s="вкл (fails=${ZAPRET2_V31_FB_FAIL} ttl=${ZAPRET2_V31_FB_TTL}s burst=${ZAPRET2_V31_FB_BURST} win=${ZAPRET2_V31_FB_WIN}мс)"
            printf 'Zapret2 %s · v3.1 hold=%s · total=%s/%s · sh=%s/%s (%s) · nots=%s · shortch=%s · бюджет=%s/%s · fb=%s · iOS=%s\n' \
                "$ZAPRET2_PROFILE" "$ZAPRET2_V31_HOLD" "$ZAPRET2_V31_TOTAL" "$ZAPRET2_V31_SEG" \
                "$ZAPRET2_V31_CHOP" "$ZAPRET2_V31_SH_LIMIT" "$ZAPRET2_V31_OTHER_FRAGMENT" \
                "$ZAPRET2_V31_NOTS" "$ZAPRET2_V31_SHORTCH" \
                "$ZAPRET2_V31_IN_BYTES" "$ZAPRET2_V31_OUT_BYTES" "$_fb_s" "$ZAPRET2_V31_IOS"
            ;;
        on)
            check_root
            [ "$#" -eq 1 ] || { log_error "Использование: mtproxyl nft zapret2-v3.1 on"; return 1; }
            zapret2_set_profile v3.1 "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN"
            ;;
        off)
            check_root
            [ "$#" -eq 1 ] && [ "$ZAPRET2_PROFILE" = v3.1 ] || { log_error "Профиль v3.1 не включён"; return 1; }
            local _back="$ZAPRET2_V31_PREV_PROFILE"
            case "$_back" in v1|v2|v3|v4|v5|v6) ;; *) _back=v3 ;; esac
            zapret2_set_profile "$_back" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN"
            ;;
        set)
            check_root
            if [ "$#" -lt 11 ] || [ "$#" -gt 23 ]; then
                log_error "Использование: mtproxyl nft zapret2-v3.1 set <hold> <total> <seg> <chop> <sh_limit> <other on|off> <nots> <shortch> <in_bytes> <out_bytes> [fb 0|1 [fb_fail fb_stall fb_grace fb_fwin fb_ttl fb_burst fb_bwin fb_win fb_mid fb_bmid fb_reset]]"
                return 1
            fi
            local _hold="$2" _total="$3" _seg="$4" _chop="$5" _shlim="$6" _of="$7" _nots="$8" _shortch="$9" _in="${10}" _out="${11}"
            local _fb="${12-$ZAPRET2_V31_FB}" _fail="${13-$ZAPRET2_V31_FB_FAIL}" _stall="${14-$ZAPRET2_V31_FB_STALL}"
            local _grace="${15-$ZAPRET2_V31_FB_GRACE}" _fwin="${16-$ZAPRET2_V31_FB_FWIN}" _ttl="${17-$ZAPRET2_V31_FB_TTL}"
            local _b="${18-$ZAPRET2_V31_FB_BURST}" _bw="${19-$ZAPRET2_V31_FB_BWIN}" _w="${20-$ZAPRET2_V31_FB_WIN}"
            local _mid="${21-$ZAPRET2_V31_FB_MID}" _bmid="${22-$ZAPRET2_V31_FB_BMID}" _reset="${23-$ZAPRET2_V31_FB_RESET}"
            if ! zapret2_validate_v31 "$_hold" "$_total" "$_seg" "$_chop" "$_shlim" "$_of" "$_nots" "$_shortch" \
                "$_in" "$_out" "$_fb" "$_fail" "$_stall" "$_grace" "$_fwin" "$_ttl" "$_b" "$_bw" "$_w" "$_mid" "$_bmid" "$_reset"; then
                log_error "Некорректные параметры Zapret2 v3.1: hold 100–4000, total 0 или 512–200000, seg 512–1400, sh 0 или 32–1460, sh_limit 512–65535, nots badsum|badack|badseq|datanoack|chop, shortch 0 или 100–1000, fb 0|1"
                return 1
            fi
            ZAPRET2_V31_HOLD="$((10#$_hold))"
            ZAPRET2_V31_TOTAL="$((10#$_total))"
            ZAPRET2_V31_SEG="$((10#$_seg))"
            ZAPRET2_V31_CHOP="$((10#$_chop))"
            ZAPRET2_V31_SH_LIMIT="$((10#$_shlim))"
            ZAPRET2_V31_OTHER_FRAGMENT="$_of"
            ZAPRET2_V31_NOTS="$_nots"
            ZAPRET2_V31_SHORTCH="$((10#$_shortch))"
            ZAPRET2_V31_IN_BYTES="$((10#$_in))"
            ZAPRET2_V31_OUT_BYTES="$((10#$_out))"
            ZAPRET2_V31_FB="$((10#$_fb))"
            ZAPRET2_V31_FB_FAIL="$((10#$_fail))"
            ZAPRET2_V31_FB_STALL="$((10#$_stall))"
            ZAPRET2_V31_FB_GRACE="$((10#$_grace))"
            ZAPRET2_V31_FB_FWIN="$((10#$_fwin))"
            ZAPRET2_V31_FB_TTL="$((10#$_ttl))"
            ZAPRET2_V31_FB_BURST="$((10#$_b))"
            ZAPRET2_V31_FB_BWIN="$((10#$_bw))"
            ZAPRET2_V31_FB_WIN="$((10#$_w))"
            ZAPRET2_V31_FB_MID="$((10#$_mid))"
            ZAPRET2_V31_FB_BMID="$((10#$_bmid))"
            ZAPRET2_V31_FB_RESET="$((10#$_reset))"
            if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
                zapret2_set_profile v3.1 "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN"
            else
                save_nft_settings
                log_success "$(zapret2_v31_command status)"
            fi
            ;;
        *) log_error "Использование: mtproxyl nft zapret2-v3.1 status|on|off|set ..."; return 1 ;;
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
            case "$_back" in v1|v2|v3.1|v4|v5|v6) ;; *) _back=v2 ;; esac
            zapret2_set_profile "$_back" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" \
                "$ZAPRET2_V2_RELEASE" "$ZAPRET2_IOS" "$ZAPRET2_IOS_MSS" \
                "$ZAPRET2_V3_HOLD" "$ZAPRET2_V3_TOTAL" "$ZAPRET2_V3_CHOP"
            ;;
        set)
            check_root
            local _other_fragment="${5-$ZAPRET2_V3_OTHER_FRAGMENT}"
            if [ "$#" -lt 4 ] || [ "$#" -gt 5 ] || ! zapret2_validate_v3 "$2" "$3" "$4"; then
                log_error "Использование: mtproxyl nft zapret2-v3 set <окно 100–4000> <поток 0 или 512–200000> <фрагмент 0 или 32–1460> [фрагментация остальных on|off]"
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
    cat <<'WORKERS'
stop_workers() {
    kill $(jobs -p) 2>/dev/null || true
    wait || true
}
trap 'stop_workers; exit 0' TERM INT
rc=0
wait -n || rc=$?
stop_workers
exit $(( rc ? rc : 1 ))
WORKERS
}

zapret2_nft_profile_current() {
    [ -s "$ZAPRET2_START_SCRIPT" ] || return 1
    local _v6_want=false; zapret2_ipv6_enabled && _v6_want=true
    grep -qxF "IPV6=${_v6_want}" "$ZAPRET2_START_SCRIPT" || return 1
    if [ "$1" = v6 ]; then
        grep -qxF "V6_RULES_REV=$ZAPRET2_V6_RULES_REV" "$ZAPRET2_START_SCRIPT" &&
            grep -qxF "QNUM=\"$(zapret2_queue_spec)\"" "$ZAPRET2_START_SCRIPT" || return 1
    fi
    if [ "$1" = v5 ]; then
        grep -qxF "V5_RULES_REV=$ZAPRET2_V5_RULES_REV" "$ZAPRET2_START_SCRIPT" &&
            grep -qxF "V4_IN_MATCH=\"$(zapret2_v5_bytes_match original)\"" "$ZAPRET2_START_SCRIPT" &&
            grep -qxF "V4_OUT_MATCH=\"$(zapret2_v5_bytes_match reply)\"" "$ZAPRET2_START_SCRIPT" &&
            grep -qxF "QNUM=\"$(zapret2_queue_spec)\"" "$ZAPRET2_START_SCRIPT" || return 1
    fi
    if [ "$1" = v4 ]; then
        grep -qxF "V4_RULES_REV=$ZAPRET2_V4_RULES_REV" "$ZAPRET2_START_SCRIPT" &&
            grep -qxF "V4_IN_MATCH=\"$(zapret2_v4_bytes_match original)\"" "$ZAPRET2_START_SCRIPT" &&
            grep -qxF "V4_OUT_MATCH=\"$(zapret2_v4_bytes_match reply)\"" "$ZAPRET2_START_SCRIPT" &&
            grep -qxF "QNUM=\"$(zapret2_queue_spec)\"" "$ZAPRET2_START_SCRIPT" || return 1
    fi
    if [ "$1" = v3.1 ]; then
        grep -qxF "V31_RULES_REV=$ZAPRET2_V31_RULES_REV" "$ZAPRET2_START_SCRIPT" \
            && grep -qxF "ZAPRET2_V31_FB=$ZAPRET2_V31_FB" "$ZAPRET2_START_SCRIPT" \
            && grep -qxF "V3_IN_MATCH=\"$(zapret2_v31_bytes_match original)\"" "$ZAPRET2_START_SCRIPT" \
            && grep -qxF "V3_OUT_MATCH=\"$(zapret2_v31_bytes_match reply)\"" "$ZAPRET2_START_SCRIPT" \
            && grep -qxF "QNUM=\"$(zapret2_queue_spec)\"" "$ZAPRET2_START_SCRIPT" || return 1
    fi
    if [ "$1" = v3 ]; then
        grep -qxF "V3_RULES_REV=$ZAPRET2_V3_RULES_REV" "$ZAPRET2_START_SCRIPT" \
            && grep -qxF "V3_IN_MATCH=\"$(zapret2_v3_bytes_match original)\"" "$ZAPRET2_START_SCRIPT" \
            && grep -qxF "V3_OUT_MATCH=\"$(zapret2_v3_bytes_match reply)\"" "$ZAPRET2_START_SCRIPT" \
            && grep -qxF "QNUM=\"$(zapret2_queue_spec)\"" "$ZAPRET2_START_SCRIPT" || return 1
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
        _in_base="ct direction original meta l4proto tcp ${_public}ct original proto-dst $PORT "
        _out_base="meta iif != 0 ct direction reply meta l4proto tcp ${_public}ct original proto-dst $PORT "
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
    nft delete table ip6 "$TABLE" 2>/dev/null || true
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
    local _q_out _q_in
    _q_out=$(_zapret2_jhash_queue_expr reply "$QNUM")
    _q_in=$(_zapret2_jhash_queue_expr original "$QNUM")
    nft "add rule ip $TABLE postrouting meta mark and $FWMARK == 0x00000000 ${_out_base}counter ${_q_out}" || return 1

    nft "add chain ip $TABLE $_in_chain { type filter hook $_in_chain priority mangle; policy accept; }" || return 1
    iface_accept "$_in_chain" iifname || return 1
    iface_accept "$_in_chain" oifname || return 1
    if [ "$IS_BRIDGE" = true ]; then
        nft "add chain ip $TABLE prerouting { type filter hook prerouting priority mangle; policy accept; }" || return 1
        iface_accept prerouting iifname || return 1
        nft "add rule ip $TABLE prerouting ${DADDR}tcp dport $PORT ct state invalid counter drop" || return 1
    else
        nft "add rule ip $TABLE $_in_chain ${_in_base}ct state invalid counter drop" || return 1
    fi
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
    nft "add rule ip $TABLE $_in_chain meta mark and $FWMARK == 0x00000000 ${_in_base}counter ${_q_in}" || return 1
    if [ "${IPV6:-false}" = true ] && [ "$IS_BRIDGE" != true ]; then
        local _q_out6 _q_in6
        _q_out6=$(_zapret2_jhash_queue_expr reply "$QNUM" ip6)
        _q_in6=$(_zapret2_jhash_queue_expr original "$QNUM" ip6)
        nft add table ip6 "$TABLE" || return 1
        nft "add chain ip6 $TABLE predefrag { type filter hook output priority -401; policy accept; }" || return 1
        nft "add rule ip6 $TABLE predefrag meta mark $COMBINED_MARK counter accept" || return 1
        nft "add rule ip6 $TABLE predefrag meta mark and $FWMARK != 0x00000000 counter notrack" || return 1
        nft "add chain ip6 $TABLE output { type route hook output priority mangle; policy accept; }" || return 1
        nft "add rule ip6 $TABLE output meta mark and $COMBINED_MARK == $COMBINED_MARK ct mark set $CT_MARK counter accept" || return 1
        nft "add chain ip6 $TABLE postrouting { type filter hook postrouting priority srcnat + 1; policy accept; }" || return 1
        iface_accept postrouting iifname ip6 || return 1
        iface_accept postrouting oifname ip6 || return 1
        if [ "$IOS_MODE" = bypass ] || [ "$IOS_MODE" = exclude ]; then
            nft "add rule ip6 $TABLE postrouting tcp sport $PORT ct mark and $IOS_MARK != 0 counter accept comment \"mtproxyl v4 ios reply\"" || return 1
        fi
        nft "add rule ip6 $TABLE postrouting $BYPASS_MATCH ct mark $CT_MARK counter accept" || return 1
        if [ -n "$V4_OUT_MATCH" ]; then
            nft "add rule ip6 $TABLE postrouting tcp sport $PORT $V4_OUT_MATCH counter accept" || return 1
        fi
        nft "add rule ip6 $TABLE postrouting meta mark and $FWMARK == 0x00000000 tcp sport $PORT counter ${_q_out6}" || return 1
        nft "add chain ip6 $TABLE prerouting { type filter hook prerouting priority mangle; policy accept; }" || return 1
        iface_accept prerouting iifname ip6 || return 1
        iface_accept prerouting oifname ip6 || return 1
        nft "add rule ip6 $TABLE prerouting tcp dport $PORT ct state invalid counter drop" || return 1
        if [ "$IOS_MODE" = bypass ] || [ "$IOS_MODE" = exclude ]; then
            nft "add rule ip6 $TABLE prerouting tcp dport $PORT $SYN_MATCH $IOS_FP counter ct mark set ct mark or $IOS_MARK" || return 1
            nft "add rule ip6 $TABLE prerouting tcp dport $PORT ct mark and $IOS_MARK != 0 counter accept comment \"mtproxyl v4 ios original\"" || return 1
        fi
        nft "add rule ip6 $TABLE prerouting $BYPASS_MATCH ct mark $CT_MARK counter accept" || return 1
        if [ -n "$V4_IN_MATCH" ]; then
            nft "add rule ip6 $TABLE prerouting tcp dport $PORT $V4_IN_MATCH counter accept" || return 1
        fi
        nft "add rule ip6 $TABLE prerouting meta mark and $FWMARK == 0x00000000 tcp dport $PORT counter ${_q_in6}" || return 1
    fi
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

_zapret2_v6_rules() {
    local _synack="tcp flags & (fin | syn | rst | ack) == 0x12"
    local _q_out _cips="" _reply_addr="" _public=""
    _q_out=$(_zapret2_jhash_queue_expr reply "$QNUM")

    nft delete table ip "$TABLE" 2>/dev/null || true
    nft delete table ip6 "$TABLE" 2>/dev/null || true
    nft add table ip "$TABLE" || return 1
    nft "add chain ip $TABLE predefrag { type filter hook output priority -401; policy accept; }" || return 1
    nft "add rule ip $TABLE predefrag meta mark and $FWMARK != 0x00000000 counter notrack" || return 1

    nft "add chain ip $TABLE postrouting { type filter hook postrouting priority srcnat + 1; policy accept; }" || return 1
    if [ "$IS_BRIDGE" = true ]; then
        _public="${DADDR/ip daddr/ct original ip daddr}"
        if [ "$IS_PRECISE" = true ] && [ -n "$CONTAINER" ]; then
            local _try _tries="${V6_WAIT_CONTAINER:-1}"
            for ((_try = 0; _try < _tries; _try++)); do
                _cips=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{"\n"}}{{end}}' "$CONTAINER" 2>/dev/null | awk 'NF' | paste -sd ',' -) || true
                [ -z "$_cips" ] || break
                [ "$((_try + 1))" -ge "$_tries" ] || sleep 1
            done
            [ -n "$_cips" ] || { echo "Zapret2 v6: адрес контейнера не определён" >&2; return 1; }
            _reply_addr="ct reply ip saddr { $_cips } "
        fi
        iface_accept postrouting iifname || return 1
        iface_accept postrouting oifname || return 1
        nft "add rule ip $TABLE postrouting meta iif != 0 meta mark and $FWMARK == 0x00000000 meta l4proto tcp ${_reply_addr}${_public}ct direction reply ct reply proto-src $V6_WORKER_PORT ct original proto-dst $PORT ${_synack} counter ${_q_out}" || return 1
    else
        iface_accept postrouting oifname || return 1
        nft "add rule ip $TABLE postrouting meta mark and $FWMARK == 0x00000000 ${SADDR}tcp sport $PORT ${_synack} counter ${_q_out}" || return 1
        if [ "${IPV6:-false}" = true ]; then
            local _q_out6; _q_out6=$(_zapret2_jhash_queue_expr reply "$QNUM" ip6)
            nft add table ip6 "$TABLE" || return 1
            nft "add chain ip6 $TABLE predefrag { type filter hook output priority -401; policy accept; }" || return 1
            nft "add rule ip6 $TABLE predefrag meta mark and $FWMARK != 0x00000000 counter notrack" || return 1
            nft "add chain ip6 $TABLE postrouting { type filter hook postrouting priority srcnat + 1; policy accept; }" || return 1
            iface_accept postrouting oifname ip6 || return 1
            nft "add rule ip6 $TABLE postrouting meta mark and $FWMARK == 0x00000000 tcp sport $PORT ${_synack} counter ${_q_out6}" || return 1
        fi
    fi
}

zapret2_v6_worker_port() {
    local _ports; _ports=$(zapret2_worker_ports)
    case "$_ports" in
        *,*) echo "{ ${_ports//,/, } }" ;;
        *) echo "$_ports" ;;
    esac
}

zapret2_v6_apply_nft() (
    local TABLE="$ZAPRET2_NFT_TABLE" PORT QNUM FWMARK="$ZAPRET2_FWMARK"
    local IS_BRIDGE=false IS_PRECISE=false CONTAINER="${DETECTED_CONTAINER:-}"
    local IPV6=false SADDR DADDR V6_WORKER_PORT
    zapret2_ipv6_enabled && IPV6=true
    PORT=$(zapret2_nft_port_spec); QNUM=$(zapret2_queue_spec)
    V6_WORKER_PORT=$(zapret2_v6_worker_port)
    SADDR=$(zapret2_ip_match saddr); DADDR=$(zapret2_ip_match daddr)
    zapret2_is_bridge_target && IS_BRIDGE=true
    [ "${DETECT_BRIDGE_STRATEGY:-simple}" != precise ] || IS_PRECISE=true
    iface_accept() { _zapret2_iface_accept "$TABLE" "$1" "$2" "${3:-ip}"; }
    _zapret2_v6_rules
)

zapret2_v5_apply_nft() (
    local TABLE="$ZAPRET2_NFT_TABLE" PORT QNUM FWMARK="$ZAPRET2_FWMARK"
    local CT_MARK="0x00040000" COMBINED_MARK BYPASS_MATCH="$ZAPRET2_BYPASS_MATCH"
    local IOS_MODE="$ZAPRET2_V5_IOS" IOS_MARK=0x00080000 IOS_FP SYN_MATCH
    local IS_BRIDGE=false IS_PRECISE=false CONTAINER="${DETECTED_CONTAINER:-}"
    local IPV6=false SADDR DADDR V4_IN_MATCH V4_OUT_MATCH
    zapret2_ipv6_enabled && IPV6=true
    printf -v COMBINED_MARK '0x%08x' "$(( FWMARK | CT_MARK ))"
    PORT=$(zapret2_nft_port_spec); QNUM=$(zapret2_queue_spec)
    IOS_FP=$(zapret2_ios_fingerprint)
    SYN_MATCH='tcp flags & (fin | syn | rst | ack) == syn'
    SADDR=$(zapret2_ip_match saddr); DADDR=$(zapret2_ip_match daddr)
    V4_IN_MATCH=$(zapret2_v5_bytes_match original); V4_OUT_MATCH=$(zapret2_v5_bytes_match reply)
    zapret2_is_bridge_target && IS_BRIDGE=true
    [ "${DETECT_BRIDGE_STRATEGY:-simple}" != precise ] || IS_PRECISE=true
    iface_accept() { _zapret2_iface_accept "$TABLE" "$1" "$2" "${3:-ip}"; }
    _zapret2_v4_rules
)

zapret2_v4_apply_nft() (
    local TABLE="$ZAPRET2_NFT_TABLE" PORT QNUM FWMARK="$ZAPRET2_FWMARK"
    local CT_MARK="0x00040000" COMBINED_MARK BYPASS_MATCH="$ZAPRET2_BYPASS_MATCH"
    local IOS_MODE="$ZAPRET2_V4_IOS" IOS_MARK=0x00080000 IOS_FP SYN_MATCH
    local IS_BRIDGE=false IS_PRECISE=false CONTAINER="${DETECTED_CONTAINER:-}"
    local IPV6=false SADDR DADDR V4_IN_MATCH V4_OUT_MATCH
    zapret2_ipv6_enabled && IPV6=true
    printf -v COMBINED_MARK '0x%08x' "$(( FWMARK | CT_MARK ))"
    PORT=$(zapret2_nft_port_spec); QNUM=$(zapret2_queue_spec)
    IOS_FP=$(zapret2_ios_fingerprint)
    SYN_MATCH='tcp flags & (fin | syn | rst | ack) == syn'
    SADDR=$(zapret2_ip_match saddr); DADDR=$(zapret2_ip_match daddr)
    V4_IN_MATCH=$(zapret2_v4_bytes_match original); V4_OUT_MATCH=$(zapret2_v4_bytes_match reply)
    zapret2_is_bridge_target && IS_BRIDGE=true
    [ "${DETECT_BRIDGE_STRATEGY:-simple}" != precise ] || IS_PRECISE=true
    iface_accept() { _zapret2_iface_accept "$TABLE" "$1" "$2" "${3:-ip}"; }
    _zapret2_v4_rules
)

zapret2_write_nft_script() {
    local _nft_script="$1"
    local _ct_mark="0x00040000"
    local _ios_mark="0x00080000" _ios_fp
    local _pre_ios="" _post_ios="" _fwd_ios="" _pre_ios6="" _post_ios6=""
    _ios_fp=$(zapret2_ios_fingerprint)
    # В v3 и v3.1 обработка общая для всех клиентов: отдельные правила iOS не нужны.
    if [ "$ZAPRET2_PROFILE" != v3 ] && [ "$ZAPRET2_PROFILE" != v3.1 ] && [ "$ZAPRET2_PROFILE" != v6 ]; then
        case "$ZAPRET2_IOS" in
            bypass|exclude)
                _pre_ios=$(printf '%s\n' \
                    'nft "add rule ip $TABLE prerouting ${DADDR}tcp dport $PORT $SYN_MATCH $IOS_FP counter ct mark set $IOS_MARK"' \
                    'nft "add rule ip $TABLE prerouting ct mark $IOS_MARK counter accept"')
                _post_ios='nft "add rule ip $TABLE postrouting ct mark $IOS_MARK counter accept"'
                _pre_ios6=$(printf '%s\n' \
                    'nft "add rule ip6 $TABLE prerouting tcp dport $PORT $SYN_MATCH $IOS_FP counter ct mark set $IOS_MARK"' \
                    'nft "add rule ip6 $TABLE prerouting ct mark $IOS_MARK counter accept"')
                _post_ios6='nft "add rule ip6 $TABLE postrouting ct mark $IOS_MARK counter accept"'
                _fwd_ios=$(printf '%s\n' \
                    'nft "add rule ip $TABLE forward ${DADDR_MATCH}meta l4proto tcp ct direction original ct original proto-dst $PORT $SYN_MATCH $IOS_FP counter ct mark set $IOS_MARK"' \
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
# MTPROXYL_TCP_PORTS=$(zapret2_public_ports)
set -e
${_z2_dyn}

TABLE="${ZAPRET2_NFT_TABLE}"
FWMARK="${ZAPRET2_FWMARK}"
PORT="$(zapret2_nft_port_spec)"
BRIDGE_PRE_PORT="$(if [ "$_is_bridge" = "true" ]; then zapret2_v3_bridge_nft_port_spec; else zapret2_nft_port_spec; fi)"
QNUM="$(zapret2_queue_spec)"
PROFILE=${ZAPRET2_PROFILE}
IPV6=$(zapret2_ipv6_enabled && echo true || echo false)
V3_RULES_REV=${ZAPRET2_V3_RULES_REV}
V31_RULES_REV=${ZAPRET2_V31_RULES_REV}
ZAPRET2_V31_FB=${ZAPRET2_V31_FB}
V4_RULES_REV=${ZAPRET2_V4_RULES_REV}
V5_RULES_REV=${ZAPRET2_V5_RULES_REV}
V6_RULES_REV=${ZAPRET2_V6_RULES_REV}
$([ "$ZAPRET2_PROFILE" != v6 ] || printf 'V6_WORKER_PORT="%s"' "$(zapret2_v6_worker_port)")
V4_IN_MATCH="$(if [ "$ZAPRET2_PROFILE" = v5 ]; then zapret2_v5_bytes_match original; else zapret2_v4_bytes_match original; fi)"
V4_OUT_MATCH="$(if [ "$ZAPRET2_PROFILE" = v5 ]; then zapret2_v5_bytes_match reply; else zapret2_v4_bytes_match reply; fi)"
V3_IN_MATCH="$(if [ "$ZAPRET2_PROFILE" = v3.1 ]; then zapret2_v31_bytes_match original; else zapret2_v3_bytes_match original; fi)"
V3_OUT_MATCH="$(if [ "$ZAPRET2_PROFILE" = v3.1 ]; then zapret2_v31_bytes_match reply; else zapret2_v3_bytes_match reply; fi)"
CT_MARK="${_ct_mark}"
COMBINED_MARK="${_combined_mark}"
# iOS: exclude — мимо очереди, split — только дробление ServerHello,
# normal — общая обработка профиля; в v3/v3.1 обрабатываются все клиенты.
IOS_MODE="$(case "$ZAPRET2_PROFILE" in v3|v3.1|v6) echo all ;; v4) echo "$ZAPRET2_V4_IOS" ;; v5) echo "$ZAPRET2_V5_IOS" ;; *) echo "$ZAPRET2_IOS" ;; esac)"
IOS_MARK="${_ios_mark}"
IOS_FP="${_ios_fp}"
# Мимо очереди — только пакеты с данными: FIN/SYN/RST нужны самому nfqws2,
# иначе его conntrack держит закрытые соединения живыми (см. lib/nft.sh).
BYPASS_MATCH="${ZAPRET2_BYPASS_MATCH}"
# v3/v3.1: очередь только на новые рукопожатия и ответ на них.
SYN_MATCH="tcp flags & (fin | syn | rst | ack) == syn"
SYNACK_MATCH="tcp flags & (syn | ack) == syn,ack"
# Потолок пакетов соединения в очереди (ZAPRET2_QUEUE_LIMIT); пусто — нет.
LIMIT_MATCH="$(zapret2_limit_match)"
if [ "\$PROFILE" = v3 ] || [ "\$PROFILE" = v3.1 ] || [ "\$PROFILE" = v6 ]; then LIMIT_MATCH=""; fi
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
    local _chain="\$1" _dir="\$2" _fam="\${3:-ip}" _if
    [ -n "\$EXCLUDE_IFACES" ] || return 0
    for _if in \$EXCLUDE_IFACES; do
        [ -n "\$_if" ] || continue
        nft "add rule \$_fam \$TABLE \$_chain \$_dir \"\$_if\" counter accept"
    done
}

# Файл в sysctl.d отрабатывает при загрузке, но параметр могли поменять
# руками — задаём его на каждый старт.
sysctl -w net.ipv4.tcp_tw_reuse=${ZAPRET2_TW_REUSE_VALUE} >/dev/null 2>&1 || true
[ "\$PROFILE" != v3.1 ] || sysctl -w net.netfilter.nf_conntrack_tcp_be_liberal=0 >/dev/null 2>&1 || true
$(declare -f _zapret2_enable_conntrack_accounting)
$(declare -f _zapret2_conntrack_targets)
$(declare -f _zapret2_apply_conntrack_tuning)
$(declare -f _zapret2_jhash_queue_expr)
$(declare -f _zapret2_v3_queue_rules)
$(declare -f _zapret2_v31_invalid_rules)
$([ "$ZAPRET2_PROFILE" != v4 ] && [ "$ZAPRET2_PROFILE" != v5 ] || declare -f _zapret2_v4_rules)
if [ "\$PROFILE" = v3 ] || [ "\$PROFILE" = v3.1 ] || [ "\$PROFILE" = v4 ] || [ "\$PROFILE" = v5 ]; then
    _zapret2_enable_conntrack_accounting || {
        echo "Zapret2: не удалось включить учёт пакетов conntrack" >&2
        exit 1
    }
    _zapret2_apply_conntrack_tuning || true
fi

$([ "$ZAPRET2_PROFILE" != v6 ] || declare -f _zapret2_v6_rules)
if [ "\$PROFILE" = v6 ]; then
    modprobe nfnetlink_queue 2>/dev/null || true
    V6_WAIT_CONTAINER=30
    _zapret2_v6_rules
    $(zapret2_start_exec_lines)
    exit \$?
fi
if [ "\$PROFILE" = v4 ] || [ "\$PROFILE" = v5 ]; then
    V4_WAIT_CONTAINER=30
    _zapret2_v4_rules
    $(zapret2_start_exec_lines)
    exit \$?
fi

nft delete table ip "\$TABLE" 2>/dev/null || true
nft delete table ip6 "\$TABLE" 2>/dev/null || true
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
    if [ "\$PROFILE" != v3.1 ]; then
        nft "add chain ip \$TABLE prerouting { type filter hook prerouting priority mangle; policy accept; }"
        iface_accept prerouting iifname
        nft "add rule ip \$TABLE prerouting \${DADDR}tcp dport \$BRIDGE_PRE_PORT ct state invalid counter drop"
    fi
    iface_accept forward iifname
    iface_accept forward oifname
${_fwd_ios}
    if [ "\$PROFILE" = v3 ] || [ "\$PROFILE" = v3.1 ]; then
        _zapret2_v3_queue_rules "\$TABLE" forward "\${DADDR_MATCH}ct direction original meta mark and \$FWMARK == 0x00000000 meta l4proto tcp ct original proto-dst \$PORT " original "\$V3_IN_MATCH" "\$QNUM"
        nft "add chain ip \$TABLE postrouting { type filter hook postrouting priority srcnat + 1; policy accept; }"
        iface_accept postrouting iifname
        iface_accept postrouting oifname
        _zapret2_v3_queue_rules "\$TABLE" postrouting "meta iif != 0 ct direction reply meta mark and \$FWMARK == 0x00000000 meta l4proto tcp \${REPLY_ADDR}ct original proto-dst \$PORT " reply "\$V3_OUT_MATCH" "\$QNUM"
        if [ "\$PROFILE" = v3.1 ]; then
            _zapret2_v31_invalid_rules "\$TABLE" "\$FWMARK" "\$DADDR" "\$BRIDGE_PRE_PORT" "\$QNUM" true
        fi
    else
        [ "\$PROFILE" != v1 ] || nft "add rule ip \$TABLE forward \$BYPASS_MATCH ct mark \$CT_MARK counter accept"
        [ -z "\$LIMIT_MATCH" ] || nft "add rule ip \$TABLE forward \$LIMIT_MATCH counter accept"
        nft "add rule ip \$TABLE forward \${DADDR_MATCH}ct direction original meta mark and \$FWMARK == 0x00000000 meta l4proto tcp ct original proto-dst \$PORT counter queue num \$QNUM bypass"
        nft "add rule ip \$TABLE forward \${SADDR_MATCH}ct direction reply meta mark and \$FWMARK == 0x00000000 meta l4proto tcp ct original proto-dst \$PORT counter queue num \$QNUM bypass"
    fi
else
    nft "add chain ip \$TABLE postrouting { type filter hook postrouting priority srcnat + 1; policy accept; }"
    iface_accept postrouting oifname
${_post_ios}
    if [ "\$PROFILE" = v3 ] || [ "\$PROFILE" = v3.1 ]; then
        _zapret2_v3_queue_rules "\$TABLE" postrouting "meta mark and \$FWMARK == 0x00000000 \${SADDR}tcp sport \$PORT " reply "\$V3_OUT_MATCH" "\$QNUM"
    else
        [ "\$PROFILE" != v1 ] || nft "add rule ip \$TABLE postrouting \$BYPASS_MATCH ct mark \$CT_MARK counter accept"
        [ -z "\$LIMIT_MATCH" ] || nft "add rule ip \$TABLE postrouting \$LIMIT_MATCH counter accept"
        nft "add rule ip \$TABLE postrouting meta mark and \$FWMARK == 0x00000000 \${SADDR}tcp sport \$PORT counter queue num \$QNUM bypass"
    fi

    nft "add chain ip \$TABLE prerouting { type filter hook prerouting priority mangle; policy accept; }"
    { [ "\$PROFILE" = v3 ] || [ "\$PROFILE" = v3.1 ]; } || nft "add rule ip \$TABLE prerouting \${DADDR}tcp dport \$PORT ct state invalid counter drop"
    iface_accept prerouting iifname
${_pre_ios}
    if [ "\$PROFILE" = v3.1 ]; then
        _zapret2_v31_invalid_rules "\$TABLE" "\$FWMARK" "\$DADDR" "\$PORT" "\$QNUM" false
        _zapret2_v3_queue_rules "\$TABLE" prerouting "meta mark and \$FWMARK == 0x00000000 \${DADDR}tcp dport \$PORT " original "\$V3_IN_MATCH" "\$QNUM"
    elif [ "\$PROFILE" = v3 ]; then
        nft "add rule ip \$TABLE prerouting \${DADDR}tcp dport \$PORT ct state invalid counter drop"
        _zapret2_v3_queue_rules "\$TABLE" prerouting "meta mark and \$FWMARK == 0x00000000 \${DADDR}tcp dport \$PORT " original "\$V3_IN_MATCH" "\$QNUM"
    else
        [ "\$PROFILE" != v1 ] || nft "add rule ip \$TABLE prerouting \$BYPASS_MATCH ct mark \$CT_MARK counter accept"
        [ -z "\$LIMIT_MATCH" ] || nft "add rule ip \$TABLE prerouting \$LIMIT_MATCH counter accept"
        nft "add rule ip \$TABLE prerouting meta mark and \$FWMARK == 0x00000000 \${DADDR}tcp dport \$PORT counter queue num \$QNUM bypass"
    fi
    if [ "\$IPV6" = true ]; then
        nft add table ip6 "\$TABLE"
        nft "add chain ip6 \$TABLE predefrag { type filter hook output priority -401; policy accept; }"
        if [ "\$PROFILE" = v1 ]; then
            nft "add rule ip6 \$TABLE predefrag meta mark \$COMBINED_MARK counter accept"
            nft "add chain ip6 \$TABLE output { type route hook output priority mangle; policy accept; }"
            nft "add rule ip6 \$TABLE output meta mark and \$COMBINED_MARK == \$COMBINED_MARK ct mark set \$CT_MARK counter accept"
        fi
        nft "add rule ip6 \$TABLE predefrag meta mark and \$FWMARK != 0x00000000 counter notrack"
        nft "add chain ip6 \$TABLE postrouting { type filter hook postrouting priority srcnat + 1; policy accept; }"
        iface_accept postrouting oifname ip6
${_post_ios6}
        if [ "\$PROFILE" = v3 ] || [ "\$PROFILE" = v3.1 ]; then
            _zapret2_v3_queue_rules "\$TABLE" postrouting "meta mark and \$FWMARK == 0x00000000 tcp sport \$PORT " reply "\$V3_OUT_MATCH" "\$QNUM" ip6
        else
            [ "\$PROFILE" != v1 ] || nft "add rule ip6 \$TABLE postrouting \$BYPASS_MATCH ct mark \$CT_MARK counter accept"
            [ -z "\$LIMIT_MATCH" ] || nft "add rule ip6 \$TABLE postrouting \$LIMIT_MATCH counter accept"
            nft "add rule ip6 \$TABLE postrouting meta mark and \$FWMARK == 0x00000000 tcp sport \$PORT counter queue num \$QNUM bypass"
        fi
        nft "add chain ip6 \$TABLE prerouting { type filter hook prerouting priority mangle; policy accept; }"
        { [ "\$PROFILE" = v3 ] || [ "\$PROFILE" = v3.1 ]; } || nft "add rule ip6 \$TABLE prerouting tcp dport \$PORT ct state invalid counter drop"
        iface_accept prerouting iifname ip6
${_pre_ios6}
        if [ "\$PROFILE" = v3.1 ]; then
            _zapret2_v31_invalid_rules "\$TABLE" "\$FWMARK" "" "\$PORT" "\$QNUM" false ip6
            _zapret2_v3_queue_rules "\$TABLE" prerouting "meta mark and \$FWMARK == 0x00000000 tcp dport \$PORT " original "\$V3_IN_MATCH" "\$QNUM" ip6
        elif [ "\$PROFILE" = v3 ]; then
            nft "add rule ip6 \$TABLE prerouting tcp dport \$PORT ct state invalid counter drop"
            _zapret2_v3_queue_rules "\$TABLE" prerouting "meta mark and \$FWMARK == 0x00000000 tcp dport \$PORT " original "\$V3_IN_MATCH" "\$QNUM" ip6
        else
            [ "\$PROFILE" != v1 ] || nft "add rule ip6 \$TABLE prerouting \$BYPASS_MATCH ct mark \$CT_MARK counter accept"
            [ -z "\$LIMIT_MATCH" ] || nft "add rule ip6 \$TABLE prerouting \$LIMIT_MATCH counter accept"
            nft "add rule ip6 \$TABLE prerouting meta mark and \$FWMARK == 0x00000000 tcp dport \$PORT counter queue num \$QNUM bypass"
        fi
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

    local _unit="${ZAPRET2_UNIT_DIR:-/etc/systemd/system}/${ZAPRET2_SERVICE}"
    cat > "$_unit" << EOF
[Unit]
Description=MTProxyL Zapret2 MTProto fix
After=${_unit_after}
Wants=${_unit_wants}

[Service]
Type=simple
ExecStart=$_nft_script
ExecStopPost=-/usr/sbin/nft delete table ip ${ZAPRET2_NFT_TABLE}
ExecStopPost=-/usr/sbin/nft delete table ip6 ${ZAPRET2_NFT_TABLE}
SuccessExitStatus=143
Restart=on-failure
RestartSec=2
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

    chmod 644 "$_unit" || return 1
    systemctl daemon-reload || return 1
    systemctl reset-failed "${ZAPRET2_SERVICE}" 2>/dev/null || true
    log_success "Служба создана: ${ZAPRET2_SERVICE}"

    # В bridge/precise IP контейнера может смениться — watcher переналожит
    # правила (он перезапускает именно zapret2-службу, если она активна).
    if _bridge_watch_needed && ! systemctl is-active "$BRIDGE_WATCH_UNIT" &>/dev/null; then
        install_bridge_watch_service
    fi
}

# true, если цель живёт в Docker bridge и трафик идёт через forward,
# а не через pre/postrouting хоста.
zapret2_is_bridge_target() {
    case "${ZAPRET2_HOOK:-auto}" in
        forward) return 0 ;;
        host)    return 1 ;;
    esac
    [ "${DETECTED_NETWORK_MODE:-host}" = "bridge" ] || [ "${NFT_HOOK:-input}" = "forward" ]
}

# Безопасные цели nf_conntrack_max и hashsize по объёму RAM:
_zapret2_conntrack_targets() {
    local _mem_kb _max=131072 _bkt=32768
    _mem_kb=$(awk '/^MemTotal:/{print $2; exit}' /proc/meminfo 2>/dev/null || echo 0)
    if [ "${_mem_kb:-0}" -ge 15728640 ]; then
        _max=2097152; _bkt=524288
    elif [ "${_mem_kb:-0}" -ge 6291456 ]; then
        _max=1048576; _bkt=262144
    elif [ "${_mem_kb:-0}" -ge 2621440 ]; then
        _max=524288; _bkt=131072
    elif [ "${_mem_kb:-0}" -ge 1048576 ]; then
        _max=262144; _bkt=65536
    fi
    printf '%s %s\n' "$_max" "$_bkt"
}

# Тюнинг conntrack: поднимаем лимит и хэш-таблицу только если ниже цели,
# снижаем таймауты established (3600с вместо 5 суток) и time_wait (60с) только если выше.
_zapret2_apply_conntrack_tuning() {
    local _hash="${ZAPRET2_HASH_FILE:-/sys/module/nf_conntrack/parameters/hashsize}"
    local _tgt_max _tgt_bkt _cur_max _cur_bkt _cur_est _cur_tw
    local _want_est="${ZAPRET2_CT_ESTABLISHED_VALUE:-3600}"
    local _want_tw="${ZAPRET2_CT_TIME_WAIT_VALUE:-60}"
    read -r _tgt_max _tgt_bkt <<< "$(_zapret2_conntrack_targets)"

    _cur_max=$(sysctl -n net.netfilter.nf_conntrack_max 2>/dev/null || true)
    if [[ "$_cur_max" =~ ^[0-9]+$ ]] && [ "$_cur_max" -lt "$_tgt_max" ]; then
        sysctl -w "net.netfilter.nf_conntrack_max=${_tgt_max}" >/dev/null 2>&1 || true
    fi
    _cur_bkt=$(sysctl -n net.netfilter.nf_conntrack_buckets 2>/dev/null || true)
    if [[ "$_cur_bkt" =~ ^[0-9]+$ ]] && [ "$_cur_bkt" -lt "$_tgt_bkt" ] && [ -w "$_hash" ] && [ /proc/self/ns/net -ef /proc/1/ns/net ]; then
        printf '%s\n' "$_tgt_bkt" > "$_hash" 2>/dev/null || true
    fi
    _cur_est=$(sysctl -n net.netfilter.nf_conntrack_tcp_timeout_established 2>/dev/null || true)
    if [[ "$_cur_est" =~ ^[0-9]+$ ]] && [ "$_cur_est" -gt "$_want_est" ]; then
        sysctl -w "net.netfilter.nf_conntrack_tcp_timeout_established=${_want_est}" >/dev/null 2>&1 || true
    fi
    _cur_tw=$(sysctl -n net.netfilter.nf_conntrack_tcp_timeout_time_wait 2>/dev/null || true)
    if [[ "$_cur_tw" =~ ^[0-9]+$ ]] && [ "$_cur_tw" -gt "$_want_tw" ]; then
        sysctl -w "net.netfilter.nf_conntrack_tcp_timeout_time_wait=${_want_tw}" >/dev/null 2>&1 || true
    fi
}

# Кладёт tcp_tw_reuse=1 и тюнинг conntrack, применяет сразу. Именно sysctl -w,
# а не --system: последний перечитал бы все файлы и откатил чужие правки на ходу.
zapret2_apply_sysctl() {
    modprobe nf_conntrack 2>/dev/null || true
    local _save_orig=false
    if [ -z "$ZAPRET2_ORIG_TW_REUSE" ]; then
        ZAPRET2_ORIG_TW_REUSE=$(sysctl -n net.ipv4.tcp_tw_reuse 2>/dev/null || echo "2")
        _save_orig=true
    fi
    local _cur_max _cur_bkt _cur_est _cur_tw _tgt_max _tgt_bkt
    _cur_max=$(sysctl -n net.netfilter.nf_conntrack_max 2>/dev/null || true)
    _cur_bkt=$(sysctl -n net.netfilter.nf_conntrack_buckets 2>/dev/null || true)
    _cur_est=$(sysctl -n net.netfilter.nf_conntrack_tcp_timeout_established 2>/dev/null || true)
    _cur_tw=$(sysctl -n net.netfilter.nf_conntrack_tcp_timeout_time_wait 2>/dev/null || true)
    if [ -z "$ZAPRET2_ORIG_CT_BKT" ] && [[ "$_cur_bkt" =~ ^[0-9]+$ ]]; then
        ZAPRET2_ORIG_CT_BKT="$_cur_bkt"; _save_orig=true
    fi
    if [ -z "$ZAPRET2_ORIG_CT_MAX" ] && [[ "$_cur_max" =~ ^[0-9]+$ ]]; then
        ZAPRET2_ORIG_CT_MAX="$_cur_max"; _save_orig=true
    fi
    if [ -z "$ZAPRET2_ORIG_CT_ESTAB" ] && [[ "$_cur_est" =~ ^[0-9]+$ ]]; then
        ZAPRET2_ORIG_CT_ESTAB="$_cur_est"; _save_orig=true
    fi
    if [ -z "$ZAPRET2_ORIG_CT_TW" ] && [[ "$_cur_tw" =~ ^[0-9]+$ ]]; then
        ZAPRET2_ORIG_CT_TW="$_cur_tw"; _save_orig=true
    fi
    [ "$_save_orig" = false ] || save_nft_settings || return 1

    read -r _tgt_max _tgt_bkt <<< "$(_zapret2_conntrack_targets)"
    local _eff_max="$_tgt_max" _eff_bkt="$_tgt_bkt"
    local _eff_est="${ZAPRET2_CT_ESTABLISHED_VALUE:-3600}"
    local _eff_tw="${ZAPRET2_CT_TIME_WAIT_VALUE:-60}"
    [[ "$_cur_max" =~ ^[0-9]+$ ]] && [ "$_cur_max" -gt "$_eff_max" ] && _eff_max="$_cur_max"
    [[ "$_cur_bkt" =~ ^[0-9]+$ ]] && [ "$_cur_bkt" -gt "$_eff_bkt" ] && _eff_bkt="$_cur_bkt"
    [[ "$_cur_est" =~ ^[0-9]+$ ]] && [ "$_cur_est" -lt "$_eff_est" ] && _eff_est="$_cur_est"
    [[ "$_cur_tw" =~ ^[0-9]+$ ]] && [ "$_cur_tw" -lt "$_eff_tw" ] && _eff_tw="$_cur_tw"

    log_info "Параметры ядра: переиспользование портов за NAT и тюнинг conntrack"

    cat > "$ZAPRET2_SYSCTL_FILE" << SYSEOF
# MTProxyL: параметры ядра для zapret2
# Переиспользование сокета в TIME_WAIT: без этого клиенты за NAT, получившие
# недавно освободившийся порт, висят на SYN до таймаута.
net.ipv4.tcp_tw_reuse = ${ZAPRET2_TW_REUSE_VALUE}
SYSEOF
    if [[ "$_cur_max" =~ ^[0-9]+$ ]]; then
        cat >> "$ZAPRET2_SYSCTL_FILE" << SYSEOF
# Тюнинг conntrack: запас по таблице и укороченные таймауты вместо 5 суток по умолчанию.
net.netfilter.nf_conntrack_max = ${_eff_max}
net.netfilter.nf_conntrack_tcp_timeout_established = ${_eff_est}
net.netfilter.nf_conntrack_tcp_timeout_time_wait = ${_eff_tw}
SYSEOF
    fi
    chmod 644 "$ZAPRET2_SYSCTL_FILE"
    log_success "Записан ${ZAPRET2_SYSCTL_FILE}"

    if [ -d "$(dirname "$ZAPRET2_MODPROBE_CT_FILE")" ] && [[ "$_cur_bkt" =~ ^[0-9]+$ ]]; then
        printf '# MTProxyL: размер хэш-таблицы conntrack\noptions nf_conntrack hashsize=%s\n' "$_eff_bkt" > "$ZAPRET2_MODPROBE_CT_FILE"
        chmod 644 "$ZAPRET2_MODPROBE_CT_FILE"
    fi

    _zapret2_apply_conntrack_tuning || true
    if [[ "$_cur_max" =~ ^[0-9]+$ ]]; then
        log_success "conntrack: max=$(sysctl -n net.netfilter.nf_conntrack_max 2>/dev/null) buckets=$(sysctl -n net.netfilter.nf_conntrack_buckets 2>/dev/null) established=$(sysctl -n net.netfilter.nf_conntrack_tcp_timeout_established 2>/dev/null)s time_wait=$(sysctl -n net.netfilter.nf_conntrack_tcp_timeout_time_wait 2>/dev/null)s"
    fi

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
    [ -f "$ZAPRET2_SYSCTL_FILE" ] || [ -f "$ZAPRET2_MODPROBE_CT_FILE" ] || return 0
    rm -f "$ZAPRET2_SYSCTL_FILE" "$ZAPRET2_MODPROBE_CT_FILE"
    sysctl -w "net.ipv4.tcp_tw_reuse=${ZAPRET2_ORIG_TW_REUSE:-2}" &>/dev/null || true
    [ -z "$ZAPRET2_ORIG_CT_MAX" ] || sysctl -w "net.netfilter.nf_conntrack_max=${ZAPRET2_ORIG_CT_MAX}" &>/dev/null || true
    [ -z "$ZAPRET2_ORIG_CT_ESTAB" ] || sysctl -w "net.netfilter.nf_conntrack_tcp_timeout_established=${ZAPRET2_ORIG_CT_ESTAB}" &>/dev/null || true
    [ -z "$ZAPRET2_ORIG_CT_TW" ] || sysctl -w "net.netfilter.nf_conntrack_tcp_timeout_time_wait=${ZAPRET2_ORIG_CT_TW}" &>/dev/null || true
    ZAPRET2_ORIG_TW_REUSE=""
    local _hash="${ZAPRET2_HASH_FILE:-/sys/module/nf_conntrack/parameters/hashsize}"
    if [[ "$ZAPRET2_ORIG_CT_BKT" =~ ^[0-9]+$ ]] && [ -w "$_hash" ] && [ /proc/self/ns/net -ef /proc/1/ns/net ] &&
        [ "$(cat "$_hash")" != "$ZAPRET2_ORIG_CT_BKT" ]; then
        printf '%s\n' "$ZAPRET2_ORIG_CT_BKT" > "$_hash" || log_warn "Не удалось восстановить hashsize"
    fi
    ZAPRET2_ORIG_CT_BKT=""
    ZAPRET2_ORIG_CT_MAX=""
    ZAPRET2_ORIG_CT_ESTAB=""
    ZAPRET2_ORIG_CT_TW=""
    log_success "Параметры ядра zapret2 сняты"
}

# Правила «пропустить мимо очереди» для исключённых интерфейсов. Ставятся
# первыми в цепочке: до них трафик туннеля успевал попасть в очередь, и
# nfqws2 корёжил чужой HTTPS вместе с нашим.
_zapret2_iface_accept() {
    local _table="$1" _chain="$2" _dir="$3" _fam="${4:-ip}" _if
    [ -n "${ZAPRET2_EXCLUDE_IFACES:-}" ] || return 0
    for _if in $ZAPRET2_EXCLUDE_IFACES; do
        [ -n "$_if" ] || continue
        nft "add rule $_fam $_table $_chain $_dir \"$_if\" counter accept"
    done
}

# Сначала те же команды прогоняются в пустом сетевом пространстве: таблица
# снимается целиком, и правило с ошибкой оставило бы очередь без правил.
zapret2_apply_nft() {
    if [ "${ZAPRET2_ADDITIONAL:-false}" != true ]; then
        zapret2_check_ports "$(zapret2_public_ports)" && zapret2_check_primary_queue || return 1
    fi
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
    [ "${ZAPRET2_ADDITIONAL:-false}" = true ] || zapret2_apply_sysctl
    [ "$ZAPRET2_PROFILE" != v3.1 ] || sysctl -w net.netfilter.nf_conntrack_tcp_be_liberal=0 >/dev/null 2>&1 || true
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

    if [ "$ZAPRET2_PROFILE" = v6 ]; then
        modprobe nfnetlink_queue 2>/dev/null || true
        zapret2_v6_apply_nft
        return
    fi
    if [ "$ZAPRET2_PROFILE" = v5 ]; then zapret2_v5_apply_nft; return; fi
    if [ "$ZAPRET2_PROFILE" = v4 ]; then zapret2_v4_apply_nft; return; fi
    nft delete table ip "$_table" 2>/dev/null || true
    nft delete table ip6 "$_table" 2>/dev/null || true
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
        local _is_v3x=false
        { [ "$ZAPRET2_PROFILE" = v3 ] || [ "$ZAPRET2_PROFILE" = v3.1 ]; } && _is_v3x=true
        if [ "$ZAPRET2_PROFILE" != v3.1 ]; then
            local _public_ip; _public_ip=$(zapret2_ip_match daddr)
            nft "add chain ip $_table prerouting { type filter hook prerouting priority mangle; policy accept; }" || return 1
            _zapret2_iface_accept "$_table" prerouting iifname
            nft "add rule ip $_table prerouting ${_public_ip}tcp dport ${_port} ct state invalid counter drop" || return 1
        fi
        _zapret2_iface_accept "$_table" forward iifname
        _zapret2_iface_accept "$_table" forward oifname
        local -a _fwd_rules=()
        if [ "$_is_v3x" != true ]; then
            case "$ZAPRET2_IOS" in
                bypass|exclude)
                    _fwd_rules+=("${_daddr_match}meta l4proto tcp ct original proto-dst ${_port} ${_syn_match} ${_ios_fp} counter ct mark set ${_ios_mark}")
                    _fwd_rules+=("${_daddr_match}ct mark ${_ios_mark} counter accept")
                    _fwd_rules+=("${_saddr_match}ct mark ${_ios_mark} counter accept")
                    ;;
            esac
        fi
        for _r in "${_fwd_rules[@]}"; do nft "add rule ip $_table forward $_r"; done
        if [ "$_is_v3x" = true ]; then
            local _in_m _out_m
            if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
                _in_m=$(zapret2_v31_bytes_match original); _out_m=$(zapret2_v31_bytes_match reply)
            else
                _in_m=$(zapret2_v3_bytes_match original); _out_m=$(zapret2_v3_bytes_match reply)
            fi
            _zapret2_v3_queue_rules "$_table" forward "${_daddr_match}ct direction original meta mark and $_fwmark == 0x00000000 meta l4proto tcp ct original proto-dst ${_port} " original "$_in_m" "$(zapret2_queue_spec)" || return 1
            nft "add chain ip $_table postrouting { type filter hook postrouting priority srcnat + 1; policy accept; }" || return 1
            _zapret2_iface_accept "$_table" postrouting iifname
            _zapret2_iface_accept "$_table" postrouting oifname
            _zapret2_v3_queue_rules "$_table" postrouting "meta iif != 0 ct direction reply meta mark and $_fwmark == 0x00000000 meta l4proto tcp ${_reply_addr}ct original proto-dst ${_port} " reply "$_out_m" "$(zapret2_queue_spec)" || return 1
            if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
                local _br_pre_port _br_da
                _br_pre_port=$(zapret2_v3_bridge_nft_port_spec)
                _br_da=$(zapret2_ip_match daddr)
                _zapret2_v31_invalid_rules "$_table" "$_fwmark" "$_br_da" "$_br_pre_port" "$(zapret2_queue_spec)" true || return 1
            fi
        else
            [ "$ZAPRET2_PROFILE" != v1 ] || nft "add rule ip $_table forward ${ZAPRET2_BYPASS_MATCH} ct mark ${_ct_mark} counter accept"
            [ -z "$(zapret2_limit_match)" ] || nft "add rule ip $_table forward $(zapret2_limit_match) counter accept"
            nft "add rule ip $_table forward ${_daddr_match}ct direction original meta mark and $_fwmark == 0x00000000 meta l4proto tcp ct original proto-dst ${_port} counter queue num $(zapret2_queue_spec) bypass"
            nft "add rule ip $_table forward ${_saddr_match}ct direction reply meta mark and $_fwmark == 0x00000000 meta l4proto tcp ct original proto-dst ${_port} counter queue num $(zapret2_queue_spec) bypass"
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

    local _is_v3x=false _in_m="" _out_m=""
    if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
        _is_v3x=true
        _in_m=$(zapret2_v31_bytes_match original); _out_m=$(zapret2_v31_bytes_match reply)
    elif [ "$ZAPRET2_PROFILE" = v3 ]; then
        _is_v3x=true
        _in_m=$(zapret2_v3_bytes_match original); _out_m=$(zapret2_v3_bytes_match reply)
    fi

    local -a _pre_rules=() _post_rules=()
    if [ "$_is_v3x" != true ]; then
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
    if [ "$_is_v3x" = true ]; then
        _zapret2_v3_queue_rules "$_table" postrouting "meta mark and $_fwmark == 0x00000000 ${_sa}tcp sport ${_port} " reply "$_out_m" "$(zapret2_queue_spec)" || return 1
    else
        [ "$ZAPRET2_PROFILE" != v1 ] || nft "add rule ip $_table postrouting ${ZAPRET2_BYPASS_MATCH} ct mark ${_ct_mark} counter accept"
        [ -z "$(zapret2_limit_match)" ] || nft "add rule ip $_table postrouting $(zapret2_limit_match) counter accept"
        nft "add rule ip $_table postrouting meta mark and $_fwmark == 0x00000000 ${_sa}tcp sport ${_port} counter queue num $(zapret2_queue_spec) bypass"
    fi

    nft "add chain ip $_table prerouting { type filter hook prerouting priority mangle; policy accept; }"
    [ "$_is_v3x" = true ] || nft "add rule ip $_table prerouting ${_da}tcp dport ${_port} ct state invalid counter drop"
    _zapret2_iface_accept "$_table" prerouting iifname
    for _r in "${_pre_rules[@]}"; do nft "add rule ip $_table prerouting $_r"; done
    if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
        _zapret2_v31_invalid_rules "$_table" "$_fwmark" "$_da" "$_port" "$(zapret2_queue_spec)" false || return 1
        _zapret2_v3_queue_rules "$_table" prerouting "meta mark and $_fwmark == 0x00000000 ${_da}tcp dport ${_port} " original "$_in_m" "$(zapret2_queue_spec)" || return 1
    elif [ "$ZAPRET2_PROFILE" = v3 ]; then
        nft "add rule ip $_table prerouting ${_da}tcp dport ${_port} ct state invalid counter drop" || return 1
        _zapret2_v3_queue_rules "$_table" prerouting "meta mark and $_fwmark == 0x00000000 ${_da}tcp dport ${_port} " original "$_in_m" "$(zapret2_queue_spec)" || return 1
    else
        [ "$ZAPRET2_PROFILE" != v1 ] || nft "add rule ip $_table prerouting ${ZAPRET2_BYPASS_MATCH} ct mark ${_ct_mark} counter accept"
        [ -z "$(zapret2_limit_match)" ] || nft "add rule ip $_table prerouting $(zapret2_limit_match) counter accept"
        nft "add rule ip $_table prerouting meta mark and $_fwmark == 0x00000000 ${_da}tcp dport ${_port} counter queue num $(zapret2_queue_spec) bypass"
    fi

    if zapret2_ipv6_enabled; then
        nft add table ip6 "$_table"
        nft "add chain ip6 $_table predefrag { type filter hook output priority -401; policy accept; }"
        if [ "$ZAPRET2_PROFILE" = v1 ]; then
            nft "add rule ip6 $_table predefrag meta mark ${_combined_mark} counter accept"
            nft "add chain ip6 $_table output { type route hook output priority mangle; policy accept; }"
            nft "add rule ip6 $_table output meta mark and ${_combined_mark} == ${_combined_mark} ct mark set ${_ct_mark} counter accept"
        fi
        nft "add rule ip6 $_table predefrag meta mark and $_fwmark != 0x00000000 counter notrack"
        nft "add chain ip6 $_table postrouting { type filter hook postrouting priority srcnat + 1; policy accept; }"
        _zapret2_iface_accept "$_table" postrouting oifname ip6
        if [ "$_is_v3x" != true ] && { [ "$ZAPRET2_IOS" = bypass ] || [ "$ZAPRET2_IOS" = exclude ]; }; then
            nft "add rule ip6 $_table postrouting ct mark ${_ios_mark} counter accept"
        fi
        if [ "$_is_v3x" = true ]; then
            _zapret2_v3_queue_rules "$_table" postrouting "meta mark and $_fwmark == 0x00000000 tcp sport ${_port} " reply "$_out_m" "$(zapret2_queue_spec)" ip6 || return 1
        else
            [ "$ZAPRET2_PROFILE" != v1 ] || nft "add rule ip6 $_table postrouting ${ZAPRET2_BYPASS_MATCH} ct mark ${_ct_mark} counter accept"
            [ -z "$(zapret2_limit_match)" ] || nft "add rule ip6 $_table postrouting $(zapret2_limit_match) counter accept"
            nft "add rule ip6 $_table postrouting meta mark and $_fwmark == 0x00000000 tcp sport ${_port} counter queue num $(zapret2_queue_spec) bypass"
        fi
        nft "add chain ip6 $_table prerouting { type filter hook prerouting priority mangle; policy accept; }"
        [ "$_is_v3x" = true ] || nft "add rule ip6 $_table prerouting tcp dport ${_port} ct state invalid counter drop"
        _zapret2_iface_accept "$_table" prerouting iifname ip6
        if [ "$_is_v3x" != true ] && { [ "$ZAPRET2_IOS" = bypass ] || [ "$ZAPRET2_IOS" = exclude ]; }; then
            nft "add rule ip6 $_table prerouting tcp dport ${_port} ${_syn_match} ${_ios_fp} counter ct mark set ${_ios_mark}"
            nft "add rule ip6 $_table prerouting ct mark ${_ios_mark} counter accept"
        fi
        if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
            _zapret2_v31_invalid_rules "$_table" "$_fwmark" "" "$_port" "$(zapret2_queue_spec)" false ip6 || return 1
            _zapret2_v3_queue_rules "$_table" prerouting "meta mark and $_fwmark == 0x00000000 tcp dport ${_port} " original "$_in_m" "$(zapret2_queue_spec)" ip6 || return 1
        elif [ "$ZAPRET2_PROFILE" = v3 ]; then
            nft "add rule ip6 $_table prerouting tcp dport ${_port} ct state invalid counter drop" || return 1
            _zapret2_v3_queue_rules "$_table" prerouting "meta mark and $_fwmark == 0x00000000 tcp dport ${_port} " original "$_in_m" "$(zapret2_queue_spec)" ip6 || return 1
        else
            [ "$ZAPRET2_PROFILE" != v1 ] || nft "add rule ip6 $_table prerouting ${ZAPRET2_BYPASS_MATCH} ct mark ${_ct_mark} counter accept"
            [ -z "$(zapret2_limit_match)" ] || nft "add rule ip6 $_table prerouting $(zapret2_limit_match) counter accept"
            nft "add rule ip6 $_table prerouting meta mark and $_fwmark == 0x00000000 tcp dport ${_port} counter queue num $(zapret2_queue_spec) bypass"
        fi
    fi

    local _ip_note=" ip=все"
    [ -n "$_sa" ] && _ip_note=" ip=${ZAPRET2_FILTER_IP}"
    local _if_note=""
    [ -n "${ZAPRET2_EXCLUDE_IFACES:-}" ] && _if_note=" кроме: ${ZAPRET2_EXCLUDE_IFACES}"
    log_success "NFT таблица ${_table} применена (порты=${_port} qnum=$(zapret2_queue_spec)${_ip_note}${_if_note})"
}

zapret2_reapply_network() {
    [ "${ZAPRET2_APPLIED:-false}" = true ] || return 0
    local _tmp
    _tmp=$(mktemp "${ZAPRET2_START_SCRIPT}.XXXXXX") || return 1
    if ! zapret2_write_nft_script "$_tmp" || ! zapret2_replace_start_script "$_tmp"; then
        rm -f "$_tmp"; return 1
    fi
    rm -f "$_tmp"
    zapret2_write_service 2>/dev/null || true
    if systemctl is-active --quiet "$ZAPRET2_SERVICE" 2>/dev/null; then
        systemctl restart "$ZAPRET2_SERVICE" && sleep 1 && systemctl is-active --quiet "$ZAPRET2_SERVICE" || return 1
        log_success "Zapret2: правила обновлены"
    else
        nft delete table ip6 "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
    fi
}

zapret2_remove_nft() {
    nft delete table ip "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
    nft delete table ip6 "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
    log_success "NFT таблица ${ZAPRET2_NFT_TABLE} удалена"
}

zapret2_start() { nft_with_port_lock _zapret2_start; }

_zapret2_start() {
    if [ ! -x "$ZAPRET2_BIN" ]; then
        log_error "Бинарник nfqws2 не найден: ${ZAPRET2_BIN}"
        return 1
    fi
    zapret2_check_ports "$(zapret2_public_ports)" && zapret2_check_primary_queue || return 1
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

zapret2_stop() { nft_with_port_lock _zapret2_stop; }

_zapret2_stop() {
    systemctl stop "$ZAPRET2_SERVICE" 2>/dev/null || true
    systemctl disable "$ZAPRET2_SERVICE" 2>/dev/null || true
    nft delete table ip "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
    nft delete table ip6 "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
    ZAPRET2_SERVICE_ENABLED="false"
    save_nft_settings 2>/dev/null || true
    log_success "zapret2 остановлен"
}

zapret2_cleanup_failed_install() {
    systemctl stop "$ZAPRET2_SERVICE" 2>/dev/null || true
    systemctl disable "$ZAPRET2_SERVICE" 2>/dev/null || true


    nft delete table ip "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
    nft delete table ip6 "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
    if ! zapret2_have_instances; then
        zapret2_remove_sysctl
        zapret2_wscale_opt_remove
    fi

    rm -f "/etc/systemd/system/${ZAPRET2_SERVICE}"
    rm -f "/usr/local/sbin/mtproxyl-zapret2-start.sh"
    systemctl daemon-reload 2>/dev/null || true
    systemctl reset-failed "$ZAPRET2_SERVICE" 2>/dev/null || true

    ZAPRET2_APPLIED="false"
    ZAPRET2_SERVICE_ENABLED="false"
    save_nft_settings

    log_success "Следы неудачной установки zapret2 очищены"
}

zapret2_start_existing() { nft_with_port_lock _zapret2_start_existing; }

_zapret2_start_existing() {
    if [ ! -x "$ZAPRET2_BIN" ]; then
        log_error "Zapret2 не установлен — используйте установку Zapret2"
        return 1
    fi

    zapret2_check_ports "$(zapret2_public_ports)" && zapret2_check_primary_queue || return 1
    zapret2_write_lua && zapret2_write_conf || return 1
    if [ ! -f "/etc/systemd/system/${ZAPRET2_SERVICE}" ] && [ -w "/etc/systemd/system" ] &&
        [ "${ZAPRET2_START_SCRIPT}" = "/usr/local/sbin/mtproxyl-zapret2-start.sh" ]; then
        zapret2_write_service || {
            return 1
        }
    fi
    local _tmp_start
    _tmp_start=$(mktemp "${ZAPRET2_START_SCRIPT}.XXXXXX") || {
        return 1
    }
    if ! zapret2_write_nft_script "$_tmp_start" || ! bash -n "$_tmp_start" ||
        ! zapret2_replace_start_script "$_tmp_start"; then
        rm -f "$_tmp_start"
        return 1
    fi
    rm -f "$_tmp_start"
    zapret2_apply_nft || {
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
        nft delete table ip6 "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
        ZAPRET2_APPLIED="false"
        ZAPRET2_SERVICE_ENABLED="false"
        save_nft_settings
        log_error "zapret2 не запустился"
        journalctl -u "$ZAPRET2_SERVICE" -n 10 --no-pager 2>/dev/null || true
        return 1
    fi
}

zapret2_update_config() { nft_with_port_lock _zapret2_update_config; }

_zapret2_update_config() {
    if [ "${ZAPRET2_APPLIED:-false}" != "true" ]; then
        log_warn "Zapret2 не установлен"
        return 1
    fi
    zapret2_check_ports "$(zapret2_public_ports)" || return 1

    zapret2_write_lua || { log_error "Не удалось записать Lua для Zapret2"; return 1; }
    # Останавливаем текущий экземпляр перед проверкой занятости NFQUEUE —
    # иначе он сам же держит свою очередь, и она ложно кажется занятой.
    systemctl stop "$ZAPRET2_SERVICE" 2>/dev/null || true
    zapret2_have_instances || pkill -x nfqws2 2>/dev/null || true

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
        nft delete table ip6 "${ZAPRET2_NFT_TABLE}" 2>/dev/null || true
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
    if [ "$ZAPRET2_PROFILE" = v3 ] || [ "$ZAPRET2_PROFILE" = v3.1 ] || [ "$ZAPRET2_PROFILE" = v4 ] || [ "$ZAPRET2_PROFILE" = v5 ]; then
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

zapret2_refresh_if_needed() { nft_with_port_lock _zapret2_refresh_if_needed; }

_zapret2_refresh_if_needed() {
    if [ -x "$ZAPRET2_BIN" ] && { [ "${ZAPRET2_APPLIED:-false}" = true ] || zapret2_have_instances; }; then
        zapret2_download_bundle "" upgrade || return 1
    fi
    # Снимок нужен до первого запуска обновлённого start.sh.
    if [ "${ZAPRET2_APPLIED:-false}" = true ] || zapret2_have_instances; then
        if ! grep -q '^net[.]netfilter[.]nf_conntrack_max' "$ZAPRET2_SYSCTL_FILE" 2>/dev/null; then
            zapret2_apply_sysctl || return 1
        fi
        _zapret2_refresh_instances || return 1
    fi
    if [ "${ZAPRET2_APPLIED:-false}" != "true" ]; then
        if [ "${_ZAPRET2_V31_MIGRATED:-false}" = "true" ] && [ -f "$NFT_CONF" ]; then
            save_nft_settings 2>/dev/null || true
            _ZAPRET2_V31_MIGRATED=false
        fi
        return 0
    fi
    local _script="$ZAPRET2_START_SCRIPT"
    local _want_qnum _active=false _need_profile_reload=false
    _want_qnum=$(zapret2_queue_spec)
    systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null && _active=true

    # При смене числа очередей (1q -> Nq) при активной службе идём через
    # zapret2_update_config, чтобы проверить занятость нового диапазона очередей.
    if [ "$_active" = true ] && ! grep -qxF "QNUM=\"${_want_qnum}\"" "$_script" 2>/dev/null; then
        log_info "Zapret2: экземпляров nfqws2 — $(zapret2_instance_count), очереди ${_want_qnum}"
        zapret2_update_config || return 1
        _ZAPRET2_V31_MIGRATED=false
        return 0
    fi

    if ! zapret2_nft_profile_current "$ZAPRET2_PROFILE" ||
        { [ "$_active" = true ] && ! grep -q '^# MTPROXYL_TCP_PORTS=' "$_script"; } ||
        { [ "$ZAPRET2_PROFILE" = v3.1 ] && [ "${_ZAPRET2_V31_MIGRATED:-false}" = "true" ]; } ||
        { [ -f "$(zapret2_exclude_file)" ] && ! zapret2_exclude_attached; }; then
        _need_profile_reload=true
    fi
    if [ "$_need_profile_reload" = true ]; then
        zapret2_set_profile "$ZAPRET2_PROFILE" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN" || return 1
        _ZAPRET2_V31_MIGRATED=false
    elif [ "${_ZAPRET2_V31_MIGRATED:-false}" = "true" ] && [ -f "$NFT_CONF" ]; then
        save_nft_settings 2>/dev/null || true
        _ZAPRET2_V31_MIGRATED=false
    fi

    [ "$_active" = true ] || return 0
    zapret2_conntrack_acct || return 1
    zapret2_refresh_lua || return 1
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

zapret2_install() { nft_with_port_lock _zapret2_install; }

_zapret2_install() {
    echo ""
    echo -e "  ${BRIGHT_CYAN}${BOLD}Zapret2 MTProto fix${NC}"
    echo ""
    echo -e "  ${DIM}Серверный обход для MTProto прокси.${NC}"
    echo -e "  ${DIM}Метод: disorder + badsum + TCP window control.${NC}"
    echo -e "  ${DIM}Работает на сервере — клиент ничего не ставит.${NC}"
    echo ""
    echo -e "  ${BOLD}Текущие параметры:${NC}"
    echo -e "    Профиль:     ${ZAPRET2_PROFILE}"
    if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
        echo -e "    окно:        ${ZAPRET2_V31_HOLD}"
        echo -e "    PAWS:        ${ZAPRET2_V31_TOTAL} (сегмент ${ZAPRET2_V31_SEG})"
        echo -e "    фрагмент:    ${ZAPRET2_V31_CHOP} (предел ${ZAPRET2_V31_SH_LIMIT})"
        echo -e "    без TS:      ${ZAPRET2_V31_NOTS}, fallback=$([ "$ZAPRET2_V31_FB" = 1 ] && echo вкл || echo выкл)"
    elif [ "$ZAPRET2_PROFILE" = v6 ]; then
        echo "    Без дополнительных параметров"
    elif [ "$ZAPRET2_PROFILE" = v5 ]; then
        echo -e "    burst:       ${ZAPRET2_V5_BURST} (${ZAPRET2_V5_BURST_WINDOW}/${ZAPRET2_V5_WINDOW} мс)"
        echo -e "    фрагмент:    ${ZAPRET2_V5_SH_CHOP} (предел ${ZAPRET2_V5_SH_LIMIT})"
    elif [ "$ZAPRET2_PROFILE" = v4 ]; then
        echo -e "    окно/ACK:    ${ZAPRET2_V4_WIN}/${ZAPRET2_V4_ACK_WIN}"
        echo -e "    PAWS:        ${ZAPRET2_V4_TOTAL_MIN}–${ZAPRET2_V4_TOTAL_MAX}"
        echo -e "    фрагмент:    ${ZAPRET2_V4_SPLIT}"
    elif [ "$ZAPRET2_PROFILE" = v3 ]; then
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

    zapret2_check_ports "$(zapret2_public_ports)" && zapret2_check_primary_queue || return 1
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

    zapret2_autoconfigure_scope

    zapret2_write_conf
    if ! zapret2_write_lua; then
        log_error "Не удалось записать Lua для Zapret2"
        zapret2_cleanup_failed_install || true
        return 1
    fi
    zapret2_write_service
    # До запуска: стартовый скрипт службы сам выставит tw_reuse, и прежнее
    # значение после него уже не узнать.
    zapret2_apply_sysctl

    if ! zapret2_start; then
        log_warn "zapret2 не запустился — выполняю откат"

        zapret2_cleanup_failed_install || true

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

zapret2_remove() { nft_with_port_lock _zapret2_remove; }

_zapret2_remove() {
    if [ "${ZAPRET2_APPLIED:-false}" != "true" ] && ! zapret2_has_residue; then
        log_info "Zapret2 не установлен"; return 0
    fi
    echo ""
    echo -e "  ${RED}${BOLD}Удаление Zapret2 MTProto fix${NC}"
    echo ""
    local _yn; read_line _yn "  ${BOLD}Продолжить? [y/N]:${NC} "
    [[ "$_yn" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }

    zapret2_stop
    if ! zapret2_have_instances; then
        zapret2_remove_sysctl
        zapret2_wscale_opt_remove
    fi
    systemctl disable "$ZAPRET2_SERVICE" 2>/dev/null || true
    rm -f "/etc/systemd/system/${ZAPRET2_SERVICE}"
    rm -f "/usr/local/sbin/mtproxyl-zapret2-start.sh"
    if ! zapret2_have_instances && ! nft_limiter_in_effect; then
        remove_bridge_watch_service 2>/dev/null || true
    fi
    systemctl daemon-reload 2>/dev/null || true
    rm -f -- "$ZAPRET2_CONF" "${ZAPRET2_CONF%.conf}"-*.conf
    if ! zapret2_have_instances; then
        rm -rf -- "$ZAPRET2_DIR" "$ZAPRET2_ETC_DIR"
    fi

    ZAPRET2_APPLIED="false"
    ZAPRET2_SERVICE_ENABLED="false"
    save_nft_settings

    log_success "Zapret2 MTProto fix удалён"
}

zapret2_check_wscale() {
    local _show_only="${1:-false}"
    local _max_allowed=1399

    if [ "$ZAPRET2_PROFILE" = v3.1 ]; then
        echo ""
        echo -e "  ${BOLD}=== Zapret2 v3.1 ===${NC}"
        echo -e "  Профиль v3.1: окно ${ZAPRET2_V31_HOLD}, PAWS ${ZAPRET2_V31_TOTAL}/${ZAPRET2_V31_SEG}, фрагмент ${ZAPRET2_V31_CHOP}, nots=${ZAPRET2_V31_NOTS}, fb=${ZAPRET2_V31_FB}"
        echo -e "  ${DIM}Окно TCP ACK и wscale для этого профиля не используются.${NC}"
        return 0
    fi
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
    if [ "$ZAPRET2_PROFILE" = v6 ]; then
        echo "  Zapret2 v6: отдельная настройка окна не требуется"
        return 0
    fi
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

# ── Отдельные службы Zapret2 по публичному TCP-порту ───────────
zapret2_instances_dir() {
    printf '%s\n' "${ZAPRET2_INSTANCE_DIR:-$ZAPRET2_ETC_DIR/instances}"
}

zapret2_instance_unit() {
    printf 'mtproxyl-zapret2@%s.service\n' "$1"
}

zapret2_instance_active_or_enabled() {
    local _unit
    _unit=$(zapret2_instance_unit "$1")
    systemctl is-active "$_unit" &>/dev/null || systemctl is-enabled "$_unit" &>/dev/null ||
        nft list table ip "MTProtoL_$1" &>/dev/null
}

zapret2_have_instances() {
    local _profile
    for _profile in "$(zapret2_instances_dir)"/*/profile; do
        [ ! -f "$_profile" ] || return 0
    done
    return 1
}

zapret2_check_ports() {
    local _ports="$1" _selected="${2:-}" _used _overlap _file _port
    if nft_limiter_in_effect; then
        _used=$(nft_limiter_ports)
        _used+=",$(nft_saved_ports "$NFT_SCRIPT_FILE" || true)"
        if _overlap=$(nft_overlapping_port "$_ports" "$_used"); then
            log_error "TCP-порт $_overlap уже занят SYN-лимитером"
            return 1
        fi
    fi
    if [ -n "$_selected" ] && { [ "${ZAPRET2_APPLIED:-false}" = true ] || zapret2_in_effect ||
            nft list table ip "$ZAPRET2_NFT_TABLE" &>/dev/null; }; then
        _used=$(zapret2_public_ports)
        _used+=",$(nft_saved_ports "$ZAPRET2_START_SCRIPT" || true)"
        if _overlap=$(nft_overlapping_port "$_ports" "$_used"); then
            log_error "TCP-порт $_overlap уже занят основным экземпляром Zapret2"
            return 1
        fi
    fi
    for _file in "$(zapret2_instances_dir)"/*/profile; do
        [ -f "$_file" ] || continue
        _port=${_file%/profile}; _port=${_port##*/}
        [ "$_port" != "$_selected" ] || continue
        if _overlap=$(nft_overlapping_port "$_ports" "$_port"); then
            log_error "TCP-порт $_overlap уже назначен экземпляру Zapret2 :$_port"
            return 1
        fi
    done
    return 0
}

zapret2_check_primary_queue() {
    local _file _reserved _end=$(( ZAPRET2_QNUM + $(zapret2_instance_count) - 1 ))
    for _file in "$(zapret2_instances_dir)"/*/queue; do
        [ -f "$_file" ] || continue
        read -r _reserved < "$_file" || continue
        [[ "$_reserved" =~ ^[0-9]{1,5}$ ]] || continue
        if (( ZAPRET2_QNUM <= _reserved + 15 && _end >= _reserved )); then
            log_error "Диапазон NFQUEUE основного Zapret2 пересекается с дополнительным экземпляром"
            return 1
        fi
    done
    return 0
}

zapret2_instance_queue() {
    local _queue _file _reserved
    for ((_queue=1000; _queue<=65520; _queue+=16)); do
        for _file in "$(zapret2_instances_dir)"/*/queue; do
            [ -f "$_file" ] || continue
            read -r _reserved < "$_file" || continue
            [ "$_reserved" != "$_queue" ] || continue 2
        done
        zapret2_range_in_use "$_queue" 16 && continue
        if (( _queue + 15 < ZAPRET2_QNUM || _queue >= ZAPRET2_QNUM + 16 )); then
            echo "$_queue"
            return 0
        fi
    done
    log_error "Свободный диапазон NFQUEUE для Zapret2 не найден"
    return 1
}

zapret2_instance_status() {
    local _format="${1:-}" _file _port _profile _active _sep=""
    [ "$_format" != --json ] || printf '['
    for _file in "$(zapret2_instances_dir)"/*/profile; do
        [ -f "$_file" ] || continue
        _port=${_file%/profile}; _port=${_port##*/}
        _port=$(nft_normalize_port "$_port") || continue
        read -r _profile < "$_file" || continue
        _active=false
        systemctl is-active "$(zapret2_instance_unit "$_port")" &>/dev/null && _active=true
        if [ "$_format" = --json ]; then
            printf '%s{"port":%s,"profile":"%s","service_active":%s}' "$_sep" "$_port" "$(json_escape "$_profile")" "$_active"
            _sep=,
        else
            printf '  :%s  %s  %s\n' "$_port" "$_profile" "$([ "$_active" = true ] && echo работает || echo остановлен)"
        fi
    done
    if [ "$_format" = --json ]; then printf ']\n'; fi
}

zapret2_instance_start() (
    local _port="$1" _dir="$2" _profile _queue _unit
    zapret2_check_ports "$_port" "$_port" || return 1
    _unit=$(zapret2_instance_unit "$_port")
    if systemctl is-active "$_unit" &>/dev/null; then
        systemctl enable "$_unit" >/dev/null
        return
    fi
    if [ ! -x "$ZAPRET2_BIN" ]; then
        zapret2_download_bundle || return 1
    fi
    read -r _profile < "$_dir/profile" || return 1
    if [ ! -f "$_dir/queue" ]; then
        _queue=$(zapret2_instance_queue) || return 1
        printf '%s\n' "$_queue" > "$_dir/queue" || return 1
    else
        read -r _queue < "$_dir/queue" || return 1
    fi
    if zapret2_range_in_use "$_queue" 16; then
        log_error "Диапазон NFQUEUE экземпляра :$_port занят (начиная с $_queue)"
        return 1
    fi
    zapret2_apply_sysctl || return 1
    _zapret2_instance_run "$_port" "$_dir" "$_profile" "$_queue" start
)

_zapret2_refresh_instances() {
    local _file _dir _port _queue _profile _unit
    for _file in "$(zapret2_instances_dir)"/*/profile; do
        [ -f "$_file" ] && read -r _profile < "$_file" || continue
        case "$_profile" in v3|v3.1|v4|v5|v6) ;; *) continue ;; esac
        _dir=${_file%/*}
        _port=${_dir##*/}
        [[ "$_port" =~ ^[0-9]+$ ]] && [ -f "$_dir/start.sh" ] || continue
        # На старых nft пересобираем и дополнительные службы с несовместимым диапазоном.
        if [ "$_profile" = v3.1 ] ||
            { grep -Eq '^QNUM="[0-9]+-[0-9]+"' "$_dir/start.sh" && ! zapret2_jhash_queue_supported; }; then
            read -r _queue < "$_dir/queue" && [[ "$_queue" =~ ^[0-9]+$ ]] || return 1
            _zapret2_instance_run "$_port" "$_dir" "$_profile" "$_queue" refresh || return 1
        elif [ "$_profile" = v3 ]; then
            _unit=$(zapret2_instance_unit "$_port")
            systemctl is-active "$_unit" &>/dev/null || continue
            ZAPRET2_PROFILE=v3 ZAPRET2_LUA="$_dir/mtproto.lua" ZAPRET2_SERVICE="$_unit" zapret2_refresh_lua || return 1
        fi
    done
}

_zapret2_instance_run() (
    local _port="$1" _dir="$2" _profile="$3" _queue="$4" _unit
    _unit=$(zapret2_instance_unit "$_port")
    local ZAPRET2_HOOK="$ZAPRET2_HOOK"
    if [ "$ZAPRET2_HOOK" = auto ] && web_is_enabled && web_layout_is_split &&
        [ "$_port" = "$(web_public_port)" ]; then
        ZAPRET2_HOOK=host
    fi
    local ZAPRET2_PORT="$_port" ZAPRET2_EXTRA_PORTS="" ZAPRET2_PROFILE="$_profile"
    local ZAPRET2_QNUM="$_queue" ZAPRET2_SERVICE="$_unit" ZAPRET2_NFT_TABLE="MTProtoL_$_port"
    local ZAPRET2_ETC_DIR="$_dir" ZAPRET2_CONF="$_dir/mtproto.conf" ZAPRET2_START_SCRIPT="$_dir/start.sh"
    local ZAPRET2_DEBUG_LOG="$_dir/nfqws2.log" ZAPRET2_LUA="$_dir/mtproto.lua" ZAPRET2_ADDITIONAL=true
    if [ "$5" = refresh ]; then
        ZAPRET2_APPLIED=true
        _zapret2_set_profile "$_profile" "$ZAPRET2_V2_WIN" "$ZAPRET2_V2_LEN"
        return
    fi
    zapret2_write_lua && zapret2_write_conf && zapret2_write_service || return 1
    if zapret2_apply_nft && systemctl start "$_unit" && systemctl enable "$_unit" >/dev/null; then
        sleep 1
        if systemctl is-active "$_unit" &>/dev/null; then
            log_success "Экземпляр Zapret2 :$_port запущен ($_profile)"
            return 0
        fi
    fi
    zapret2_instance_stop "$_port" || true
    log_error "Экземпляр Zapret2 :$_port не запустился"
    return 1
)

zapret2_instance_stop() {
    local _port="$1" _unit
    _unit=$(zapret2_instance_unit "$_port")
    if [ -f "${ZAPRET2_UNIT_DIR:-/etc/systemd/system}/$_unit" ]; then systemctl stop "$_unit" || return 1; fi
    if systemctl is-enabled "$_unit" &>/dev/null; then systemctl disable "$_unit" >/dev/null || return 1; fi
    if nft list table ip "MTProtoL_$_port" &>/dev/null; then nft delete table ip "MTProtoL_$_port" || return 1; fi
    if nft list table ip6 "MTProtoL_$_port" &>/dev/null; then nft delete table ip6 "MTProtoL_$_port" || return 1; fi
}

zapret2_instance_remove() {
    local _port="$1" _dir="$2"
    zapret2_instance_stop "$_port" || return 1
    rm -f -- "${ZAPRET2_UNIT_DIR:-/etc/systemd/system}/$(zapret2_instance_unit "$_port")" || return 1
    systemctl daemon-reload || return 1
    rm -rf -- "$_dir" || return 1
    if ! zapret2_have_instances && [ "${ZAPRET2_APPLIED:-false}" != true ]; then
        zapret2_remove_sysctl
        save_nft_settings || return 1
        if ! nft_limiter_in_effect; then remove_bridge_watch_service; fi
    fi
}

zapret2_instance_command() {
    case "${1:-}" in
        status) zapret2_instance_status "${2:-}" ;;
        add|start|stop|remove) nft_with_port_lock _zapret2_instance_command "$@" ;;
        *) log_error "Использование: nft zapret2-instance add PORT PROFILE | start/stop/remove PORT | status [--json]"; return 1 ;;
    esac
}

_zapret2_instance_command() {
    local _action="$1" _port _dir _profile="${3:-}"
    _port=$(nft_normalize_port "${2:-}") || { log_error "Укажите TCP-порт от 1 до 65535"; return 1; }
    _dir="$(zapret2_instances_dir)/$_port"
    if [ "$_action" = add ]; then
        [ "$#" -eq 3 ] || { log_error "Использование: nft zapret2-instance add PORT PROFILE"; return 1; }
        case "$_profile" in v1|v2|v3|v3.1|v4|v5|v6) ;; *) log_error "Недопустимый профиль Zapret2: $_profile"; return 1 ;; esac
        [ ! -f "$_dir/profile" ] || { log_error "Экземпляр Zapret2 :$_port уже существует"; return 1; }
        zapret2_check_ports "$_port" "$_port" || return 1
        mkdir -p "$_dir" || return 1
        printf '%s\n' "$_profile" > "$_dir/profile" || return 1
        log_success "Добавлен экземпляр Zapret2 :$_port ($_profile)"
        return 0
    fi
    [ "$#" -eq 2 ] || { log_error "Использование: nft zapret2-instance $_action PORT"; return 1; }
    [ -f "$_dir/profile" ] || { log_error "Экземпляр Zapret2 :$_port не найден"; return 1; }
    case "$_action" in
        start) zapret2_instance_start "$_port" "$_dir" ;;
        stop) zapret2_instance_stop "$_port" ;;
        remove) zapret2_instance_remove "$_port" "$_dir" ;;
    esac
}

# ── Полная очистка zapret2 при удалении MTProxyL ──────────────
zapret2_full_cleanup() {
    local _file _dir _port
    for _file in "$(zapret2_instances_dir)"/*/profile; do
        [ -f "$_file" ] || continue
        _dir=${_file%/profile}; _port=${_dir##*/}
        zapret2_instance_remove "$_port" "$_dir" || return 1
    done
    if [ "${ZAPRET2_APPLIED:-false}" = "true" ] || [ -d "$ZAPRET2_DIR" ] || systemctl is-active "$ZAPRET2_SERVICE" &>/dev/null; then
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


# Совместимость для модулей, подключающих lib/zapret2.sh отдельно от lib/zapret2_lua.sh.
if ! declare -F zapret2_write_lua >/dev/null 2>&1 && [ -f "${BASH_SOURCE[0]%/*}/zapret2_lua.sh" ]; then
    source "${BASH_SOURCE[0]%/*}/zapret2_lua.sh"
fi
