#!/bin/bash
# MTProxyL — гео-блокировка по странам (IPv4 + IPv6)

GEOBLOCK_CACHE_DIR="${INSTALL_DIR}/geoblock"
GEOBLOCK_IPSET_PREFIX="mtproxyl_"
GEOBLOCK_COMMENT="mtproxyl-geoblock"
GEOBLOCK_LOCAL_COMMENT="${GEOBLOCK_COMMENT}-local"
GEOBLOCK_SERVICE="mtproxyl-geoblock"
GEOBLOCK_UNIT="/etc/systemd/system/${GEOBLOCK_SERVICE}.service"
GEOBLOCK_LOCAL_CIDRS=("127.0.0.0/8" "10.0.0.0/8" "172.16.0.0/12" "192.168.0.0/16")
GEOBLOCK_LOCAL_CIDRS6=("::1/128" "fe80::/10" "fc00::/7")

# Блокировку xtables держат соседи: zapret2 и synlimit движка правят те же
# таблицы. Без ожидания вызов просто падает, а правило молча не применяется.
_IPT_WAIT=""
_ipt() {
    if [ -z "$_IPT_WAIT" ]; then
        if iptables -w 5 -n -L INPUT >/dev/null 2>&1; then _IPT_WAIT="wait"; else _IPT_WAIT="no"; fi
    fi
    if [ "$_IPT_WAIT" = "wait" ]; then iptables -w 5 "$@"; else iptables "$@"; fi
}

_IP6T_WAIT=""
_ip6t() {
    if [ -z "$_IP6T_WAIT" ]; then
        if ip6tables -w 5 -n -L INPUT >/dev/null 2>&1; then _IP6T_WAIT="wait"; else _IP6T_WAIT="no"; fi
    fi
    if [ "$_IP6T_WAIT" = "wait" ]; then ip6tables -w 5 "$@"; else ip6tables "$@"; fi
}

_geoblock_bind_is_v6() {
    [ -n "${PROXY_BIND_IP:-}" ] && [[ "$PROXY_BIND_IP" == *:* ]]
}

_geoblock_v4_enabled() {
    command -v iptables &>/dev/null || return 1
    _geoblock_bind_is_v6 && return 1
    return 0
}

_geoblock_v6_enabled() {
    command -v ip6tables &>/dev/null || return 1
    if [ -n "${PROXY_BIND_IP:-}" ] && ! _geoblock_bind_is_v6; then
        return 1
    fi
    ip6tables -n -L INPUT >/dev/null 2>&1
}

_geoblock_ipt() {
    local -a _dest=()
    if [ -n "${PROXY_BIND_IP:-}" ] && ! _geoblock_bind_is_v6; then
        _dest=(-d "$PROXY_BIND_IP")
    fi
    _ipt "$@" "${_dest[@]}"
}

_geoblock_ip6t() {
    local -a _dest=()
    if _geoblock_bind_is_v6; then
        _dest=(-d "$PROXY_BIND_IP")
    fi
    _ip6t "$@" "${_dest[@]}"
}

# Дамп забираем в переменную, а не в конвейер: iptables-save большой, а
# `| grep -q` обрывает его на первом совпадении. При включённом pipefail
# SIGPIPE у iptables-save становится статусом всего конвейера, и найденное
# правило считалось бы отсутствующим.
_ipt_dump() {
    command -v iptables &>/dev/null || return 1
    iptables-save 2>/dev/null || true
}

_ip6t_dump() {
    command -v ip6tables &>/dev/null || return 1
    ip6tables-save 2>/dev/null || true
}

geoblock_ports() {
    local _proxy="${PROXY_PORT:-443}" _web="" _proxy_printed="false"
    if ! declare -F mtproto_is_enabled >/dev/null || mtproto_is_enabled; then
        printf '%s\n' "$_proxy"
        _proxy_printed="true"
    fi
    if declare -F web_is_enabled >/dev/null && web_is_enabled \
        && { web_frontend_is_direct || ! mtproto_is_enabled; }; then
        _web=$(web_public_port 2>/dev/null)
        [ -z "$_web" ] || { [ "$_proxy_printed" = "true" ] && [ "$_web" = "$_proxy" ]; } \
            || printf '%s\n' "$_web"
    fi
}

geoblock_ports_label() {
    geoblock_ports | sort -nu | paste -sd, -
}

_ensure_ipset() {
    command -v ipset &>/dev/null && return 0
    log_info "Установка ipset..."
    _wait_apt
    local os; os=$(detect_os)
    case "$os" in
        debian) apt-get install -y -qq ipset ;;
        rhel)   yum install -y -q ipset ;;
        alpine) apk add --no-cache ipset ;;
    esac
    command -v ipset &>/dev/null || { log_error "Не удалось установить ipset"; return 1; }
}

