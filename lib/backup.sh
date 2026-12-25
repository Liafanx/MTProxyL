#!/bin/bash
# MTProxyL — бэкапы, восстановление, миграция

# Что входит в бэкап. Восстанавливается только это: архив распаковывается от
# root прямо в каталог установки и иначе мог бы подменить сам скрипт.
_BACKUP_FILES="settings.conf secrets.conf devices.conf upstreams.conf nft-rules.conf shaping.json expert.conf expert-target.conf tunings.conf superexpert.toml nginx-custom.conf selfmask-manager.conf selfmask-reanimator.conf backup_meta.txt availability/last.json availability/history.jsonl warp/account.json quota-state/telemt.limit.json mtdd/tune.json mtdd/users.json.revoked cache/engine-web-telemt.conf cache/engine-web-mtdd.conf cache/mtdd-web-target-before.json vless/links.conf vless/subscriptions.conf vless/state.json vless/config.json"
_BACKUP_DIRS="relay_stats geoblock"

# Имена из архива, которые можно распаковать. Остальные — в stderr.
_backup_allowed_members() {
    local _arc="$1" _n _t _f _ok _d
    paste -d '\t' <(tar -tvzf "$_arc" 2>/dev/null | cut -c1) <(tar -tzf "$_arc" 2>/dev/null) \
    | while IFS=$'\t' read -r _t _n; do
        _f="${_n#./}"; _ok=false
        [ -n "$_f" ] && [ "$_f" != "." ] || continue
        case "$_f" in *..*) echo "  пропущен: ${_n}" >&2; continue ;; esac
        if [ "$_t" = "-" ]; then
            [[ " $_BACKUP_FILES " == *" ${_f} "* ]] && _ok=true
            for _d in $_BACKUP_DIRS; do [[ "$_f" == "$_d/"* ]] && _ok=true; done
        elif [ "$_t" = "d" ]; then
            for _d in $_BACKUP_DIRS availability warp vless; do
                [[ "${_f%/}" == "$_d" || "$_f" == "$_d/"* ]] && _ok=true
            done
            $_ok && continue
        fi
        if $_ok; then echo "$_n"; else echo "  пропущен: ${_n}" >&2; fi
    done
}

create_backup() {
    mkdir -p "$BACKUP_DIR"
    local ts; ts=$(date '+%Y%m%d-%H%M%S')
    local backup_file="${BACKUP_DIR}/mtproxyl-${ts}.tar.gz"

    local meta_tmp; meta_tmp=$(_mktemp) || return 1
    echo "version=${VERSION}" > "$meta_tmp"
    echo "date=$(date -u '+%Y-%m-%d %H:%M:%S UTC')" >> "$meta_tmp"
    echo "hostname=$(hostname 2>/dev/null || echo unknown)" >> "$meta_tmp"
    cp "$meta_tmp" "${INSTALL_DIR}/backup_meta.txt" || { rm -f "$meta_tmp"; return 1; }
    rm -f "$meta_tmp"

    local files=() f
    for f in $_BACKUP_FILES; do
        [ -f "${INSTALL_DIR}/$f" ] && files+=("$f")
    done
    [ -d "$STATS_DIR" ] && files+=("relay_stats")
    [ -d "$GEOBLOCK_CACHE_DIR" ] && files+=("geoblock")

    local staging
    staging=$(mktemp "$BACKUP_DIR/.backup.XXXXXXXX") || { rm -f "$INSTALL_DIR/backup_meta.txt"; return 1; }
    if [ ! -s "$INSTALL_DIR/settings.conf" ] ||
       ! tar czf "$staging" -C "$INSTALL_DIR" --exclude='*.lock' "${files[@]}" 2>/dev/null ||
       ! mv -nT "$staging" "$backup_file" || [ -e "$staging" ]; then
        rm -f "$staging" "$INSTALL_DIR/backup_meta.txt"
        log_error "Не удалось создать архив. Проверьте settings.conf, права и свободное место." >&2
        return 1
    fi
    rm -f "${INSTALL_DIR}/backup_meta.txt"

    log_success "Бэкап создан: ${backup_file}"
    echo "$backup_file"
}

