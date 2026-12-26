#!/bin/bash
# MTProxyL — управление секретами пользователей

# Лимиты устройств mtdd (заполняет mtdd_devices_load из mtdd_mgr.sh). Объявлен
# и здесь: без ассоциативного массива метка «a-b» под set -u считалась бы
# арифметикой. Уже заполненный (mtdd_mgr.sh раньше) не трогаем.
declare -p _MTDD_DEV >/dev/null 2>&1 || declare -gA _MTDD_DEV=()

# Массивы секретов
declare -a SECRETS_LABELS=()
declare -a SECRETS_KEYS=()
declare -a SECRETS_CREATED=()
declare -a SECRETS_ENABLED=()
declare -a SECRETS_MAX_CONNS=()
declare -a SECRETS_MAX_IPS=()
declare -a SECRETS_QUOTA=()
declare -a SECRETS_EXPIRES=()
declare -a SECRETS_NOTES=()
# Рекламная метка на пользователя ([access.user_ad_tags] у движка). Пусто —
# метки нет; общая метка из настроек остаётся в [general] и не отменяется.
declare -a SECRETS_ADTAG=()
# Скорость на пользователя ([access.user_rate_limits], telemt 3.4.1+):
# «вверх:вниз» в бит/с, 0 — без ограничения в этом направлении.
declare -a SECRETS_RATE=()

# «up:down» → строка для TOML или пусто, если ограничений нет.
_rate_toml() {
    local _up="${1%%:*}" _down="${1##*:}"
    [[ "$1" =~ ^[0-9]+:[0-9]+$ ]] || return 1
    [ "$_up" = 0 ] && [ "$_down" = 0 ] && return 1
    printf '{ up_bps = %s, down_bps = %s }' "$_up" "$_down"
}

# Обратно из TOML цели: «{ up_bps = 1, down_bps = 2 }» → «1:2».
_rate_from_toml() {
    local _v="$1" _up=0 _down=0
    [[ "$_v" =~ up_bps[[:space:]]*=[[:space:]]*([0-9]+) ]] && _up="${BASH_REMATCH[1]}"
    [[ "$_v" =~ down_bps[[:space:]]*=[[:space:]]*([0-9]+) ]] && _down="${BASH_REMATCH[1]}"
    [ "$_up" = 0 ] && [ "$_down" = 0 ] && return 0
    echo "${_up}:${_down}"
}

