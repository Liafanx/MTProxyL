#!/bin/bash
# Снимок для сравнения живёт только в процессе CLI. Значения по умолчанию скрыты.
_change_source() {
    case "${SUDO_USER:-}" in
        mtproxyl-panel) echo panel ;;
        mtproxyl-tgbot) echo bot ;;
        mtproxyl-api) echo api ;;
        *) if [ "${_CH_TUI:-}" = 1 ]; then echo menu; else echo cli; fi ;;
    esac
}

_change_state() {
    python3 -I - "$INSTALL_DIR" "${PANEL_CONFIG_DIR:-/etc/mtproxyl-panel}" <<'PY'
import hashlib, json, pathlib, re, sys
root = pathlib.Path(sys.argv[1])
safe = set("PROXY_PORT PROXY_API_PORT PROXY_METRICS_PORT PROXY_CONCURRENCY WEB_PUBLIC_PORT IP_HISTORY_LIMIT IP_HISTORY_INTERVAL DC_THRESHOLD BACKUP_RETENTION_DAYS NGINX_WORKER_CONNECTIONS NGINX_WORKER_RLIMIT_NOFILE".split())
enums = {"ENGINE_KIND":{"mtdd","telemt"},"ENGINE_BACKEND":{"binary","docker"},
         "MTPROXYL_MODE":{"manager","reanimator"},"PROXY_MODE":{"mtproto","combined","web"},
         "WEB_LAYOUT":{"shared","split"},"FRONT_SERVER":{"nginx","caddy","haproxy"}}
state = {}
def add(key, data, show=""):
    state[key] = [hashlib.sha256(data).hexdigest(),show]
for filename in ("settings.conf","nft-rules.conf","panel-selfmask.conf","selfmask-manager.conf","selfmask-reanimator.conf"):
    path = root/filename
    if not path.is_file(): continue
    for line in path.read_bytes().splitlines():
        m = re.fullmatch(rb"([A-Z][A-Z0-9_]{0,80})=(.*)",line)
        if not m: continue
        key = m[1].decode()
        value = m[2].strip(b"'").decode(errors="replace")
        public = (key in safe and re.fullmatch("[0-9]{1,10}",value) or
                  value in enums.get(key,()) or
                  key.endswith("_ENABLED") and value in ("true","false"))
        prefix = {"selfmask-manager.conf":"Manager.","selfmask-reanimator.conf":"Reanimator."}.get(filename,"")
        add(prefix+key,m[2],value if public else "")
for filename,label in (("secrets.conf","Пользователи"),("upstreams.conf","Маршруты"),
    ("expert.conf","Эксперт"),("expert-target.conf","Эксперт цели"),("superexpert.toml","Супер эксперт"),
    ("mtdd/tune.json","Параметры mtdd"),("vless/config.json","Конфигурация Xray"),
    ("vless/links.conf","Ссылки VLESS"),("shaping.json","Ограничение скорости"),
    ("nginx-custom.conf","Настройки nginx"),("tunings.conf","Тюнинг")):
    path = root/filename
    if path.is_file():
        digest = hashlib.sha256()
        with path.open("rb") as f:
            for block in iter(lambda:f.read(65536),b""): digest.update(block)
        state[label] = [digest.hexdigest(),""]
panel = pathlib.Path(sys.argv[2])/"config.toml"
if panel.is_file():
    section = b""
    for line in panel.read_bytes().splitlines():
        if line.lstrip().startswith(b"["):
            section = line.split(b"#",1)[0].strip()
            continue
        m = re.match(rb"\s*(listen|base_path|username|password_hash)\s*=\s*(.*)",line)
        if m and section == (b"[auth]" if m[1] in (b"username",b"password_hash") else b""):
            add("Панель."+m[1].decode(),m[2])
print(json.dumps(state,separators=(",",":")))
PY
}

