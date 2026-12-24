#!/bin/bash
# Диагностика по запросу. В отчёт попадают только подготовленные поля.

_doctor_row() {
    printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "${5:-}"
}

_doctor_resource() {
    local state=ok hint=
    if ! [[ "$2" =~ ^[0-9]+$ ]] || (( $2 > 100 )); then
        _doctor_row Система skip "$1" "Нет данных"
        return
    fi
    if (( $2 < 10 )); then state=warn; hint=$3; fi
    _doctor_row Система "$state" "$1" "Свободно $2%" "$hint"
}

_doctor_system() {
    local free_pct os
    os=$(awk -F= '/^ID=/{gsub(/"/,"",$2);print $2}' /etc/os-release 2>/dev/null)
    case "$os" in
        ubuntu|debian|almalinux|rocky|centos|fedora|rhel)
            _doctor_row Система info ОС "$os · $(uname -m)" ;;
        *) _doctor_row Система skip ОС "Дистрибутив не определён" ;;
    esac
    free_pct=$(df -Pk "$INSTALL_DIR" 2>/dev/null | awk 'NR==2 && $2>0 {print int(100*$4/$2)}')
    _doctor_resource "Диск MTProxyL" "$free_pct" "Проверьте размер журналов и старых копий."
    free_pct=$(awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{if(t && a!="")print int(100*a/t)}' /proc/meminfo)
    _doctor_resource "Оперативная память" "$free_pct" "Проверьте процессы и использование swap."
    local used unused maximum
    if read -r used unused maximum < /proc/sys/fs/file-nr && (( maximum > 0 )); then
        if (( used - unused >= maximum / 10 * 9 )); then
            _doctor_row Система warn "Файловые дескрипторы" "Занято не менее 90% системного лимита" "Проверьте открытые файлы и лимиты служб."
        else
            _doctor_row Система ok "Файловые дескрипторы" "Системный лимит не исчерпан"
        fi
    fi
    if [ -e /run/reboot-required ]; then
        _doctor_row Система warn Обновления "ОС запрашивает перезагрузку" "Запланируйте перезагрузку в удобное время."
    fi
}

_doctor_listener() {
    local group=$1 port=$2
    if ! [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] || (( port > 65535 )); then
        _doctor_row "$group" skip "Вход TCP" "Порт не определён"
    elif [ "$listeners" = unknown ]; then
        _doctor_row "$group" skip "TCP $port" "Нет данных ss" "Проверьте установку iproute2."
    elif grep -qx "$port" <<< "$listeners"; then
        _doctor_row "$group" ok "TCP $port" "Есть локальный слушатель"
    else
        _doctor_row "$group" error "TCP $port" "Нет локального слушателя" "Сверьте порт и журналы службы. При внешнем перенаправлении проверьте локальный порт отдельно."
    fi
}

_doctor_dc() {
    local result verdict coverage zero
    result=$(dc_status_json 2>/dev/null | jq -r '[.verdict, (.coverage_pct // 0), (.zero_writer_dcs // 0)] | @tsv') || result=
    read -r verdict coverage zero <<< "$result"
    case "$verdict" in
        ok|degraded|down)
            local state=ok hint=
            if [ "$verdict" != ok ] || (( zero > 0 || coverage == 0 )); then
                state=warn; hint="Проверьте соединения командой mtproxyl dc status."
            fi
            _doctor_row Прокси "$state" "Дата-центры" "Покрытие $coverage%, без соединений $zero" "$hint" ;;
        off) _doctor_row Прокси skip "Дата-центры" "Нет статистики Middle Proxy" ;;
        warmup) _doctor_row Прокси skip "Дата-центры" "Идёт запуск" "Повторите через минуту." ;;
        *) _doctor_row Прокси skip "Дата-центры" "Статистика API недоступна" "Проверьте поддержку API и настройки доступа." ;;
    esac
}

_doctor_config() {
    local cfg=$1 expected="${PROXY_PORT:-443}" actual
    if mtdd_mgr_active; then
        if web_is_enabled; then
            if mtdd_web_direct_active; then
                expected=443
            elif ! web_layout_is_split || web_is_only_mode; then
                expected="${WEB_MTPROXY_PORT:-15443}"
            fi
        fi
        actual=$(jq -er '.proxy_port' "$cfg" 2>/dev/null) || actual=
    else
        actual=$(_toml_get_string_in_section server port "$cfg" 2>/dev/null) || actual=
    fi
    if ! [[ "$actual" =~ ^[0-9]{1,5}$ ]]; then
        _doctor_row Прокси skip Конфигурация "Порт движка не определён" "Проверьте конфигурацию движка."
    elif [ "$actual" != "$expected" ]; then
        _doctor_row Прокси warn Конфигурация "Порт движка отличается от настроек" "Сравните файл движка и настройки MTProxyL до пересборки."
    else
        _doctor_row Прокси ok Конфигурация "Порт в файле совпадает с настройками"
    fi
}