_download_country_cidrs() {
    local code="$1"
    local cache_file="${GEOBLOCK_CACHE_DIR}/${code}.zone"
    local cache_file6="${GEOBLOCK_CACHE_DIR}/${code}.v6.zone"
    mkdir -p "$GEOBLOCK_CACHE_DIR"

    # Кэш 24 часа (IPv4)
    if [ ! -f "$cache_file" ] || [ $(( $(date +%s) - $(stat -c %Y "$cache_file" 2>/dev/null || echo 0) )) -ge 86400 ]; then
        log_info "Загрузка IPv4-списка для ${code^^}..."
        local url="https://www.ipdeny.com/ipblocks/data/aggregated/${code}-aggregated.zone"
        local _tmp; _tmp=$(_mktemp "$GEOBLOCK_CACHE_DIR") || return 1
        if ! curl -fsSL --max-time 30 "$url" -o "$_tmp" 2>/dev/null || [ ! -s "$_tmp" ]; then
            rm -f "$_tmp"
            if [ -s "$cache_file" ]; then
                log_warn "Не удалось обновить IPv4-список ${code^^} — используется сохранённый"
            else
                log_error "Не удалось загрузить IP-список для ${code^^} — проверьте код страны"
                return 1
            fi
        else
            mv "$_tmp" "$cache_file"
            local count; count=$(wc -l < "$cache_file")
            log_info "Загружено ${count} IPv4-диапазонов для ${code^^}"
        fi
    fi

    # IPv6-зона страны (если на сервере доступна фильтрация ip6tables).
    if _geoblock_v6_enabled; then
        if [ ! -f "$cache_file6" ] || [ $(( $(date +%s) - $(stat -c %Y "$cache_file6" 2>/dev/null || echo 0) )) -ge 86400 ]; then
            local url6="https://www.ipdeny.com/ipv6/ipaddresses/aggregated/${code}-aggregated.zone"
            local _tmp6; _tmp6=$(_mktemp "$GEOBLOCK_CACHE_DIR") || return 0
            if curl -fsSL --max-time 30 "$url6" -o "$_tmp6" 2>/dev/null && [ -s "$_tmp6" ]; then
                mv "$_tmp6" "$cache_file6"
                local count6; count6=$(wc -l < "$cache_file6")
                log_info "Загружено ${count6} IPv6-диапазонов для ${code^^}"
            else
                rm -f "$_tmp6"
                if [ ! -s "$cache_file6" ]; then
                    log_warn "IPv6-список для ${code^^} недоступен или пуст — применим только IPv4"
                fi
            fi
        fi
    fi
}

_apply_country_rules() {
    local code="$1"
    local setname="${GEOBLOCK_IPSET_PREFIX}${code}"
    local setname6="${GEOBLOCK_IPSET_PREFIX}${code}_v6"
    local cache_file="${GEOBLOCK_CACHE_DIR}/${code}.zone"
    local cache_file6="${GEOBLOCK_CACHE_DIR}/${code}.v6.zone"

    local _target="DROP"
    [ "$GEOBLOCK_MODE" = "whitelist" ] && _target="ACCEPT"

    local _applied_any=false _port

    if _geoblock_v4_enabled; then
        [ -f "$cache_file" ] || { log_error "Нет кэша IP для ${code}"; return 1; }
        ipset create -exist "$setname" hash:net family inet maxelem 131072 || {
            log_error "ipset ${setname}: не удалось создать набор"; return 1; }
        ipset flush "$setname"

        if ! awk -v s="$setname" 'NF && !/^#/ { print "add " s " " $1 }' "$cache_file" \
            | ipset restore -exist; then
            log_error "ipset ${setname}: не удалось загрузить диапазоны"
            return 1
        fi

        while IFS= read -r _port; do
            if ! _geoblock_rule_present "$setname" "$_target" "$_port"; then
                _geoblock_ipt -I INPUT -m set --match-set "$setname" src \
                    -p tcp --dport "$_port" \
                    -m comment --comment "$GEOBLOCK_COMMENT" -j "$_target" || {
                    log_error "iptables: правило для ${code^^} на порту ${_port} добавить не удалось"
                    return 1
                }
            fi
        done < <(geoblock_ports)
        _applied_any=true
    fi

    if _geoblock_v6_enabled && [ -s "$cache_file6" ]; then
        ipset create -exist "$setname6" hash:net family inet6 maxelem 131072 || {
            log_error "ipset ${setname6}: не удалось создать набор IPv6"; return 1; }
        ipset flush "$setname6"

        if ! awk -v s="$setname6" 'NF && !/^#/ { print "add " s " " $1 }' "$cache_file6" \
            | ipset restore -exist; then
            log_error "ipset ${setname6}: не удалось загрузить IPv6-диапазоны"
            return 1
        fi

        while IFS= read -r _port; do
            if ! _geoblock_rule_present6 "$setname6" "$_target" "$_port"; then
                _geoblock_ip6t -I INPUT -m set --match-set "$setname6" src \
                    -p tcp --dport "$_port" \
                    -m comment --comment "$GEOBLOCK_COMMENT" -j "$_target" || {
                    log_error "ip6tables: правило для ${code^^} на порту ${_port} добавить не удалось"
                    return 1
                }
            fi
        done < <(geoblock_ports)
        _applied_any=true
    fi

    [ "$_applied_any" = true ] || { log_error "Не удалось применить правила для ${code^^}"; return 1; }
    log_success "Гео-${GEOBLOCK_MODE} для ${code^^} (порты $(geoblock_ports_label))"
}