# Скорость из «10M», «512k», «0» (бит/с) с проверкой потолка движка.
_parse_rate_bps() {
    local _v="${1,,}" _n _m=1
    case "$_v" in
        ""|0|none|-) echo 0; return 0 ;;
        *g) _m=1000000000; _v="${_v%g}" ;;
        *m) _m=1000000; _v="${_v%m}" ;;
        *k) _m=1000; _v="${_v%k}" ;;
    esac
    [[ "$_v" =~ ^[0-9]+$ ]] || return 1
    local _trim="${_v#"${_v%%[!0]*}"}"
    [ -z "$_trim" ] && { echo 0; return 0; }
    [ "${#_trim}" -le 12 ] || return 1
    _n=$(( 10#$_trim * _m ))
    [ "$_n" -ge 0 ] && [ "$_n" -le 100000000000 ] || return 1
    echo "$_n"
}

# Донести изменение пользователей до движка. У telemt это перегенерация
# конфига и SIGHUP, сбои там редки и шумны. У mtdd — синхронизация через API:
# её отказ (API молчит, сборка без полного API) пользователь должен увидеть.
_secret_apply() {
    # У mtdd отказ доставки — ошибка команды: панель и бот должны его увидеть.
    if declare -F mtdd_mgr_active >/dev/null && mtdd_mgr_active; then
        reload_proxy_config
    else
        reload_proxy_config 2>/dev/null || true
    fi
}

save_secrets() {
    mkdir -p "$INSTALL_DIR"
    local tmp
    tmp=$(_mktemp "$INSTALL_DIR") || { log_error "Не удалось создать временный файл"; return 1; }

    echo "# MTProxyL — база секретов v${VERSION}" > "$tmp"
    echo "# Формат: LABEL|SECRET|CREATED_TS|ENABLED|MAX_CONNS|MAX_IPS|QUOTA_BYTES|EXPIRES|NOTES|AD_TAG|RATE_UP:RATE_DOWN" >> "$tmp"

    if [ ${#SECRETS_LABELS[@]} -gt 0 ]; then
        local i
        for i in "${!SECRETS_LABELS[@]}"; do
            # Заметка идёт не последней, поэтому «|» в ней сдвинул бы поля —
            # вырезаем разделитель, а не ломаем строку.
            local _note="${SECRETS_NOTES[$i]:-}"; _note="${_note//|/ }"
            echo "${SECRETS_LABELS[$i]}|${SECRETS_KEYS[$i]}|${SECRETS_CREATED[$i]}|${SECRETS_ENABLED[$i]}|${SECRETS_MAX_CONNS[$i]:-0}|${SECRETS_MAX_IPS[$i]:-0}|${SECRETS_QUOTA[$i]:-0}|${SECRETS_EXPIRES[$i]:-0}|${_note}|${SECRETS_ADTAG[$i]:-}|${SECRETS_RATE[$i]:-}" >> "$tmp"
        done
    fi

    chmod 600 "$tmp"
    if [ "${_CH_TUI:-}" = 1 ]; then _change_menu_begin secret; fi
    if [ "${_CH_ACTION:-}" = secret ] && [ -n "${_CH_BEFORE:-}" ]; then
        if [ -z "${_CH_USERS:-}" ]; then
            _CH_USERS=$(_change_user_fields "$SECRETS_FILE" "$tmp" 2>/dev/null) || _CH_USERS=null
        else
            _CH_USERS=null
        fi
    fi
    if ! mv "$tmp" "$SECRETS_FILE"; then
        if [ "${_CH_TUI:-}" = 1 ]; then _change_menu_end 1 || :; fi
        return 1
    fi
    if [ "${_CH_TUI:-}" = 1 ]; then _change_menu_end 0; fi
}

# Те же правила, что в цикле load_secrets ниже. Печатает присваивания
# массивов для eval; строки берутся в одинарные кавычки.
_load_secrets_awk() {
    awk -F'|' -v now="$2" '
        function q(s,    n, i, p, r) {
            n = split(s, p, "\047"); r = p[1]
            for (i = 2; i <= n; i++) r = r "\047\\\047\047" p[i]
            return "\047" r "\047"
        }
        function add(name, v) { out[name] = out[name] " " q(v) }
        {
            lab = $1
            if (lab ~ /^[[:space:]]*#/ || lab ~ /^[[:space:]]*$/) next
            sec = $2
            if (sec == "") next
            if (lab !~ /^[a-zA-Z0-9_-]+$/) next
            if (sec !~ /^[0-9a-fA-F]+$/ || length(sec) != 32) next
            mc = ($5 == "" ? "0" : $5); if (mc !~ /^[0-9]+$/) mc = "0"
            mi = ($6 == "" ? "0" : $6); if (mi !~ /^[0-9]+$/) mi = "0"
            qt = ($7 == "" ? "0" : $7); if (qt !~ /^[0-9]+$/) qt = "0"
            en = ($4 == "" ? "true" : $4); if (en != "true" && en != "false") en = "true"
            cr = ($3 == "" ? now : $3); if (cr !~ /^[0-9]+$/) cr = now
            ex = ($8 == "" ? "0" : $8)
            if (ex != "0" && ex !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9](T[0-9:Z+.-]+)?$/) ex = "0"
            at = $10; if (at !~ /^[0-9a-fA-F]+$/ || length(at) != 32) at = ""
            rt = $11; if (NF > 11 || rt !~ /^[0-9]+:[0-9]+$/) rt = ""
            add("LABELS", lab); add("KEYS", sec); add("CREATED", cr); add("ENABLED", en)
            add("MAX_CONNS", mc); add("MAX_IPS", mi); add("QUOTA", qt); add("EXPIRES", ex)
            add("NOTES", $9); add("ADTAG", at); add("RATE", rt)
        }
        END {
            n = split("LABELS KEYS CREATED ENABLED MAX_CONNS MAX_IPS QUOTA EXPIRES NOTES ADTAG RATE", f, " ")
            for (i = 1; i <= n; i++) printf "SECRETS_%s=(%s)\n", f[i], out[f[i]]
        }
    ' "$1"
}

load_secrets() {
    SECRETS_LABELS=(); SECRETS_KEYS=(); SECRETS_CREATED=(); SECRETS_ENABLED=()
    SECRETS_MAX_CONNS=(); SECRETS_MAX_IPS=(); SECRETS_QUOTA=()
    SECRETS_EXPIRES=(); SECRETS_NOTES=(); SECRETS_ADTAG=(); SECRETS_RATE=()

    [ -f "$SECRETS_FILE" ] || return 0

    # Разбор и проверки — одним awk, массивы — одним eval: цикл bash по
    # строкам с регулярками стоил ~0.15 с на 300 пользователей и звался
    # по нескольку раз за команду.
    local _decl
    if _decl=$(_load_secrets_awk "$SECRETS_FILE" "${EPOCHSECONDS:-$(date +%s)}") && [ -n "$_decl" ]; then
        eval "$_decl"
        return 0
    fi

    while IFS='|' read -r label secret created enabled max_conns max_ips quota expires notes adtag rate; do
        [[ "$label" =~ ^[[:space:]]*# ]] && continue
        [[ "$label" =~ ^[[:space:]]*$ ]] && continue
        [ -z "$secret" ] && continue
        [[ "$label" =~ ^[a-zA-Z0-9_-]+$ ]] || continue
        [[ "$secret" =~ ^[0-9a-fA-F]{32}$ ]] || continue

        local _mc="${max_conns:-0}" _mi="${max_ips:-0}" _q="${quota:-0}" _en="${enabled:-true}"
        [[ "$_mc" =~ ^[0-9]+$ ]] || _mc="0"
        [[ "$_mi" =~ ^[0-9]+$ ]] || _mi="0"
        [[ "$_q" =~ ^[0-9]+$ ]] || _q="0"
        [ "$_en" != "true" ] && [ "$_en" != "false" ] && _en="true"

        SECRETS_LABELS+=("$label")
        SECRETS_KEYS+=("$secret")
        local _cr="${created:-$(date +%s)}"
        [[ "$_cr" =~ ^[0-9]+$ ]] || _cr=$(date +%s)
        SECRETS_CREATED+=("$_cr")
        SECRETS_ENABLED+=("$_en")
        SECRETS_MAX_CONNS+=("$_mc")
        SECRETS_MAX_IPS+=("$_mi")
        SECRETS_QUOTA+=("$_q")
        local _ex="${expires:-0}"
        if [ "$_ex" != "0" ] && ! [[ "$_ex" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9:Z+.-]+)?$ ]]; then
            _ex="0"
        fi
        SECRETS_EXPIRES+=("$_ex")
        SECRETS_NOTES+=("${notes:-}")
        # Поля метки нет в базах до 1.4.9 — там она просто пустая.
        local _at="${adtag:-}"
        [[ "$_at" =~ ^[0-9a-fA-F]{32}$ ]] || _at=""
        SECRETS_ADTAG+=("$_at")
        local _rt="${rate:-}"
        [[ "$_rt" =~ ^[0-9]+:[0-9]+$ ]] || _rt=""
        SECRETS_RATE+=("$_rt")
    done < "$SECRETS_FILE"
}

# Разбор строки импорта в _IMP_*. Понимает экспорт (из менеджера и из
# реаниматора) и файл базы секретов: у базы в третьем поле метка времени (issue #29).
_secret_parse_line() {
    local -a _f=()
    IFS='|' read -ra _f <<< "$1"
    _IMP_L="${_f[0]:-}"; _IMP_K="${_f[1]:-}"
    # Цель mtdd допускает и точку, и до 64 символов (её собственное правило).
    { [[ "$_IMP_L" =~ ^[a-zA-Z0-9_-]+$ ]] && [ ${#_IMP_L} -le 32 ]; } \
        || { declare -F _target_is_mtdd >/dev/null && _target_is_mtdd && _mtdd_label_ok "$_IMP_L"; } \
        || return 1
    [[ "$_IMP_K" =~ ^[0-9a-fA-F]{32}$ ]] || return 1
    if [[ "${_f[2]:-}" =~ ^[0-9]{9,}$ ]]; then
        _IMP_CR="${_f[2]}";     _IMP_EN="${_f[3]:-true}"; _IMP_MC="${_f[4]:-0}"; _IMP_MI="${_f[5]:-0}"
        _IMP_Q="${_f[6]:-0}";   _IMP_EX="${_f[7]:-0}";    _IMP_N="${_f[8]:-}";   _IMP_AT="${_f[9]:-}"
        _IMP_RT="${_f[10]:-}"
    else
        _IMP_CR="$(date +%s)";  _IMP_EN="${_f[2]:-true}"; _IMP_MC="${_f[3]:-0}"; _IMP_MI="${_f[4]:-0}"
        _IMP_Q="${_f[5]:-0}";   _IMP_EX="${_f[6]:-0}";    _IMP_N="${_f[7]:-}";   _IMP_AT="${_f[8]:-}"
        _IMP_RT="${_f[9]:-}"
    fi
    # Те же проверки, что в load_secrets: чужой файл приносит что угодно.
    [[ "$_IMP_MC" =~ ^[0-9]+$ ]] || _IMP_MC="0"
    [[ "$_IMP_MI" =~ ^[0-9]+$ ]] || _IMP_MI="0"
    [[ "$_IMP_Q"  =~ ^[0-9]+$ ]] || _IMP_Q="0"
    [ "$_IMP_EN" = "true" ] || [ "$_IMP_EN" = "false" ] || _IMP_EN="true"
    if [ -z "$_IMP_EX" ] || { [ "$_IMP_EX" != "0" ] \
        && ! [[ "$_IMP_EX" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9:Z+.-]+)?$ ]]; }; then
        _IMP_EX="0"
    fi
    [[ "$_IMP_AT" =~ ^[0-9a-fA-F]{32}$ ]] || _IMP_AT=""
    [[ "$_IMP_RT" =~ ^[0-9]+:[0-9]+$ ]] || _IMP_RT=""
    _IMP_N="${_IMP_N//|/ }"
    return 0
}

# «-» вместо файла — данные со стандартного ввода (так их передаёт панель).
_secret_import_source() {
    if [ "${1:-}" = "-" ]; then
        local _tmp; _tmp=$(_mktemp) || return 1
        cat > "$_tmp"
        echo "$_tmp"
        return 0
    fi
    [ -f "${1:-}" ] || { log_error "Файл не найден: ${1:-}"; return 1; }
    echo "$1"
}

secret_import_file() {
    local _file; _file=$(_secret_import_source "${1:-}") || return 1

    local _added=0 _dup=0 _bad=0 _line _ex
    local _IMP_L _IMP_K _IMP_CR _IMP_EN _IMP_MC _IMP_MI _IMP_Q _IMP_EX _IMP_N _IMP_AT _IMP_RT
    while IFS= read -r _line || [ -n "$_line" ]; do
        [[ "$_line" =~ ^[[:space:]]*# ]] && continue
        [[ "$_line" =~ ^[[:space:]]*$ ]] && continue
        _secret_parse_line "$_line" || { _bad=$((_bad + 1)); continue; }

        local _i _exists=false
        for _i in "${!SECRETS_LABELS[@]}"; do
            [ "${SECRETS_LABELS[$_i]}" = "$_IMP_L" ] && { _exists=true; break; }
        done
        if $_exists; then _dup=$((_dup + 1)); continue; fi
        if _ex=$(_secret_key_owner "$_IMP_K"); then
            log_warn "${_IMP_L}: ключ уже у пользователя '${_ex}' — пропущен"
            _dup=$((_dup + 1)); continue
        fi

        SECRETS_LABELS+=("$_IMP_L");   SECRETS_KEYS+=("$_IMP_K")
        SECRETS_CREATED+=("$_IMP_CR"); SECRETS_ENABLED+=("$_IMP_EN")
        SECRETS_MAX_CONNS+=("$_IMP_MC"); SECRETS_MAX_IPS+=("$_IMP_MI")
        SECRETS_QUOTA+=("$_IMP_Q");    SECRETS_EXPIRES+=("$_IMP_EX")
        SECRETS_NOTES+=("$_IMP_N");    SECRETS_ADTAG+=("$_IMP_AT")
        SECRETS_RATE+=("$_IMP_RT")
        _added=$((_added + 1))
    done < "$_file"
    [ "${1:-}" != "-" ] || rm -f "$_file"

    if [ "$_added" -gt 0 ]; then
        save_secrets
        _secret_apply
    fi
    log_success "Импортировано: ${_added}, пропущено дубликатов: ${_dup}, строк с ошибкой: ${_bad}"
    return 0
}

_SECRET_EXPORT_HEADER="# label|key|enabled|max_conns|max_ips|quota|expires|notes|ad_tag|rate_up:rate_down"

# Экспорт в формате, который читает импорт. «-» — в стандартный вывод.
_secret_export_write() {
    local _file="$1" _rows="$2" _count="$3"
    [ -n "$_file" ] || { log_error "Требуется имя файла"; return 1; }
    if [ "$_file" = "-" ]; then
        printf '%s\n%s' "$_SECRET_EXPORT_HEADER" "$_rows"
        return 0
    fi
    local _tmp; _tmp=$(_mktemp "$(dirname "$_file")") || { log_error "Не удалось создать временный файл"; return 1; }
    printf '%s\n%s' "$_SECRET_EXPORT_HEADER" "$_rows" > "$_tmp"
    chmod 600 "$_tmp"
    mv "$_tmp" "$_file"
    log_success "Экспортировано ${_count} секретов в ${_file}"
}

secret_export_file() {
    local _rows="" _i _note
    for _i in "${!SECRETS_LABELS[@]}"; do
        # «|» в заметке сдвинул бы поля при обратном импорте.
        _note="${SECRETS_NOTES[$_i]:-}"; _note="${_note//|/ }"
        _rows+="${SECRETS_LABELS[$_i]}|${SECRETS_KEYS[$_i]}|${SECRETS_ENABLED[$_i]}|${SECRETS_MAX_CONNS[$_i]:-0}|${SECRETS_MAX_IPS[$_i]:-0}|${SECRETS_QUOTA[$_i]:-0}|${SECRETS_EXPIRES[$_i]:-0}|${_note}|${SECRETS_ADTAG[$_i]:-}|${SECRETS_RATE[$_i]:-}"$'\n'
    done
    _secret_export_write "${1:-}" "$_rows" "${#SECRETS_LABELS[@]}"
}

# Чей это ключ: движок узнаёт клиента по ключу, и у второго владельца того
# же ключа лимиты и статистика не работали бы. $2 — индекс, который не в счёт.
_secret_key_owner() {
    local _k="${1,,}" _skip="${2:--1}" _i
    for _i in "${!SECRETS_KEYS[@]}"; do
        [ "$_i" = "$_skip" ] && continue
        [ "${SECRETS_KEYS[$_i],,}" = "$_k" ] && { echo "${SECRETS_LABELS[$_i]}"; return 0; }
    done
    return 1
}

_target_key_owner() {
    local _k="${1,,}" _st _lb _key
    while IFS='|' read -r _st _lb _key; do
        [ -n "$_lb" ] && [ "${_key,,}" = "$_k" ] && { echo "$_lb"; return 0; }
    done < <(_target_section_pairs "access.users")
    return 1
}

# Добавить секрет
secret_add() {
    local label="$1" custom_secret="${2:-}" no_restart="${3:-false}"

    [ -z "$label" ] && { log_error "Требуется метка"; return 1; }
    [[ "$label" =~ ^[a-zA-Z0-9_-]+$ ]] || { log_error "Метка: только a-z, 0-9, _, -"; return 1; }
    [ ${#label} -gt 32 ] && { log_error "Метка: максимум 32 символа"; return 1; }

    local i
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_LABELS[$i]}" = "$label" ] && { log_error "Секрет '${label}' уже существует"; return 1; }
    done

    local raw_secret="${custom_secret:-$(generate_secret)}" _owner
    [[ "$raw_secret" =~ ^[0-9a-fA-F]{32}$ ]] || { log_error "Секрет: ровно 32 hex-символа"; return 1; }
    if _owner=$(_secret_key_owner "$raw_secret"); then
        log_error "Этот ключ уже у пользователя '${_owner}'"; return 1
    fi

    SECRETS_LABELS+=("$label")
    SECRETS_KEYS+=("$raw_secret")
    SECRETS_CREATED+=("$(date +%s)")
    SECRETS_ENABLED+=("true")
    SECRETS_MAX_CONNS+=("0")
    SECRETS_MAX_IPS+=("0")
    SECRETS_QUOTA+=("0")
    SECRETS_EXPIRES+=("0")
    SECRETS_NOTES+=("")
    SECRETS_ADTAG+=("")
    SECRETS_RATE+=("")

    save_secrets
    [ "$no_restart" != "true" ] && _secret_apply

    local server_ip server_port
    server_ip=$(proxy_link_host)
    server_port=$(proxy_link_port)

    log_success "Секрет '${label}' создан"
    echo ""
    _print_secret_links "$server_ip" "$server_port" "$raw_secret"
    echo ""
}

# Ссылки одного секрета всех включённых видов. QR в терминале не рисуем:
# в узком окне он рассыпается, а ссылку всё равно копируют текстом.
_print_secret_links() {
    local _ip="$1" _port="$2" _raw="$3"
    local _kind _sec _dom _title
    while mtproto_is_enabled 2>/dev/null && IFS='|' read -r _kind _sec _dom; do
        [ -n "$_sec" ] || continue
        _title="$(link_kind_title "$_kind" "$_dom")"
        echo -e "  ${BOLD}Ссылка для Telegram${NC} ${DIM}(${_title})${NC}"
        echo -e "  ${CYAN}tg://proxy?server=${_ip}&port=${_port}&secret=${_sec}${NC}"
        echo -e "  ${BOLD}Веб-ссылка${NC} ${DIM}(${_title})${NC}"
        echo -e "  ${CYAN}https://t.me/proxy?server=${_ip}&port=${_port}&secret=${_sec}${NC}"
        echo ""
    done <<< "$(build_link_secrets "$_raw")"

    # WEB — отдельный тип прокси со своим доменом и без порта в ссылке.
    if web_is_enabled 2>/dev/null; then
        local _wl; _wl=$(web_link_for_secret "$_raw" 2>/dev/null)
        if [ -n "$_wl" ]; then
            echo -e "  ${BOLD}Ссылка для Telegram${NC} ${DIM}(WEB)${NC}"
            echo -e "  ${CYAN}${_wl}${NC}"
            echo ""
        fi
    fi
}

# Удалить секрет
secret_remove() {
    local label="$1" force="${2:-false}" no_restart="${3:-false}"

    local idx=-1 i
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_LABELS[$i]}" = "$label" ] && { idx=$i; break; }
    done
    [ $idx -eq -1 ] && { log_error "Секрет '${label}' не найден"; return 1; }
    [ ${#SECRETS_LABELS[@]} -le 1 ] && { log_error "Нельзя удалить последний секрет"; return 1; }

    if [ "$force" != "true" ] && [ -t 0 ]; then
        echo -e "  ${YELLOW}Удалить секрет '${label}'? Пользователи с этим ключом будут отключены.${NC}"
        local confirm; read_line confirm "  ${BOLD}Введите 'yes':${NC} "
        [ "$confirm" != "yes" ] && { log_info "Отменено"; return 0; }
    fi

    local -a nl=() nk=() nc=() ne=() nmc=() nmi=() nq=() nex=() nn=() nat=() nrt=()
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "$i" -eq "$idx" ] && continue
        nl+=("${SECRETS_LABELS[$i]}"); nk+=("${SECRETS_KEYS[$i]}")
        nc+=("${SECRETS_CREATED[$i]}"); ne+=("${SECRETS_ENABLED[$i]}")
        nmc+=("${SECRETS_MAX_CONNS[$i]:-0}"); nmi+=("${SECRETS_MAX_IPS[$i]:-0}")
        nq+=("${SECRETS_QUOTA[$i]:-0}"); nex+=("${SECRETS_EXPIRES[$i]:-0}")
        nn+=("${SECRETS_NOTES[$i]:-}"); nat+=("${SECRETS_ADTAG[$i]:-}")
        nrt+=("${SECRETS_RATE[$i]:-}")
    done
    SECRETS_LABELS=("${nl[@]}"); SECRETS_KEYS=("${nk[@]}")
    SECRETS_CREATED=("${nc[@]}"); SECRETS_ENABLED=("${ne[@]}")
    SECRETS_MAX_CONNS=("${nmc[@]}"); SECRETS_MAX_IPS=("${nmi[@]}")
    SECRETS_QUOTA=("${nq[@]}"); SECRETS_EXPIRES=("${nex[@]}")
    SECRETS_NOTES=("${nn[@]}"); SECRETS_ADTAG=("${nat[@]}")
    SECRETS_RATE=("${nrt[@]}")

    save_secrets
    if declare -F _expert_user_move >/dev/null; then
        _expert_user_move "$label" || log_warn 'Не удалось убрать имя из экспертных параметров telemt'
    fi
    declare -F mtdd_devices_drop >/dev/null && mtdd_devices_drop "$label"
    [ "$no_restart" != "true" ] && _secret_apply
    log_success "Секрет '${label}' удалён"
}

# Ротация секрета
secret_rotate() {
    local label="$1" _want="${2:-}"
    if [ -n "$_want" ] && ! [[ "$_want" =~ ^[0-9a-fA-F]{32}$ ]]; then
        log_error "Секрет: ровно 32 шестнадцатеричных символа"
        return 1
    fi
    local idx=-1 i
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_LABELS[$i]}" = "$label" ] && { idx=$i; break; }
    done
    [ $idx -eq -1 ] && { log_error "Секрет '${label}' не найден"; return 1; }

    local new_secret="${_want,,}" _owner
    [ -n "$new_secret" ] || new_secret=$(generate_secret)
    if _owner=$(_secret_key_owner "$new_secret" "$idx"); then
        log_error "Этот ключ уже у пользователя '${_owner}'"; return 1
    fi
    SECRETS_KEYS[$idx]="$new_secret"
    SECRETS_CREATED[$idx]="$(date +%s)"

    save_secrets
    _secret_apply

    local server_ip server_port
    server_ip=$(proxy_link_host)
    server_port=$(proxy_link_port)

    log_success "Секрет '${label}' обновлён"
    echo ""
    _print_secret_links "$server_ip" "$server_port" "$new_secret"
}

# Включить/выключить секрет
secret_toggle() {
    local label="$1" action="${2:-toggle}"
    local idx=-1 i
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_LABELS[$i]}" = "$label" ] && { idx=$i; break; }
    done
    [ $idx -eq -1 ] && { log_error "Секрет '${label}' не найден"; return 1; }

    local _will_disable=false
    case "$action" in
        enable)  SECRETS_ENABLED[$idx]="true" ;;
        disable) _will_disable=true; SECRETS_ENABLED[$idx]="false" ;;
        toggle)
            if [ "${SECRETS_ENABLED[$idx]}" = "true" ]; then
                _will_disable=true; SECRETS_ENABLED[$idx]="false"
            else
                SECRETS_ENABLED[$idx]="true"
            fi ;;
    esac

    if $_will_disable; then
        local _en_count=0
        for i in "${!SECRETS_ENABLED[@]}"; do
            [ "${SECRETS_ENABLED[$i]}" = "true" ] && _en_count=$((_en_count + 1))
        done
        if [ "$_en_count" -eq 0 ]; then
            SECRETS_ENABLED[$idx]="true"
            log_error "Нельзя отключить последний активный секрет"
            return 1
        fi
    fi

    save_secrets
    _secret_apply
    log_success "Секрет '${label}': ${SECRETS_ENABLED[$idx]}"
}

# Установить лимиты
# Срок действия в том виде, в каком его понимает движок: голая дата для него
# не значение времени, а обрывок, и конфиг с ней он читать отказывается —
# у цели реаниматора это означает, что она больше не стартует.
# Возвращает "0", если срок снимают.
_normalize_expiry() {
    local _v="$1"
    case "$_v" in
        ""|0|never|нет) echo "0"; return 0 ;;
    esac
    # Форму проверяем регуляркой, существование даты — календарём: 2027-13-99
    # выглядит правильно, но движок его не примет и цель не поднимется.
    if [[ "$_v" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
        date -d "$_v" +%s &>/dev/null || { log_error "Такой даты не существует: ${_v}"; return 1; }
        # «до 1 января» человек понимает как «включая первое».
        echo "${_v}T23:59:59Z"; return 0
    fi
    if [[ "$_v" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$ ]]; then
        date -d "$_v" +%s &>/dev/null || { log_error "Такой даты не существует: ${_v}"; return 1; }
        echo "$_v"; return 0
    fi
    log_error "Срок: YYYY-MM-DD, полная дата RFC3339 или 0"
    return 1
}

secret_set_limits() {
    local label="$1" max_conns="${2:-}" max_ips="${3:-}" quota="${4:-}" expires="${5:-}"
    local idx=-1 i
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_LABELS[$i]}" = "$label" ] && { idx=$i; break; }
    done
    [ $idx -eq -1 ] && { log_error "Секрет '${label}' не найден"; return 1; }

    if [ -n "$max_conns" ]; then
        [[ "$max_conns" =~ ^[0-9]+$ ]] || { log_error "Макс. соединений: число"; return 1; }
        SECRETS_MAX_CONNS[$idx]="$max_conns"
    fi
    if [ -n "$max_ips" ]; then
        [[ "$max_ips" =~ ^[0-9]+$ ]] || { log_error "Макс. IP: число"; return 1; }
        SECRETS_MAX_IPS[$idx]="$max_ips"
    fi
    if [ -n "$quota" ]; then
        local quota_bytes
        quota_bytes=$(parse_human_bytes "$quota") || { log_error "Квота: напр. 5G, 500M, 0"; return 1; }
        SECRETS_QUOTA[$idx]="$quota_bytes"
    fi
    if [ -n "$expires" ]; then
        local _exp
        _exp=$(_normalize_expiry "$expires") || return 1
        SECRETS_EXPIRES[$idx]="$_exp"
    fi

    save_secrets || return 1
    _secret_apply || return 1
    log_success "Лимиты обновлены для '${label}'"
}

# Рекламная метка отдельного пользователя — секция [access.user_ad_tags]
# у движка. Общая метка в [general] от этого не отменяется: она остаётся для
# всех, у кого своей нет.
# Заметка к пользователю: кому выдан, телефон, оплата. Движку не уходит.
# Без текста — показать, «-» — стереть.
secret_set_note() {
    local label="$1"; shift 2>/dev/null || true
    local text="$*" idx=-1 i
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_LABELS[$i]}" = "$label" ] && { idx=$i; break; }
    done
    [ $idx -eq -1 ] && { log_error "Секрет '${label}' не найден"; return 1; }
    if [ -z "$text" ]; then
        echo "${SECRETS_NOTES[$idx]:-}"
        return 0
    fi
    [ "$text" = "-" ] && text=""
    # «|» и переводы строк сломали бы строку базы.
    text="${text//[|[:cntrl:]]/ }"
    text=$(sed 's/^ *//; s/ *$//' <<< "$text")
    if [ "${#text}" -gt 200 ]; then
        log_error "Заметка: не длиннее 200 символов"; return 1
    fi
    # mtdd считает заметку в байтах: не больше 256, кириллица — по 2 байта.
    if mtdd_mgr_active && [ "$(printf '%s' "$text" | wc -c)" -gt 256 ]; then
        log_error "Заметка: у mtdd не длиннее 256 байт (около 128 кириллических символов)"; return 1
    fi
    SECRETS_NOTES[$idx]="$text"
    save_secrets || return 1
    if [ -n "$text" ]; then log_success "Заметка для '${label}' сохранена"; else log_success "Заметка '${label}' стёрта"; fi
    mtdd_mgr_active && { _secret_apply || return 1; }
    return 0
}

secret_set_adtag() {
    local label="$1" tag="${2:-}"
    local idx=-1 i
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_LABELS[$i]}" = "$label" ] && { idx=$i; break; }
    done
    [ $idx -eq -1 ] && { log_error "Секрет '${label}' не найден"; return 1; }

    case "$tag" in
        remove|none|"-"|"0")
            SECRETS_ADTAG[$idx]=""
            save_secrets
            _secret_apply
            log_success "Метка снята с '${label}'"
            return 0 ;;
    esac
    if [ -z "$tag" ]; then
        echo "${SECRETS_ADTAG[$idx]:-}"
        return 0
    fi
    if ! [[ "$tag" =~ ^[0-9a-fA-F]{32}$ ]]; then
        log_error "Метка: ровно 32 hex-символа (её выдаёт @MTProxybot)"
        return 1
    fi
    SECRETS_ADTAG[$idx]="$tag"
    save_secrets
    _secret_apply
    log_success "Метка задана для '${label}'"
}