_doctor_engine() {
    local cfg active=0 enabled
    if is_proxy_running 2>/dev/null; then
        _doctor_row Прокси ok Движок "Работает"
        _doctor_dc
    else
        _doctor_row Прокси error Движок "Работа не подтверждена" "Проверьте выбранную цель, mtproxyl status и mtproxyl logs."
    fi
    if [ "${MTPROXYL_MODE:-manager}" = manager ]; then
        cfg=$(engine_config_path)
        if [ -s "$cfg" ]; then
            _doctor_config "$cfg"
        else
            _doctor_row Прокси error Конфигурация "Файл отсутствует или пуст" "Проверьте путь к конфигурации и резервные копии."
        fi
        for enabled in "${SECRETS_ENABLED[@]}"; do
            if [ "$enabled" = true ]; then ((++active)); fi
        done
        if (( active )); then
            _doctor_row Прокси ok Пользователи "Включено $active"
        else
            _doctor_row Прокси warn Пользователи "Нет включённых пользователей" "Проверьте список пользователей и сроки доступа."
        fi
    fi
    if declare -F engine_is_mtdd >/dev/null && engine_is_mtdd && declare -F _mtdd_call >/dev/null && is_proxy_running 2>/dev/null; then
        _doctor_mtdd_runtime
    fi
    if mtproto_is_enabled; then
        if web_is_enabled && web_frontend_has_haproxy && ! web_layout_is_split; then
            _doctor_row Прокси skip "Вход TCP" "Управляется внешним HAProxy"
        else
            _doctor_listener Прокси "$entry"
        fi
    fi
}

_doctor_mtdd_runtime() {
    local rjson sjson
    if rjson=$(_mtdd_call GET "/v1/ready/dns" 2>/dev/null) && jq -e 'type=="object" and has("workers")' <<< "$rjson" >/dev/null 2>&1; then
        local ready workers stale
        read -r ready workers stale <<< "$(jq -r '[(.ready // false), (.workers // 0), (.stale_workers // 0)] | @tsv' <<< "$rjson")"
        if [ "$ready" = true ] && [ "${stale:-0}" -eq 0 ]; then
            _doctor_row Прокси ok "Реакторы mtdd" "Все ${workers} реакторов отвечают"
        else
            _doctor_row Прокси warn "Реакторы mtdd" "ready=${ready}, устаревших heartbeat: ${stale:-0} из ${workers:-0}" "Проверьте загрузку CPU и журнал службы mtdd."
        fi
    fi
    if sjson=$(_mtdd_call GET "/v1/status" 2>/dev/null) && jq -e 'type=="object" and (has("quota_checkpoint_failures") or has("metadata_refresh_failures") or has("metadata_ipv6_failures"))' <<< "$sjson" >/dev/null 2>&1; then
        local qf mf m6
        read -r qf mf m6 <<< "$(jq -r '[(.quota_checkpoint_failures // 0), (.metadata_refresh_failures // 0), (.metadata_ipv6_failures // 0)] | @tsv' <<< "$sjson")"
        if (( qf > 0 || mf > 0 || m6 > 0 )); then
            _doctor_row Прокси warn "Служебные счётчики mtdd" "ошибок квот: ${qf}, метаданных: ${mf}, IPv6 метаданных: ${m6}" "Проверьте права на каталог состояния mtdd и доступ к серверам конфигурации Telegram."
        else
            _doctor_row Прокси ok "Служебные счётчики mtdd" "Сбоев квот и обновления метаданных нет"
        fi
    fi
}

_doctor_version() {
    local name=$1 detected=$2 minimum=$3
    if [[ "$detected" =~ ^v?([0-9]+\.[0-9]+\.[0-9]+) ]]; then
        local number="${BASH_REMATCH[1]}"
        if _version_ge "$number" "$minimum"; then
            _doctor_row Совместимость ok "$name" "$number · минимум $minimum"
        else
            _doctor_row Совместимость warn "$name" "$number · минимум $minimum" "Проверьте доступные версии в разделе обновления."
        fi
    else
        _doctor_row Совместимость skip "$name" "Нет номера стабильной версии"
    fi
}

