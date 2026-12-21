#!/bin/bash
# MTProxyL — бэкапы, восстановление, миграция

# Что входит в бэкап. Восстанавливается только это: архив распаковывается от
# root прямо в каталог установки и иначе мог бы подменить сам скрипт.
_BACKUP_FILES="settings.conf secrets.conf devices.conf upstreams.conf nft-rules.conf shaping.json expert.conf expert-target.conf tunings.conf superexpert.toml nginx-custom.conf selfmask-manager.conf selfmask-reanimator.conf backup_meta.txt availability/last.json availability/history.jsonl warp/account.json quota-state/telemt.limit.json mtdd/tune.json cache/engine-web-telemt.conf cache/engine-web-mtdd.conf cache/mtdd-web-target-before.json vless/links.conf vless/subscriptions.conf vless/state.json vless/config.json"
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

    local meta; meta=$(tar xzf "$backup_file" -O backup_meta.txt 2>/dev/null)
    if [ -n "$meta" ]; then
        echo ""
        echo -e "  ${BOLD}Информация о бэкапе:${NC}"
        echo "$meta" | while IFS='=' read -r k v; do echo -e "    ${k}: ${v}"; done
        echo ""
    fi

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
    if [ -z "$_members" ] || ! xargs -d '\n' tar xzf "$backup_file" -C "$INSTALL_DIR" -- \
            <<< "$_members" 2>/dev/null; then
        log_error "Не удалось распаковать бэкап; прежние настройки — в самом свежем бэкапе"
        return 1
    fi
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
    load_secrets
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

    log_success "Восстановлено из: $(basename "$backup_file")"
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
            _backup_apply_restored_runtime || true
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
    local files; files=$(ls -1t "${BACKUP_DIR}"/mtproxyl-*.tar.gz 2>/dev/null) || true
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
        [ -n "$_f" ] || continue
        _size=$(stat -c '%s' "$_f" 2>/dev/null || echo 0)
        _mtime=$(stat -c '%Y' "$_f" 2>/dev/null || echo 0)
        [ $_first -eq 1 ] || printf ','
        _first=0
        printf '{"name":"%s","size":%d,"mtime":%d}' \
            "$(json_escape "$(basename "$_f")")" "${_size:-0}" "${_mtime:-0}"
    done < <(ls -1t "${BACKUP_DIR}"/mtproxyl-*.tar.gz 2>/dev/null || true)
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
backup_create_encrypted() {
    check_root
    command -v openssl &>/dev/null || { log_error "Требуется openssl"; return 1; }

    mkdir -p "$BACKUP_DIR"

    # Создаём бэкап и ловим путь напрямую из вывода
    local plain
    plain=$(create_backup 2>/dev/null | tail -1)
    [ -z "$plain" ] || [ ! -f "$plain" ] && { log_error "Ошибка создания бэкапа"; return 1; }

    local enc="${plain}.enc"

    local pw1 pw2
    echo -en "  ${BOLD}Пароль шифрования:${NC} "; read -ers pw1; echo ""
    echo -en "  ${BOLD}Повторите пароль:${NC} "; read -ers pw2; echo ""
    [ "$pw1" != "$pw2" ] && { log_error "Пароли не совпадают"; rm -f "$plain"; return 1; }
    [ ${#pw1} -lt 8 ] && { log_error "Пароль: минимум 8 символов"; rm -f "$plain"; return 1; }

    local _rc=0
    MTPMXPW="$pw1" openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 -in "$plain" -out "$enc" -pass env:MTPMXPW 2>/dev/null || _rc=1
    unset pw1 pw2 MTPMXPW
    if [ "$_rc" -eq 0 ]; then
        chmod 600 "$enc"; rm -f "$plain"
        log_success "Зашифрованный бэкап: ${enc}"
    else
        log_error "Шифрование не удалось"; rm -f "$plain" "$enc"; return 1
    fi
}

backup_restore_encrypted() {
    check_root
    local file="$1"
    [ -z "$file" ] && { log_error "Использование: backup restore-encrypted <файл>"; return 1; }
    [ -f "$file" ] || { log_error "Файл не найден: ${file}"; return 1; }
    command -v openssl &>/dev/null || { log_error "Требуется openssl"; return 1; }

    local pw
    echo -en "  ${BOLD}Пароль расшифровки:${NC} "; read -ers pw; echo ""
    local plain; plain=$(mktemp "${BACKUP_DIR}/.decrypt.XXXXXX.tar.gz")
    local _rc=0
    MTPMXPW="$pw" openssl enc -d -aes-256-cbc -pbkdf2 -iter 100000 -in "$file" -out "$plain" -pass env:MTPMXPW 2>/dev/null || _rc=1
    unset pw MTPMXPW
    if [ "$_rc" -eq 0 ]; then
        restore_backup "$plain"
        rm -f "$plain"
    else
        log_error "Расшифровка не удалась (неверный пароль?)"; rm -f "$plain"; return 1
    fi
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
    for f in mtdd/tune.json cache/engine-web-telemt.conf cache/engine-web-mtdd.conf cache/mtdd-web-target-before.json; do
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
    tar -xzf "$file" -C "$tmp" 2>/dev/null || { log_error "Некорректный архив"; rm -rf "$tmp"; return 1; }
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
    for f in mtdd/tune.json cache/engine-web-telemt.conf cache/engine-web-mtdd.conf cache/mtdd-web-target-before.json; do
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
    [ -f "$_path" ] || { log_error "Бэкап не найден" >&2; return 3; }
    cat "$_path"
}

handle_backup_command() {
    _require_manager_mode || return 1
    case "${1:-}" in
        --encrypt|encrypt) backup_create_encrypted ;;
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
    if [ "${1:-}" = "--encrypted" ] && [ -n "${2:-}" ]; then
        backup_restore_encrypted "$2"
    else
        restore_backup "$1"
    fi
}

# Содержимое архива не распаковываем и не исполняем. В ответе только имена известных полей.
backup_verify_json() {
    local name="$1"
    if ! [[ "$name" =~ ^mtproxyl-[0-9]{8}-[0-9]{6}\.tar\.gz$ ]]; then return 2; fi
    local file="$BACKUP_DIR/$name"
    [ -f "$file" ] && [ ! -L "$file" ] || return 3
    timeout 30 python3 -I - "$file" "$INSTALL_DIR" "$_BACKUP_FILES" "$_BACKUP_DIRS" <<'PY'
import gzip, json, pathlib, re, sys, tarfile
archive, root, files, dirs = sys.argv[1:]
wanted = {"settings.conf", "secrets.conf", "upstreams.conf"}
entries, seen = {}, set()
try:
    with gzip.open(archive, "rb") as stream:
        with tarfile.open(fileobj=stream, mode="r|") as tar:
            for member in tar:
                name = member.name.removeprefix("./")
                if name in ("", ".") and member.isdir():
                    continue
                # Старые копии содержат повторную ссылку WARP на тот же файл.
                if name == "warp/account.json" and name in seen and member.islnk() and member.linkname == name:
                    continue
                if ".." in name or name.startswith("/") or name in seen or len(seen) >= 50000:
                    raise ValueError()
                seen.add(name)
                nested = any(name.startswith(d + "/") for d in dirs.split())
                if member.isdir() and (nested or name in dirs.split() + ["availability","warp","vless"]):
                    continue
                if not member.isfile() or not (nested or name in files.split()):
                    raise ValueError()
                if name in wanted:
                    if member.size > 16 * 1024 * 1024:
                        raise ValueError()
                    entries[name] = tar.extractfile(member).read().decode()
        while stream.read(65536):
            pass
    def settings(text):
        return dict(re.findall(r"^([A-Z][A-Z_0-9]*)=(.*)$",text,re.M))
    current = settings((pathlib.Path(root)/"settings.conf").read_text())
    saved = settings(entries["settings.conf"])
    if not saved or not current:
        raise ValueError()
    changes = sorted(k for k in current if current[k] != saved.get(k))
    def records(name):
        if name not in entries:
            return None
        return sum(1 for line in entries[name].splitlines() if line.strip() and not line.startswith("#"))
    print(json.dumps(dict(files=len(seen), changes=changes, users=records("secrets.conf"),
        upstreams=records("upstreams.conf"), external=saved.get("SELFMASK_CERT_MODE","").strip("'")=="external")))
except (KeyError, OSError, EOFError, ValueError, tarfile.TarError):
    sys.exit(1)
PY
}

backup_verify() {
    local name="${1:-}" data
    if [ -z "$name" ]; then
        name=$(ls -1t "$BACKUP_DIR"/mtproxyl-*.tar.gz 2>/dev/null | sed -n '1p') || name=
        name=${name##*/}
    fi
    data=$(backup_verify_json "$name" 2>/dev/null) || {
        log_error "Нужна читаемая штатная копия .tar.gz в каталоге бэкапов и Python 3. Проверьте имя, целостность и состав архива."
        return 1
    }
    jq -r '"Архив читается. Записей в архиве \(.files), пользователей \(.users // "нет файла"), маршрутов \(.upstreams // "нет файла").",
        "Отличия от текущих настроек — \(.changes | length)", (.changes[] | "  " + .),
        if .external then "Внешний сертификат и ключ потребуются отдельно." else empty end' <<< "$data"
}