_rate_up()   { [[ "$1" =~ ^([0-9]+):[0-9]+$ ]] && echo "${BASH_REMATCH[1]}" || echo 0; }
_rate_down() { [[ "$1" =~ ^[0-9]+:([0-9]+)$ ]] && echo "${BASH_REMATCH[1]}" || echo 0; }
# То же без подшелла — для циклов по всем пользователям: кладёт в _RATE_UP/_RATE_DOWN.
_rate_split() {
    if [[ "$1" =~ ^([0-9]+):([0-9]+)$ ]]; then
        _RATE_UP="${BASH_REMATCH[1]}"; _RATE_DOWN="${BASH_REMATCH[2]}"
    else
        _RATE_UP=0; _RATE_DOWN=0
    fi
}

# Скорость пользователя: вверх и вниз в бит/с, «0» — без ограничения.
_secret_rate_value() {
    local _up _down
    _up=$(_parse_rate_bps "${1:-0}") || { log_error "Скорость вверх: число бит/с, можно 10M, 512k; не больше 100G"; return 1; }
    _down=$(_parse_rate_bps "${2:-0}") || { log_error "Скорость вниз: число бит/с, можно 10M, 512k; не больше 100G"; return 1; }
    if [ "$_up" = 0 ] && [ "$_down" = 0 ]; then echo ""; else echo "${_up}:${_down}"; fi
}

secret_set_rate() {
    local label="$1" _rt
    local idx=-1 i
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_LABELS[$i]}" = "$label" ] && { idx=$i; break; }
    done
    [ $idx -eq -1 ] && { log_error "Секрет '${label}' не найден"; return 1; }
    _rt=$(_secret_rate_value "${2:-0}" "${3:-0}") || return 1
    # mtdd считает в байтах и меньше 1024 байт/с не принимает.
    if mtdd_mgr_active && [ -n "$_rt" ]; then
        _mtdd_rate_bytes "$(_rate_up "$_rt")" >/dev/null && _mtdd_rate_bytes "$(_rate_down "$_rt")" >/dev/null || return 1
    fi
    SECRETS_RATE[$idx]="$_rt"
    save_secrets
    _secret_apply
    if [ -n "$_rt" ]; then
        log_success "Скорость '${label}': вверх $(_rate_human "$(_rate_up "$_rt")"), вниз $(_rate_human "$(_rate_down "$_rt")")"
    else
        log_success "Ограничение скорости снято с '${label}'"
    fi
}

_rate_human() {
    _rate_human_v "$1"
    printf '%s' "$_RH_OUT"
}

_rate_human_v() {
    local _b="${1:-0}" _x
    [[ "$_b" =~ ^[0-9]+$ ]] || _b=0
    if [ "$_b" = 0 ]; then _RH_OUT="без ограничения"
    elif [ "$_b" -ge 1000000 ]; then
        _x=$(( (_b * 2 + 100000) / 200000 ))
        _RH_OUT="$(( _x / 10 )).$(( _x % 10 )) Мбит/с"
    else
        _RH_OUT="$(( (_b * 2 + 1000) / 2000 )) кбит/с"
    fi
}

# Израсходованную квоту считает сам движок, поэтому и сбрасывает её он —
# через свой API. Трафик в статистике MTProxyL при этом не трогаем.
secret_reset_quota() {
    local _label="$1" _cfg _port _host _auth _resp _code
    [[ "$_label" =~ ^[a-zA-Z0-9_-]+$ ]] || { log_error "Требуется метка"; return 1; }
    engine_is_mtdd && { mtdd_user_reset_quota "$_label"; return; }
    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        _target_users_ready || return 1
        [ -n "$(_target_user_state "$_label")" ] || { log_error "Пользователь '${_label}' не найден у цели"; return 1; }
        _cfg="$DETECTED_CONFIG_PATH"
    else
        local _i _found=""
        for _i in "${!SECRETS_LABELS[@]}"; do
            [ "${SECRETS_LABELS[$_i]}" = "$_label" ] && { _found=1; break; }
        done
        [ -n "$_found" ] || { log_error "Секрет '${_label}' не найден"; return 1; }
        _cfg=$(_engine_config_path)
    fi
    _telemt_api_enabled "$_cfg" || { log_error "API движка выключен — сбросить квоту нечем"; return 1; }
    _port=$(_get_telemt_api_port "$_cfg")
    _host=$(_telemt_api_host "$_cfg")
    _auth=$(_get_telemt_auth_header "$_cfg")
    local -a _auth_h=()
    [ -n "$_auth" ] && _auth_h=(-H "Authorization: ${_auth}")
    _resp=$(curl -s --max-time 10 --connect-timeout 3 -X POST "${_auth_h[@]}" \
        -w $'\n%{http_code}' "http://${_host}:${_port}/v1/users/${_label}/reset-quota" 2>/dev/null) || {
        log_error "API движка не отвечает"; return 1; }
    _code="${_resp##*$'\n'}"
    if [ "$_code" = "200" ]; then
        log_success "Квота '${_label}' сброшена"
        return 0
    fi
    log_error "Движок не сбросил квоту (HTTP ${_code}): $(printf '%s' "${_resp%$'\n'*}" | head -c 300)"
    return 1
}

# Список секретов
# Человекочитаемые лимиты секрета: соединения, IP, квота трафика, срок.
# Пустые (0) не показываем — иначе колонка превращается в шум.
_secret_limits_text() {
    _secret_limits_text_v "$@"
    echo "$_SLT_OUT"
}