_doctor_dns() {
    local group=$1 host=$2 family found=false
    for family in 4 6; do
        if timeout 3 getent "ahostsv$family" "$host" 2>/dev/null | awk -v v="$family" '
            v==4 && $1 ~ /^[0-9.]+$/ {ok=1}
            v==6 && $1 ~ /:/ && $1 !~ /^::ffff:/ {ok=1}
            END{exit !ok}'; then
            _doctor_row "$group" ok "IPv$family" "Адрес найден системным резолвером"
            found=true
        else
            _doctor_row "$group" skip "IPv$family" "Нет адреса или семейство недоступно"
        fi
    done
    "$found" || _doctor_row "$group" warn DNS "Нет доступных адресов" "Проверьте A, AAAA и настройки сети."
}

_doctor_cert() {
    local group=$1 host=$2 dir=$3 port=$4 cert="$3/fullchain.pem" end until days actual expected
    if ! command -v openssl >/dev/null; then
        _doctor_row "$group" skip Сертификат "Нет OpenSSL"
        return
    fi
    if ! _selfmask_external_validate "$dir" "$host" >/dev/null 2>&1; then
        _doctor_row "$group" error Сертификат "Проверка пары не прошла" "Проверьте наличие PEM, срок, имя домена и соответствие ключа."
        return
    fi
    end=$(openssl x509 -in "$cert" -noout -enddate)
    if until=$(date -d "${end#*=}" +%s 2>/dev/null); then
        days=$(( (until - $(date +%s)) / 86400 ))
        if (( days < 14 )); then
            _doctor_row "$group" warn Сертификат "Осталось дней — $days" "Проверьте продление и доставку новой пары."
        else
            _doctor_row "$group" ok Сертификат "Имя и ключ совпадают, осталось дней — $days"
        fi
    else
        _doctor_row "$group" skip Сертификат "Срок не определён"
    fi
    if ! [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]]; then return; fi
    expected=$(openssl x509 -in "$cert" -noout -fingerprint -sha256)
    actual=$(timeout 4 openssl s_client -connect "127.0.0.1:$port" -servername "$host" </dev/null 2>/dev/null |
        openssl x509 -noout -fingerprint -sha256 2>/dev/null) || :
    if [ -z "$actual" ]; then
        _doctor_row "$group" skip "TLS на входе" "Нет ответа через loopback" "Проверьте адрес привязки и внешний вход отдельно."
    elif [ "$actual" = "$expected" ]; then
        _doctor_row "$group" ok "TLS на входе" "Сертификат на порту $port совпадает с файлом"
    else
        _doctor_row "$group" warn "TLS на входе" "На порту $port другой сертификат" "Проверьте маршрутизацию SNI и применение сертификата после продления."
    fi
}

_doctor_sites() {
    local host port code backend="${SELFMASK_NGINX_BACKEND_PORT:-8444}"
    if web_is_enabled; then
        port=$(web_public_port)
        host=$(web_domain 2>/dev/null) || host=
        if [ -z "$host" ]; then
            _doctor_row WEB error Домен "Не задан" "Проверьте настройки WEB."
        else
            if ! web_dns_check_disabled; then _doctor_dns WEB "$host"; fi
            if web_frontend_has_haproxy; then
                _doctor_row WEB skip "Вход HTTPS" "Управляется внешним HAProxy"
            else
                _doctor_listener WEB "$port"
                _doctor_cert WEB "$host" "$(web_cert_dir)" "$port"
            fi
        fi
    elif web_is_only_mode; then
        _doctor_row WEB error Режим "Выбран только WEB, но WEB отключён" "Сверьте режим работы и настройки WEB."
    fi
    if [ "${SELFMASK_ENABLED:-false}" != true ]; then return; fi
    host="${SELFMASK_DOMAIN:-}"
    if ! [[ "$host" =~ ^[a-zA-Z0-9.-]+$ && "$backend" =~ ^[1-9][0-9]{0,4}$ ]]; then
        _doctor_row Selfmask error Настройки "Некорректный домен или порт" "Проверьте настройки Selfmask."
        return
    fi
    if [ "${SELFMASK_CERT_MODE:-letsencrypt}" = letsencrypt ]; then _doctor_dns Selfmask "$host"; fi
    port=$entry
    if web_is_only_mode; then port=$(web_public_port); fi
    _doctor_cert Selfmask "$host" "$(_selfmask_cert_dir)" "$port"
    code=$(curl -qksS --noproxy '*' -m 4 -o /dev/null -w '%{http_code}' \
        --resolve "$host:$backend:127.0.0.1" "https://$host:$backend/" 2>/dev/null) || code=000
    case "$code" in
        2??|3??|403|404) _doctor_row Selfmask ok Заглушка "Локальный HTTP $code" ;;
        *) _doctor_row Selfmask error Заглушка "Локальный HTTP $code" "Проверьте локальный порт, SNI и журнал веб-сервера." ;;
    esac
}