restore_backup() {
    local backup_file="$1"
    [ -z "$backup_file" ] && { log_error "Использование: mtproxyl restore <файл>"; return 1; }
    [ ! -f "$backup_file" ] && { log_error "Файл не найден: ${backup_file}"; return 1; }

    # Список целиком, без конвейера: grep -q выходил на первой строке, tar
    # получал SIGPIPE, и под pipefail годный бэкап считался негодным.
    local _list
    _list=$(tar tzf "$backup_file" 2>/dev/null) || { log_error "Архив повреждён или не tar.gz: ${backup_file}"; return 1; }
    if ! grep -qxE '(\./)?settings\.conf' <<< "$_list"; then
        log_error "Некорректный бэкап (нет settings.conf)"
        return 1
    fi

    local meta; meta=$(tar xzf "$backup_file" -O backup_meta.txt 2>/dev/null) || meta=""
    if [ -n "$meta" ]; then
        echo ""
        echo -e "  ${BOLD}Информация о бэкапе:${NC}"
        echo "$meta" | while IFS='=' read -r k v; do echo -e "    ${k}: ${v}"; done
        echo ""
    fi

    log_info "Перед заменой будет создана отдельная копия без пароля."
    local confirm; read_line confirm "  ${YELLOW}Текущая конфигурация будет перезаписана. Продолжить? [y/N]:${NC} "
    [[ "$confirm" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }

    # Работал ли прокси ДО восстановления — спрашиваем сейчас, пока настройки
    # ещё старые: смена носителя движка ниже уберёт прежний, и после неё ответ
    # был бы всегда «не запущен».
    local _was_running="false"
    is_proxy_running 2>/dev/null && _was_running="true"

    # Бэкап текущего состояния перед восстановлением
    log_info "Сохранение текущего состояния..."
    log_info "(создаётся бэкап текущих настроек на случай отката)"
    if [ -f "$INSTALL_DIR/settings.conf" ] && ! create_backup &>/dev/null; then
        log_error "Не удалось сохранить текущие настройки. Восстановление отменено."
        return 1
    fi

    # Распаковка
    if [ "${WARP_ENABLED:-false}" = true ]; then _warp_stop_runtime; fi
    local _members _skip
    _skip=$(_mktemp) || return 1
    _members=$(_backup_allowed_members "$backup_file" 2>"$_skip" | grep -vxE '(\./)?backup_meta\.txt')
    if [ -s "$_skip" ]; then
        log_warn "В архиве есть файлы не из бэкапа MTProxyL — они не восстанавливаются:"
        head -5 "$_skip"
    fi
    rm -f "$_skip"
    # Распаковка во временный каталог без сохранения UID/прав и без дубликатов-симлинков.
    local _stage
    _stage=$(mktemp -d "${INSTALL_DIR}/.restore-stage.XXXXXX") || return 1
    if [ -z "$_members" ] || ! xargs -d '\n' tar --no-same-owner --no-same-permissions --occurrence=1 \
            -xzf "$backup_file" -C "$_stage" -- <<< "$_members" 2>/dev/null; then
        rm -rf -- "$_stage"
        log_error "Не удалось распаковать бэкап; прежние настройки — в самом свежем бэкапе"
        return 1
    fi
    if [ -n "$(find "$_stage" ! -type f ! -type d -print -quit 2>/dev/null)" ]; then
        rm -rf -- "$_stage"
        log_error "В архиве бэкапа обнаружены ссылки или особые файлы — восстановление отменено"
        return 1
    fi
    local _rel _dst
    while IFS= read -r _rel; do
        [ -n "$_rel" ] || continue
        _dst="${INSTALL_DIR}/${_rel}"
        if [ -L "$_dst" ] || [ -L "${_dst%/*}" ]; then
            rm -rf -- "$_stage"
            log_error "Целевой путь является символической ссылкой: ${_dst}"
            return 1
        fi
        mkdir -p "${_dst%/*}" || { rm -rf -- "$_stage"; return 1; }
        mv -fT "$_stage/$_rel" "$_dst" || { rm -rf -- "$_stage"; return 1; }
    done < <(cd "$_stage" && find . -type f -printf '%P\n')
    rm -rf -- "$_stage"
    if [ -f "$INSTALL_DIR/vless/config.json" ]; then
        _vless_config_permissions "$INSTALL_DIR/vless/config.json" || return 1
    fi
    # settings.conf намеренно читаем всем (см. lib/settings.sh) — восстановление
    # из бэкапа не должно возвращать ему старые 600.
    chmod "${_SETTINGS_FILE_MODE:-644}" "${SETTINGS_FILE}" 2>/dev/null
    chmod 600 "${SECRETS_FILE}" 2>/dev/null
    if [ -d "${INSTALL_DIR}/availability" ]; then
        chmod 700 "${INSTALL_DIR}/availability" 2>/dev/null
        chmod 600 "${INSTALL_DIR}/availability/last.json" \
            "${INSTALL_DIR}/availability/history.jsonl" 2>/dev/null || true
    fi
    if [ -f "$(_warp_account)" ]; then
        chmod 700 "$(_warp_dir)"
        chmod 600 "$(_warp_account)"
    fi
    rm -f "$(_warp_state)" "$(_warp_health_file)"

    # Перезагрузка настроек в память
    load_settings
    load_detect_settings
    availability_history_compact 2>/dev/null || true
    load_secrets && load_upstreams || return 1
    load_nft_settings 2>/dev/null
    if [ "$(shaping_config | jq -r '.enabled' 2>/dev/null)" = true ] && shaping_target_ready; then
        shaping_write_units && shaping_restore && shaping_sync_timer "$(shaping_config)" \
            || log_warn 'Не удалось восстановить ограничение скорости; проверьте mtproxyl shaping status'
    else
        shaping_stop_runtime || log_warn 'Не удалось снять прежние правила шейпинга после восстановления'
    fi
    if [ -n "${BLOCKLIST_COUNTRIES:-}" ]; then
        geoblock_remove_all >/dev/null 2>&1 || true
        geoblock_reapply_all >/dev/null 2>&1 || true
        geoblock_install_service >/dev/null 2>&1 || true
    else
        geoblock_remove_service >/dev/null 2>&1 || true
    fi

    # Бэкап мог приехать с другим носителем движка. Прежний остался бы держать
    # порт, и восстановленный движок не поднялся бы.
    if [ "${MTPROXYL_MODE:-manager}" = "manager" ]; then
        engine_clear_other_carrier
        install_autostart_unit >/dev/null 2>&1 || true
    fi

    log_success "Восстановлено из: ${2:-${backup_file##*/}}"
    echo ""
    echo -e "  ${BOLD}Восстановленные параметры:${NC}"
    [ "${MTPROXYL_MODE:-manager}" = "manager" ] && echo -e "    Движок: $(engine_backend_title)"
    echo -e "    Транспорт: $(proxy_transport_mode_title)"
    echo -e "    Порт:   ${PROXY_PORT}"
    echo -e "    Домен:  ${PROXY_DOMAIN}"
    echo -e "    Секретов: ${#SECRETS_LABELS[@]}"
    echo ""

    # WEB после восстановления заново применяет listener'ы и свой frontend.
    # Внешний HAProxy при этом не изменяется.
    if [ "$_was_running" = "true" ] || is_proxy_running || web_is_enabled 2>/dev/null; then
        if web_is_enabled 2>/dev/null; then
            echo -en "  ${BOLD}Применить WEB-конфиг и запустить прокси? [Y/n]:${NC} "
        else
            echo -en "  ${BOLD}Перезапустить прокси для применения? [Y/n]:${NC} "
        fi
        local yn; read_line yn
        if [[ ! "$yn" =~ ^[nN] ]]; then
            _backup_apply_restored_runtime || return 1
        else
            if web_is_enabled 2>/dev/null; then
                log_info "Выполните 'mtproxyl web enable' для применения"
            else
                log_info "Выполните 'mtproxyl restart' для применения"
            fi
        fi
    else
        log_info "Прокси не запущен. Выполните 'mtproxyl start' для запуска с новыми настройками"
    fi
}

_backup_apply_restored_runtime() {
    if [ "${WARP_ENABLED:-false}" = true ]; then
        handle_warp_command on "$(_warp_mode)" || return 1
    else
        warp_install_watchdog || return 1
    fi
    if web_is_enabled 2>/dev/null; then
        web_enable || return 1
        if web_is_only_mode; then
            _web_suspend_mtproto_fixes
        else
            _web_resume_mtproto_fixes
        fi
        return 0
    fi

    if [ "${SELFMASK_ENABLED:-false}" = "true" ]; then
        _selfmask_configure_nginx || return 1
    else
        front_stop
    fi
    restart_proxy_container
}

list_backups() {
    mkdir -p "$BACKUP_DIR"
    local files; files=$(ls -1t "${BACKUP_DIR}"/mtproxyl-*.tar.gz{,.enc} 2>/dev/null) || true
    if [ -z "$files" ]; then
        log_info "Нет бэкапов в ${BACKUP_DIR}"
        return
    fi
    echo ""
    draw_header "БЭКАПЫ"
    echo ""
    echo "$files" | while read -r f; do
        local size; size=$(du -h "$f" 2>/dev/null | awk '{print $1}')
        echo -e "  ${BOLD}$(basename "$f")${NC}  ${DIM}(${size})${NC}"
    done
    echo ""
}

# Машинный список бэкапов для панели: mtproxyl backup list --json
list_backups_json() {
    mkdir -p "$BACKUP_DIR"
    local _first=1 _f _size _mtime
    printf '['
    while IFS= read -r _f; do
        _backup_name "${_f##*/}" && [ -f "$_f" ] && [ ! -L "$_f" ] || continue
        if [ "${SUDO_USER:-}" = mtproxyl-tgbot ] && [[ "$_f" = *.enc ]]; then continue; fi
        _size=$(stat -c '%s' "$_f" 2>/dev/null || echo 0)
        _mtime=$(stat -c '%Y' "$_f" 2>/dev/null || echo 0)
        [ $_first -eq 1 ] || printf ','
        _first=0
        printf '{"name":"%s","size":%d,"mtime":%d}' \
            "$(json_escape "$(basename "$_f")")" "${_size:-0}" "${_mtime:-0}"
    done < <(ls -1t "${BACKUP_DIR}"/mtproxyl-*.tar.gz{,.enc} 2>/dev/null || true)
    printf ']\n'
}

backup_autoclean() {
    local days="${1:-${BACKUP_RETENTION_DAYS:-30}}"
    [[ "$days" =~ ^[0-9]+$ ]] || { log_error "Дни: положительное число"; return 1; }
    [ "$days" -le 0 ] && { log_info "Автоочистка отключена (0 = хранить всё)"; return 0; }
    [ -d "$BACKUP_DIR" ] || return 0

    local before after
    before=$(find "$BACKUP_DIR" -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d ' ')
    find "$BACKUP_DIR" -maxdepth 1 -type f -mtime "+${days}" -delete 2>/dev/null
    after=$(find "$BACKUP_DIR" -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d ' ')

    local removed=$((before - after))
    log_success "Удалено ${removed} бэкапов старше ${days} дней (осталось ${after})"
}

# Зашифрованные бэкапы
_backup_password() {
    local prompt=$1
    if [ -t 0 ]; then printf '  %s: ' "$prompt" >&2; fi
    IFS= read -rs "$2" || return 1
    if [ -t 0 ]; then echo >&2; fi
}

backup_create_encrypted() (
    check_root || return 1
    umask 077
    local pw1 pw2 work plain enc
    _backup_password "Пароль шифрования" pw1 && _backup_password "Повторите пароль" pw2 || return 1
    [ "$pw1" = "$pw2" ] && [ "${#pw1}" -ge 8 ] || { log_error "Нужны два одинаковых пароля от 8 символов"; return 1; }
    mkdir -p "$BACKUP_DIR" || return 1
    work=$(mktemp -d "$BACKUP_DIR/.encrypt.XXXXXXXX") || return 1
    trap 'rm -rf -- "$work"' EXIT
    plain=$(BACKUP_DIR="$work" create_backup | tail -1) || return 1
    [ -s "$plain" ] || return 1
    enc="$BACKUP_DIR/${plain##*/}.enc"
    if ! openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 -in "$plain" -out "$work/out" -pass stdin <<< "$pw1" ||
       ! mv -nT "$work/out" "$enc" || [ -e "$work/out" ]; then
        log_error "Не удалось записать зашифрованный бэкап. Проверьте OpenSSL и имя файла."
        return 1
    fi
    log_success "Зашифрованный бэкап: $enc"
    if [ "${1:-}" = --stdin ]; then echo "$enc"; fi
)

backup_restore_encrypted() {
    check_root || return 1
    _backup_process "${1:-}" all "" true
}

# Миграция
migrate_export() {
    local out="${1:-/tmp/mtproxyl-migrate-$(date +%Y%m%d-%H%M%S).tar.gz}"
    local tmp; tmp=$(mktemp -d) || { log_error "Не удалось создать временную директорию"; return 1; }
    local count=0
    for f in settings.conf secrets.conf devices.conf upstreams.conf nft-rules.conf shaping.json expert.conf expert-target.conf tunings.conf \
             superexpert.toml nginx-custom.conf selfmask-manager.conf selfmask-reanimator.conf; do
        [ -f "${INSTALL_DIR}/$f" ] && { cp "${INSTALL_DIR}/$f" "$tmp/" && count=$((count + 1)); }
    done
    for f in last.json history.jsonl; do
        if [ -f "${INSTALL_DIR}/availability/$f" ]; then
            mkdir -p "$tmp/availability"
            cp "${INSTALL_DIR}/availability/$f" "$tmp/availability/$f" && count=$((count + 1))
        fi
    done
    for f in links.conf subscriptions.conf state.json config.json; do
        if [ -f "${INSTALL_DIR}/vless/$f" ]; then
            mkdir -p "$tmp/vless"
            cp "${INSTALL_DIR}/vless/$f" "$tmp/vless/$f" && chmod 600 "$tmp/vless/$f" && count=$((count + 1))
        fi
    done
    for f in mtdd/tune.json mtdd/users.json.revoked cache/engine-web-telemt.conf cache/engine-web-mtdd.conf cache/mtdd-web-target-before.json; do
        if [ -f "${INSTALL_DIR}/$f" ]; then
            mkdir -p "$tmp/${f%/*}"
            cp "${INSTALL_DIR}/$f" "$tmp/$f" && chmod 600 "$tmp/$f" && count=$((count + 1))
        fi
    done
    if [ -d "${GEOBLOCK_CACHE_DIR}" ]; then
        cp -a "${GEOBLOCK_CACHE_DIR}" "$tmp/geoblock" && count=$((count + 1))
    fi
    echo "v${VERSION}" > "$tmp/MIGRATE_VERSION"
    (umask 077; tar -czf "$out" -C "$tmp" . 2>/dev/null) && log_success "Экспортировано ${count} файлов в ${out}" || { log_error "Экспорт не удался"; rm -rf "$tmp"; return 1; }
    rm -rf "$tmp"; chmod 600 "$out"
}

migrate_import() {
    check_root
    local file="$1"
    [ -z "$file" ] && { log_error "Использование: mtproxyl migrate import <файл>"; return 1; }
    [ -f "$file" ] || { log_error "Файл не найден: ${file}"; return 1; }

    local backup_before
    backup_before="${BACKUP_DIR}/pre-migrate-$(date +%s).tar.gz"
    mkdir -p "$BACKUP_DIR"
    migrate_export "$backup_before" 2>/dev/null
    log_info "Текущее состояние сохранено: ${backup_before}"

    local tmp; tmp=$(mktemp -d) || { log_error "Не удалось создать временную директорию"; return 1; }
    tar --no-same-owner --no-same-permissions -xzf "$file" -C "$tmp" 2>/dev/null || { log_error "Некорректный архив"; rm -rf "$tmp"; return 1; }
    # Ссылки в архиве подменили бы файлы настроек чужим содержимым.
    if [ -n "$(find "$tmp" ! -type f ! -type d -print -quit)" ]; then
        log_error "В архиве ссылки или особые файлы — импорт отменён"; rm -rf "$tmp"; return 1
    fi

    local restored=0
    for f in settings.conf secrets.conf devices.conf upstreams.conf nft-rules.conf shaping.json expert.conf expert-target.conf tunings.conf \
             superexpert.toml nginx-custom.conf selfmask-manager.conf selfmask-reanimator.conf; do
        [ -f "${tmp}/${f}" ] && { cp "${tmp}/${f}" "${INSTALL_DIR}/$f" && chmod 600 "${INSTALL_DIR}/$f" && restored=$((restored + 1)); }
    done
    for f in links.conf subscriptions.conf state.json config.json; do
        if [ -f "${tmp}/vless/$f" ]; then
            mkdir -p "${INSTALL_DIR}/vless"
            cp "${tmp}/vless/$f" "${INSTALL_DIR}/vless/$f"
            chmod 600 "${INSTALL_DIR}/vless/$f"
            if [ "$f" = config.json ]; then
                _vless_config_permissions "${INSTALL_DIR}/vless/$f" || return 1
            fi
            restored=$((restored + 1))
        fi
    done
    for f in last.json history.jsonl; do
        if [ -f "${tmp}/availability/$f" ]; then
            mkdir -p "${INSTALL_DIR}/availability"
            cp "${tmp}/availability/$f" "${INSTALL_DIR}/availability/$f"
            chmod 600 "${INSTALL_DIR}/availability/$f"
            restored=$((restored + 1))
        fi
    done
    [ ! -d "${INSTALL_DIR}/availability" ] || chmod 700 "${INSTALL_DIR}/availability"
    for f in mtdd/tune.json mtdd/users.json.revoked cache/engine-web-telemt.conf cache/engine-web-mtdd.conf cache/mtdd-web-target-before.json; do
        if [ -f "$tmp/$f" ]; then
            mkdir -p "${INSTALL_DIR}/${f%/*}"
            cp "$tmp/$f" "${INSTALL_DIR}/$f" && chmod 600 "${INSTALL_DIR}/$f" && restored=$((restored + 1))
        fi
    done
    if [ -d "${tmp}/geoblock" ]; then
        mkdir -p "$GEOBLOCK_CACHE_DIR"
        cp -a "${tmp}/geoblock/." "$GEOBLOCK_CACHE_DIR/"
        restored=$((restored + 1))
    fi

    rm -rf "$tmp"
    load_settings
    availability_history_compact 2>/dev/null || true
    load_secrets
    load_upstreams
    if [ -n "${BLOCKLIST_COUNTRIES:-}" ]; then
        geoblock_remove_all >/dev/null 2>&1 || true
        geoblock_reapply_all >/dev/null 2>&1 || true
        geoblock_install_service >/dev/null 2>&1 || true
    else
        geoblock_remove_service >/dev/null 2>&1 || true
    fi
    log_success "Импортировано ${restored} файлов из ${file}"

    if is_proxy_running; then
        restart_proxy_container
    else
        reload_proxy_config 2>/dev/null || true
    fi
}

# Отдать архив в stdout: бэкапы лежат root:600, панель их создаёт через sudo,
# но прочитать сама не может.
# Коды возврата: 2 — негодное имя, 3 — файла нет (чтобы отвечать 400 и 404).
backup_cat() {
    local _name="$1"
    # Только имя файла, только наша схема именования: путь приходит снаружи.
    case "$_name" in
        */*|*..*) log_error "Недопустимое имя файла" >&2; return 2 ;;
    esac
    [[ "$_name" =~ ^mtproxyl-[0-9]{8}-[0-9]{6}\.tar\.gz(\.enc)?$ ]] \
        || { log_error "Недопустимое имя файла" >&2; return 2; }
    local _path="${BACKUP_DIR}/${_name}"
    [ -f "$_path" ] && [ ! -L "$_path" ] || { log_error "Бэкап не найден" >&2; return 3; }
    cat "$_path"
}

handle_backup_command() {
    _require_manager_mode || return 1
    case "${1:-}" in
        --encrypt|encrypt) backup_create_encrypted "${2:-}" ;;
        restore-encrypted) backup_restore_encrypted "$2" ;;
        autoclean)         backup_autoclean "${2:-${BACKUP_RETENTION_DAYS:-30}}" ;;
        verify)            backup_verify "${2:-}" ;;
        cat)               backup_cat "${2:-}" ;;
        list)
            if [ "${2:-}" = "--json" ]; then
                list_backups_json
            else
                list_backups
            fi
            ;;
        *) create_backup ;;
    esac
}

handle_restore_command() {
    _require_manager_mode || return 1
    local file="${1:-}" scope=all digest="" encrypted=false
    if [ "$file" = --checked ]; then
        [ "$#" = 3 ] && _backup_name "$3" || return 2
        scope=$2
        file="$BACKUP_DIR/$3"
        IFS= read -r digest || return 2
        [[ "$digest" =~ ^[a-f0-9]{64}$ ]] || return 2
    else
        case "$file" in
            --only)
                [ "$#" = 3 ] || { log_error "restore --only users|upstreams|availability <файл>"; return 2; }
                scope=$2; file=$3
                case "$scope" in users|upstreams|availability) ;; *) log_error "Неизвестный компонент"; return 2 ;; esac ;;
            --encrypted) [ "$#" = 2 ] || return 2; encrypted=true; file=$2 ;;
            *) [ "$#" = 1 ] || { log_error "restore [--only users|upstreams|availability] <файл>"; return 2; } ;;
        esac
        if _backup_name "$file" && [ ! -f "$file" ]; then file="$BACKUP_DIR/$file"; fi
        if [ "$scope" = all ] && [ "$encrypted" = false ] && [[ "$file" != *.enc ]]; then
            restore_backup "$file"
            return
        fi
    fi
    case "$scope" in all|users|upstreams|availability) ;; *) log_error "Неизвестный компонент"; return 2 ;; esac
    _backup_process "$file" "$scope" "$digest" "$encrypted"
}

_backup_name() {
    [[ "$1" =~ ^mtproxyl-[0-9]{8}-[0-9]{6}\.tar\.gz(\.enc)?$ ]]
}

backup_verify_json() {
    _backup_name "$1" || return 2
    _backup_process "$BACKUP_DIR/$1" verify
}

_backup_process() (
    local file=$1 scope=$2 expected="${3:-}" work plain pw data digest
    [ -f "$file" ] && [ ! -L "$file" ] || { log_error "Бэкап не найден"; return 3; }
    work=$(mktemp -d "$INSTALL_DIR/.restore.XXXXXXXX") || return 1
    trap 'rm -rf -- "$work"' EXIT
    plain="$work/archive"
    if [[ "$file" = *.enc || "${4:-}" = true ]]; then
        if [ "${5:-}" = --fd3 ]; then
            IFS= read -r pw <&3 || return 1
        else
            _backup_password "Пароль расшифровки" pw || return 1
        fi
        [ -n "$pw" ] || return 1
        if ! openssl enc -d -aes-256-cbc -pbkdf2 -iter 100000 -in "$file" -out "$plain" -pass stdin 2>/dev/null <<< "$pw"; then
            log_error "Неверный пароль или повреждённый архив"
            return 1
        fi
        unset pw
    elif [ "$scope" = verify ]; then
        plain=$file
    else
        cp -- "$file" "$plain" || return 1
    fi
    data=$(_backup_inspect "$plain" "$work" "$scope") || { log_error "Не удалось проверить состав или целостность архива"; return 1; }
    if [ "$scope" = verify ]; then printf '%s\n' "$data"; return 0; fi
    digest=$(jq -er .digest <<< "$data") || return 1
    if [ -n "$expected" ] && [ "$digest" != "$expected" ]; then
        log_error "Архив изменился. Повторите проверку."
        return 1
    fi
    if [ "$scope" = all ]; then restore_backup "$plain" "${file##*/}"; return; fi
    _backup_restore_part "$scope" "$work"
)

