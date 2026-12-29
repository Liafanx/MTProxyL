#!/bin/bash
# MTProxyL — интерактивный режим эксперта

EXPERT_OVERRIDES_FILE="${INSTALL_DIR}/expert.conf"
# Reanimator: web.limits и web.timeouts для блока WEB цели.
EXPERT_TARGET_OVERRIDES_FILE="${INSTALL_DIR}/expert-target.conf"

# ── Загрузка / сохранение overrides ──────────────────────────
load_expert_overrides() {
    [ -f "$EXPERT_OVERRIDES_FILE" ] || return 0
}

# Отбор строкой, а не регуляркой: в ключе бывают точки, и ключ с ними
# как шаблон совпал бы и с чужой записью.
_expert_drop_line() {
    awk -F'|' -v s="$1" -v k="$2" '!($1==s && $2==k)' "$EXPERT_OVERRIDES_FILE" 2>/dev/null
}

save_expert_override() {
    local section="$1" key="$2" value="$3"
    if [ "$section.$key" = access.user_quota_periods ]; then
        _validate_quota_periods "$value" >/dev/null || return 1
        value=$(jq -c . <<< "$value") || return 1
    fi
    mkdir -p "$INSTALL_DIR"
    touch "$EXPERT_OVERRIDES_FILE"; chmod 600 "$EXPERT_OVERRIDES_FILE"
    # Временный файл рядом с целевым, иначе mv через /tmp (tmpfs) — это
    # copy+truncate, а не подмена целиком.
    local tmp; tmp=$(_mktemp "$INSTALL_DIR") || return 1
    _expert_drop_line "$section" "$key" > "$tmp" || true
    echo "${section}|${key}|${value}" >> "$tmp"
    mv "$tmp" "$EXPERT_OVERRIDES_FILE"; chmod 600 "$EXPERT_OVERRIDES_FILE"
}

delete_expert_override() {
    local section="$1" key="$2"
    [ -f "$EXPERT_OVERRIDES_FILE" ] || return 0
    local tmp; tmp=$(_mktemp "$INSTALL_DIR") || return 1
    _expert_drop_line "$section" "$key" > "$tmp" || true
    mv "$tmp" "$EXPERT_OVERRIDES_FILE"; chmod 600 "$EXPERT_OVERRIDES_FILE"
}

clear_all_expert_overrides() {
    rm -f "$EXPERT_OVERRIDES_FILE"
}

get_expert_override_value() {
    local section="$1" key="$2"
    [ -f "$EXPERT_OVERRIDES_FILE" ] || return 0
    awk -F'|' -v s="$section" -v k="$key" '$1==s && $2==k {print $3; exit}' "$EXPERT_OVERRIDES_FILE" 2>/dev/null
}