# Без форков, результат в _SLT_OUT: таблица зовёт это на каждого пользователя.
_secret_limits_text_v() {
    local _i="$1" _used="${2:-0}"
    local _mc="${SECRETS_MAX_CONNS[$_i]:-0}"
    local _mi="${SECRETS_MAX_IPS[$_i]:-0}"
    local _q="${SECRETS_QUOTA[$_i]:-0}"
    local _ex="${SECRETS_EXPIRES[$_i]:-0}"
    local _out=""

    [ "$_mc" != "0" ] && [ -n "$_mc" ] && _out="соед ${_mc}"
    if [ "$_mi" != "0" ] && [ -n "$_mi" ]; then
        [ -n "$_out" ] && _out+=" · "
        _out+="IP ${_mi}"
    fi
    # Поля mtdd (devices.conf; заполняет mtdd_devices_load).
    local _lbl="${SECRETS_LABELS[$_i]:-}" _dv _dm _cn
    _dv="${_MTDD_DEV[$_lbl]:-}"; _dm="${_MTDD_DOM[$_lbl]:-}"; _cn="${_MTDD_CAN[$_lbl]:-}"
    if [ -n "$_dv" ]; then
        [ -n "$_out" ] && _out+=" · "
        _out+="устр ${_dv}"
    fi
    if [ -n "$_dm" ]; then
        [ -n "$_out" ] && _out+=" · "
        _out+="домен ${_dm}"
    fi
    if [ -n "$_cn" ]; then
        [ -n "$_out" ] && _out+=" · "
        _out+="ловушка"
    fi
    if [ "$_q" != "0" ] && [ -n "$_q" ] && [[ "$_q" =~ ^[0-9]+$ ]]; then
        [ -n "$_out" ] && _out+=" · "
        _fmt_bytes_v "$_q"
        if [ "${_used:-0}" -gt 0 ] 2>/dev/null; then
            _out+="квота ${_FB_OUT} ($(( (_used * 200 + _q) / (2 * _q) ))%)"
        else
            _out+="квота ${_FB_OUT}"
        fi
    fi
    local _rt="${SECRETS_RATE[$_i]:-}"
    if [ -n "$_rt" ]; then
        [ -n "$_out" ] && _out+=" · "
        _rate_split "$_rt"
        _rate_human_v "$_RATE_UP"; _out+="↑${_RH_OUT}"
        _rate_human_v "$_RATE_DOWN"; _out+=" ↓${_RH_OUT}"
    fi
    if [ "$_ex" != "0" ] && [ -n "$_ex" ]; then
        [ -n "$_out" ] && _out+=" · "
        local _ex_fmt="${_ex%%T*}" _now _expired=0
        # Срок в UTC с Z сравниваем строкой с текущим временем — без date.
        if [[ "$_ex" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
            TZ=UTC printf -v _now '%(%Y-%m-%dT%H:%M:%SZ)T' -1
            [[ "$_ex" < "$_now" ]] && _expired=1
        else
            local _ex_epoch; _ex_epoch=$(_iso_to_epoch "$_ex")
            [ "${_ex_epoch:-0}" -gt 0 ] 2>/dev/null && [ "$_ex_epoch" -lt "${EPOCHSECONDS:-$(date +%s)}" ] && _expired=1
        fi
        if [ "$_expired" = 1 ]; then
            _out+="истёк ${_ex_fmt}"
        else
            _out+="до ${_ex_fmt}"
        fi
    fi

    _SLT_OUT="${_out:-—}"
}

# Машинный список секретов для панели. В менеджере движок записать
# пользователя не может — владелец здесь MTProxyL.
# Секрет отдаём: без него не собрать ссылки tg://. Только root.
_USER_IPS_DB="${INSTALL_DIR}/relay_stats/user_ips_db"
_TARGET_USER_IPS_DB="${INSTALL_DIR}/relay_stats/target_user_ips_db"

# Построить массив истории IP одного пользователя как JSON.
_user_ip_history_json() {
    local _label="$1" _db_file="$2" _first=1 _ip _fs _ls
    printf '['
    while IFS='|' read -r _ip _fs _ls; do
        [ -n "$_ip" ] || continue
        [ $_first -eq 1 ] || printf ','
        _first=0
        printf '{"ip":"%s","first_seen":%s,"last_seen":%s}' "$(json_escape "$_ip")" "${_fs:-0}" "${_ls:-0}"
    done < <(_user_ip_history "$_label" "$_db_file")
    printf ']'
}

secret_list_json() {
    load_secrets
    # Раз увиденный IP остаётся в истории и после того, как сессия
    # закончилась — сначала копим свежие данные из API движка (если он
    # отвечает), потом читаем историю уже из файла.
    local _json="${1:-}"
    if [ -n "$_json" ] || _json=$(_get_telemt_users_json "$(_engine_config_path)" 2>/dev/null); then
        _target_user_ip_lists "$_json" | _flush_user_ip_history "$_USER_IPS_DB"
    fi

    # Статистика — одним проходом (_user_stats_bulk), JSON — одним awk:
    # цикл bash с экранированием каждого поля и каждого IP стоил ~1 с на
    # 300 пользователей.
    _user_stats_bulk || return 1
    # Лимит устройств — у mtdd Manager (devices.conf), иначе 0.
    declare -F mtdd_devices_load >/dev/null && mtdd_devices_load
    local _i _l _rows=""
    for _i in "${!SECRETS_LABELS[@]}"; do
        _l="${SECRETS_LABELS[$_i]}"
        _rows+="${_l}|${SECRETS_KEYS[$_i]}|${SECRETS_CREATED[$_i]:-0}|${SECRETS_ENABLED[$_i]}|${SECRETS_MAX_CONNS[$_i]:-0}|${SECRETS_MAX_IPS[$_i]:-0}|${SECRETS_QUOTA[$_i]:-0}|${SECRETS_EXPIRES[$_i]:-0}|${SECRETS_NOTES[$_i]:-}|${SECRETS_ADTAG[$_i]:-}|${SECRETS_RATE[$_i]:-}|${_US_TOT_IN[$_l]:-0}|${_US_TOT_OUT[$_l]:-0}|${_MTDD_DEV[$_l]:-0}|${_MTDD_DOM[$_l]:-}|${_MTDD_CAN[$_l]:-}"$'\n'
    done
    printf '%s' "$_rows" | awk -F'|' -v ipdb="$_USER_IPS_DB" '
        # Как json_escape: \ и ", табуляция, перевод строки; CR выкидываем.
        function rep(s, a, b,    n, i, p, r) {
            n = split(s, p, a); r = p[1]
            for (i = 2; i <= n; i++) r = r b p[i]
            return r
        }
        function esc(s) {
            s = rep(s, "\\", "\\\\"); s = rep(s, "\"", "\\\"")
            s = rep(s, "\t", "\\t"); s = rep(s, "\r", ""); return rep(s, "\n", "\\n")
        }
        BEGIN {
            while ((getline line < ipdb) > 0) {
                n = split(line, f, "|")
                if (f[1] != "USER" || f[2] == "" || f[3] == "") continue
                ls = f[5]; for (i = 6; i <= n; i++) ls = ls "|" f[i]
                e = "{\"ip\":\"" esc(f[3]) "\",\"first_seen\":" (f[4] == "" ? 0 : f[4]) ",\"last_seen\":" (ls == "" ? 0 : ls) "}"
                if (f[2] in hist) hist[f[2]] = hist[f[2]] "," e; else hist[f[2]] = e
            }
            close(ipdb)
            printf "["
        }
        {
            up = 0; down = 0
            if ($11 ~ /^[0-9]+:[0-9]+$/) { split($11, r, ":"); up = r[1]; down = r[2] }
            printf "%s{\"label\":\"%s\",\"secret\":\"%s\",\"created\":%s,\"enabled\":%s,\"max_conns\":%s,\"max_ips\":%s,\"quota_bytes\":%s,\"expires\":\"%s\",\"notes\":\"%s\",\"ad_tag\":\"%s\",\"rate_limit_up_bps\":%s,\"rate_limit_down_bps\":%s,\"total_in\":%s,\"total_out\":%s,\"total_bytes\":%s,\"max_devices\":%s,\"tls_domain\":\"%s\",\"canary\":%s,\"ip_history\":[%s]}", \
                (NR > 1 ? "," : ""), esc($1), esc($2), $3, ($4 == "true" ? "true" : "false"), $5, $6, $7, \
                esc($8), esc($9), $10, up, down, $12, $13, sprintf("%.0f", $12 + $13), ($14 ~ /^[0-9]+$/ ? $14 : 0), esc($15), ($16 != "" ? "true" : "false"), hist[$1]
        }
        END { printf "]\n" }
    ' 
}

secret_list() {
    local _page=0 _per_page=0 _filter=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --page)     _page="${2:-1}"; shift 2 ;;
            --per-page) _per_page="${2:-15}"; shift 2 ;;
            --filter)   _filter="${2:-}"; shift 2 ;;
            *) shift ;;
        esac
    done
    load_secrets
    _SECRET_LIST_TOTAL=${#SECRETS_LABELS[@]}
    _SECRET_LIST_MATCHED=0
    _SECRET_LIST_PAGE=1
    _SECRET_LIST_PAGES=1
    if [ ${#SECRETS_LABELS[@]} -eq 0 ]; then
        log_info "Нет настроенных пользователей"
        echo -e "  ${DIM}Выполните: mtproxyl secret add <метка>${NC}"
        return
    fi

    # Фильтруем индексы (по метке и заметке, без учёта регистра), сохраняя исходные номера #.
    local -a _idxs=()
    local i _fl="${_filter,,}" _hay
    for i in "${!SECRETS_LABELS[@]}"; do
        if [ -n "$_fl" ]; then
            _hay="${SECRETS_LABELS[$i],,} ${SECRETS_NOTES[$i]:-}"
            _hay="${_hay,,}"
            [[ "$_hay" == *"$_fl"* ]] || continue
        fi
        _idxs+=("$i")
    done
    _SECRET_LIST_MATCHED=${#_idxs[@]}

    local _start=0 _end=${#_idxs[@]}
    if [ "$_per_page" -gt 0 ] && [ "$_page" -gt 0 ]; then
        _SECRET_LIST_PAGES=$(( (_SECRET_LIST_MATCHED + _per_page - 1) / _per_page ))
        [ "$_SECRET_LIST_PAGES" -lt 1 ] && _SECRET_LIST_PAGES=1
        [ "$_page" -gt "$_SECRET_LIST_PAGES" ] && _page=$_SECRET_LIST_PAGES
        _SECRET_LIST_PAGE=$_page
        _start=$(( (_page - 1) * _per_page ))
        _end=$(( _start + _per_page ))
        [ "$_end" -gt "$_SECRET_LIST_MATCHED" ] && _end=$_SECRET_LIST_MATCHED
    fi

    local _cols=100 _compact=0 _tbl_w=100
    if [ "$_page" -gt 0 ] || [ -t 1 ]; then
        declare -F refresh_term_width >/dev/null && refresh_term_width
        _cols="${TERM_COLS:-80}"
        [ "$_cols" -lt 100 ] && _compact=1
        _tbl_w=$(( _cols - 4 ))
        [ "$_tbl_w" -gt 100 ] && _tbl_w=100
        [ "$_tbl_w" -lt 56 ] && _tbl_w=56
    fi

    echo ""
    draw_header "ПОЛЬЗОВАТЕЛИ (СЕКРЕТЫ)"
    echo ""
    if [ "$_SECRET_LIST_MATCHED" -eq 0 ]; then
        echo -e "  ${DIM}По фильтру «${_filter}» ничего не найдено (всего пользователей: ${_SECRET_LIST_TOTAL}).${NC}"
        echo ""
        return
    fi
    # Ширины считаем в символах (_pad), а не байтах: с printf %-Ns
    # кириллица в шапке разъезжалась относительно строк.
    if [ "$_compact" -eq 1 ]; then
        echo -e "  ${BOLD}$(_pad '#' 3) $(_pad 'МЕТКА' 14) $(_pad 'СТ' 4) $(_pad 'СКАЧАНО' 9) $(_pad 'ОТПРАВЛЕНО' 10) ЛИМИТЫ${NC}"
    else
        echo -e "  ${BOLD}$(_pad '#' 3) $(_pad 'МЕТКА' 16) $(_pad 'СТАТУС' 9) $(_pad 'СОЗДАН' 11) $(_pad 'СКАЧАНО' 11) $(_pad 'ОТПРАВЛЕНО' 11) ЛИМИТЫ${NC}"
    fi
    echo -e "  ${DIM}$(_repeat '─' "$_tbl_w")${NC}"

    # Строки собираем без подшеллов: статистика всех пользователей — одним
    # проходом, форматирование — в переменные.
    _user_stats_bulk || return 1
    declare -F mtdd_devices_load >/dev/null && mtdd_devices_load
    local _pos label status_plain status_color created_fmt u_in u_out _num _lbl _fin _fout _note _max_note _out=""
    _max_note=$(( _tbl_w - 7 ))
    [ "$_max_note" -lt 24 ] && _max_note=24
    for (( _pos=_start; _pos<_end; _pos++ )); do
        i="${_idxs[$_pos]}"
        label="${SECRETS_LABELS[$i]}"
        u_in="${_US_TOT_IN[$label]:-0}"; u_out="${_US_TOT_OUT[$label]:-0}"
        _secret_limits_text_v "$i" "$(( u_in + u_out ))"
        printf -v _num '%-3s' "$((i+1))"
        if [ "$_compact" -eq 1 ]; then
            if [ "${SECRETS_ENABLED[$i]}" = "true" ]; then
                status_plain="вкл "; status_color="$GREEN"
            else
                status_plain="выкл"; status_color="$RED"
            fi
            _lbl="$label"; [ "${#_lbl}" -gt 14 ] && _lbl="${_lbl:0:13}…"
            _pad_v "$_lbl" 14; _lbl="$_PAD_OUT"
            _fmt_bytes_v "$u_in"; _pad_v "$_FB_OUT" 9; _fin="$_PAD_OUT"
            _fmt_bytes_v "$u_out"; _pad_v "$_FB_OUT" 10; _fout="$_PAD_OUT"
            local _lim_show="$_SLT_OUT"
            if [ "$_page" -gt 0 ]; then
                local _max_lim=$(( _cols - 47 ))
                [ "$_max_lim" -lt 16 ] && _max_lim=16
                if [ "${#_lim_show}" -gt "$_max_lim" ]; then
                    _lim_show="${_lim_show:0:$((_max_lim - 1))}…"
                fi
            fi
            _out+="  ${_num} ${_lbl} ${status_color}${status_plain}${NC} ${_fin} ${_fout} ${DIM}${_lim_show}${NC}"$'\n'
        else
            if [ "${SECRETS_ENABLED[$i]}" = "true" ]; then
                status_plain="активен  "; status_color="$GREEN"
            else
                status_plain="выключен "; status_color="$RED"
            fi
            printf -v created_fmt '%-11(%Y-%m-%d)T' "${SECRETS_CREATED[$i]}" 2>/dev/null || created_fmt="?          "
            _lbl="$label"; [ "${#_lbl}" -gt 16 ] && _lbl="${_lbl:0:15}…"
            _pad_v "$_lbl" 16; _lbl="$_PAD_OUT"
            _fmt_bytes_v "$u_in"; _pad_v "$_FB_OUT" 11; _fin="$_PAD_OUT"
            _fmt_bytes_v "$u_out"; _pad_v "$_FB_OUT" 11; _fout="$_PAD_OUT"
            _out+="  ${_num} ${_lbl} ${status_color}${status_plain}${NC} ${created_fmt} ${_fin} ${_fout} ${DIM}${_SLT_OUT}${NC}"$'\n'
        fi
        if [ -n "${SECRETS_NOTES[$i]:-}" ]; then
            _note="${SECRETS_NOTES[$i]}"
            if [ "$_compact" -eq 1 ] && [ "${#_note}" -gt "$_max_note" ]; then
                _note="${_note:0:$((_max_note - 1))}…"
            fi
            _out+="      ${DIM}📝 ${_note}${NC}"$'\n'
        fi
    done
    printf '%b' "$_out"
    if [ "$_per_page" -gt 0 ] && [ "$_page" -gt 0 ] && { [ "$_SECRET_LIST_PAGES" -gt 1 ] || [ -n "$_filter" ]; }; then
        local _shown_from=$(( _start + 1 )) _shown_to=$_end
        local _info="Стр. ${_SECRET_LIST_PAGE}/${_SECRET_LIST_PAGES} (${_shown_from}–${_shown_to} из ${_SECRET_LIST_MATCHED})"
        [ -n "$_filter" ] && _info+=" · фильтр: «${_filter}»"
        echo -e "  ${DIM}${_info}${NC}"
    fi
    echo ""
}
# Все рабочие ссылки секрета — по одной в строке. С выключенной маскировкой
# движок принимает и dd, и ee, и обе ссылки настоящие.
get_proxy_links() {
    local label="${1:-}"
    local server_ip server_port
    server_ip=$(proxy_link_host)
    server_port=$(proxy_link_port)

    if [ -z "$label" ]; then
        local i
        for i in "${!SECRETS_LABELS[@]}"; do
            [ "${SECRETS_ENABLED[$i]}" = "true" ] && { label="${SECRETS_LABELS[$i]}"; break; }
        done
    fi
    [ -z "$label" ] && { log_error "Нет активных секретов"; return 1; }

    local idx=-1 i
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_LABELS[$i]}" = "$label" ] && { idx=$i; break; }
    done
    [ $idx -eq -1 ] && { log_error "Секрет '${label}' не найден"; return 1; }

    local _kind _sec _dom
    while mtproto_is_enabled 2>/dev/null && IFS='|' read -r _kind _sec _dom; do
        [ -n "$_sec" ] || continue
        echo "tg://proxy?server=${server_ip}&port=${server_port}&secret=${_sec}"
    done <<< "$(build_link_secrets "${SECRETS_KEYS[$idx]}")"

    # WEB — отдельный тип прокси: свой домен, свой префикс секрета, без порта.
    web_is_enabled 2>/dev/null && web_link_for_secret "${SECRETS_KEYS[$idx]}" 2>/dev/null
    return 0
}

# Одна ссылка — первая из списка. Её ждут те, кто читает вывод строкой:
# QR-код и телеграм-бот.
get_proxy_link() {
    local _links
    _links=$(get_proxy_links "${1:-}") || return 1
    printf '%s\n' "$_links" | head -1
}

# Получить список меток включённых секретов для конфига
get_enabled_labels_quoted() {
    local result="" first=true i
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_ENABLED[$i]}" = "true" ] || continue
        if $first; then result="\"${SECRETS_LABELS[$i]}\""; first=false
        else result+=", \"${SECRETS_LABELS[$i]}\""; fi
    done
    echo "$result"
}

# Клонирование секрета
secret_clone() {
    local src="$1" new="$2"
    [ -z "$src" ] || [ -z "$new" ] && { log_error "Использование: secret clone <источник> <новая_метка>"; return 1; }
    [[ "$new" =~ ^[a-zA-Z0-9_-]+$ ]] || { log_error "Метка: только a-z, 0-9, _, -"; return 1; }

    local idx=-1 i
    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_LABELS[$i]}" = "$src" ] && { idx=$i; break; }
    done
    [ $idx -eq -1 ] && { log_error "Секрет '${src}' не найден"; return 1; }

    for i in "${!SECRETS_LABELS[@]}"; do
        [ "${SECRETS_LABELS[$i]}" = "$new" ] && { log_error "Секрет '${new}' уже существует"; return 1; }
    done

    SECRETS_LABELS+=("$new")
    SECRETS_KEYS+=("$(generate_secret)")
    SECRETS_CREATED+=("$(date +%s)")
    SECRETS_ENABLED+=("true")
    SECRETS_MAX_CONNS+=("${SECRETS_MAX_CONNS[$idx]:-0}")
    SECRETS_MAX_IPS+=("${SECRETS_MAX_IPS[$idx]:-0}")
    SECRETS_QUOTA+=("${SECRETS_QUOTA[$idx]:-0}")
    SECRETS_EXPIRES+=("${SECRETS_EXPIRES[$idx]:-0}")
    SECRETS_NOTES+=("${SECRETS_NOTES[$idx]:-}")
    SECRETS_ADTAG+=("${SECRETS_ADTAG[$idx]:-}")
    SECRETS_RATE+=("${SECRETS_RATE[$idx]:-}")

    save_secrets
    _secret_apply

    local server_ip server_port
    server_ip=$(proxy_link_host)
    server_port=$(proxy_link_port)
    log_success "Секрет '${new}' клонирован из '${src}'"
    _print_secret_links "$server_ip" "$server_port" "${SECRETS_KEYS[-1]}"
}

# Переименование
_rename_user_stats_files() {
    local _from="$1" _to="$2"; shift 2
    local _file _tmp _failed=0
    for _file in "$@"; do
        [ -f "$_file" ] || continue
        _tmp=$(_mktemp "$(dirname "$_file")") || { _failed=1; continue; }
        awk -F'|' -v OFS='|' -v old="$_from" -v new="$_to" '
            $1 == "USER" && $2 == old { $2 = new }
            $1 == old { $1 = new }
            { print }
        ' "$_file" > "$_tmp" && cat "$_tmp" > "$_file" || _failed=1
        rm -f "$_tmp"
    done
    return "$_failed"
}

secret_rename() {
    local old="$1" new="$2"
    [ -z "$old" ] || [ -z "$new" ] && { log_error "Использование: secret rename <старая> <новая>"; return 1; }
    [[ "$new" =~ ^[a-zA-Z0-9_-]+$ ]] || { log_error "Метка: только a-z, 0-9, _, -"; return 1; }

    local idx=-1 i
    for i in "${!SECRETS_LABELS[@]}"; do [ "${SECRETS_LABELS[$i]}" = "$old" ] && { idx=$i; break; }; done
    [ $idx -eq -1 ] && { log_error "Секрет '${old}' не найден"; return 1; }
    for i in "${!SECRETS_LABELS[@]}"; do [ "${SECRETS_LABELS[$i]}" = "$new" ] && { log_error "'${new}' уже существует"; return 1; }; done

    SECRETS_LABELS[$idx]="$new"
    save_secrets || { SECRETS_LABELS[$idx]="$old"; log_error "Не удалось сохранить новое имя"; return 1; }
    if declare -F _expert_user_move >/dev/null; then
        _expert_user_move "$old" "$new" || log_warn 'Не удалось заменить имя в экспертных параметрах telemt'
    fi
    if declare -F _expert_quota_period_move >/dev/null; then
        _expert_quota_period_move "$old" "$new" || log_warn 'Имя изменено, но период квоты перенести не удалось: проверьте access.user_quota_periods'
    fi
    shaping_rename_profile "$old" "$new" 2>/dev/null || true
    declare -F mtdd_devices_rename >/dev/null && { mtdd_devices_rename "$old" "$new" || log_warn "Лимит устройств перенести не удалось"; }
    _traffic_locked _rename_user_stats_files "$old" "$new" \
        "${INSTALL_DIR}/relay_stats/traffic_db" \
        "${INSTALL_DIR}/relay_stats/user_ips_db" \
        "${INSTALL_DIR}/relay_stats/user_session_snapshot" \
        || log_warn "Имя изменено, но накопленную статистику перенести не удалось"
    _secret_apply
    log_success "Переименован: '${old}' → '${new}'"
}

# Показать лимиты
secret_show_limits() {
    local label="${1:-}"
    if [ -z "$label" ]; then
        echo ""
        draw_header "ЛИМИТЫ ПОЛЬЗОВАТЕЛЕЙ"
        echo ""
        # У mtdd в Manager — ещё лимит устройств (max_devices).
        local _dev=false
        declare -F mtdd_mgr_active >/dev/null && mtdd_mgr_active && { _dev=true; mtdd_devices_load; }
        if [ "$_dev" = true ]; then
            printf "  ${BOLD}%-4s %-16s %-10s %-8s %-8s %-12s %-14s${NC}\n" "#" "МЕТКА" "СОЕД." "IP" "УСТР." "КВОТА" "СРОК"
            echo -e "  ${DIM}$(_repeat '─' 78)${NC}"
        else
            printf "  ${BOLD}%-4s %-16s %-10s %-8s %-12s %-14s${NC}\n" "#" "МЕТКА" "СОЕД." "IP" "КВОТА" "СРОК"
            echo -e "  ${DIM}$(_repeat '─' 70)${NC}"
        fi
        local i
        for i in "${!SECRETS_LABELS[@]}"; do
            local c="${SECRETS_MAX_CONNS[$i]:-0}" p="${SECRETS_MAX_IPS[$i]:-0}"
            local q="${SECRETS_QUOTA[$i]:-0}" e="${SECRETS_EXPIRES[$i]:-0}"
            local d="${_MTDD_DEV[${SECRETS_LABELS[$i]}]:-0}"
            [ "$c" = "0" ] && c="${DIM}∞${NC}" ; [ "$p" = "0" ] && p="${DIM}∞${NC}"
            [ "$d" = "0" ] && d="${DIM}∞${NC}"
            [ "$q" = "0" ] && q="${DIM}∞${NC}" || q="$(format_bytes "$q")"
            [ "$e" = "0" ] && e="${DIM}нет${NC}" || e="${e%%T*}"
            if [ "$_dev" = true ]; then
                printf "  %-4s %-16s %-10b %-8b %-8b %-12b %-14b\n" "$((i+1))" "${SECRETS_LABELS[$i]}" "$c" "$p" "$d" "$q" "$e"
            else
                printf "  %-4s %-16s %-10b %-8b %-12b %-14b\n" "$((i+1))" "${SECRETS_LABELS[$i]}" "$c" "$p" "$q" "$e"
            fi
        done
        echo ""
    else
        local idx=-1 i
        for i in "${!SECRETS_LABELS[@]}"; do [ "${SECRETS_LABELS[$i]}" = "$label" ] && { idx=$i; break; }; done
        [ $idx -eq -1 ] && { log_error "Секрет '${label}' не найден"; return 1; }
        local c="${SECRETS_MAX_CONNS[$idx]:-0}" p="${SECRETS_MAX_IPS[$idx]:-0}"
        local q="${SECRETS_QUOTA[$idx]:-0}" e="${SECRETS_EXPIRES[$idx]:-0}"
        echo ""
        echo -e "  ${BOLD}Лимиты '${label}':${NC}"
        echo -e "  Макс. TCP соединений: $([ "$c" = "0" ] && echo "без ограничений" || echo "$c")"
        echo -e "  Макс. уникальных IP:  $([ "$p" = "0" ] && echo "без ограничений" || echo "$p")"
        if declare -F mtdd_mgr_active >/dev/null && mtdd_mgr_active; then
            local _dv; _dv=$(mtdd_devices_get "$label")
            echo -e "  Устройств (mtdd):     ${_dv:-без ограничений}"
        fi
        echo -e "  Квота трафика:        $([ "$q" = "0" ] && echo "без ограничений" || echo "$(format_bytes "$q")")"
        echo -e "  Срок действия:        $([ "$e" = "0" ] && echo "бессрочно" || echo "$e")"
        local _rt="${SECRETS_RATE[$idx]:-}"
        echo -e "  Скорость:             $([ -n "$_rt" ] && echo "вверх $(_rate_human "$(_rate_up "$_rt")"), вниз $(_rate_human "$(_rate_down "$_rt")")" || echo "без ограничений")"
        echo ""
    fi
}

# ═══════════════════════════════════════════════════════════════
#  Пользователи цели (режим реаниматора)
# ═══════════════════════════════════════════════════════════════
# Источник правды — [access.users] цели, пишем прямо в её файле.
# Выключенный пользователь остаётся закомментированным.
_TARGET_USER_MARK='#mtproxyl-off '

# Секции цели, где пользователь упоминается по метке. Порядок важен только для
# вывода — удаляем и переименовываем во всех.
_TARGET_LIMIT_SECTIONS='access.user_max_tcp_conns access.user_max_unique_ips access.user_data_quota access.user_quota_periods access.user_expirations access.user_ad_tags access.user_rate_limits'

_target_users_ready() {
    if [ -z "${DETECTED_CONFIG_PATH:-}" ] || [ ! -f "$DETECTED_CONFIG_PATH" ]; then
        log_error "Конфиг цели не найден — выполните 'mtproxyl detect'"
        return 1
    fi
    return 0
}

# Строки «состояние|ключ|значение» из секции цели. Выключенные пользователи
# помечены own-префиксом, поэтому возвращаются наравне с активными.
_target_section_pairs() {
    local _sect="$1" _file="${2:-$DETECTED_CONFIG_PATH}"
    # У mtdd пользователи живут в его хранилище, а не в секциях конфига:
    # состав «вкл|метка|секрет» берётся из API, прочих секций у него нет.
    if _is_mtdd_cfg "$_file"; then
        [ "$_sect" = "access.users" ] || return 0
        # API не ответил — ошибка, а не пустой список: иначе вызывающие
        # (stats reset orphans) приняли бы всех пользователей за удалённых.
        local _rows; _rows=$(_mtdd_py users-tsv 2>/dev/null) || return 1
        awk -F'|' '$1 != "" { print ($2 == "true" ? "on" : "off") "|" $1 "|" $3 }' <<< "$_rows"
        return 0
    fi
    awk -v sect="[${_sect}]" -v mark="$_TARGET_USER_MARK" '
        BEGIN { insect = 0 }
        {
            t = $0; sub(/^[[:space:]]+/, "", t)
            header = t
            sub(/[[:space:]]*#.*$/, "", header)
            sub(/[[:space:]]+$/, "", header)
            if (header ~ /^\[/) { insect = (header == sect) ? 1 : 0; next }
            if (!insect) next
            off = 0
            if (substr(t, 1, length(mark)) == mark) {
                off = 1; t = substr(t, length(mark) + 1)
                sub(/^[[:space:]]+/, "", t)
            } else if (t ~ /^#/) next
            if (t !~ /^[A-Za-z0-9_.-]+[[:space:]]*=/) next
            eq = index(t, "=")
            name = substr(t, 1, eq - 1); val = substr(t, eq + 1)
            sub(/[[:space:]]*#.*$/, "", val)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", name)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
            gsub(/^["'"'"']|["'"'"']$/, "", val)
            if (name == "" || val == "") next
            print (off ? "off" : "on") "|" name "|" val
        }
    ' "$_file" 2>/dev/null
}

# Удаление ключа из своей секции. Пишем через cat >, чтобы у чужого файла
# сохранились владелец и права — как в _toml_safe_set.
_toml_safe_unset() {
    local _key="$1" _section="$2" _file="$3"
    [ -f "$_file" ] || return 1
    _target_toml_guard || return 1
    local _tmp; _tmp=$(_mktemp) || return 1
    awk -v sect="[${_section}]" -v k="$_key" -v mark="$_TARGET_USER_MARK" '
        BEGIN { insect = 0 }
        {
            t = $0; sub(/^[[:space:]]+/, "", t)
            if (t ~ /^\[/) { insect = (t == sect) ? 1 : 0; print; next }
            if (insect) {
                s = t
                if (substr(s, 1, length(mark)) == mark) {
                    s = substr(s, length(mark) + 1); sub(/^[[:space:]]+/, "", s)
                }
                if (s ~ ("^" k "[[:space:]]*=")) next
            }
            print
        }
    ' "$_file" > "$_tmp" || { rm -f "$_tmp"; return 1; }
    [ -s "$_tmp" ] || { rm -f "$_tmp"; return 1; }
    cat "$_tmp" > "$_file" || { rm -f "$_tmp"; return 1; }
    rm -f "$_tmp"
}

# Комментирование и обратно — без потери самой строки.
_toml_toggle_key() {
    local _key="$1" _section="$2" _file="$3" _want="$4"
    [ -f "$_file" ] || return 1
    _target_toml_guard || return 1
    local _tmp; _tmp=$(_mktemp) || return 1
    awk -v sect="[${_section}]" -v k="$_key" -v mark="$_TARGET_USER_MARK" -v want="$_want" '
        BEGIN { insect = 0; hit = 0 }
        {
            line = $0
            t = line; sub(/^[[:space:]]+/, "", t)
            if (t ~ /^\[/) { insect = (t == sect) ? 1 : 0; print line; next }
            if (insect) {
                s = t; off = 0
                if (substr(s, 1, length(mark)) == mark) {
                    off = 1; s = substr(s, length(mark) + 1); sub(/^[[:space:]]+/, "", s)
                }
                if (s ~ ("^" k "[[:space:]]*=")) {
                    hit = 1
                    if (want == "off") print (off ? line : mark s)
                    else print s
                    next
                }
            }
            print line
        }
        END { exit hit ? 0 : 1 }
    ' "$_file" > "$_tmp" || { rm -f "$_tmp"; return 1; }
    [ -s "$_tmp" ] || { rm -f "$_tmp"; return 1; }
    cat "$_tmp" > "$_file" || { rm -f "$_tmp"; return 1; }
    rm -f "$_tmp"
}

# Секция лимитов без единой строки — наш собственный мусор. Чистим только
# те, что перечислены в _TARGET_LIMIT_SECTIONS, чужие не трогаем.
_target_drop_empty_limit_section() {
    local _sect="$1"
    _target_toml_guard || return 1
    [ -n "$(_target_section_pairs "$_sect")" ] && return 0
    local _tmp; _tmp=$(_mktemp) || return 1
    awk -v sect="[${_sect}]" '
        BEGIN { insect = 0; nb = 0 }
        function flush_blanks(   i) { for (i = 1; i <= nb; i++) print blanks[i]; nb = 0 }
        {
            t = $0; sub(/^[[:space:]]+/, "", t)
            if (t ~ /^\[/) {
                if (t == sect) { insect = 1; nb = 0; next }
                insect = 0; flush_blanks(); print; next
            }
            # Пустые строки внутри выбрасываемой секции придерживаем: если она
            # и правда пуста, они уйдут вместе с заголовком.
            if (insect && t == "") { blanks[++nb] = $0; next }
            if (insect) { insect = 0; flush_blanks() }
            print
        }
        END { flush_blanks() }
    ' "$DETECTED_CONFIG_PATH" > "$_tmp" || { rm -f "$_tmp"; return 1; }
    [ -s "$_tmp" ] || { rm -f "$_tmp"; return 1; }
    cat "$_tmp" > "$DETECTED_CONFIG_PATH" || { rm -f "$_tmp"; return 1; }
    rm -f "$_tmp"
}

# Записать ключ в секцию цели, создав саму секцию, если её ещё нет.
_target_set_in_section() {
    local _key="$1" _value="$2" _section="$3"
    _target_toml_guard || return 1
    _toml_safe_set "$_key" "$_value" "$_section" "$DETECTED_CONFIG_PATH" && return 0
    printf '\n[%s]\n%s = %s\n' "$_section" "$_key" "$_value" >> "$DETECTED_CONFIG_PATH"
}

# 'on', 'off' или пусто, если такого пользователя у цели нет.
_target_user_state() {
    local _label="$1" _row
    _row=$(_target_section_pairs "access.users" | awk -F'|' -v l="$_label" '$2 == l { print $1; exit }')
    printf '%s' "$_row"
}

# Ссылок у пользователя может быть несколько (dd и ee сразу) — печатаем
# каждую своей строкой, иначе вторая уезжает без отступа и цвета.
_echo_links() {
    local _l
    while IFS= read -r _l; do
        [ -n "$_l" ] && echo -e "  ${CYAN}${_l}${NC}"
    done <<< "$1"
}

_target_user_secret() {
    _target_section_pairs "access.users" | awk -F'|' -v l="$1" '$2 == l { print $3; exit }'
}

_target_user_limit() {
    _target_section_pairs "$2" | awk -F'|' -v l="$1" '$2 == l { print $3; exit }'
}

# Ссылки строятся по конфигу цели, а не по нашим настройкам: домен и режим
# маскировки у чужого движка свои. Может вернуть несколько строк — по одной
# на каждый включённый вид ссылки.
# WEB-ссылка идёт следом за обычными: движок её не отдаёт, а тип прокси
# в клиенте отдельный.
_target_web_link() {
    local _label="$1" _raw
    # В реаниматоре WEB поднимает сам владелец конфига — читаем оттуда.
    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        web_target_link "$_label" 2>/dev/null || true
        return 0
    fi
    web_is_enabled 2>/dev/null || return 0
    web_link_for_label "$_label" 2>/dev/null && return 0
    _raw=$(_target_user_secret "$_label" 2>/dev/null) || return 0
    [ -n "$_raw" ] || return 0
    web_link_for_secret "$_raw" 2>/dev/null || true
}

target_user_link() {
    _target_is_mtdd && { mtdd_user_link "$@"; return; }
    local _label="$1" _raw _domain _mask _full _ip _port

    # Если API цели отвечает — ссылки уже собраны самим движком, включая dd и
    # ee сразу. Свои строить незачем: у него правда о включённых режимах.
    local _json _u _l _from_api=""
    if _json=$(_get_telemt_users_json 2>/dev/null); then
        while IFS='|' read -r _u _l; do
            [ "$_u" = "$_label" ] && [ -n "$_l" ] && _from_api+="${_l}"$'\n'
        done <<< "$(_target_links_ipv4 "$_json")"
    fi
    if [ -n "$_from_api" ]; then
        printf '%s' "$_from_api"
        _target_web_link "$_label"
        return 0
    fi

    _raw=$(_target_user_secret "$_label")
    [ -n "$_raw" ] || return 1
    _domain=$(_toml_get_string_in_section "censorship" "tls_domain" "$DETECTED_CONFIG_PATH")
    _mask=$(_toml_get_string_in_section "censorship" "mask" "$DETECTED_CONFIG_PATH")
    local -a _secrets=()
    if [ "$_mask" = "false" ] || [ -z "$_domain" ]; then
        _secrets=("dd${_raw}")
    else
        _secrets=("ee${_raw}$(domain_to_hex "$_domain")")
        while IFS= read -r _full; do
            [ -n "$_full" ] && [ "${_full,,}" != "${_domain,,}" ] || continue
            _secrets+=("ee${_raw}$(domain_to_hex "$_full")")
        done < <(engine_tls_extra_domains "$DETECTED_CONFIG_PATH")
    fi
    # [general.links] public_host/public_port у цели — та же логика, что и
    # для superexpert: заданы явно — используем их, а не наш определённый
    # IP и не порт из детекта.
    _ip=$(_toml_get_string_in_section "general.links" "public_host" "$DETECTED_CONFIG_PATH")
    [ -n "$_ip" ] || _ip=$(get_public_ip)
    _port=$(_toml_get_string_in_section "general.links" "public_port" "$DETECTED_CONFIG_PATH")
    [ -n "$_port" ] || _port="${DETECTED_PORT:-443}"
    for _full in "${_secrets[@]}"; do
        printf 'tg://proxy?server=%s&port=%s&secret=%s\n' "$_ip" "$_port" "$_full"
    done
    _target_web_link "$_label"
}

# Успела ли цель подхватить правку сама. telemt следит за файлом конфига и
# применяет пользователей на ходу — сигнала ему для этого не нужно. Сверяем
# состав включённых в конфиге с тем, что отдаёт API: сошлось — перезапускать
# нечего. Не сошлось (другой движок, старая версия, API молчит) — вызывающий
# уходит на прежнюю ветку с перезапуском, то есть хуже не станет.
_target_users_hot_applied() {
    local _want _have _try
    _want=$(_target_config_user_limits 2>/dev/null)
    [ -n "$_want" ] || return 1
    for _try in 1 2 3 4 5 6; do
        _have=$(_target_api_user_limits 2>/dev/null)
        [ -n "$_have" ] && [ "$_want" = "$_have" ] && return 0
        sleep 0.5
    done
    return 1
}

# «Имя|соединения|адреса|квота|срок» по включённым пользователям конфига.
# Пустое поле — ограничения нет: движок понимает это как отсутствие строки.
_target_config_user_limits() {
    declare -A _CONN=() _UIPS=() _QUOTA=() _EXP=()
    local _st _lb _v
    while IFS='|' read -r _st _lb _v; do
        [ -n "$_lb" ] && _CONN["$_lb"]="$_v"
    done < <(_target_section_pairs "access.user_max_tcp_conns" 2>/dev/null)
    while IFS='|' read -r _st _lb _v; do
        [ -n "$_lb" ] && _UIPS["$_lb"]="$_v"
    done < <(_target_section_pairs "access.user_max_unique_ips" 2>/dev/null)
    while IFS='|' read -r _st _lb _v; do
        [ -n "$_lb" ] && _QUOTA["$_lb"]="$_v"
    done < <(_target_section_pairs "access.user_data_quota" 2>/dev/null)
    while IFS='|' read -r _st _lb _v; do
        [ -n "$_lb" ] && _EXP["$_lb"]="$_v"
    done < <(_target_section_pairs "access.user_expirations" 2>/dev/null)
    declare -A _ADT=()
    while IFS='|' read -r _st _lb _v; do
        [ -n "$_lb" ] && _ADT["$_lb"]="$_v"
    done < <(_target_section_pairs "access.user_ad_tags" 2>/dev/null)

    while IFS='|' read -r _st _lb _v; do
        [ "$_st" = "on" ] || continue
        [ -n "$_lb" ] || continue
        printf '%s|%s|%s|%s|%s|%s\n' "$_lb" \
            "${_CONN[$_lb]:-}" "${_UIPS[$_lb]:-}" "${_QUOTA[$_lb]:-}" "${_EXP[$_lb]:-}" \
            "${_ADT[$_lb]:-}"
    done < <(_target_section_pairs "access.users" 2>/dev/null) | LC_ALL=C sort
}

# То же самое, но так, как это видит сам движок — из его API.
_target_api_user_limits() {
    local _json
    _json=$(_get_telemt_users_json 2>/dev/null) || return 1
    printf '%s' "$_json" | tr -d '\n' | awk '
        function first_string(s,   p, q) {
            p = index(s, "\""); if (!p) return ""
            s = substr(s, p + 1); q = index(s, "\"")
            return q ? substr(s, 1, q - 1) : ""
        }
        function raw_after(s, k,   p) {
            p = index(s, "\"" k "\""); if (!p) return ""
            s = substr(s, p + length(k) + 2)
            p = index(s, ":"); if (!p) return ""
            s = substr(s, p + 1); sub(/^[ \t]+/, "", s)
            return s
        }
        function num(s, k,   v) {
            v = raw_after(s, k)
            if (match(v, /^[0-9]+/)) return substr(v, RSTART, RLENGTH)
            return ""
        }
        function str(s, k,   v, q) {
            v = raw_after(s, k)
            if (substr(v, 1, 1) != "\"") return ""
            v = substr(v, 2); q = index(v, "\"")
            return q ? substr(v, 1, q - 1) : ""
        }
        BEGIN { RS = "\"username\"" }
        NR == 1 { next }
        {
            u = first_string($0); if (u == "") next
            e = str($0, "expiration_rfc3339")
            # Движок отдаёт смещение, в конфиге стоит Z — это один момент
            # времени, и расходиться из-за записи они не должны.
            sub(/\+00:00$/, "Z", e)
            printf "%s|%s|%s|%s|%s|%s\n", u, num($0, "max_tcp_conns"), \
                num($0, "max_unique_ips"), num($0, "data_quota_bytes"), e, \
                str($0, "user_ad_tag")
        }
    ' | LC_ALL=C sort
}

# Общий хвост всех правок: у движка, который читает конфиг только при старте,
# без перезапуска ничего не изменится.
_target_users_apply() {
    web_target_heal_tables || true
    if ! is_proxy_running; then
        log_info "Цель не запущена — изменения применятся при её запуске"
        return 0
    fi
    if _target_users_hot_applied; then
        log_success "Цель применила изменения на ходу — перезапуск не нужен"
        return 0
    fi
    local _r; read_line _r "  ${BOLD}Перезапустить цель, чтобы применить? [Y/n]:${NC} "
    if [[ "$_r" =~ ^[nN] ]]; then
        log_info "Перезапуск отложен — изменения вступят в силу после restart"
        return 0
    fi
    restart_target
    sleep 1
    if is_proxy_running; then
        log_success "Цель перезапущена"
    else
        log_error "Цель не поднялась после перезапуска — проверьте логи"
        return 1
    fi
}

target_user_add() {
    _target_is_mtdd && { mtdd_user_add "$@"; return; }
    local _label="$1" _custom="${2:-}"
    _target_users_ready || return 1

    [ -z "$_label" ] && { log_error "Требуется метка"; return 1; }
    [[ "$_label" =~ ^[a-zA-Z0-9_-]+$ ]] || { log_error "Метка: только a-z, 0-9, _, -"; return 1; }
    [ ${#_label} -gt 32 ] && { log_error "Метка: максимум 32 символа"; return 1; }
    [ -n "$(_target_user_state "$_label")" ] && { log_error "Пользователь '${_label}' уже есть у цели"; return 1; }

    local _raw="${_custom:-$(generate_secret)}" _owner
    [[ "$_raw" =~ ^[0-9a-fA-F]{32}$ ]] || { log_error "Секрет: ровно 32 hex-символа"; return 1; }
    if _owner=$(_target_key_owner "$_raw"); then
        log_error "Этот ключ уже у пользователя '${_owner}'"; return 1
    fi

    backup_target_config "users" "true" || true
    _target_set_in_section "$_label" "\"${_raw}\"" "access.users" || {
        log_error "Не удалось записать пользователя в конфиг цели"
        return 1
    }
    log_success "Пользователь '${_label}' добавлен цели (${DETECTED_CONFIG_PATH})"
    [ -n "${TARGET_CONFIG_BACKUP:-}" ] && log_info "Резервная копия: ${TARGET_CONFIG_BACKUP}"

    # Профиль WEB движок сам не заводит, а без него у пользователя нет
    # WEB-ссылки — добавляем в паре с самим пользователем.
    web_target_add_profile "$_label" || true

    local _link; _link=$(target_user_link "$_label")
    if [ -n "$_link" ]; then
        echo ""
        echo -e "  ${BOLD}Ссылки для Telegram:${NC}"
        _echo_links "$_link"
        echo ""
    fi
    _target_users_apply
}

target_user_remove() {
    _target_is_mtdd && { mtdd_user_remove "$@"; return; }
    local _label="$1"
    _target_users_ready || return 1
    [ -n "$(_target_user_state "$_label")" ] || { log_error "Пользователь '${_label}' не найден у цели"; return 1; }

    local _left
    _left=$(_target_section_pairs "access.users" | wc -l)
    [ "$_left" -le 1 ] && { log_error "Нельзя удалить последнего пользователя цели"; return 1; }

    backup_target_config "users" "true" || true
    # Профиль на несуществующего пользователя движок конфигом не примет, а
    # перечитывает он файл после каждой записи — профиль снимаем первым.
    web_target_remove_profile "$_label" || true
    _toml_safe_unset "$_label" "access.users" "$DETECTED_CONFIG_PATH" || {
        log_error "Не удалось удалить пользователя из конфига цели"
        return 1
    }
    # Лимиты без своего пользователя — мусор в чужом файле.
    local _sect
    for _sect in $_TARGET_LIMIT_SECTIONS; do
        _toml_safe_unset "$_label" "$_sect" "$DETECTED_CONFIG_PATH" 2>/dev/null || true
        _target_drop_empty_limit_section "$_sect" 2>/dev/null || true
    done
    log_success "Пользователь '${_label}' удалён у цели"
    [ -n "${TARGET_CONFIG_BACKUP:-}" ] && log_info "Резервная копия: ${TARGET_CONFIG_BACKUP}"
    _target_users_apply
}

target_user_rotate() {
    _target_is_mtdd && { mtdd_user_rotate "$@"; return; }
    local _label="$1" _want="${2:-}"
    if [ -n "$_want" ] && ! [[ "$_want" =~ ^[0-9a-fA-F]{32}$ ]]; then
        log_error "Секрет: ровно 32 шестнадцатеричных символа"
        return 1
    fi
    _target_users_ready || return 1
    local _state; _state=$(_target_user_state "$_label")
    [ -n "$_state" ] || { log_error "Пользователь '${_label}' не найден у цели"; return 1; }

    local _raw="${_want,,}"
    [ -n "$_raw" ] || _raw=$(generate_secret)
    backup_target_config "users" "true" || true
    if [ "$_state" = "off" ]; then
        # У выключенного правим закомментированную строку: включать её здесь
        # нельзя, об этом не просили.
        _toml_toggle_key "$_label" "access.users" "$DETECTED_CONFIG_PATH" "on" || return 1
        _toml_safe_set "$_label" "\"${_raw}\"" "access.users" "$DETECTED_CONFIG_PATH" || return 1
        _toml_toggle_key "$_label" "access.users" "$DETECTED_CONFIG_PATH" "off" || return 1
    else
        _toml_safe_set "$_label" "\"${_raw}\"" "access.users" "$DETECTED_CONFIG_PATH" || {
            log_error "Не удалось обновить ключ в конфиге цели"
            return 1
        }
    fi
    log_success "Ключ пользователя '${_label}' обновлён — старый перестанет работать"
    local _link; _link=$(target_user_link "$_label")
    [ -n "$_link" ] && { echo ""; _echo_links "$_link"; echo ""; }
    _target_users_apply
}

target_user_toggle() {
    _target_is_mtdd && { mtdd_user_toggle "$@"; return; }
    local _label="$1" _action="$2"
    _target_users_ready || return 1
    local _state; _state=$(_target_user_state "$_label")
    [ -n "$_state" ] || { log_error "Пользователь '${_label}' не найден у цели"; return 1; }

    local _want; [ "$_action" = "enable" ] && _want="on" || _want="off"
    if [ "$_state" = "$_want" ]; then
        log_info "Пользователь '${_label}' уже $([ "$_want" = "on" ] && echo "включён" || echo "выключен")"
        return 0
    fi
    if [ "$_want" = "off" ]; then
        local _on
        _on=$(_target_section_pairs "access.users" | awk -F'|' '$1 == "on"' | wc -l)
        [ "$_on" -le 1 ] && { log_error "Нельзя выключить последнего активного пользователя цели"; return 1; }
    fi

    backup_target_config "users" "true" || true
    # Выключенный пользователь для движка не существует, и его профиль WEB
    # сделал бы конфиг невалидным: профиль снимаем до, а возвращаем после.
    [ "$_want" = "off" ] && { web_target_remove_profile "$_label" || true; }
    [ "$_want" != off ] || _toml_toggle_key "$_label" access.user_quota_periods "$DETECTED_CONFIG_PATH" off >/dev/null 2>&1 || true
    _toml_toggle_key "$_label" "access.users" "$DETECTED_CONFIG_PATH" "$_want" || {
        log_error "Не удалось изменить состояние пользователя в конфиге цели"
        return 1
    }
    log_success "Пользователь '${_label}' $([ "$_want" = "on" ] && echo "включён" || echo "выключен")"
    [ "$_want" = "on" ] && { web_target_add_profile "$_label" || true; }
    [ "$_want" != on ] || _toml_toggle_key "$_label" access.user_quota_periods "$DETECTED_CONFIG_PATH" on >/dev/null 2>&1 || true
    _target_users_apply
}

target_user_rename() {
    _target_is_mtdd && { mtdd_user_rename "$@"; return; }
    local _from="$1" _to="$2"
    _target_users_ready || return 1
    [ -n "$(_target_user_state "$_from")" ] || { log_error "Пользователь '${_from}' не найден у цели"; return 1; }
    [[ "$_to" =~ ^[a-zA-Z0-9_-]+$ ]] || { log_error "Метка: только a-z, 0-9, _, -"; return 1; }
    [ -n "$(_target_user_state "$_to")" ] && { log_error "Пользователь '${_to}' уже есть у цели"; return 1; }

    local _state _secret
    _state=$(_target_user_state "$_from")
    _secret=$(_target_user_secret "$_from")

    backup_target_config "users" "true" || true
    local _sect _val
    for _sect in $_TARGET_LIMIT_SECTIONS; do
        _val=$(_target_user_limit "$_from" "$_sect")
        [ -n "$_val" ] || continue
        _toml_safe_unset "$_from" "$_sect" "$DETECTED_CONFIG_PATH" || true
        case "$_sect" in
            access.user_expirations|access.user_ad_tags|access.user_quota_periods) _target_set_in_section "$_to" "\"${_val}\"" "$_sect" ;;
            *)                       _target_set_in_section "$_to" "$_val" "$_sect" ;;
        esac
    done
    _toml_safe_unset "$_from" "access.users" "$DETECTED_CONFIG_PATH" || return 1
    _target_set_in_section "$_to" "\"${_secret}\"" "access.users" || return 1
    [ "$_state" = "off" ] && _toml_toggle_key "$_to" "access.users" "$DETECTED_CONFIG_PATH" "off"
    [ "$_state" != off ] || _toml_toggle_key "$_to" access.user_quota_periods "$DETECTED_CONFIG_PATH" off >/dev/null 2>&1 || true
    web_target_rename_profile "$_from" "$_to" || {
        log_error "Не удалось переименовать WEB-профиль пользователя"
        return 1
    }
    _rename_user_stats_files "$_from" "$_to" \
        "${INSTALL_DIR}/relay_stats/target_traffic_db" \
        "${INSTALL_DIR}/relay_stats/target_user_ips_db" \
        "${INSTALL_DIR}/relay_stats/target_session_snapshot" \
        || log_warn "Имя изменено, но накопленную статистику перенести не удалось"
    log_success "Пользователь переименован: ${_from} → ${_to}"
    _target_users_apply
}

target_user_setlimits() {
    _target_is_mtdd && { mtdd_user_setlimits "$@"; return; }
    local _label="$1" _conns="${2:-0}" _ips="${3:-0}" _quota="${4:-0}" _expires="${5:-}"
    _target_users_ready || return 1
    [ -n "$(_target_user_state "$_label")" ] || { log_error "Пользователь '${_label}' не найден у цели"; return 1; }

    # Проверяем до записи: негодные лимиты и срок должны упереться здесь, а не в
    # отказавшемся стартовать движке с уже испорченным конфигом.
    [[ "$_conns" =~ ^[0-9]{1,9}$ ]] || { log_error "Лимит соединений: целое число >= 0"; return 1; }
    [[ "$_ips" =~ ^[0-9]{1,9}$ ]] || { log_error "Лимит IP: целое число >= 0"; return 1; }
    if [ -n "$_quota" ] && [ "$_quota" != "0" ]; then
        _quota=$(parse_human_bytes "$_quota" 2>/dev/null) || { log_error "Квота: число байт или размер вида 10G, 500M (0 — без лимита)"; return 1; }
        [[ "$_quota" =~ ^[0-9]+$ ]] || { log_error "Квота: некорректное значение"; return 1; }
    fi
    _expires=$(_normalize_expiry "$_expires") || return 1

    backup_target_config "users" "true" || true
    # Ноль означает «без ограничения», а движок понимает это как отсутствие
    # строки: оставленный ноль он прочитал бы как запрет всего.
    _target_users_set_limit "$_label" "access.user_max_tcp_conns" "$_conns" num
    _target_users_set_limit "$_label" "access.user_max_unique_ips" "$_ips" num
    _target_users_set_limit "$_label" "access.user_data_quota" "$_quota" num
    _target_users_set_limit "$_label" "access.user_expirations" "${_expires:-0}" str
    log_success "Лимиты пользователя '${_label}' обновлены"
    _target_users_apply
}

_target_users_set_limit() {
    local _label="$1" _sect="$2" _val="$3" _kind="$4"
    if [ "$_sect" = access.user_data_quota ] && { [ -z "$_val" ] || [ "$_val" = 0 ]; }; then
        _toml_safe_unset "$_label" access.user_quota_periods "$DETECTED_CONFIG_PATH" >/dev/null 2>&1 || true
    fi
    if [ -z "$_val" ] || [ "$_val" = "0" ]; then
        _toml_safe_unset "$_label" "$_sect" "$DETECTED_CONFIG_PATH" 2>/dev/null || true
        _target_drop_empty_limit_section "$_sect" 2>/dev/null || true
        return 0
    fi
    if [ "$_kind" = "str" ]; then
        _target_set_in_section "$_label" "\"${_val}\"" "$_sect"
    else
        _target_set_in_section "$_label" "$_val" "$_sect"
    fi
}

target_user_setrate() {
    _target_is_mtdd && { mtdd_user_setrate "$@"; return; }
    local _label="$1" _rt _t
    _target_users_ready || return 1
    [ -n "$(_target_user_state "$_label")" ] || { log_error "Пользователь '${_label}' не найден у цели"; return 1; }
    _rt=$(_secret_rate_value "${2:-0}" "${3:-0}") || return 1
    backup_target_config "users" "true" || true
    _t=$(_rate_toml "$_rt") || _t=""
    _target_users_set_limit "$_label" "access.user_rate_limits" "$_t" num
    if [ -n "$_rt" ]; then
        log_success "Скорость '${_label}': вверх $(_rate_human "$(_rate_up "$_rt")"), вниз $(_rate_human "$(_rate_down "$_rt")")"
    else
        log_success "Ограничение скорости снято с '${_label}'"
    fi
    _target_users_apply
}

# Рекламная метка пользователя цели — та же секция, что и у менеджера.
target_user_adtag() {
    _target_is_mtdd && { mtdd_user_adtag "$@"; return; }
    local _label="$1" _tag="${2:-}"
    _target_users_ready || return 1
    [ -n "$(_target_user_state "$_label")" ] || {
        log_error "Пользователь '${_label}' не найден у цели"; return 1; }

    if [ -z "$_tag" ]; then
        _target_user_limit "$_label" "access.user_ad_tags"
        return 0
    fi
    backup_target_config "users" "true" || true
    case "$_tag" in
        remove|none|"-"|"0")
            _target_users_set_limit "$_label" "access.user_ad_tags" "" str
            log_success "Метка снята с '${_label}'" ;;
        *)
            if ! [[ "$_tag" =~ ^[0-9a-fA-F]{32}$ ]]; then
                log_error "Метка: ровно 32 hex-символа (её выдаёт @MTProxybot)"
                return 1
            fi
            _target_users_set_limit "$_label" "access.user_ad_tags" "$_tag" str
            log_success "Метка задана для '${_label}'" ;;
    esac
    _target_users_apply
}

# Персональный домен и ловушка у цели: только mtdd (1.0.0+).
target_user_domain() {
    _target_is_mtdd && { mtdd_user_domain "$@"; return; }
    log_error "Персональный FakeTLS-домен есть только у движка mtdd"
    return 1
}
target_user_canary() {
    _target_is_mtdd && { mtdd_user_canary "$@"; return; }
    log_error "Пользователь-ловушка есть только у движка mtdd"
    return 1
}

target_users_list_json() {
    _target_is_mtdd && { mtdd_users_list_json "$@"; return; }
    _target_users_ready || { printf '[]\n'; return 1; }
    # Ответ API цели можно передать готовым (api-view его уже получил).
    local _json="${1:-}"
    if [ -n "$_json" ] || _json=$(_get_telemt_users_json "$DETECTED_CONFIG_PATH" 2>/dev/null); then
        _target_user_ip_lists "$_json" | _flush_user_ip_history "$_TARGET_USER_IPS_DB"
    fi

    # Всё нужное списку собирается один раз: раньше на каждого пользователя
    # шёл поход в API цели с перезаписью базы трафика — 12 секунд на 24 секрета.
    flush_target_traffic_to_disk 2>/dev/null || true
    declare -A _TDB_IN=() _TDB_OUT=() _TDB_TOTAL=()
    local _TDB_SRC=""
    _load_target_db

    declare -A _LIM_CONNS=() _LIM_IPS=() _LIM_QUOTA=() _LIM_EXPIRES=() _LIM_ADTAG=() _LIM_RATE=()
    local _st _nm _vl
    while IFS='|' read -r _st _nm _vl; do
        [ -n "$_nm" ] && _LIM_CONNS["$_nm"]="$_vl"
    done < <(_target_section_pairs "access.user_max_tcp_conns")
    while IFS='|' read -r _st _nm _vl; do
        [ -n "$_nm" ] && _LIM_IPS["$_nm"]="$_vl"
    done < <(_target_section_pairs "access.user_max_unique_ips")
    while IFS='|' read -r _st _nm _vl; do
        [ -n "$_nm" ] && _LIM_QUOTA["$_nm"]="$_vl"
    done < <(_target_section_pairs "access.user_data_quota")
    while IFS='|' read -r _st _nm _vl; do
        [ -n "$_nm" ] && _LIM_EXPIRES["$_nm"]="$_vl"
    done < <(_target_section_pairs "access.user_expirations")
    while IFS='|' read -r _st _nm _vl; do
        [ -n "$_nm" ] && _LIM_ADTAG["$_nm"]="$_vl"
    done < <(_target_section_pairs "access.user_ad_tags")
    while IFS='|' read -r _st _nm _vl; do
        [ -n "$_nm" ] && _LIM_RATE["$_nm"]=$(_rate_from_toml "$_vl")
    done < <(_target_section_pairs "access.user_rate_limits")

    declare -A _IP_HIST=()
    if [ -f "$_TARGET_USER_IPS_DB" ]; then
        local _ht _hu _hip _hfs _hls _entry
        while IFS='|' read -r _ht _hu _hip _hfs _hls; do
            [ "$_ht" = "USER" ] || continue
            [ -n "$_hu" ] && [ -n "$_hip" ] || continue
            json_escape_fast "$_hip"
            _entry="{\"ip\":\"${_JSON_ESCAPE_OUT}\",\"first_seen\":${_hfs:-0},\"last_seen\":${_hls:-0}}"
            if [ -z "${_IP_HIST[$_hu]+x}" ]; then
                _IP_HIST["$_hu"]="$_entry"
            else
                _IP_HIST["$_hu"]="${_IP_HIST[$_hu]},$_entry"
            fi
        done < "$_TARGET_USER_IPS_DB"
    fi

    local _first=1 _state _label _secret _label_esc _secret_esc _expires_esc
    local _enabled_str _conns _ips _quota _expires _RATE_UP _RATE_DOWN
    printf '['
    while IFS='|' read -r _state _label _secret; do
        [ -n "$_label" ] || continue
        [ $_first -eq 1 ] || printf ','
        _first=0

        # Ноль — «без ограничения»; мусор в конфиге цели трактуем так же.
        _conns="${_LIM_CONNS[$_label]:-0}";  [[ "$_conns" =~ ^[0-9]+$ ]]  || _conns=0
        _ips="${_LIM_IPS[$_label]:-0}";      [[ "$_ips" =~ ^[0-9]+$ ]]    || _ips=0
        _quota="${_LIM_QUOTA[$_label]:-0}";  [[ "$_quota" =~ ^[0-9]+$ ]]  || _quota=0
        _expires="${_LIM_EXPIRES[$_label]:-}"
        local _adtag="${_LIM_ADTAG[$_label]:-}"
        [[ "$_adtag" =~ ^[0-9a-fA-F]{32}$ ]] || _adtag=""

        json_escape_fast "$_label";    _label_esc="$_JSON_ESCAPE_OUT"
        json_escape_fast "$_secret";   _secret_esc="$_JSON_ESCAPE_OUT"
        json_escape_fast "$_expires";  _expires_esc="$_JSON_ESCAPE_OUT"
        if [ "$_state" = "on" ]; then _enabled_str=true; else _enabled_str=false; fi
        _rate_split "${_LIM_RATE[$_label]:-}"

        printf '{"label":"%s","secret":"%s","created":0,"enabled":%s,"max_conns":%s,"max_ips":%s,"quota_bytes":%s,"expires":"%s","notes":"","ad_tag":"%s","rate_limit_up_bps":%s,"rate_limit_down_bps":%s,"total_in":%s,"total_out":%s,"total_bytes":%s,"ip_history":[%s]}' \
            "$_label_esc" "$_secret_esc" "$_enabled_str" \
            "$_conns" "$_ips" "$_quota" "$_expires_esc" "$_adtag" \
            "$_RATE_UP" "$_RATE_DOWN" \
            "${_TDB_IN[$_label]:-0}" "${_TDB_OUT[$_label]:-0}" "${_TDB_TOTAL[$_label]:-0}" \
            "${_IP_HIST[$_label]:-}"
    done < <(_target_section_pairs "access.users")
    printf ']\n'
}

target_users_list() {
    _target_is_mtdd && { mtdd_users_list "$@"; return; }
    _target_users_ready || return 1
    local _rows; _rows=$(_target_section_pairs "access.users")
    if [ -z "$_rows" ]; then
        log_info "У цели нет пользователей в [access.users]"
        echo -e "  ${DIM}Добавить: mtproxyl secret add <метка>${NC}"
        return 0
    fi

    echo ""
    draw_header "ПОЛЬЗОВАТЕЛИ ЦЕЛИ"
    echo ""
    echo -e "  ${DIM}Источник: ${DETECTED_CONFIG_PATH} — секция [access.users]${NC}"
    echo ""
    echo -e "  ${BOLD}$(_pad 'МЕТКА' 20) $(_pad 'СТАТУС' 10) ЛИМИТЫ${NC}"
    echo -e "  ${DIM}$(_repeat '─' 60)${NC}"

    local _state _label _secret _lim _c _i
    while IFS='|' read -r _state _label _secret; do
        [ -n "$_label" ] || continue
        _lim=""
        _c=$(_target_user_limit "$_label" "access.user_max_tcp_conns")
        _i=$(_target_user_limit "$_label" "access.user_max_unique_ips")
        [ -n "$_c" ] && _lim="соед: ${_c}"
        [ -n "$_i" ] && _lim="${_lim}${_lim:+, }IP: ${_i}"
        [ -n "$_lim" ] || _lim="—"
        if [ "$_state" = "on" ]; then
            echo -e "  $(_pad "$_label" 20) ${GREEN}$(_pad 'активен' 10)${NC} ${DIM}${_lim}${NC}"
        else
            echo -e "  $(_pad "$_label" 20) ${RED}$(_pad 'выключен' 10)${NC} ${DIM}${_lim}${NC}"
        fi
    done <<< "$_rows"
    echo ""
}

# Экспорт пользователей цели в формате менеджера: файл переносится в режим
# менеджера (или на другую цель) обычным импортом.
target_users_export() {
    _target_is_mtdd && { mtdd_users_export "$@"; return; }
    _target_users_ready || return 1
    local _rows="" _n=0 _st _lb _key _c _i _q _e _a _r
    while IFS='|' read -r _st _lb _key; do
        [ -n "$_lb" ] || continue
        _c=$(_target_user_limit "$_lb" "access.user_max_tcp_conns")
        _i=$(_target_user_limit "$_lb" "access.user_max_unique_ips")
        _q=$(_target_user_limit "$_lb" "access.user_data_quota")
        _e=$(_target_user_limit "$_lb" "access.user_expirations")
        _a=$(_target_user_limit "$_lb" "access.user_ad_tags")
        _r=$(_rate_from_toml "$(_target_user_limit "$_lb" "access.user_rate_limits")")
        _rows+="${_lb}|${_key}|$([ "$_st" = on ] && echo true || echo false)|${_c:-0}|${_i:-0}|${_q:-0}|${_e:-0}||${_a}|${_r}"$'\n'
        _n=$((_n + 1))
    done < <(_target_section_pairs "access.users")
    _secret_export_write "${1:-}" "$_rows" "$_n"
}

# Импорт в конфиг цели: тот же формат, существующие метки пропускаются.
# Заметок у цели нет — они теряются.
target_users_import() {
    _target_is_mtdd && { mtdd_users_import "$@"; return; }
    _target_users_ready || return 1
    local _file; _file=$(_secret_import_source "${1:-}") || return 1
    local _added=0 _dup=0 _bad=0 _line _ex _backed=""
    local _IMP_L _IMP_K _IMP_CR _IMP_EN _IMP_MC _IMP_MI _IMP_Q _IMP_EX _IMP_N _IMP_AT _IMP_RT
    while IFS= read -r _line || [ -n "$_line" ]; do
        [[ "$_line" =~ ^[[:space:]]*# ]] && continue
        [[ "$_line" =~ ^[[:space:]]*$ ]] && continue
        _secret_parse_line "$_line" || { _bad=$((_bad + 1)); continue; }
        [ -z "$(_target_user_state "$_IMP_L")" ] || { _dup=$((_dup + 1)); continue; }
        if _ex=$(_target_key_owner "$_IMP_K"); then
            log_warn "${_IMP_L}: ключ уже у пользователя '${_ex}' — пропущен"
            _dup=$((_dup + 1)); continue
        fi
        _ex=$(_normalize_expiry "$_IMP_EX" 2>/dev/null) || _ex="0"
        [ -n "$_backed" ] || { backup_target_config "users" "true" || true; _backed=1; }
        _target_set_in_section "$_IMP_L" "\"${_IMP_K}\"" "access.users" || { _bad=$((_bad + 1)); continue; }
        _target_users_set_limit "$_IMP_L" "access.user_max_tcp_conns" "$_IMP_MC" num
        _target_users_set_limit "$_IMP_L" "access.user_max_unique_ips" "$_IMP_MI" num
        _target_users_set_limit "$_IMP_L" "access.user_data_quota" "$_IMP_Q" num
        _target_users_set_limit "$_IMP_L" "access.user_expirations" "$_ex" str
        _target_users_set_limit "$_IMP_L" "access.user_ad_tags" "$_IMP_AT" str
        _target_users_set_limit "$_IMP_L" "access.user_rate_limits" "$(_rate_toml "$_IMP_RT" || true)" num
        if [ "$_IMP_EN" = "true" ]; then
            web_target_add_profile "$_IMP_L" >/dev/null 2>&1 || true
        else
            _toml_toggle_key "$_IMP_L" "access.users" "$DETECTED_CONFIG_PATH" "off" || true
        fi
        _added=$((_added + 1))
    done < "$_file"
    [ "${1:-}" != "-" ] || rm -f "$_file"
    log_success "Импортировано: ${_added}, пропущено дубликатов: ${_dup}, строк с ошибкой: ${_bad}"
    [ -n "${TARGET_CONFIG_BACKUP:-}" ] && log_info "Резервная копия: ${TARGET_CONFIG_BACKUP}"
    [ "$_added" -eq 0 ] || _target_users_apply
}

# Те же подкоманды, что у менеджера, но поверх конфига цели. Набор намеренно
# совпадает: панель дёргает 'mtproxyl secret ...' одинаково в обоих режимах, и
# расхождение в именах означало бы вторую реализацию на её стороне.
handle_target_user_command() {
    local subcmd="${1:-list}"; shift 2>/dev/null || true
    case "$subcmd" in
        add)      check_root; target_user_add "$1" "${2:-}" ;;
        remove)   check_root; target_user_remove "$1" ;;
        list)
            if [ "${1:-}" = "--json" ]; then
                target_users_list_json
            else
                target_users_list
            fi ;;
        rotate)   check_root; target_user_rotate "$1" "${2:-}" ;;
        enable)   check_root; target_user_toggle "$1" enable ;;
        disable)  check_root; target_user_toggle "$1" disable ;;
        rename)   check_root; target_user_rename "$1" "$2" ;;
        setlimits)
            check_root
            local _l="$1"; shift 2>/dev/null || true
            target_user_setlimits "$_l" "${1:-0}" "${2:-0}" "${3:-0}" "${4:-}" ;;
        limits)   target_user_show_limits "${1:-}" ;;
        adtag)    check_root; target_user_adtag "${1:-}" "${2:-}" ;;
        domain)   check_root; target_user_domain "${1:-}" "${2:-}" ;;
        canary)   check_root; target_user_canary "${1:-}" "${2:-}" ;;
        note)     log_error "Заметки хранит только режим менеджера: в конфиге цели им нет места"; return 1 ;;
        setrate)  check_root; target_user_setrate "${1:-}" "${2:-0}" "${3:-0}" ;;
        reset-quota) check_root; secret_reset_quota "${1:-}" ;;
        api-view) secret_api_view_json true "${1:-}" ;;
        export)   check_root; target_users_export "${1:--}" ;;
        import)   check_root; target_users_import "${1:-}" ;;
        link)
            local _links; _links=$(target_user_link "${1:-}") || {
                log_error "Пользователь '${1:-}' не найден у цели"; return 1; }
            _echo_links "$_links"
            echo "" ;;
        qr)
            # QR из терминала убран: остаются те же ссылки текстом.
            local _links; _links=$(target_user_link "${1:-}") || {
                log_error "Пользователь '${1:-}' не найден у цели"; return 1; }
            _echo_links "$_links"
            echo "" ;;
        clone)
            log_error "Клонирование недоступно в реаниматоре"
            log_info "Лимиты цели заданы её администратором — добавьте пользователя и задайте лимиты явно"
            return 1 ;;
        *)
            echo -e "  ${BOLD}Пользователи цели (реаниматор):${NC}"
            echo -e "  ${DIM}Живут в [access.users] конфига цели — ${DETECTED_CONFIG_PATH:-не найден}${NC}"
            echo ""
            echo -e "    ${GREEN}secret add${NC} <метка> [ключ]  Добавить"
            echo -e "    ${GREEN}secret remove${NC} <метка>      Удалить"
            echo -e "    ${GREEN}secret list${NC}                Список"
            echo -e "    ${GREEN}secret rotate${NC} <метка>      Обновить ключ"
            echo -e "    ${GREEN}secret enable${NC} <метка>      Включить"
            echo -e "    ${GREEN}secret disable${NC} <метка>     Выключить"
            echo -e "    ${GREEN}secret rename${NC} <из> <в>     Переименовать"
            echo -e "    ${GREEN}secret limits${NC} [метка]      Лимиты"
            echo -e "    ${GREEN}secret setlimits${NC} <метка> <соед> <ip> <квота> [срок]"
            echo -e "    ${GREEN}secret adtag${NC} <метка> <32hex|remove>"
            echo -e "                              Рекламная метка пользователя"
            echo -e "    ${GREEN}secret setrate${NC} <метка> <вверх> <вниз>"
            echo -e "                              Скорость, бит/с (10M, 512k, 0 — без)"
            echo -e "    ${GREEN}secret reset-quota${NC} <метка> Обнулить израсходованную квоту"
            echo -e "    ${GREEN}secret link${NC} <метка>        Ссылка"
            echo -e "    ${GREEN}secret qr${NC} <метка>          Ссылки (устар., = link)"
            echo -e "    ${GREEN}secret export${NC} [файл|-]     Экспорт с лимитами (по умолчанию в вывод)"
            echo -e "    ${GREEN}secret import${NC} <файл|->     Импорт (существующие метки пропускаются)"
            ;;
    esac
}