# Точная проверка одного правила: -C сверяет спецификацию целиком, поэтому
# не зависит от того, как iptables-save печатает комментарий.
_geoblock_rule_present() {
    local _set="$1" _target="$2" _port="$3"
    _geoblock_ipt -C INPUT -m set --match-set "$_set" src \
        -p tcp --dport "$_port" \
        -m comment --comment "$GEOBLOCK_COMMENT" -j "$_target" 2>/dev/null
}

_geoblock_rule_present6() {
    local _set="$1" _target="$2" _port="$3"
    _geoblock_ip6t -C INPUT -m set --match-set "$_set" src \
        -p tcp --dport "$_port" \
        -m comment --comment "$GEOBLOCK_COMMENT" -j "$_target" 2>/dev/null
}

_remove_country_rules() {
    local code="$1"
    local setname="${GEOBLOCK_IPSET_PREFIX}${code}"
    local setname6="${GEOBLOCK_IPSET_PREFIX}${code}_v6"
    local _port
    while IFS= read -r _port; do
        if command -v iptables &>/dev/null; then
            _geoblock_ipt -D INPUT -m set --match-set "$setname" src \
                -p tcp --dport "$_port" \
                -m comment --comment "$GEOBLOCK_COMMENT" -j DROP 2>/dev/null || true
            _geoblock_ipt -D INPUT -m set --match-set "$setname" src \
                -p tcp --dport "$_port" \
                -m comment --comment "$GEOBLOCK_COMMENT" -j ACCEPT 2>/dev/null || true
        fi
        if command -v ip6tables &>/dev/null; then
            _geoblock_ip6t -D INPUT -m set --match-set "$setname6" src \
                -p tcp --dport "$_port" \
                -m comment --comment "$GEOBLOCK_COMMENT" -j DROP 2>/dev/null || true
            _geoblock_ip6t -D INPUT -m set --match-set "$setname6" src \
                -p tcp --dport "$_port" \
                -m comment --comment "$GEOBLOCK_COMMENT" -j ACCEPT 2>/dev/null || true
        fi
    done < <({ geoblock_ports; geoblock_rules_ports; } | sort -nu)
    ipset destroy "$setname" 2>/dev/null || true
    ipset destroy "$setname6" 2>/dev/null || true
}

_remove_default_drop() {
    local _port _cidr
    while IFS= read -r _port; do
        if command -v iptables &>/dev/null; then
            _geoblock_ipt -D INPUT -p tcp --dport "$_port" \
                -m comment --comment "${GEOBLOCK_COMMENT}-default" -j DROP 2>/dev/null || true
            for _cidr in "${GEOBLOCK_LOCAL_CIDRS[@]}"; do
                _geoblock_ipt -D INPUT -s "$_cidr" -p tcp --dport "$_port" \
                    -m comment --comment "$GEOBLOCK_LOCAL_COMMENT" -j ACCEPT 2>/dev/null || true
            done
        fi
        if command -v ip6tables &>/dev/null; then
            _geoblock_ip6t -D INPUT -p tcp --dport "$_port" \
                -m comment --comment "${GEOBLOCK_COMMENT}-default" -j DROP 2>/dev/null || true
            for _cidr in "${GEOBLOCK_LOCAL_CIDRS6[@]}"; do
                _geoblock_ip6t -D INPUT -s "$_cidr" -p tcp --dport "$_port" \
                    -m comment --comment "$GEOBLOCK_LOCAL_COMMENT" -j ACCEPT 2>/dev/null || true
            done
        fi
    done < <({ geoblock_ports; geoblock_rules_ports; } | sort -nu)
}