_backup_restore_part() {
    local scope=$1 work=$2 title confirm f running=false rc=0
    local -a files=() installed=()
    case "$scope" in
        users) title="Пользователи"; files=(secrets.conf)
            if [ -f "$work/devices.conf" ]; then files+=(devices.conf); fi ;;
        upstreams) title="Маршруты"; files=(upstreams.conf) ;;
        availability) title="История доступности"
            for f in availability/last.json availability/history.jsonl; do
                if [ -f "$work/$f" ]; then files+=("$f"); fi
            done ;;
        *) return 2 ;;
    esac
    [ "${#files[@]}" -gt 0 ] || return 1
    if [ "$scope" != availability ]; then
        _require_no_superexpert || return 1
        if is_proxy_running; then running=true; fi
    fi
    if [ "$scope" = availability ] && [ -L "$INSTALL_DIR/availability" ]; then return 1; fi
    for f in "${files[@]}"; do
        [ -f "$work/$f" ] && [ ! -L "$INSTALL_DIR/$f" ] || { log_error "Компонент недоступен"; return 1; }
    done
    log_info "Перед заменой будет создана отдельная копия без пароля."
    read_line confirm "  Заменить только «$title» данными из копии? [y/N]: "
    [[ "$confirm" =~ ^[yY] ]] || { log_info "Отменено"; return 0; }
    create_backup || { log_error "Не удалось сохранить текущее состояние. Восстановление отменено."; return 1; }
    mkdir -p "$work/old/availability" || return 1
    if [ "$scope" = availability ] && [ ! -d "$INSTALL_DIR/availability" ]; then mkdir -m 700 "$INSTALL_DIR/availability" || return 1; fi
    for f in "${files[@]}"; do
        if [ -e "$INSTALL_DIR/$f" ]; then cp -p -- "$INSTALL_DIR/$f" "$work/old/$f" || return 1; fi
    done
    for f in "${files[@]}"; do
        mv -fT "$work/$f" "$INSTALL_DIR/$f" || { rc=1; break; }
        installed+=("$f")
    done
    if [ "$rc" = 0 ] && [ "$running" = true ]; then
        load_secrets && load_upstreams && reload_proxy_config --strict || rc=1
    fi
    if [ "$rc" != 0 ]; then
        log_error "Ошибка применения. Возвращаем прежние файлы."
        for f in "${installed[@]}"; do
            if [ -f "$work/old/$f" ]; then mv -fT "$work/old/$f" "$INSTALL_DIR/$f" || return 1
            else rm -f -- "$INSTALL_DIR/$f" || return 1; fi
        done
        if [ "$running" = true ]; then
            load_secrets && load_upstreams && reload_proxy_config --strict || log_error "Проверьте состояние движка через mtproxyl doctor"
        fi
        return 1
    fi
    log_success "Восстановлен раздел «$title»"
}