target_user_show_limits() {
    _target_is_mtdd && { mtdd_user_show_limits "$@"; return; }
    _target_users_ready || return 1
    local _label="$1"
    if [ -z "$_label" ]; then
        target_users_list
        return 0
    fi
    [ -n "$(_target_user_state "$_label")" ] || { log_error "Пользователь '${_label}' не найден у цели"; return 1; }
    echo ""
    echo -e "  ${BOLD}Лимиты '${_label}':${NC}"
    echo -e "    Соединений : $(_target_user_limit "$_label" "access.user_max_tcp_conns" | grep . || echo '—')"
    echo -e "    Уникальных IP: $(_target_user_limit "$_label" "access.user_max_unique_ips" | grep . || echo '—')"
    echo -e "    Квота, байт: $(_target_user_limit "$_label" "access.user_data_quota" | grep . || echo '—')"
    echo -e "    Истекает   : $(_target_user_limit "$_label" "access.user_expirations" | grep . || echo '—')"
    local _trt; _trt=$(_rate_from_toml "$(_target_user_limit "$_label" "access.user_rate_limits")")
    echo -e "    Скорость   : $([ -n "$_trt" ] && echo "↑$(_rate_human "$(_rate_up "$_trt")") ↓$(_rate_human "$(_rate_down "$_trt")")" || echo '—')"
    echo ""
}