# Сравниваем старую базу и подготовленный файл до атомарной замены.
_change_user_fields() {
    python3 -I - "$1" "$2" <<'PY'
import json, pathlib, re, sys

def users(path):
    result = {}
    if not pathlib.Path(path).is_file():
        return result
    with open(path,"rb") as f:
        for line in f:
            if not line.strip() or line.lstrip().startswith(b"#"):
                continue
            row = line.rstrip(b"\r\n").split(b"|")
            if not (2 <= len(row) <= 11 and re.fullmatch(rb"[A-Za-z0-9_-]+",row[0])
                    and re.fullmatch(rb"[0-9a-fA-F]{32}",row[1]) and row[0] not in result):
                sys.exit(1)
            row += [b""] * (11-len(row))
            rates = row[10].split(b":") if re.fullmatch(rb"[0-9]+:[0-9]+",row[10]) else [b"0",b"0"]
            result[row[0]] = (len(result)+1, [row[3] or b"true",row[4] or b"0",row[5] or b"0",
                row[6] or b"0",row[7] or b"0",*rates,row[1],row[8],row[9]])
    return result

names = ("Доступ","Лимит TCP-соединений","Лимит IP-адресов","Квота трафика, байт",
         "Срок действия","Скорость ↑, бит/с","Скорость ↓, бит/с","Ключ","Заметка","Рекламная метка")
def show(i,v):
    if i == 0:
        return {b"true":"включён",b"false":"выключен"}.get(v,"")
    if i == 4:
        if v == b"0": return "бессрочно"
        return v.decode() if re.fullmatch(rb"[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9:Z+.-]{1,30})?",v) else ""
    if i in (1,2,3,5,6) and re.fullmatch(rb"[0-9]{1,20}",v):
        return str(int(v)) if int(v) else "без лимита"
    return ""

old, new = map(users,sys.argv[1:])
fields = []
total = 0
def emit(n,field,before="",after=""):
    global total
    total += 1
    if len(fields) < 100:
        fields.append(dict(key=f"Пользователь №{n} · {field}",before=before,after=after))
removed = {row[7]: label for label,(_,row) in old.items() if label not in new}
for label,(n,row) in new.items():
    prior = label
    if label not in old:
        prior = removed.pop(row[7],None)
        if prior is None:
            emit(n,"Добавлен")
            continue
        emit(n,"Переименован")
    for i,(a,b) in enumerate(zip(old[prior][1],row)):
        if a != b:
            emit(n,names[i],show(i,a),show(i,b))
for label in removed.values():
    emit(old[label][0],"Удалён")
print(json.dumps(dict(fields=fields,total=total),ensure_ascii=False))
PY
}

_change_event() {
    local dir="$INSTALL_DIR/.changes" tmp
    [ -d "$INSTALL_DIR" ] || return 0
    (
        umask 077
        mkdir -p "$dir" || exit 1
        flock -w 3 8 || exit 1
        tmp=$(mktemp "$dir/.history.XXXXXX") || exit 1
        if { tail -n 199 "$dir/history" 2>/dev/null || :; printf '%s\n' "$1"; } > "$tmp" &&
           mv -f "$tmp" "$dir/history"; then exit 0; fi
        rm -f "$tmp"
        exit 1
    ) 8>>"$INSTALL_DIR/.changes.lock"
}

_change_begin() {
    _CH_ATTEMPT="" _CH_RESULT="" _CH_USERS="" _CH_SOURCE=""
    _CH_ACTION=$1
    _CH_START=$SECONDS
    _CH_BEFORE=$(_change_state 2>/dev/null) || _CH_BEFORE=
}