_ensure_local_accepts() {
    local _port _cidr
    while IFS= read -r _port; do
        if _geoblock_v4_enabled; then
            for _cidr in "${GEOBLOCK_LOCAL_CIDRS[@]}"; do
                if ! _geoblock_ipt -C INPUT -s "$_cidr" -p tcp --dport "$_port" \
                    -m comment --comment "$GEOBLOCK_LOCAL_COMMENT" -j ACCEPT 2>/dev/null; then
                    _geoblock_ipt -I INPUT 1 -s "$_cidr" -p tcp --dport "$_port" \
                        -m comment --comment "$GEOBLOCK_LOCAL_COMMENT" -j ACCEPT || {
                        log_error "iptables: исключение ${_cidr} на порту ${_port} добавить не удалось"
                        return 1
                    }
                fi
            done
        fi
        if _geoblock_v6_enabled; then
            for _cidr in "${GEOBLOCK_LOCAL_CIDRS6[@]}"; do
                if ! _geoblock_ip6t -C INPUT -s "$_cidr" -p tcp --dport "$_port" \
                    -m comment --comment "$GEOBLOCK_LOCAL_COMMENT" -j ACCEPT 2>/dev/null; then
                    _geoblock_ip6t -I INPUT 1 -s "$_cidr" -p tcp --dport "$_port" \
                        -m comment --comment "$GEOBLOCK_LOCAL_COMMENT" -j ACCEPT || {
                        log_error "ip6tables: исключение ${_cidr} на порту ${_port} добавить не удалось"
                        return 1
                    }
                fi
            done
        fi
    done < <(geoblock_ports)
}

_ensure_default_drop() {
    [ "$GEOBLOCK_MODE" = "whitelist" ] || return 0
    [ -n "$BLOCKLIST_COUNTRIES" ] || return 0
    _ensure_local_accepts || return 1
    local _port
    while IFS= read -r _port; do
        if _geoblock_v4_enabled; then
            if ! _geoblock_ipt -C INPUT -p tcp --dport "$_port" \
                -m comment --comment "${GEOBLOCK_COMMENT}-default" -j DROP 2>/dev/null; then
                local _allows _position
                _allows=$(_ipt_dump | grep -E -- "^-A INPUT .*--comment \"?${GEOBLOCK_COMMENT}(-local)?\"?.*-j ACCEPT" | wc -l)
                _position=$((_allows + 1))
                _geoblock_ipt -I INPUT "$_position" -p tcp --dport "$_port" \
                    -m comment --comment "${GEOBLOCK_COMMENT}-default" -j DROP || {
                    log_error "iptables: запрещающее правило на порту ${_port} добавить не удалось"
                    return 1
                }
            fi
        fi
        if _geoblock_v6_enabled; then
            if ! _geoblock_ip6t -C INPUT -p tcp --dport "$_port" \
                -m comment --comment "${GEOBLOCK_COMMENT}-default" -j DROP 2>/dev/null; then
                local _allows6 _position6
                _allows6=$(_ip6t_dump | grep -E -- "^-A INPUT .*--comment \"?${GEOBLOCK_COMMENT}(-local)?\"?.*-j ACCEPT" | wc -l)
                _position6=$((_allows6 + 1))
                _geoblock_ip6t -I INPUT "$_position6" -p tcp --dport "$_port" \
                    -m comment --comment "${GEOBLOCK_COMMENT}-default" -j DROP || {
                    log_error "ip6tables: запрещающее правило на порту ${_port} добавить не удалось"
                    return 1
                }
            fi
        fi
    done < <(geoblock_ports)
}