# Ссылки менеджера для api-view из строк «метка|секрет» на stdin: шаблоны
# tg:// с @RAW@ ($1), WEB — домен ($2), путь с %2F ($3), режим ($4).
# Вывод — тот же, что давал цикл с _web_format_link_fast и json_escape_fast.
_api_view_manager_links() {
    awk -F'|' -v tpl="$1" -v wd="$2" -v wb="$3" -v wm="$4" '
        function rep(s, a, b,    n, i, p, r) {
            n = split(s, p, a); r = p[1]
            for (i = 2; i <= n; i++) r = r b p[i]
            return r
        }
        function esc(s) {
            s = rep(s, "\\", "\\\\"); s = rep(s, "\"", "\\\"")
            s = rep(s, "\t", "\\t"); s = rep(s, "\r", ""); return rep(s, "\n", "\\n")
        }
        function b64url(h,    o, i, n, l) {
            o = ""; l = length(h)
            for (i = 1; i + 5 <= l; i += 6) {
                n = HX[substr(h, i, 2)] * 65536 + HX[substr(h, i + 2, 2)] * 256 + HX[substr(h, i + 4, 2)]
                o = o substr(A, int(n / 262144) % 64 + 1, 1) substr(A, int(n / 4096) % 64 + 1, 1) substr(A, int(n / 64) % 64 + 1, 1) substr(A, n % 64 + 1, 1)
            }
            if (l - i + 1 == 2) {
                n = HX[substr(h, i, 2)] * 65536
                o = o substr(A, int(n / 262144) % 64 + 1, 1) substr(A, int(n / 4096) % 64 + 1, 1)
            } else if (l - i + 1 == 4) {
                n = HX[substr(h, i, 2)] * 65536 + HX[substr(h, i + 2, 2)] * 256
                o = o substr(A, int(n / 262144) % 64 + 1, 1) substr(A, int(n / 4096) % 64 + 1, 1) substr(A, int(n / 64) % 64 + 1, 1)
            }
            return o
        }
        BEGIN {
            A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
            D = "0123456789abcdef"
            for (i = 0; i < 256; i++) {
                x = substr(D, int(i / 16) + 1, 1) substr(D, i % 16 + 1, 1)
                HX[x] = i; HX[toupper(x)] = i
                HX[substr(x, 1, 1) toupper(substr(x, 2, 1))] = i; HX[toupper(substr(x, 1, 1)) substr(x, 2, 1)] = i
            }
            nt = split(tpl, T, "\n")
            dd = (wm == "dd") ? "dd" : ""
        }
        {
            lab = $1; key = $2; out = ""
            for (i = 1; i <= nt; i++) {
                if (T[i] == "") continue
                ln = rep(T[i], "@RAW@", key)
                if (substr(ln, 1, 5) != "tg://") continue
                out = out (out == "" ? "" : ",") "\"" esc(ln) "\""
            }
            if (wd != "" && key ~ /^[0-9a-fA-F]+$/ && length(key) == 32) {
                if (wb == "") ln = "tg://webproxy?server=" wd "&secret=" dd key
                else ln = "tg://webproxy?server=" wd "%2F" wb "&secret=" b64url("70" dd key)
                out = out (out == "" ? "" : ",") "\"" esc(ln) "\""
            }
            printf "%s\"%s\":[%s]", (NR > 1 ? "," : ""), esc(lab), out
        }
    '
}