_change_end() {
    [ -n "${_CH_BEFORE:-}" ] || return 0
    local after row status=ok
    [ "$1" = 0 ] || status=error
    after=$(_change_state 2>/dev/null) || return 0
    row=$(printf '%s\n%s\n%s\n' "$_CH_BEFORE" "$after" "${_CH_USERS:-null}" | jq -cn --arg source "${_CH_SOURCE:-$(_change_source)}" \
        --arg key "${_CH_ATTEMPT:-}" --arg action "$_CH_ACTION" --arg status "${_CH_RESULT:-$status}" --argjson seconds "$((SECONDS-_CH_START))" '
        [inputs] | .[0] as $a | .[1] as $b |
        (if $a["Пользователи"] != $b["Пользователи"] then .[2] else null end) as $users |
        [ (($a|keys)+($b|keys)|unique)[] as $k | select($a[$k] != $b[$k]) |
          select($k!="Пользователи" or $users==null) |
          {key:$k, before:($a[$k][1]//""), after:($b[$k][1]//"")} ] as $actual |
        (if $key!="" and ($status=="rollback" or ($status!="ok" and ($actual|length)==0)) then [{key:$key,before:"",after:""}] else (($users.fields//[])+$actual) end) as $diff |
        select(($diff|length)>0 or ($status!="ok" and $status!="error")) |
        {at:(now|todate),source:$source,action:$action,status:$status,seconds:$seconds,fields:$diff[:100],total:(($diff|length)+($users.total//0)-($users.fields|length))}')
    if [ -n "$row" ]; then _change_event "$row" || echo "Не удалось записать журнал изменений" >&2; fi
    _CH_BEFORE="" _CH_RESULT=""
}

_change_menu_begin() {
    if [ "${_CH_TUI:-}" = 1 ] && [ -z "${_CH_BEFORE:-}" ]; then _change_begin "$1"; _CH_SINGLE=1; fi
}
_change_menu_end() {
    if [ "${_CH_SINGLE:-}" = 1 ]; then _change_end "$1"; _CH_SINGLE=; fi
    return "$1"
}

changes_show() {
    local file="$INSTALL_DIR/.changes/history" pending=null
    if [ -s "$_CH_PENDING" ]; then
        pending=$(jq -c '{id,deadline,kind}' "$_CH_PENDING") || return 1
    fi
    [ -f "$file" ] || file=/dev/null
    if [ "${1:-}" = --json ]; then
        jq -cs --argjson pending "$pending" '{pending:$pending,events:reverse}' "$file"
    else
        jq -rs 'if length==0 then "Пока нет изменений" else reverse[] |
            "\(.at)  \(.source) · \(.action) · \(.status) · \(.seconds) с",
            (.fields[]|"  "+.key+if .before!="" or .after!="" then "  "+.before+" → "+.after else "" end) end' "$file"
        if [ "$pending" != null ]; then echo "Ожидается подтверждение: mtproxyl changes confirm $(jq -r .id <<< "$pending")"; fi
    fi
}

# Изменение Manager выполняется под общим замком CLI. Снимок нужен только на время применения.
_change_digest() {
    sha256sum -- "$1" | cut -d' ' -f1
}

_change_ready() {
    local port="${1:-}"
    for _ in {1..10}; do
        sleep 0.5
        if is_proxy_running && { [ -z "$port" ] || ! command -v ss >/dev/null ||
            ss -H -ltn | awk -v p=":$port$" '$4 ~ p {ok=1} END{exit !ok}'; }; then
            return 0
        fi
    done
    return 1
}

_change_restart() {
    load_secrets && load_upstreams || return 1
    restart_proxy_container && _change_ready "${1:-}" || {
        log_error "Движок не запустился или новый порт не открылся"
        return 1
    }
}

_change_rollback() {
    local snapshot=$1 was_running=$2
    if [ -z "$_CH_EXPECT" ] || [ "$(_change_digest "$SETTINGS_FILE")" != "$_CH_EXPECT" ]; then
        _CH_RESULT=conflict
        log_error "После применения настройки изменились. Автоматический откат пропущен."
        return 1
    fi
    _CH_RESULT=failed
    mv -f "$snapshot" "$SETTINGS_FILE" || return 1
    _CH_EXPECT=
    _SETTINGS_READ_ONLY=1 load_settings || return 1
    load_secrets && load_upstreams || return 1
    if [ "$was_running" = true ]; then
        restart_proxy_container && _change_ready || {
            log_error "Настройки возвращены, запуск движка не подтверждён. Проверьте mtproxyl doctor."
            return 1
        }
    else
        generate_telemt_config || return 1
    fi
    _CH_RESULT=rollback
    log_error "Изменение не применено. Прежние настройки восстановлены."
}

_change_guard() {
    local key=$1; shift
    if [ "${MTPROXYL_MODE:-manager}" != manager ] || [ ! -s "$SETTINGS_FILE" ]; then "$@"; return; fi
    case "$key" in
        PROXY_PORT|PROXY_DOMAIN|MASKING_HOST|MASKING_PORT|PROXY_API_PORT|PROXY_METRICS_PORT|MASKING_ENABLED|UNKNOWN_SNI_ACTION|PROXY_CONCURRENCY|FAKE_CERT_LEN|PROXY_PROTOCOL|PROXY_PROTOCOL_TRUSTED_CIDRS|AD_TAG) ;;
        *) "$@"; return ;;
    esac
    _CH_ATTEMPT=$key
    local snapshot running=false rc=0 _CH_EXPECT="" _CH_WROTE="" _RUNNING_CACHE_OK=0
    snapshot=$(_mktemp "$INSTALL_DIR") || return 1
    cp -p "$SETTINGS_FILE" "$snapshot" || return 1
    _CH_EXPECT=$(_change_digest "$snapshot") || return 1
    if is_proxy_running; then running=true; fi
    "$@" || rc=$?
    if [ "$_CH_WROTE" = 1 ]; then
        # Для порта проверка должна пройти до переноса правил и синхронизации панели.
        if [ "$rc" = 0 ] && [ "$running" = true ] && [ "$key" != PROXY_PORT ] &&
           [ "$key" != PROXY_API_PORT ] && ! _change_ready; then rc=1; fi
        if [ "$rc" != 0 ]; then
            _change_rollback "$snapshot" "$running" || {
                [ "$_CH_RESULT" = conflict ] || log_error "Автоматический откат не завершён. Проверьте mtproxyl doctor."
            }
        fi
    fi
    rm -f "$snapshot"
    return "$rc"
}

_change_menu_apply() {
    local rc=0
    cli_lock 10 settings || return 1
    _change_begin settings
    _SETTINGS_READ_ONLY=1 load_settings
    load_secrets && load_upstreams && _change_guard "$@" || rc=$?
    _change_end "$rc"
    cli_unlock
    return "$rc"
}

_CH_PENDING=/run/mtproxyl-panel-change.json

_change_panel_pid() {
    systemctl show "$PANEL_SERVICE" -p MainPID --value 2>/dev/null
}

_change_panel_guard() {
    local kind=$1 value=$2 listen base next newpath id now pid tmp rc=0 _CH_STAGING=1
    [ ! -e "$_CH_PENDING" ] || { log_error "Сначала подтвердите или отмените предыдущую смену адреса в журнале."; return 1; }
    listen=$(_panel_config_value listen)
    base=$(_panel_config_value base_path)
    next=$listen; newpath=$base
    case "$kind" in
        port)
            [[ "$value" =~ ^[1-9][0-9]{0,4}$ ]] && ((value<=65535)) || return 1
            next="${listen%:*}:$value" ;;
        path)
            case "$value" in
                -|/) newpath="" ;;
                *) [[ "$value" =~ ^/[A-Za-z0-9._/-]{1,128}$ && "$value" != *".."* && "$value" != *"//"* ]] || return 1
                   newpath="${value%/}" ;;
            esac ;;
        *) return 1 ;;
    esac
    [ "$next" != "$listen" ] || [ "$base" != "$newpath" ] || return 0
    pid=$(_change_panel_pid)
    [[ "$pid" =~ ^[1-9][0-9]*$ && -n "$listen" ]] || { log_error "Нужна работающая служба панели"; return 1; }
    id=$(openssl rand -hex 12) || return 1
    now=$(date +%s)
    tmp=$(mktemp "${_CH_PENDING}.XXXXXX") || return 1
    if ! jq -nc --arg id "$id" --arg kind "$kind" --arg pid "$pid" --argjson deadline "$((now+120))" \
        --arg listen "$listen" --arg base "$base" --arg next "$next" --arg path "$newpath" \
        --arg shared "${PANEL_SELFMASK_ENABLED:-false}" \
        '{id:$id,kind:$kind,pid:$pid,deadline:$deadline,listen:$listen,base:$base,next:$next,path:$path,shared:$shared}' > "$tmp" ||
        ! mv "$tmp" "$_CH_PENDING"; then rm -f "$tmp"; return 1; fi
    if ! systemd-run --quiet --unit="mtproxyl-access-$id" --on-active=120s --timer-property=AccuracySec=1s \
            "$INSTALL_DIR/mtproxyl.sh" changes expire "$id"; then
        rm -f "$_CH_PENDING"
        log_error "Не удалось запланировать возврат адреса. Настройки не изменены."
        return 1
    fi
    if [ "$kind" = port ]; then panel_port "$value" --defer-restart || rc=$?
    else panel_path "$value" --defer-restart || rc=$?; fi
    _CH_STAGING=
    if [ "$rc" != 0 ]; then
        if [ "$(_panel_config_value listen)" = "$listen" ] && [ "$(_panel_config_value base_path)" = "$base" ]; then
            rm -f "$_CH_PENDING"
        else
            _change_panel_resolve undo "$id" || :
        fi
        return 1
    fi
    _CH_RESULT=pending
    log_info "За 120 секунд подтвердите доступ в журнале или выполните mtproxyl changes confirm $id"
    _panel_restart_action true
}

_change_panel_resolve() {
    local action=$1 id=$2 data pid listen base next path shared rc=0
    [[ "$id" =~ ^[a-f0-9]{24}$ ]] || return 1
    if [ ! -f "$_CH_PENDING" ] || ! data=$(jq -ce --arg id "$id" 'select(.id==$id)' "$_CH_PENDING"); then
        [ "$action" = expire ] && return 0
        log_error "Подтверждение устарело. Обновите журнал."
        return 1
    fi
    _change_begin panel
    next=$(jq -r .next <<< "$data"); path=$(jq -r .path <<< "$data")
    shared=$(jq -r .shared <<< "$data")
    if [ "$(_panel_config_value listen)" != "$next" ] || [ "$(_panel_config_value base_path)" != "$path" ] ||
       [ "${PANEL_SELFMASK_ENABLED:-false}" != "$shared" ]; then
        rm -f "$_CH_PENDING"
        _CH_RESULT=conflict
        log_error "Адрес был изменён повторно. Новые настройки оставлены без изменений."
        return 1
    fi
    if [ "$action" = confirm ]; then
        pid=$(_change_panel_pid)
        if ! [[ "$pid" =~ ^[1-9][0-9]*$ ]] || [ "$pid" = "$(jq -r .pid <<< "$data")" ] ||
           [ "$(date +%s)" -ge "$(jq -r .deadline <<< "$data")" ]; then
            log_error "Перезапуск ещё не завершён или время подтверждения истекло."
            return 1
        fi
        rm -f "$_CH_PENDING" || return 1
        _CH_RESULT=confirmed
        return 0
    fi
    listen=$(jq -r .listen <<< "$data"); base=$(jq -r .base <<< "$data")
    _CH_RESULT=failed
    _panel_config_set_access "$listen" "$base" || return 1
    if [ "$shared" = true ]; then
        # shellcheck disable=SC2034
        PANEL_SELFMASK_PATH=$base
        save_panel_selfmask_settings && _panel_selfmask_refresh_nginx || rc=1
    fi
    rm -f "$_CH_PENDING"
    if [ "$action" = expire ]; then
        _CH_SOURCE=timer
        systemctl restart "$PANEL_SERVICE" || rc=1
    else
        _panel_restart_action true || rc=1
    fi
    if [ "$rc" = 0 ]; then _CH_RESULT=rollback; fi
    return "$rc"
}