# Проверяем правила в ядре, а не только сохранённый список стран.
geoblock_rules_active() {
    [ -n "$BLOCKLIST_COUNTRIES" ] || return 1
    local _v4_ok=false _v6_ok=false _dump _dump6
    if _geoblock_v4_enabled; then
        _dump=$(_ipt_dump) || return 1
        grep -Eq -- "--comment \"?${GEOBLOCK_COMMENT}\"?([[:space:]]|$)" <<< "$_dump" || return 1
        if [ "${GEOBLOCK_MODE:-blacklist}" = "whitelist" ]; then
            local _port _cidr
            while IFS= read -r _port; do
                _geoblock_ipt -C INPUT -p tcp --dport "$_port" \
                    -m comment --comment "${GEOBLOCK_COMMENT}-default" -j DROP 2>/dev/null || return 1
                for _cidr in "${GEOBLOCK_LOCAL_CIDRS[@]}"; do
                    _geoblock_ipt -C INPUT -s "$_cidr" -p tcp --dport "$_port" \
                        -m comment --comment "$GEOBLOCK_LOCAL_COMMENT" -j ACCEPT 2>/dev/null || return 1
                done
            done < <(geoblock_ports)
        fi
        _v4_ok=true
    fi
    if _geoblock_v6_enabled; then
        _dump6=$(_ip6t_dump) || return 1
        if [ "${GEOBLOCK_MODE:-blacklist}" = "whitelist" ]; then
            local _port6 _cidr6
            while IFS= read -r _port6; do
                _geoblock_ip6t -C INPUT -p tcp --dport "$_port6" \
                    -m comment --comment "${GEOBLOCK_COMMENT}-default" -j DROP 2>/dev/null || return 1
                for _cidr6 in "${GEOBLOCK_LOCAL_CIDRS6[@]}"; do
                    _geoblock_ip6t -C INPUT -s "$_cidr6" -p tcp --dport "$_port6" \
                        -m comment --comment "$GEOBLOCK_LOCAL_COMMENT" -j ACCEPT 2>/dev/null || return 1
                done
            done < <(geoblock_ports)
            _v6_ok=true
        elif grep -Eq -- "--comment \"?${GEOBLOCK_COMMENT}\"?([[:space:]]|$)" <<< "$_dump6"; then
            _v6_ok=true
        fi
    fi
    [ "$_v4_ok" = true ] || [ "$_v6_ok" = true ]
}

# Порт, на который реально навешаны правила (может отличаться от текущего
# PROXY_PORT, если порт меняли уже после применения).
geoblock_rules_port() {
    geoblock_rules_ports | sed -n '1p'
}

geoblock_rules_ports() {
    local _all="" _d
    if command -v iptables &>/dev/null; then
        _d=$(_ipt_dump 2>/dev/null || true)
        [ -n "$_d" ] && _all+="${_d}"$'\n'
    fi
    if command -v ip6tables &>/dev/null; then
        _d=$(_ip6t_dump 2>/dev/null || true)
        [ -n "$_d" ] && _all+="${_d}"$'\n'
    fi
    [ -n "$_all" ] || return 1
    grep -E -- "--comment \"?${GEOBLOCK_COMMENT}(-(default|local))?\"?" <<< "$_all" \
        | grep -oE '\--dport [0-9]+' | awk '{print $2}' | sort -nu
}

geoblock_rules_match_ports() {
    [ "$(geoblock_rules_ports)" = "$(geoblock_ports | sort -nu)" ]
}

# Счётчики заполняются для вызывающего: он один знает, ругаться ли на
# частичный результат. Возврат — 0, если применилась хоть одна страна.
GEOBLOCK_APPLIED=0
GEOBLOCK_FAILED=0
GEOBLOCK_NOCACHE=""

geoblock_reapply_all() {
    GEOBLOCK_APPLIED=0; GEOBLOCK_FAILED=0; GEOBLOCK_NOCACHE=""
    [ -z "$BLOCKLIST_COUNTRIES" ] && return 0
    command -v ipset &>/dev/null || return 1

    local code
    IFS=',' read -ra codes <<< "$BLOCKLIST_COUNTRIES"
    for code in "${codes[@]}"; do
        [ -z "$code" ] && continue
        if [ ! -f "${GEOBLOCK_CACHE_DIR}/${code}.zone" ] && [ ! -f "${GEOBLOCK_CACHE_DIR}/${code}.v6.zone" ]; then
            GEOBLOCK_NOCACHE="${GEOBLOCK_NOCACHE}${GEOBLOCK_NOCACHE:+, }${code}"
            continue
        fi
        # Успех молчит: на два десятка стран это два десятка строк. Причину
        # неудачи, наоборот, показываем — иначе счётчик ни о чём не говорит.
        local _out
        if _out=$(_apply_country_rules "$code" 2>&1); then
            GEOBLOCK_APPLIED=$((GEOBLOCK_APPLIED + 1))
        else
            GEOBLOCK_FAILED=$((GEOBLOCK_FAILED + 1))
            [ -n "$_out" ] && printf '%s\n' "$_out"
        fi
    done
    if [ "$GEOBLOCK_MODE" = "whitelist" ] && [ "$GEOBLOCK_APPLIED" -gt 0 ]; then
        _ensure_default_drop || return 1
    fi
    [ "$GEOBLOCK_APPLIED" -gt 0 ] && [ "$GEOBLOCK_FAILED" -eq 0 ] \
        && [ -z "$GEOBLOCK_NOCACHE" ]
}