# CLI обработчик
# Всё, что нужно API управления для ответов в формате API telemt, одним
# вызовом: ссылки каждого пользователя и ответ движка на /v1/users (живые
# подключения и IP). live = null, если API движка не отвечает.
secret_api_view_json() {
    local _target="${1:-false}" _only="${2:-}" _cfg _l _first=1 _link _lfirst _json="" _have_json=0
    local -a _labels=()
    # Ответ API движка берём один раз: из него и живые данные, и ссылки цели.
    # Раньше на каждого пользователя цели шёл свой запрос и разбор всего
    # ответа — на 60 пользователях больше минуты.
    declare -A _TLINKS=()
    if [ "$_target" = "true" ]; then
        _cfg="${DETECTED_CONFIG_PATH:-}"
        local _st _nm _vl _u
        while IFS='|' read -r _st _nm _vl; do
            [ -n "$_nm" ] && _labels+=("$_nm")
        done < <(_target_section_pairs "access.users")
    else
        load_secrets
        _cfg=$(_engine_config_path)
        _labels=("${SECRETS_LABELS[@]}")
    fi
    _json=$(_get_telemt_users_json "$_cfg" 2>/dev/null) && _have_json=1
    local _ulinks _web=0
    [ "$_target" = "true" ] && web_target_enabled 2>/dev/null && _web=1
    # Менеджер: ссылки у всех одинаковы с точностью до секрета — шаблон
    # собираем один раз, секрет подставляем. get_proxy_links на каждого
    # стоил десятки форков: 63 пользователя — 19 секунд.
    declare -A _MKEY=()
    local _tpl="" _wd="" _wb="" _wm="" _k _sec _dom _i
    if [ "$_target" != "true" ]; then
        for _i in "${!SECRETS_LABELS[@]}"; do _MKEY["${SECRETS_LABELS[$_i]}"]="${SECRETS_KEYS[$_i]}"; done
        if mtproto_is_enabled 2>/dev/null; then
            local _host _port
            _host=$(proxy_link_host); _port=$(proxy_link_port)
            while IFS='|' read -r _k _sec _dom; do
                [ -n "$_sec" ] && _tpl+="tg://proxy?server=${_host}&port=${_port}&secret=${_sec}"$'\n'
            done <<< "$(build_link_secrets "@RAW@")"
        fi
        if web_is_enabled 2>/dev/null; then
            _wd=$(web_domain 2>/dev/null) || _wd=""
            _wb=$(web_base_path 2>/dev/null)
            _wm="${WEB_SECRET_MODE:-dd}"
        fi
    fi
    if [ "$_target" = "true" ] && [ "$_have_json" = 1 ]; then
        while IFS='|' read -r _u _link; do
            [ -n "$_u" ] && _TLINKS["$_u"]+="${_link}"$'\n'
        done < <(_target_links_ipv4 "$_json")
    fi
    printf '{"links":{'
    if [ "$_target" != "true" ]; then
        # Менеджер: подстановка секрета и WEB-ссылка — одним awk на всех.
        local _rows=""
        for _l in "${_labels[@]}"; do
            [ -z "$_only" ] || [ "$_l" = "$_only" ] || continue
            _rows+="${_l}|${_MKEY[$_l]:-}"$'\n'
        done
        printf '%s' "$_rows" | _api_view_manager_links "$_tpl" "$_wd" "${_wb//\//%2F}" "$_wm"
        _labels=()
    fi
    for _l in "${_labels[@]}"; do
        [ -z "$_only" ] || [ "$_l" = "$_only" ] || continue
        [ "$_first" = 1 ] || printf ','
        _first=0
        json_escape_fast "$_l"; printf '"%s":[' "$_JSON_ESCAPE_OUT"
        _lfirst=1
        if [ "$_target" != "true" ]; then
            _ulinks="${_tpl//@RAW@/${_MKEY[$_l]:-}}"
            [ -n "$_wd" ] && _web_format_link_fast "$_wd" "$_wb" "$_wm" "${_MKEY[$_l]:-}" \
                && _ulinks+="$_WEB_LINK_OUT"
        elif [ -n "${_TLINKS[$_l]:-}" ]; then
            _ulinks="${_TLINKS[$_l]}"
            [ "$_web" = 1 ] && _ulinks+=$(_target_web_link "$_l" 2>/dev/null)
        else
            _ulinks=$(target_user_link "$_l" 2>/dev/null)
        fi
        while IFS= read -r _link; do
            [[ "$_link" == tg://* ]] || continue
            [ "$_lfirst" = 1 ] || printf ','
            _lfirst=0
            json_escape_fast "$_link"; printf '"%s"' "$_JSON_ESCAPE_OUT"
        done <<< "$_ulinks"
        printf ']'
    done
    printf '},"live":'
    if [ "$_have_json" = 1 ]; then
        printf '%s' "$_json" | tr -d '\n'
    else
        printf 'null'
    fi
    # Список целиком (как secret list --json): API берёт всё одним запуском.
    local _list
    if [ "$_target" = "true" ]; then _list=$(target_users_list_json "$_json" 2>/dev/null); else _list=$(secret_list_json "$_json" 2>/dev/null); fi
    printf ',"users":%s}\n' "${_list:-null}"
}

handle_secret_command() {
    local subcmd="${1:-list}"; shift 2>/dev/null || true
    # В реаниматоре у пользователей своё хранилище — конфиг цели, и общий гвард
    # на режим менеджера к ним не относится.
    if [ "${MTPROXYL_MODE:-manager}" = "reanimator" ]; then
        # Цель mtdd: пользователи меняются его API, а не правкой конфига.
        if _target_is_mtdd; then
            handle_mtdd_user_command "$subcmd" "$@"
            return $?
        fi
        handle_target_user_command "$subcmd" "$@"
        return $?
    fi
    _require_manager_mode || return 1
    # Гвард выбирается по подкоманде, а не по её первому аргументу: иначе
    # 'secret list --json' (запрос панели) попадал в ветку пишущих команд и в
    # режиме супер эксперта отказывал, хотя ничего не пишет.
    case "$subcmd" in
        list|link|qr|export|api-view|note|devices|"") ;;
        *) _require_no_superexpert || return 1 ;;
    esac
    case "$subcmd" in
        add)      check_root; secret_add "$@" ;;
        remove)   check_root; secret_remove "$1" ;;
        list)
            if [ "${1:-}" = "--json" ]; then
                secret_list_json
            else
                secret_list
            fi ;;
        rotate)   check_root; secret_rotate "$1" "${2:-}" ;;
        enable)   check_root; secret_toggle "$1" enable ;;
        disable)  check_root; secret_toggle "$1" disable ;;
        limits)   secret_show_limits "$1" ;;
        adtag)    check_root; secret_set_adtag "$1" "${2:-}" ;;
        note)     check_root; secret_set_note "$@" ;;
        setrate)  check_root; secret_set_rate "$1" "${2:-0}" "${3:-0}" ;;
        setdevices) check_root; secret_set_devices "${1:-}" "${2:-}" ;;
        devices)  secret_show_devices "${1:-}" ;;
        domain)   check_root; secret_set_domain "${1:-}" "${2:-}" ;;
        canary)   check_root; secret_set_canary "${1:-}" "${2:-}" ;;
        reset-quota) check_root; secret_reset_quota "${1:-}" ;;
        setlimits)
            check_root
            local l="$1"; shift 2>/dev/null || true
            secret_set_limits "$l" "${1-0}" "${2-0}" "${3-0}" "${4:-}" ;;
        link)     get_proxy_links "${1:-}"; echo "" ;;
        api-view) secret_api_view_json false "${1:-}" ;;
        clone)    check_root; secret_clone "$1" "$2" ;;
        rename)   check_root; secret_rename "$1" "$2" ;;
        export)   check_root; secret_export_file "${1:--}" ;;
        import)   check_root; secret_import_file "${1:-}" ;;
        qr)
            # QR из терминала убран: остаются те же ссылки текстом.
            local links; links=$(get_proxy_links "${1:-}") || return 1
            _echo_links "$links"
            echo "" ;;
        *)
            echo -e "  ${BOLD}Управление секретами:${NC}"
            echo -e "    ${GREEN}secret add${NC} <метка>        Добавить"
            echo -e "    ${GREEN}secret remove${NC} <метка>     Удалить"
            echo -e "    ${GREEN}secret list${NC}               Список"
            echo -e "    ${GREEN}secret rotate${NC} <метка> [32hex]  Обновить ключ (свой или случайный)"
            echo -e "    ${GREEN}secret enable${NC} <метка>     Включить"
            echo -e "    ${GREEN}secret disable${NC} <метка>    Выключить"
            echo -e "    ${GREEN}secret limits${NC} [метка]     Лимиты"
            echo -e "    ${GREEN}secret setlimits${NC} <метка> <соед> <ip> <квота> [срок]"
            echo -e "    ${GREEN}secret setrate${NC} <метка> <вверх> <вниз>  Скорость, бит/с (10M, 512k, 0 — без)"
            echo -e "    ${GREEN}secret adtag${NC} <метка> <32hex|remove>  Рекламная метка"
            echo -e "    ${GREEN}secret setdevices${NC} <метка> <N|0>  Лимит устройств (mtdd)"
            echo -e "    ${GREEN}secret devices${NC} <метка>    Устройства пользователя (mtdd)"
            echo -e "    ${GREEN}secret domain${NC} <метка> [домен|remove]  Персональный FakeTLS-домен (mtdd)"
            echo -e "    ${GREEN}secret canary${NC} <метка> [on|off]        Пользователь-ловушка (mtdd)"
            echo -e "    ${GREEN}secret reset-quota${NC} <метка>  Обнулить израсходованную квоту"
            echo -e "    ${GREEN}secret link${NC} [метка]       Ссылка"
            echo -e "    ${GREEN}secret qr${NC} [метка]         Ссылки (устар., = link)"
            echo -e "    ${GREEN}secret clone${NC} <из> <в>     Клонировать"
            echo -e "    ${GREEN}secret rename${NC} <из> <в>    Переименовать"
            echo -e "    ${GREEN}secret export${NC} [файл|-]    Экспорт с лимитами (по умолчанию в вывод)"
            echo -e "    ${GREEN}secret import${NC} <файл|->    Импорт (существующие метки пропускаются)"
            ;;
    esac
}