_backup_inspect() {
    timeout 40 python3 -I - "$1" "$INSTALL_DIR" "$_BACKUP_FILES" "$_BACKUP_DIRS" "$2" "$3" <<'PY'
import gzip, hashlib, json, pathlib, re, sys, tarfile
archive, root, files, dirs, work, scope = sys.argv[1:]
groups = {"users":["secrets.conf","devices.conf"], "upstreams":["upstreams.conf"],
          "availability":["availability/last.json","availability/history.jsonl"]}
wanted = {"settings.conf","secrets.conf","upstreams.conf"}
entries, seen, contents = {}, set(), set()
try:
    with open(archive,"rb") as src:
        digest = hashlib.sha256()
        for block in iter(lambda:src.read(1024*1024),b""):
            digest.update(block)
        src.seek(0)
        with gzip.GzipFile(fileobj=src) as stream:
            with tarfile.open(fileobj=stream,mode="r|") as tar:
                for member in tar:
                    name = member.name.removeprefix("./")
                    if name in ("", ".") and member.isdir():
                        continue
                    if name == "warp/account.json" and name in contents and member.islnk() and member.linkname == name:
                        continue
                    if (".." in name or name.startswith("/") or name in seen or len(seen) >= 50000
                        or re.search(r"[\x00-\x1f\\]",name) or name != str(pathlib.PurePosixPath(name))):
                        raise ValueError()
                    seen.add(name)
                    nested = any(name.startswith(d + "/") for d in dirs.split())
                    if member.isdir() and (nested or name in dirs.split() + ["availability","warp","vless","cache","mtdd","quota-state"]):
                        continue
                    if not member.isfile() or not (nested or name in files.split()):
                        raise ValueError()
                    contents.add(name)
                    if name in wanted or name in groups.get(scope,[]):
                        if member.size > 16 * 1024 * 1024:
                            raise ValueError()
                        entries[name] = tar.extractfile(member).read().decode()
            while stream.read(65536):
                pass
    def settings(text):
        return dict(re.findall(r"^([A-Z][A-Z_0-9]*)=(.*)$",text,re.M))
    path = pathlib.Path(root)/"settings.conf"
    current = settings(path.read_text()) if path.is_file() else {}
    saved = settings(entries["settings.conf"])
    if not saved or (not current and scope != "all"):
        raise ValueError()
    changes = sorted(k for k in current if current[k] != saved.get(k))
    def records(name):
        return [s for s in entries[name].splitlines() if s.strip() and not s.lstrip().startswith("#")]
    def count(name):
        return len(records(name)) if name in entries else None
    parts = [key for key,paths in groups.items()
             if (any(p in contents for p in paths) if key=="availability" else count(paths[0]))]
    if scope in groups:
        if scope not in parts:
            raise ValueError()
        for name in groups[scope]:
            if name not in entries: continue
            rows = records(name)
            if name=="secrets.conf":
                if not rows or any(not re.match(r"^[A-Za-z0-9_-]+\|[a-fA-F0-9]{32}(?:\||$)",s) for s in rows):
                    raise ValueError()
            if name=="upstreams.conf":
                if not rows or any(not re.match(r"^[A-Za-z0-9_-]+\|(direct|socks4|socks5|shadowsocks)\|",s) for s in rows):
                    raise ValueError()
            if name=="availability/last.json":
                json.loads(entries[name])
            if name.endswith(".jsonl"):
                for row in rows: json.loads(row)
            dest = pathlib.Path(work)/name
            dest.parent.mkdir(exist_ok=True)
            dest.write_text(entries[name])
            dest.chmod(0o600)
    print(json.dumps(dict(files=len(contents),changes=changes,missing=sorted(current.keys()-saved.keys()),
        parts=parts,digest=digest.hexdigest(),members=sorted(contents.intersection(files.split())),
        users=count("secrets.conf"),upstreams=count("upstreams.conf"),
        external=saved.get("SELFMASK_CERT_MODE","").strip("'")=="external")))
except (KeyError, OSError, EOFError, ValueError, tarfile.TarError):
    sys.exit(1)
PY
}

backup_verify() {
    local name="${1:-}" data
    if [ -z "$name" ]; then
        name=$({ ls -1t "$BACKUP_DIR"/mtproxyl-*.tar.gz{,.enc} 2>/dev/null || :; } | sed -n '1p') || name=
        name=${name##*/}
    fi
    data=$(backup_verify_json "$name") || {
        log_error "Проверьте имя копии, пароль для .enc, целостность архива, Python 3 и OpenSSL."
        return 1
    }
    _backup_summary "$data"
}

_backup_summary() {
    local data=$1
    jq -r '"Архив читается. Записей в архиве \(.files), пользователей \(.users // "нет файла"), маршрутов \(.upstreams // "нет файла").",
        "Состав — " + (.members|join(", ")), "Для выборочного восстановления — " + (.parts|join(", ")),
        "Отличия от текущих настроек — \(.changes | length)", (.changes[] | "  " + .),
        if .external then "Внешний сертификат и ключ потребуются отдельно." else empty end' <<< "$data"
}