geoblock_mode_title() {
    [ "${GEOBLOCK_MODE:-blacklist}" = "whitelist" ] \
        && echo "разрешать только выбранные" || echo "блокировать выбранные"
}

geoblock_service_enabled() {
    command -v systemctl &>/dev/null || return 1
    systemctl is-enabled --quiet "$GEOBLOCK_SERVICE" 2>/dev/null
}

# После переименования службы движка юнит правил ссылается на старое имя.
geoblock_unit_refresh() {
    [ -f "$GEOBLOCK_UNIT" ] || return 0
    geoblock_install_service >/dev/null 2>&1 || true
}

_geoblock_engine_before_unit() {
    if declare -F mtdd_mgr_active >/dev/null && mtdd_mgr_active 2>/dev/null; then
        declare -F mtdd_mgr_names >/dev/null && mtdd_mgr_names 2>/dev/null || true
        printf '%s.service' "${MTDD_MGR_SERVICE:-mtproxyl-mtdd}"
        return 0
    fi
    declare -F binengine_apply_names >/dev/null && binengine_apply_names 2>/dev/null || true
    printf '%s.service' "${ENGINE_SERVICE:-mtproxyl-telemt}"
}

geoblock_install_service() {
    command -v systemctl &>/dev/null || return 0
    local _eng_unit; _eng_unit=$(_geoblock_engine_before_unit)
    cat > "$GEOBLOCK_UNIT" <<UNIT_EOF
[Unit]
Description=MTProxyL country rules
After=network-online.target nftables.service netfilter-persistent.service
Wants=network-online.target
Before=mtproxyl.service ${_eng_unit}

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/bash ${INSTALL_DIR}/mtproxyl.sh geoblock restore

[Install]
WantedBy=multi-user.target
UNIT_EOF
    systemctl daemon-reload
    systemctl enable "$GEOBLOCK_SERVICE" &>/dev/null || {
        log_error "Не удалось включить ${GEOBLOCK_SERVICE}.service"
        return 1
    }
}

geoblock_remove_service() {
    command -v systemctl &>/dev/null || return 0
    systemctl disable --now "$GEOBLOCK_SERVICE" &>/dev/null || true
    rm -f "$GEOBLOCK_UNIT"
    systemctl daemon-reload
}

geoblock_restore() {
    [ -n "${BLOCKLIST_COUNTRIES:-}" ] || return 0
    command -v ipset &>/dev/null || { log_error "ipset не установлен"; return 1; }
    geoblock_remove_all >/dev/null 2>&1 || true
    if geoblock_reapply_all && geoblock_rules_active; then
        log_success "Гео-блокировка восстановлена на портах $(geoblock_ports_label)"
        return 0
    fi
    log_error "Гео-блокировку после загрузки восстановить не удалось"
    return 1
}

geoblock_set_mode() {
    local _new="${1:-}" _old="${GEOBLOCK_MODE:-blacklist}" _code
    local -a _codes=()
    case "$_new" in
        blacklist|whitelist) ;;
        *) log_error "Режим: blacklist или whitelist"; return 1 ;;
    esac
    [ "$_new" != "$_old" ] || { log_info "Режим уже включён: $(geoblock_mode_title)"; return 0; }
    IFS=',' read -ra _codes <<< "${BLOCKLIST_COUNTRIES:-}"
    for _code in "${_codes[@]}"; do
        [ -z "$_code" ] || _download_country_cidrs "$_code" || return 1
    done
    GEOBLOCK_MODE="$_new"
    save_settings
    geoblock_remove_all >/dev/null 2>&1 || true
    if [ -z "${BLOCKLIST_COUNTRIES:-}" ] || geoblock_reapply_all; then
        if [ -z "${BLOCKLIST_COUNTRIES:-}" ]; then
            geoblock_remove_service
        else
            geoblock_install_service || true
        fi
        log_success "Режим: $(geoblock_mode_title)"
        if [ "$_new" = "whitelist" ] && [ -z "${BLOCKLIST_COUNTRIES:-}" ]; then
            log_info "Список пуст — ограничения включатся после добавления первой страны"
        fi
        return 0
    fi
    GEOBLOCK_MODE="$_old"
    save_settings
    geoblock_remove_all >/dev/null 2>&1 || true
    geoblock_reapply_all >/dev/null 2>&1 || true
    log_error "Новый режим не применился, возвращён прежний"
    return 1
}