_doctor_panel() {
    panel_installed || return 0
    local rss count cpu
    if systemctl is-active --quiet "$PANEL_SERVICE" 2>/dev/null; then
        _doctor_row Панель ok Служба "Работает"
    else
        _doctor_row Панель warn Служба "Остановлена" "Проверьте журнал mtproxyl-panel, если панель нужна."
    fi
    _doctor_version Панель "$(panel_version 2>/dev/null)" 1.5.0
    if [ "${SUDO_USER:-}" = mtproxyl-panel ] && [ "${1:-}" = --json ]; then
        _doctor_row Панель ok "Запуск CLI" "Команда Doctor выполнена через sudo"
    elif [ -f /usr/lib/mtproxyl-panel/exec ]; then
        _doctor_row Панель skip "Запуск CLI" "Проверьте Doctor из панели через помощник sudo"
    elif sudo -n -l -U mtproxyl-panel "$INSTALL_DIR/mtproxyl.sh" doctor --json >/dev/null 2>&1; then
        _doctor_row Панель ok "Права sudo" "Команда Doctor разрешена"
    else
        _doctor_row Панель warn "Права sudo" "Разрешение Doctor не подтверждено" "Проверьте интеграцию и обновите права панели."
    fi
    if read -r rss count cpu < <(ps -eo comm=,rss=,pcpu= | awk '$1=="mtproxyl-panel"{rss+=$2;cpu+=$3} $1=="mtproxyl.sh"{n++} END{print int(rss/1024), n+0, cpu+0}'); then
        _doctor_row Панель info "Снимок процессов" "RSS панели $rss МиБ, средний CPU с запуска $cpu%, процессов mtproxyl.sh $count"
    fi
}

_doctor_checks() {
    local listeners entry="${PROXY_PORT:-}"
    if web_is_reanimator; then entry="${DETECTED_PORT:-$entry}"; fi
    listeners=$(ss -H -ltn 2>/dev/null | awk '{sub(/^.*:/,"",$4);print $4}') || listeners=unknown
    _doctor_system
    if [ "${TOOLS_ONLY:-false}" = true ]; then
        _doctor_row Прокси skip Движок "Режим «Только инструменты»"
        _doctor_panel "$@"
        return 0
    fi
    _doctor_engine
    if ! web_is_reanimator; then
        if mtdd_mgr_active; then
            _doctor_version mtdd "$(mtdd_mgr_version 2>/dev/null)" "$MTDD_MGR_CURRENT_MIN_VERSION"
        elif engine_is_binary; then
            _doctor_version telemt "$(binengine_version 2>/dev/null)" "$TELEMT_MIN_VERSION"
        else
            _doctor_version telemt "$(cat "$INSTALL_DIR/.telemt_version" 2>/dev/null)" "$TELEMT_MIN_VERSION"
        fi
    fi
    _doctor_sites
    _doctor_panel "$@"
}

doctor_run() {
    if [ "$#" -gt 1 ] || { [ "$#" = 1 ] && [ "$1" != --json ]; }; then
        echo 'Использование: mtproxyl doctor [--json]' >&2
        return 2
    fi
    command -v jq >/dev/null || { echo 'Для Doctor требуется jq' >&2; return 1; }
    local report
    report=$(_doctor_checks "$@" | jq -Rn --arg version "$VERSION" '
        [inputs | split("\t") | {group:.[0],status:.[1],title:.[2],detail:.[3],hint:.[4]}] as $checks |
        {version:$version, checked_at:(now|todate), checks:$checks}') || return 1
    if [ "${1:-}" = --json ]; then printf '%s\n' "$report"; return; fi
    jq -r '
        "  ► MTProxyL Doctor v\(.version)",
        (.checks | group_by(.group)[] | "\n  \(.[0].group)", (.[] |
        "  [\({ok:"✓",warn:"!",error:"✗",skip:"?",info:"i"}[.status])] \(.title) — \(.detail)",
        (if .hint != "" then "      \(.hint)" else empty end))),
        "\n  Ошибок \([.checks[]|select(.status=="error")]|length), предупреждений \([.checks[]|select(.status=="warn")]|length). [?] Не проверено."
    ' <<< "$report"
}