# ── Валидация override-файла ──────────────────────────────────
validate_expert_file() {
    [ -f "$EXPERT_OVERRIDES_FILE" ] || return 0
    local _lineno=0 _errors=0
    while IFS='|' read -r _s _k _v; do
        _lineno=$((_lineno + 1))
        [[ "$_s" =~ ^[[:space:]]*# ]] && continue
        [[ "$_s" =~ ^[[:space:]]*$ ]] && continue
        [ -z "$_k" ] && { log_warn "Строка ${_lineno}: пустой ключ — пропускаем"; _errors=$((_errors + 1)); continue; }
        local _entry
        if _entry=$(_expert_find "$_s" "$_k"); then
            _expert_parse "$_entry"
            local _err
            _err=$(_expert_validate "$EXPERT_P_VALIDATOR" "$_v" 2>&1)
            if [ -n "$_err" ]; then
                log_warn "Строка ${_lineno}: [${_s}] ${_k} = '${_v}' — ${_err}"
                _errors=$((_errors + 1))
            fi
        else
            log_warn "Строка ${_lineno}: [${_s}] ${_k} — неизвестный параметр (применяется на ваш страх и риск)"
        fi
    done < "$EXPERT_OVERRIDES_FILE"
    return "$_errors"
}

# Значение оверрайда в виде TOML — по типу из каталога.
_expert_toml_quote() {
    local _s="$1"
    case "$_s" in *[[:cntrl:]]*) return 1 ;; esac
    _s="${_s//\\/\\\\}"
    _s="${_s//\"/\\\"}"
    printf '"%s"' "$_s"
}

_expert_toml_value() {
    local section="$1" key="$2" value="$3" fv
    local _entry=""
    if _entry=$(_expert_find "$section" "$key" 2>/dev/null); then
        _expert_parse "$_entry"
        if [[ "$EXPERT_P_VALIDATOR" == typed:* ]]; then
            _expert_typed_toml "${EXPERT_P_VALIDATOR#typed:}" "$value"
            return $?
        fi
        case "$EXPERT_P_TYPE" in
            bool|u8|u16|u32|u64|usize|f32)
                fv="$value"
                ;;
            string)
                fv=$(_expert_toml_quote "$value") || return 1
                ;;
            quota_periods)
                fv=$(_expert_quota_periods_toml "$value") || return 1
                ;;
            "string[]"|"carrier_list")
                # web.carriers = false выключает автосогласование, и это
                # не список из одного слова «false», а именно булево.
                if [ "$EXPERT_P_TYPE" = "carrier_list" ] && [ "$value" = "false" ]; then
                    fv="false"
                else
                local oldIFS="$IFS"
                IFS=','
                read -ra _vals <<< "$value"
                IFS="$oldIFS"

                local _out="" _v
                for _v in "${_vals[@]}"; do
                    _v="${_v#"${_v%%[![:space:]]*}"}"
                    _v="${_v%"${_v##*[![:space:]]}"}"
                    [ -z "$_v" ] && continue
                    [ -n "$_out" ] && _out+=", "
                    local _qv; _qv=$(_expert_toml_quote "$_v") || return 1
                    _out+="$_qv"
                done
                fv="[${_out}]"
                fi
                ;;
            *)
                if [[ "$value" =~ ^(true|false)$ ]]; then
                    fv="$value"
                elif [[ "$value" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; then
                    fv="$value"
                else
                    fv=$(_expert_toml_quote "$value") || return 1
                fi
                ;;
        esac
    else
        # fallback для неизвестных параметров
        if [[ "$value" =~ ^(true|false)$ ]]; then
            fv="$value"
        elif [[ "$value" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; then
            fv="$value"
        else
            fv=$(_expert_toml_quote "$value") || return 1
        fi
    fi
    printf '%s' "$fv"
}

# Сетевые запреты, видимость ссылок и лимиты WEB следуют за именем пользователя.
_expert_user_move() {
    local old="$1" new="${2:-}" tmp
    [ -s "$EXPERT_OVERRIDES_FILE" ] || return 0
    grep -Eq '^(access\|user_source_deny|general\.links\|show|web\.vhosts\.profiles\|max_[a-z_]+)\|' "$EXPERT_OVERRIDES_FILE" || return 0
    tmp=$(_mktemp "$INSTALL_DIR") || return 1
    awk -F'|' -v old="$old" -v new="$new" '
        ($1=="access" && $2=="user_source_deny") || ($1=="general.links" && $2=="show") ||
        ($1=="web.vhosts.profiles" && $2 ~ /^(max_sessions|max_streams|max_streams_per_session)$/) {
            n=split($3, rows, ","); out=""
            for (i=1;i<=n;++i) {
                row=rows[i]; gsub(/^ +| +$/, "", row)
                name=row; sub(/@.*/, "", name)
                if (name==old) {
                    if (new=="") continue
                    row=new substr(row,length(old)+1)
                }
                out=out (out=="" ? "" : ",") row
            }
            if (out=="" && $1=="general.links") out="@none"
            if (out!="") print $1 "|" $2 "|" out
            next
        }
        { print }
    ' "$EXPERT_OVERRIDES_FILE" > "$tmp" && mv "$tmp" "$EXPERT_OVERRIDES_FILE"
}

# Для массивов таблиц привязываем значение к имени, а не к позиции в конфиге.
_expert_apply_named() {
    local file="$1" section="$2" key="$3" values="$4" i names=""
    if [ "$section" = upstreams ]; then
        for i in "${!UPSTREAM_NAMES[@]}"; do
            [ "${UPSTREAM_ENABLED[$i]}" = true ] && names+="${UPSTREAM_NAMES[$i]} "
        done
    fi
    awk -v header="[[$section]]" -v key="$key" -v names="$names" -v values="$values" '
        BEGIN {
            split(names, routes, " ")
            n = split(values, rows, "\n")
            for (i=1; i<=n; ++i) {
                split(rows[i], pair, "\t")
                override[pair[1]] = pair[2]
            }
        }
        /^\[/ {
            active = ($0 == header)
            if (active) ++idx
            name = ""
        }
        active && $2 == "=" {
            if (header == "[[upstreams]]" && $1 == "type") {
                if ($3 == "\"direct\"" || (key != "bind_addresses" && key != "bindtodevice"))
                    name = routes[idx]
            } else if (header == "[[web.vhosts.profiles]]" && $1 == "user") {
                name = $3
                gsub(/"/, "", name)
            } else if ($1 == key && (name in override)) next
            else { print; next }
            print
            if (name in override) print key " = " override[name]
            next
        }
        { print }
    ' "$file" > "$file.new" && mv "$file.new" "$file"
}

# Зависимые пределы сверяем с полным набором перед заменой рабочего конфига.
_expert_check_pairs() {
    awk -F'|' '
        /^[[:space:]]*#/ { next }
        NF >= 3 { p[$1 "." $2] = $3 }
        function get(k,d) { return (k in p) ? p[k]+0 : d }
        function fail(msg) { print msg; bad=1 }
        END {
            if (get("general.me_route_backpressure_base_timeout_ms",25) > get("general.me_route_backpressure_high_timeout_ms",120))
                fail("me_route_backpressure_high_timeout_ms меньше me_route_backpressure_base_timeout_ms")
            if (get("general.me_hardswap_warmup_delay_min_ms",1000) > get("general.me_hardswap_warmup_delay_max_ms",2000))
                fail("me_hardswap_warmup_delay_min_ms больше me_hardswap_warmup_delay_max_ms")
            frame = get("general.max_client_frame",16777216)
            if (get("general.me_writer_byte_budget_bytes",33570816) < 2*frame+256)
                fail("me_writer_byte_budget_bytes слишком мал для max_client_frame")
            if (p["server.conntrack_control.mode"] == "hybrid" && !p["server.conntrack_control.hybrid_listener_ips"])
                fail("Для режима hybrid задайте server.conntrack_control.hybrid_listener_ips")
            if ("web.timeouts.carrier_negotiation_deadlines_secs" in p) {
                split(p["web.timeouts.carrier_negotiation_deadlines_secs"], d, ",")
                if (d[4]+get("web.timeouts.carrier_health_secs",30)+1 >= get("web.timeouts.bootstrap_lifetime_secs",120))
                    fail("Последний срок согласования + carrier_health_secs + 1 должен быть меньше bootstrap_lifetime_secs")
            }
            limits["max_sessions"]=get("web.limits.max_sessions_global",128)
            limits["max_streams"]=get("web.limits.max_streams_global",4096)
            limits["max_streams_per_session"]=get("web.limits.max_streams_per_session",128)
            for (key in limits) {
                n=split(p["web.vhosts.profiles." key], items, ",")
                for (i=1;i<=n;++i) {
                    split(items[i], pair, "@")
                    if (pair[2]+0 > limits[key]) fail("web.vhosts.profiles." key " выше общего лимита " limits[key])
                }
            }
            exit bad
        }
    ' "$EXPERT_OVERRIDES_FILE" >&2
}

# Проверяем итоговые значения из tune и expert до замены config.toml.
_expert_check_client_mss() {
    grep -Eq '^[[:space:]]*client_mss(_bulk|_prefix)?[[:space:]]*=' "$1" || return 0
    local problem
    problem=$(awk '
        function mss(v) {
            if (v == "extreme-low") return 88
            if (v == "tspu") return 92
            if (v == "2in8") return 256
            return v+0
        }
        /^\[/ {
            section=$1
            if (section == "[[server.listeners]]") n++
            next
        }
        section == "[[server.listeners]]" && /^[[:space:]]*ip[[:space:]]*=/ { has_ip[n]=1 }
        /^[[:space:]]*client_mss(_bulk|_prefix)?[[:space:]]*=/ {
            key=$0; sub(/=.*/, "", key); gsub(/[[:space:]]/, "", key)
            v=$0; sub(/^[^=]*=/, "", v); sub(/#.*/, "", v); gsub(/["[:space:]]/, "", v)
            if (section == "[server]") {
                if (key == "client_mss") base=mss(v)
                if (key == "client_mss_bulk") bulk=mss(v)
                if (key == "client_mss_prefix") prefix=v
            } else if (section == "[[server.listeners]]" && key == "client_mss") {
                listener[n]=mss(v)
            }
        }
        END {
            for (i in listener) if (!has_ip[i]) {
                print "Для server.listeners.client_mss нужен вход с ip. Для всех входов задайте server.client_mss"
                exit
            }
            if (!bulk) {
                if (prefix != "") print "server.client_mss_prefix требует server.client_mss_bulk"
                exit
            }
            # Без явного списка Telemt создаёт входы с общим client_mss.
            for (i=1; i<=(n ? n : 1); i++) {
                current=(i in listener) ? listener[i] : base
                if (!current) continue
                if (current >= bulk) {
                    printf "server.client_mss_bulk (%d) должен быть больше client_mss (%d) для входа №%d\n", bulk, current, i
                    exit
                }
                active=1
            }
            if (!active) print "Для server.client_mss_bulk задайте server.client_mss или client_mss хотя бы для одного входа"
        }
    ' "$1") || return 1
    [ -z "$problem" ] || { log_error "$problem" >&2; return 1; }
}

# ── Применение expert overrides в config.toml ────────────────
_apply_expert_overrides() {
    local config_file="$1"
    [ -f "$config_file" ] || return 0
    if [ ! -s "$EXPERT_OVERRIDES_FILE" ]; then
        _expert_check_client_mss "$config_file"
        return $?
    fi

    _expert_check_pairs || return 1
    local section key value
    local work_file="${config_file}.expert.$$"
    cp "$config_file" "$work_file" || return 1

    while IFS='|' read -r section key value; do
        [[ "$section" =~ ^[[:space:]]*# ]] && continue
        [[ "$section" =~ ^[[:space:]]*$ ]] && continue
        [ -z "$key" ] && continue

        if ! _expert_supported "$section" "$key"; then
            log_warn "[${section}] ${key} сохранён, но не применяется: нужен telemt $(_expert_min_engine "$section" "$key")+" >&2
            continue
        fi

        local fv
        fv=$(_expert_toml_value "$section" "$key" "$value") || { rm -f "$work_file"; return 1; }

        case "$section.$key" in
            upstreams.ipv4|upstreams.ipv6|upstreams.prefer|upstreams.bind_addresses|upstreams.bindtodevice|\
            web.vhosts.profiles.max_sessions|web.vhosts.profiles.max_streams|web.vhosts.profiles.max_streams_per_session)
                _expert_apply_named "$work_file" "$section" "$key" "$fv" || {
                    rm -f "$work_file" "$work_file.new"; return 1; }
                continue ;;
            root.default_dc|root.dc_overrides)
                # Ключи верхнего уровня всегда идут перед первой секцией.
                awk -v key="$key" -v val="$fv" '
                    BEGIN { print key " = " val }
                    /^\[/ { in_table=1 }
                    !in_table && $1 == key && $2 == "=" { next }
                    { print }
                ' "$work_file" > "$work_file.new" && mv "$work_file.new" "$work_file" || {
                    rm -f "$work_file" "$work_file.new"; return 1; }
                continue ;;
        esac

        # Ключ с точкой TOML читает как путь до вложенной таблицы: без
        # кавычек «a.b = x» превращается в [a] b = x, а не в ключ «a.b».
        local fk="$key"
        [[ "$key" =~ ^[A-Za-z0-9_-]+$ ]] || fk="\"$key\""

        local section_header
        if [ "$section" = "server.listeners" ]; then
            section_header="[[server.listeners]]"
        else
            section_header="[$section]"
        fi

        # Эти два ключа telemt разрешает только у transport = "web". В
        # combined-конфиге первым идёт MTProxy-listener, поэтому обычное
        # правило «первый блок массива» записало бы ключ не туда и движок
        # отказался бы стартовать. Буферизуем каждый listener и меняем первый
        # WEB-блок; пока WEB выключен, override сохраняется, но не создаёт
        # неполную [[server.listeners]] без обязательного ip.
        if [ "$section" = "server.listeners" ] \
           && { [ "$key" = "web_client_ip_source" ] || [ "$key" = "web_trusted_proxy_cidrs" ]; }; then
            awk -v key="$fk" -v val="$fv" '
                function flush_listener(    i, line, nfields, fields, is_web, replaced) {
                    if (block_len == 0) return
                    is_web = 0
                    for (i = 1; i <= block_len; i++) {
                        line = block[i]
                        sub(/^[[:space:]]+/, "", line)
                        nfields = split(line, fields, /[[:space:]]+/)
                        if (nfields >= 3 && fields[1] == "transport" && fields[2] == "=" && fields[3] == "\"web\"")
                            is_web = 1
                    }
                    replaced = 0
                    for (i = 1; i <= block_len; i++) {
                        line = block[i]
                        sub(/^[[:space:]]+/, "", line)
                        nfields = split(line, fields, /[[:space:]]+/)
                        if (is_web && !done && nfields >= 2 && fields[1] == key && fields[2] == "=") {
                            if (!replaced) {
                                print key " = " val
                                replaced = 1
                            }
                            continue
                        }
                        print block[i]
                    }
                    if (is_web && !done) {
                        if (!replaced) print key " = " val
                        done = 1
                    }
                    for (i in block) delete block[i]
                    block_len = 0
                }

                /^\[\[server\.listeners\]\]$/ {
                    flush_listener()
                    buffering = 1
                    block[++block_len] = $0
                    next
                }
                buffering && /^\[/ {
                    flush_listener()
                    buffering = 0
                    print
                    next
                }
                buffering {
                    block[++block_len] = $0
                    next
                }
                { print }
                END { flush_listener() }
            ' "$work_file" > "${work_file}.new" && mv "${work_file}.new" "$work_file"
            continue
        fi

        # Заменить/добавить ключ строго внутри нужной секции
        awk -v sec="$section_header" -v key="$fk" -v val="$fv" '
            BEGIN {
                insec = 0
                done = 0
            }

            /^\[/ {
                # если выходим из нужной секции и ключ ещё не вставлен — вставляем перед новой секцией
                if (insec && !done) {
                    print key " = " val
                    done = 1
                }
                # Для массива меняем только первую запись, сохраняя значения остальных.
                insec = (!done && $0 == sec)
                print
                next
            }

            {
                # если мы внутри нужной секции и нашли старый ключ — заменяем его
                if (insec && $1 == key && $2 == "=") {
                    if (!done) {
                        print key " = " val
                        done = 1
                    }
                    next
                }
                print
            }

            END {
                # если секции вообще не было или ключ не был вставлен
                if (!done) {
                    if (!insec) {
                        print ""
                        print sec
                    }
                    print key " = " val
                }
            }
        ' "$work_file" > "${work_file}.new" && mv "${work_file}.new" "$work_file"
    done < "$EXPERT_OVERRIDES_FILE"

    # Список разрешённых strict-ключей telemt отстаёт от схемы парсера.
    if grep -Eq '^config_strict[[:space:]]*=[[:space:]]*true' "$work_file"; then
        if awk '/^\[/ { route=($0=="[[upstreams]]") }
                route && $1=="prefer" { found=1 } END { exit !found }' "$work_file"; then
            log_error "telemt в строгом режиме не принимает upstreams.prefer. Удалите этот параметр или задайте network.prefer"
            rm -f "$work_file"; return 1
        fi
        if grep -q '^user_source_deny[[:space:]]*=' "$work_file" && ! web_engine_at_least 3.5.17; then
            log_error "В строгом режиме для access.user_source_deny нужен telemt 3.5.17+"
            rm -f "$work_file"; return 1
        fi
    fi
    _expert_check_client_mss "$work_file" || { rm -f "$work_file"; return 1; }
    mv "$work_file" "$config_file"
}

# ── Показ карточки параметра ──────────────────────────────────
show_expert_param_card() {
    local section="$1" key="$2"
    local _entry; _entry=$(_expert_find "$section" "$key") || { log_error "Параметр не найден"; return 1; }
    _expert_parse "$_entry"

    local current_val; current_val=$(get_expert_override_value "$section" "$key")

    echo ""
    echo -e "  ${BOLD}Параметр:${NC}    ${section}.${key}"
    echo -e "  ${BOLD}Тип:${NC}         ${EXPERT_P_TYPE}"
    echo -e "  ${BOLD}По умолчанию:${NC} ${EXPERT_P_DEFAULT:-${DIM}(нет)${NC}}"
    echo -e "  ${BOLD}Hot-Reload:${NC}   ${EXPERT_P_HOT}"
    echo -e "  ${BOLD}Допустимо:${NC}   ${EXPERT_P_HINT}"
    echo -e "  ${BOLD}Описание:${NC}"
    echo -e "    ${DIM}${EXPERT_P_DESC}${NC}"
    echo ""
    if [ -n "$current_val" ]; then
        echo -e "  ${BOLD}Текущий override:${NC} ${GREEN}${current_val}${NC}"
    else
        echo -e "  ${BOLD}Текущий override:${NC} ${DIM}не задан (будет использован default)${NC}"
    fi
    echo ""
}

# ── Интерактивная установка параметра ────────────────────────
expert_set_interactive() {
    local section="$1" key="$2"
    local _entry; _entry=$(_expert_find "$section" "$key") || { log_error "Параметр не найден"; return 1; }
    _expert_parse "$_entry"

    show_expert_param_card "$section" "$key"

    local current_val; current_val=$(get_expert_override_value "$section" "$key")

    local input; read_line input "  ${BOLD}Введите значение [${current_val:-${EXPERT_P_DEFAULT}}]:${NC} "
    [ -z "$input" ] && { log_info "Отменено (значение не изменено)"; return 0; }

    # Валидация
    local _err
    _err=$(_expert_validate "$EXPERT_P_VALIDATOR" "$input" 2>&1)
    if [ -n "$_err" ]; then
        log_error "Некорректное значение: ${_err}"
        return 1
    fi

    save_expert_override "$section" "$key" "$input"
    log_success "Override сохранён: [${section}] ${key} = ${input}"

    if [ "${EXPERT_P_HOT}" = "✔" ]; then
        echo -e "  ${DIM}Hot-Reload: ✔ — можно применить через hot-reload${NC}"
    else
        echo -e "  ${YELLOW}Hot-Reload: ✘ — требуется перезапуск прокси${NC}"
    fi
}

# ── Показ активных overrides ──────────────────────────────────
show_expert_overrides() {
    if [ ! -f "$EXPERT_OVERRIDES_FILE" ] || [ ! -s "$EXPERT_OVERRIDES_FILE" ]; then
        log_info "Нет активных expert override"
        echo -e "  ${DIM}Выберите раздел и параметр для добавления${NC}"
        return
    fi

    echo ""
    draw_header "АКТИВНЫЕ EXPERT OVERRIDE"
    echo ""
    # printf считает байты, а не символы: кириллица в заголовке ломала бы
    # выравнивание колонок, поэтому шапку печатаем без padding'а printf.
    echo -e "  ${BOLD}#    СЕКЦИЯ                   КЛЮЧ                     ЗНАЧЕНИЕ${NC}"
    echo -e "  ${DIM}$(_repeat '─' 72)${NC}"
    local _n=0
    while IFS='|' read -r _s _k _v; do
        [[ "$_s" =~ ^[[:space:]]*# ]] && continue
        [[ "$_s" =~ ^[[:space:]]*$ ]] && continue
        [ -z "$_k" ] && continue
        _n=$((_n + 1))

        local _entry; _entry=$(_expert_find "$_s" "$_k") || true
        local _hot=""
        if [ -n "$_entry" ]; then
            _expert_parse "$_entry"
            _hot="${EXPERT_P_HOT}"
        fi

        printf "  %-4s %-24s %-24s %s" "$_n" "$_s" "$_k" "$_v"
        [ "$_hot" = "✔" ] && echo -e " ${DIM}[hot-reload]${NC}" || echo ""
    done < "$EXPERT_OVERRIDES_FILE"
    echo ""
}

# ── Удаление override ─────────────────────────────────────────
expert_delete_interactive() {
    show_expert_overrides
    if [ ! -f "$EXPERT_OVERRIDES_FILE" ] || [ ! -s "$EXPERT_OVERRIDES_FILE" ]; then
        press_any_key; return; fi

    local _sel; read_line _sel "  ${BOLD}Номер override для удаления (или 0 для отмены):${NC} "
    [ "$_sel" = "0" ] || [ -z "$_sel" ] && { log_info "Отменено"; return; }

    local _n=0 _s="" _k=""
    while IFS='|' read -r __s __k __v; do
        [[ "$__s" =~ ^[[:space:]]*# ]] && continue
        [[ "$__s" =~ ^[[:space:]]*$ ]] && continue
        [ -z "$__k" ] && continue
        _n=$((_n + 1))
        if [ "$_n" = "$_sel" ]; then _s="$__s"; _k="$__k"; break; fi
    done < "$EXPERT_OVERRIDES_FILE"

    if [ -z "$_s" ] || [ -z "$_k" ]; then
        log_error "Некорректный номер"; return 1; fi

    delete_expert_override "$_s" "$_k"
    log_success "Override удалён: [${_s}] ${_k}"
}

# ── Меню выбора секции ────────────────────────────────────────
tui_expert_section_menu() {
    clear_screen
    draw_header "РЕЖИМ ЭКСПЕРТА — ВЫБОР РАЗДЕЛА"
    echo ""
    local _idx=0
    local -a _sec_map=()
    for _sec in "${_EXPERT_SECTIONS[@]}"; do
        _idx=$((_idx + 1))
        _sec_map+=("$_sec")
        printf "  ${CYAN}[%2s]${NC}  %s\n" "$_idx" "$_sec"
    done
    echo ""
    echo -e "  ${DIM}[0]${NC}  Назад"
    echo ""
    local _sel; read_line _sel "  Выбор раздела: "
    [ "$_sel" = "0" ] || [ -z "$_sel" ] && return

    if [[ "$_sel" =~ ^[0-9]+$ ]] && [ "$_sel" -ge 1 ] && [ "$_sel" -le "${#_sec_map[@]}" ]; then
        local _chosen_section="${_sec_map[$((_sel - 1))]}"
        tui_expert_key_menu "$_chosen_section"
    else
        log_error "Некорректный выбор"
    fi
}

# Меню и JSON-каталог читают файл один раз за показ, без awk на каждый ключ.
_expert_index_overrides() {
    local _s _k _v
    if [ -f "$EXPERT_OVERRIDES_FILE" ]; then
        while IFS='|' read -r _s _k _v; do
            [ -n "$_s" ] && [ -n "$_k" ] || continue
            [[ "$_s" =~ ^[[:space:]]*# ]] && continue
            _overrides["${_s}|${_k}"]="$_v"
        done < "$EXPERT_OVERRIDES_FILE"
    fi
}

# ── Меню выбора параметра ─────────────────────────────────────
tui_expert_key_menu() {
    local section="$1"
    while true; do
        clear_screen
        draw_header "РАЗДЕЛ: ${section}"
        echo ""

        local -a _keys=()
        local -A _overrides=()
        local _entry _k _cv _marker
        _expert_index_overrides
        for _entry in "${_EXPERT_CATALOG[@]}"; do
            [ "${_entry%%|*}" = "$section" ] || continue
            _expert_parse "$_entry"
            _k="$EXPERT_P_KEY"
            _keys+=("$_k")
            _cv="${_overrides["${section}|${_k}"]:-}"
            _marker=""
            [ -n "$_cv" ] && _marker=" ${GREEN}= ${_cv}${NC}"
            printf "  ${CYAN}[%2s]${NC}  %-40s %b %b\n" \
                "${#_keys[@]}" "$_k" "${DIM}(${EXPERT_P_DEFAULT:-—})${NC}" "$_marker"
        done
        if [ ${#_keys[@]} -eq 0 ]; then
            log_info "Нет параметров для раздела '$section'"
            press_any_key; return
        fi

        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local _sel; read_line _sel "  Выбор параметра: "
        [ "$_sel" = "0" ] || [ -z "$_sel" ] && return

        if [[ "$_sel" =~ ^[0-9]+$ ]] && [ "$_sel" -ge 1 ] && [ "$_sel" -le "${#_keys[@]}" ]; then
            local _chosen_key="${_keys[$((_sel - 1))]}"
            expert_set_interactive "$section" "$_chosen_key"
            press_any_key
        else
            log_error "Некорректный выбор"
        fi
    done
}

# ── Главное меню режима эксперта ──────────────────────────────
tui_expert_menu() {
    if _superexpert_active; then
        clear_screen
        draw_header "РЕЖИМ ЭКСПЕРТА"
        echo ""
        log_warn "Включён режим супер эксперта — override поверх конфига движка не применяются"
        echo -e "  ${DIM}Конфиг целиком берётся из вашего файла:${NC}"
        echo -e "  ${BOLD}${SUPEREXPERT_FILE}${NC}"
        echo -e "  ${DIM}Правьте параметры прямо в нём.${NC}"
        press_any_key
        return
    fi
    while true; do
        clear_screen
        draw_header "РЕЖИМ ЭКСПЕРТА"
        echo ""
        echo -e "  ${YELLOW}⚠ Параметры применяются поверх всех остальных настроек MTProxyL.${NC}"
        echo -e "  ${YELLOW}  Не меняйте значения без понимания их назначения.${NC}"
        echo ""

        # Показать кол-во активных overrides
        local _count=0
        if [ -f "$EXPERT_OVERRIDES_FILE" ]; then
            _count=$(count_lines '^[^#]' "$EXPERT_OVERRIDES_FILE")
        fi
        echo -e "  ${BOLD}Активных override:${NC} ${_count}"
        echo ""
        tui_section "Параметры override"
        echo -e "  ${GREEN}[1]${NC}  Выбрать раздел и параметр"
        echo -e "  ${CYAN}[2]${NC}  Показать активные override"
        echo -e "  ${YELLOW}[3]${NC}  Удалить override"
        echo -e "  ${RED}[4]${NC}  Очистить все override"
        echo ""
        tui_section "Файл и применение"
        echo -e "  ${CYAN}[5]${NC}  Открыть expert.conf в nano"
        echo -e "  ${CYAN}[6]${NC}  Проверить expert.conf"
        echo -e "  ${GREEN}[7]${NC}  Применить override         ${DIM}(hot-reload)${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local choice; choice=$(read_choice "выбор" "0")

        case "$choice" in
            1) tui_expert_section_menu ;;
            2) show_expert_overrides; press_any_key ;;
            3) expert_delete_interactive; press_any_key ;;
            4)
                local _c; read_line _c "  ${RED}Очистить все override? Введите 'yes':${NC} "
                if [ "$_c" = "yes" ]; then
                    clear_all_expert_overrides
                    log_success "Все expert override удалены"
                else log_info "Отменено"; fi
                press_any_key ;;
            5)
                touch "$EXPERT_OVERRIDES_FILE"; chmod 600 "$EXPERT_OVERRIDES_FILE"
                log_warn "Формат: section|key|value"
                log_warn "Пример: censorship|fake_cert_len|4096"
                echo ""
                local editor="${EDITOR:-nano}"
                "$editor" "$EXPERT_OVERRIDES_FILE"
                echo ""
                log_info "Проверка файла..."
                validate_expert_file && log_success "Файл корректен" || log_warn "Обнаружены предупреждения"
                press_any_key ;;
            6)
                validate_expert_file
                if [ $? -eq 0 ]; then log_success "Файл корректен"
                else log_warn "Проверьте предупреждения выше"; fi
                press_any_key ;;
            7)
                log_info "Пересборка конфига с expert override..."
                generate_telemt_config && log_success "Конфиг обновлён" || log_error "Ошибка генерации конфига"
                if is_proxy_running; then
                    reload_target_config &>/dev/null || true
                    log_success "Hot-reload отправлен"
                else log_warn "Прокси не запущен — перезапустите вручную"; fi
                press_any_key ;;
            0|"") return ;;
        esac
    done
}

# ── Машинный вывод для внешней панели ────────────────────────────────────────

# Каталог параметров движка с текущими override-значениями. Валидатор и
# подсказку отдаём вместе с записью — панель строит по ним поле ввода.
expert_catalog_json() {
    local _entry _first=1 _ovr
    local _section_esc _key_esc _type_esc _default_esc
    local _validator_esc _hint_esc _desc_esc _ovr_esc
    local _hot _has_override
    local -A _overrides=()

    _expert_index_overrides

    printf '['
    for _entry in "${_EXPERT_CATALOG[@]}"; do
        _expert_parse "$_entry"
        _ovr="${_overrides["${EXPERT_P_SECTION}|${EXPERT_P_KEY}"]:-}"
        json_escape_fast "$EXPERT_P_SECTION";   _section_esc="$_JSON_ESCAPE_OUT"
        json_escape_fast "$EXPERT_P_KEY";       _key_esc="$_JSON_ESCAPE_OUT"
        json_escape_fast "$EXPERT_P_TYPE";      _type_esc="$_JSON_ESCAPE_OUT"
        json_escape_fast "$EXPERT_P_DEFAULT";   _default_esc="$_JSON_ESCAPE_OUT"
        json_escape_fast "$EXPERT_P_VALIDATOR"; _validator_esc="$_JSON_ESCAPE_OUT"
        json_escape_fast "$EXPERT_P_HINT";      _hint_esc="$_JSON_ESCAPE_OUT"
        json_escape_fast "$EXPERT_P_DESC";      _desc_esc="$_JSON_ESCAPE_OUT"
        json_escape_fast "$_ovr";               _ovr_esc="$_JSON_ESCAPE_OUT"
        _hot=false
        if [ "$EXPERT_P_HOT" = "✔" ] || [ "$EXPERT_P_HOT" = "true" ]; then
            _hot=true
        fi
        _has_override=false
        [ -n "$_ovr" ] && _has_override=true
        [ $_first -eq 1 ] || printf ','
        _first=0
        printf '{"section":"%s","key":"%s","type":"%s","default":"%s","hot_reload":%s,"validator":"%s","hint":"%s","description":"%s","override":"%s","has_override":%s}' \
            "$_section_esc" "$_key_esc" "$_type_esc" "$_default_esc" "$_hot" \
            "$_validator_esc" "$_hint_esc" "$_desc_esc" "$_ovr_esc" "$_has_override"
    done
    printf ']\n'
}

# Только заданные override — короткий ответ, когда весь каталог не нужен.
expert_overrides_json() {
    local _first=1
    printf '['
    if [ -f "$EXPERT_OVERRIDES_FILE" ]; then
        while IFS='|' read -r _s _k _v; do
            [ -n "$_s" ] || continue
            [ $_first -eq 1 ] || printf ','
            _first=0
            printf '{"section":"%s","key":"%s","value":"%s"}' \
                "$(json_escape "$_s")" "$(json_escape "$_k")" "$(json_escape "$_v")"
        done < "$EXPERT_OVERRIDES_FILE"
    fi
    printf ']\n'
}