_geoblock_delete_rules_from_dump() {
    local _fn="$1" _dump="$2" rule
    local -a _args=()
    while IFS= read -r rule; do
        [ -n "$rule" ] || continue
        read -ra _args <<< "$rule"
        "$_fn" "${_args[@]}" 2>/dev/null || true
    done < <(grep -E -- "--comment \"?${GEOBLOCK_COMMENT}(-(default|local))?\"?" <<< "$_dump" \
                | sed 's/^-A/-D/; s/--comment "\([^"]*\)"/--comment \1/')
}

geoblock_remove_all() {
    if command -v iptables &>/dev/null; then
        _geoblock_delete_rules_from_dump _ipt "$(_ipt_dump)"
    fi
    if command -v ip6tables &>/dev/null; then
        _geoblock_delete_rules_from_dump _ip6t "$(_ip6t_dump)"
    fi

    if command -v ipset &>/dev/null; then
        ipset list -n 2>/dev/null | grep "^${GEOBLOCK_IPSET_PREFIX}" | \
            while IFS= read -r setname; do
                ipset destroy "$setname" 2>/dev/null || true
            done
    fi
}

handle_geoblock_command() {
    case "${1:-list}" in
        add)
            check_root
            local code=$(echo "$2" | tr '[:upper:]' '[:lower:]')
            [[ "$code" =~ ^[a-z]{2}$ ]] || { log_error "Код страны: 2 буквы (напр. us, de, ir)"; return 1; }
            if echo ",$BLOCKLIST_COUNTRIES," | grep -q ",${code},"; then
                log_info "Страна '${code^^}' уже в списке"
                geoblock_install_service || true
                if ! geoblock_rules_active || ! geoblock_rules_match_ports; then
                    geoblock_restore || return 1
                fi
            else
                _ensure_ipset && _download_country_cidrs "$code" && {
                    [ -z "$BLOCKLIST_COUNTRIES" ] && BLOCKLIST_COUNTRIES="$code" || BLOCKLIST_COUNTRIES="${BLOCKLIST_COUNTRIES},${code}"
                    save_settings
                    _apply_country_rules "$code" || return 1
                    _ensure_default_drop || return 1
                    geoblock_install_service || true
                }
            fi
            ;;
        remove)
            check_root
            local code=$(echo "$2" | tr '[:upper:]' '[:lower:]')
            [[ "$code" =~ ^[a-z]{2}$ ]] || { log_error "Код страны: 2 буквы"; return 1; }
            if echo ",$BLOCKLIST_COUNTRIES," | grep -q ",${code},"; then
                BLOCKLIST_COUNTRIES=$(echo ",$BLOCKLIST_COUNTRIES," | sed "s/,${code},/,/g;s/^,//;s/,$//")
                save_settings
                _remove_country_rules "$code"
                rm -f "${GEOBLOCK_CACHE_DIR}/${code}.zone" "${GEOBLOCK_CACHE_DIR}/${code}.v6.zone"
                if [ -z "$BLOCKLIST_COUNTRIES" ]; then
                    _remove_default_drop
                    geoblock_remove_service
                fi
                log_success "Удалена ${code^^}"
            else
                log_info "Страна '${code^^}' не в списке"
            fi
            ;;
        clear)
            check_root
            IFS=',' read -ra codes <<< "$BLOCKLIST_COUNTRIES"
            for code in "${codes[@]}"; do
                [ -z "$code" ] && continue
                _remove_country_rules "$code"
                rm -f "${GEOBLOCK_CACHE_DIR}/${code}.zone" "${GEOBLOCK_CACHE_DIR}/${code}.v6.zone"
            done
            _remove_default_drop
            BLOCKLIST_COUNTRIES=""
            save_settings
            geoblock_remove_service
            log_success "Все гео-блокировки сняты"
            ;;
        mode)
            check_root
            geoblock_set_mode "${2:-}"
            ;;
        restore)
            check_root
            geoblock_restore
            ;;
        reapply)
            check_root
            [ -z "$BLOCKLIST_COUNTRIES" ] && { log_info "Список стран пуст — нечего применять"; return 0; }
            _ensure_ipset || return 1
            log_info "Переприменение гео-блокировки на порты $(geoblock_ports_label)..."
            geoblock_remove_all >/dev/null 2>&1 || true
            local _code
            IFS=',' read -ra codes <<< "$BLOCKLIST_COUNTRIES"
            for _code in "${codes[@]}"; do
                [ -z "$_code" ] && continue
                _download_country_cidrs "$_code" || continue
            done
            geoblock_reapply_all || true
            local _total=$((GEOBLOCK_APPLIED + GEOBLOCK_FAILED))
            [ -n "$GEOBLOCK_NOCACHE" ] && \
                log_warn "Без списка IP, пропущены: ${GEOBLOCK_NOCACHE}"
            if [ "$GEOBLOCK_APPLIED" -gt 0 ]; then
                geoblock_install_service || true
                log_success "Гео-блокировка применена: ${GEOBLOCK_APPLIED} из ${_total} (порты $(geoblock_ports_label))"
                [ "$GEOBLOCK_FAILED" -gt 0 ] && \
                    log_warn "Не применились: ${GEOBLOCK_FAILED} — причина выше"
                if [ "$GEOBLOCK_FAILED" -gt 0 ] || [ -n "$GEOBLOCK_NOCACHE" ]; then
                    return 1
                fi
            else
                log_error "Правила применить не удалось"
                [ -n "$GEOBLOCK_NOCACHE" ] && \
                    log_info "Списки IP не скачались — проверьте доступ к ipdeny.com"
                return 1
            fi
            ;;
        list|"")
            if [ "${2:-}" = "--json" ]; then
                geoblock_list_json
                return 0
            fi
            echo -e "  ${BOLD}Выбранные страны:${NC} ${BLOCKLIST_COUNTRIES:-${DIM}нет${NC}}"
            echo -e "  ${BOLD}Режим:${NC} $(geoblock_mode_title)"
            echo -e "  ${BOLD}IPv6:${NC} $(_geoblock_v6_enabled && echo -e "${GREEN}поддерживается${NC}" || echo -e "${DIM}выключен${NC}")"
            echo -e "  ${BOLD}После загрузки:${NC} $(geoblock_service_enabled && echo -e "${GREEN}восстановятся${NC}" || echo -e "${YELLOW}служба не включена${NC}")"
            if [ "${GEOBLOCK_MODE:-blacklist}" = "whitelist" ] && [ -z "${BLOCKLIST_COUNTRIES:-}" ]; then
                echo -e "  ${BOLD}Ограничения:${NC} ${YELLOW}не активны до добавления первой страны${NC}"
            fi
            if [ -n "$BLOCKLIST_COUNTRIES" ]; then
                if geoblock_rules_active; then
                    local _rp; _rp=$(geoblock_rules_ports | paste -sd, -)
                    if ! geoblock_rules_match_ports; then
                        echo -e "  ${BOLD}Правила:${NC} ${YELLOW}на портах ${_rp:-—}, нужны $(geoblock_ports_label)${NC}"
                        echo -e "  ${DIM}Переприменить: mtproxyl geoblock reapply${NC}"
                    else
                        echo -e "  ${BOLD}Правила:${NC} ${GREEN}активны${NC}"
                    fi
                else
                    echo -e "  ${BOLD}Правила:${NC} ${RED}отсутствуют${NC} ${DIM}(сброшены перезагрузкой?)${NC}"
                    echo -e "  ${DIM}Восстановить: mtproxyl geoblock reapply${NC}"
                fi
            fi
            ;;
        *)
            echo -e "  ${BOLD}Гео-блокировка:${NC}"
            echo -e "    ${GREEN}geoblock add${NC} <CC>      Добавить страну"
            echo -e "    ${GREEN}geoblock remove${NC} <CC>   Удалить страну"
            echo -e "    ${GREEN}geoblock mode${NC} blacklist|whitelist"
            echo -e "    ${GREEN}geoblock list${NC}          Список и состояние правил"
            echo -e "    ${GREEN}geoblock reapply${NC}       Переприменить сейчас"
            echo -e "    ${GREEN}geoblock clear${NC}         Очистить все"
            ;;
    esac
}

# Машинное состояние гео-блокировки для панели.
geoblock_list_json() {
    local _c _first=1
    printf '{"mode":"%s","ipv6":%s,"rules_active":%s,"ports_match":%s,"service_enabled":%s,"countries":[' \
        "$(json_escape "${GEOBLOCK_MODE:-blacklist}")" \
        "$(_geoblock_v6_enabled && echo true || echo false)" \
        "$(geoblock_rules_active && echo true || echo false)" \
        "$(geoblock_rules_match_ports && echo true || echo false)" \
        "$(geoblock_service_enabled && echo true || echo false)"
    if [ -n "${BLOCKLIST_COUNTRIES:-}" ]; then
        IFS=',' read -ra _arr <<< "$BLOCKLIST_COUNTRIES"
        for _c in "${_arr[@]}"; do
            [ -n "$_c" ] || continue
            [ $_first -eq 1 ] || printf ','
            _first=0
            printf '"%s"' "$(json_escape "$_c")"
        done
    fi
    printf ']}\n'
}
