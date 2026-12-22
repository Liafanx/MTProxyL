#!/bin/bash
# Профиль новой машины. Не читаем базу пользователей и не запускаем установщик.
_builder_render() (
    local format=$1 key val branch mode engine proxy port sni web fix layout=shared
    # shellcheck disable=SC2034 # Значения для валидаторов из install_args.sh.
    local PANEL_SELFMASK_ENABLED=false MTDD_WEB_DIRECT=false
    local -A cfg=()
    local -a args notes
    shift
    while (( $# )); do
        case "$1" in
            --branch|--mode|--engine|--proxy-mode|--port|--host|--ipv6|--sni|--selfmask-cert|--selfmask-template|--front|--web-domain|--web-decoy|--mtdd-channel|--mtdd-net-opt|--mtdd-own-tls|--mtdd-web-direct|--fix) ;;
            *) log_error "Неизвестный параметр конструктора. См. mtproxyl builder --help"; return 1 ;;
        esac
        key=${1#--}
        val=${2:-}
        if [[ -v "cfg[$key]" || ! "$val" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{0,252}$ ]]; then
            log_error "Проверьте значение и отсутствие повторов --$key"; return 1
        fi
        cfg[$key]=$val
        shift 2
    done
    local dns='^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$'
    for key in host sni web-domain; do
        [[ -v "cfg[$key]" ]] || continue
        if [[ $key == host ]] && validate_ip_literal "${cfg[$key]}"; then continue; fi
        [[ ${cfg[$key]} =~ $dns ]] || { log_error "Проверьте доменное имя в --$key"; return 1; }
    done
    branch=${cfg[branch]:-main}
    mode=${cfg[mode]:-manager}
    engine=${cfg[engine]:-binary}
    proxy=${cfg[proxy-mode]:-mtproto}
    port=${cfg[port]:-443}
    sni=${cfg[sni]:-}
    web=${cfg[web-domain]:-}
    fix=${cfg[fix]:-v3.1}
    [[ $branch == main || $branch == dev ]] || { log_error "Ветка — main или dev"; return 1; }
    [[ $port =~ ^[1-9][0-9]{0,4}$ ]] && (( port <= 65535 )) || { log_error "Порт должен быть от 1 до 65535"; return 1; }
    args=(--mode "$mode")
    if [[ $mode == reanimator ]]; then
        [[ ${cfg[engine]:-mtdd} == mtdd && $proxy == mtproto ]] || { log_error "Реаниматор поддерживает установку только mtdd с MTProto"; return 1; }
        engine=mtdd
        args+=(--target mtdd)
    else
        [[ $engine =~ ^(binary|docker|mtdd)$ ]] || { log_error "Выберите движок binary, docker или mtdd"; return 1; }
        args+=(--engine "$engine" --proxy-mode "$proxy")
    fi
    if [[ $proxy == web ]]; then
        [[ $port == 443 && -z $sni && ! -v cfg[selfmask-cert] ]] || { log_error "Для WEB нужен порт 443 без параметров FakeTLS"; return 1; }
    else
        args+=(--port "$port")
        [[ -z $sni ]] || args+=(--sni "$sni")
    fi
    if [[ $proxy != mtproto ]]; then
        [[ -n $web ]] || { log_error "Укажите домен WEB"; return 1; }
        [[ $port == 443 ]] || layout="split"
        if [[ $layout == shared && ${web,,} == "${sni,,}" ]]; then
            log_error "На общем порту домены WEB и FakeTLS должны различаться"; return 1
        fi
        [[ ${cfg[web-decoy]:-empty} =~ ^(empty|site|mekodoom)$ ]] || { log_error "Недопустимая заглушка WEB"; return 1; }
        args+=(--web-domain "$web" --web-layout "$layout" --web-decoy "${cfg[web-decoy]:-empty}")
    elif [[ -n $web || -v cfg[web-decoy] ]]; then
        log_error "Для параметров WEB выберите web или combined"; return 1
    fi
    if [[ -v cfg[selfmask-cert] ]]; then
        [[ -n $sni && ${cfg[selfmask-cert]} =~ ^(letsencrypt|selfsigned)$ ]] || { log_error "Для Selfmask укажите SNI и сертификат letsencrypt или selfsigned"; return 1; }
        [[ ${sni,,} != "${web,,}" || ${cfg[selfmask-cert]} != selfsigned ]] || { log_error "WEB требует доверенный сертификат"; return 1; }
        args+=(--mask on --selfmask "$sni" --selfmask-cert "${cfg[selfmask-cert]}")
    fi
    if [[ -v cfg[selfmask-template] ]]; then
        [[ -v cfg[selfmask-cert] && ${cfg[selfmask-template]} =~ ^(stub|filemanager|catrunner|mekorunner|mekodoom)$ ]] || { log_error "Проверьте шаблон и включите Selfmask"; return 1; }
        args+=(--selfmask-template "${cfg[selfmask-template]}")
    fi
    if [[ -v cfg[ipv6] && ${cfg[ipv6]} != auto ]]; then
        [[ $mode == manager ]] || { log_error "--ipv6 доступен только в Manager"; return 1; }
        [[ ${cfg[ipv6]} == yes || ${cfg[ipv6]} == no ]] || { log_error "--ipv6: yes, no или auto"; return 1; }
        args+=(--ipv6 "${cfg[ipv6]}")
    fi
    for key in host front mtdd-channel mtdd-net-opt mtdd-own-tls mtdd-web-direct; do
        [[ -v "cfg[$key]" ]] || continue
        if [[ $key == mtdd-* && $engine != mtdd ]] || [[ $mode == reanimator && $key == mtdd-web-direct ]]; then
            log_error "--$key недоступен для этого движка или режима"; return 1
        fi
        args+=("--$key" "${cfg[$key]}")
    done
    case "$fix" in
        v1|v2|v3|v3.1|v4|v5|v6) args+=(--zapret2 "$fix" --syn-limiter off) ;;
        off|dec2026|classic|meko) args+=(--zapret2 no --syn-limiter "$fix") ;;
        *) log_error "Неизвестный профиль --fix"; return 1 ;;
    esac
    _install_args_parse "${args[@]}" >&2 || return 1
    if [[ $mode == reanimator ]]; then
        _install_args_validate_mtdd preview >&2 || return 1
    else
        _install_args_validate preview >&2 || return 1
    fi

    notes=("Запускайте от root на новом сервере с curl. Установщик создаст новые ключи.")
    [[ $engine != binary ]] || notes+=("Для Telemt в виде службы нужен systemd.")
    [[ $engine != mtdd ]] || notes+=("Для mtdd нужен Linux x86_64 с systemd.")
    [[ $layout == shared ]] || notes+=("Порты разделены. MTProto на $port, WEB на 443.")
    if [[ -n $web || ${cfg[selfmask-cert]:-} == letsencrypt ]]; then
        notes+=("Для Let's Encrypt направьте DNS на новый сервер и откройте TCP 80 и 443.")
    fi
    [[ $branch != dev ]] || notes+=("Выбрана тестовая ветка dev.")
    local command
    command=$(_builder_script "$branch" "" no "${args[@]}") || return 1
    if [[ $format == json ]]; then
        jq -cn --arg command "$command" '$ARGS.positional | {command:$command,notes:.}' --args "${notes[@]}"
    else
        printf '• %s\n' "${notes[@]}" >&2
        printf '%s\n' "$command"
    fi
)

_builder_script() {
    local branch=$1 version=$2 repair=$3
    shift 3
    printf '%s\n' '(' '  set -e' '  file=$(mktemp)' "  trap 'rm -f -- \"\$file\"' EXIT"
    printf '  curl -fsSL https://raw.githubusercontent.com/Liafanx/MTProxyL/%s/install.sh -o "$file"\n' "$branch"
    printf '  bash "$file" --branch %q' "$branch"
    [[ -z $version ]] || printf ' --version %q' "$version"
    [[ $repair != yes ]] || printf ' --forced'
    printf ' --'
    printf ' %q' "$@"
    printf '\n)\n'
}

_builder_expert() (
    local branch=main version="" repair=no line key value
    local -a input=()
    # shellcheck disable=SC2034
    local PANEL_SELFMASK_ENABLED=false MTDD_WEB_DIRECT=false
    if (( !$# )); then
        echo '  Экспертный режим. По одному параметру в строке, например --port 443.' >&2
        echo '  Значение после пробела вводите без кавычек. Пустая строка завершает ввод, ? показывает справку.' >&2
        while IFS= read -r -p '> ' line && [[ -n $line ]]; do
            if [[ $line == '?' ]]; then install_args_help >&2; continue; fi
            key=${line%% *}
            input+=("$key")
            if [[ $line == *' '* ]]; then
                value=${line#* }
                input+=("$value")
            fi
        done
        set -- "${input[@]}"
    fi
    while (( $# )); do
        case "$1" in
            --branch|-b) branch=${2:-}; shift ;;
            --branch=*) branch=${1#*=} ;;
            --version|-v) version=${2:-}; [[ -n $version ]] || { log_error "Нужна версия"; return 1; }; shift ;;
            --version=*) version=${1#*=}; [[ -n $version ]] || { log_error "Нужна версия"; return 1; } ;;
            --forced) repair=yes ;;
            --) shift; break ;;
            *) break ;;
        esac
        shift || { log_error "Нужно значение аргумента загрузчика"; return 1; }
    done
    [[ $branch =~ ^[a-zA-Z0-9][a-zA-Z0-9._/-]*$ && $branch != *..* && $branch != */ && $branch != *//* ]] || {
        log_error "Проверьте имя ветки"; return 1; }
    [[ -z $version || $version =~ ^v?[0-9]+(\.[0-9]+){1,3}$ ]] || { log_error "Проверьте версию MTProxyL"; return 1; }
    (( $# )) || { log_error "Укажите аргументы установки. Справка — mtproxyl builder --expert --help"; return 1; }
    local rc=0
    _install_args_parse "$@" || rc=$?
    [[ $rc != 2 ]] || return 0
    [[ $rc == 0 ]] || return 1
    if [[ $_IA_MODE == reanimator ]]; then
        [ -z "${_IA_IPV6:-}" ] || { log_error "--ipv6 доступен только в Manager"; return 1; }
        [[ -z $_IA_MTDD_WEB_DIRECT ]] || { log_error "--mtdd-web-direct доступен только в Manager"; return 1; }
        _install_args_validate_mtdd preview >&2 || return 1
    else
        _install_args_validate preview >&2 || return 1
    fi
    [[ $_IA_FORCE != true ]] || echo 'Внимание! Разрешена переустановка поверх действующей конфигурации.' >&2
    [[ $repair != yes ]] || echo 'Включено восстановление кода загрузчиком.' >&2
    echo 'Проверьте файлы, адреса и ресурсы на целевом сервере. Команда содержит все введённые значения.' >&2
    _builder_script "$branch" "$version" "$repair" "$@"
)

_builder_menu() {
    local mode engine proxy port sni cert=off web front answer host
    local -a opts=()
    echo "  Конструктор новой установки. Текущий сервер не изменится." >&2
    mode=$(read_choice "режим manager / reanimator / expert / template / search" manager)
    if [[ $mode == search ]]; then
        parameter_search "$(read_choice "слово или ключ")"
        return
    fi
    if [[ $mode == template ]]; then
        handle_builder_command --templates >&2
        _builder_template "$(read_choice "имя шаблона" telemt)"
        return
    fi
    if [[ $mode == expert ]]; then _builder_expert; return; fi
    if [[ $mode == reanimator ]]; then
        engine=mtdd
        proxy=mtproto
    else
        engine=$(read_choice "движок binary (Telemt) / docker / mtdd" binary)
        proxy=$(read_choice "прокси mtproto / web / combined" mtproto)
    fi
    host=$(read_choice "адрес в ссылках (Enter — автоматически)")
    [[ -z $host ]] || opts+=(--host "$host")
    if [[ $mode == manager ]]; then
        answer=$(read_choice "поддержка IPv6 auto / yes / no" auto)
        [[ $answer == auto ]] || opts+=(--ipv6 "$answer")
    fi
    if [[ $proxy != web ]]; then
        port=$(read_choice "порт MTProto" 443)
        opts+=(--port "$port")
        sni=$(read_choice "домен FakeTLS (Enter — по умолчанию)")
        [[ -z $sni ]] || opts+=(--sni "$sni")
        cert=$(read_choice "сертификат Selfmask для SNI — off / letsencrypt / selfsigned" off)
        if [[ $cert != off ]]; then
            opts+=(--selfmask-cert "$cert")
            if [[ $proxy == mtproto ]]; then
                opts+=(--selfmask-template "$(read_choice "шаблон stub / filemanager / catrunner / mekorunner / mekodoom" stub)")
            fi
        fi
    fi
    if [[ $proxy != mtproto ]]; then
        web=$(read_choice "домен WEB (порт 443)")
        opts+=(--web-domain "$web" --web-decoy "$(read_choice "заглушку empty / site / mekodoom" empty)")
    fi
    if [[ $cert != off || $proxy != mtproto ]]; then
        front=$(read_choice "сервер nginx / caddy / haproxy" nginx)
        opts+=(--front "$front")
    fi
    if [[ $engine == mtdd ]]; then
        opts+=(--mtdd-channel "$(read_choice "канал mtdd main / dev" main)")
        opts+=(--mtdd-net-opt "$(read_choice "оптимизация сети mtdd yes / no" no)")
        if [[ $proxy != mtproto && ${port:-443} == 443 ]]; then
            answer=$(read_choice "прямой WEB/TLS mtdd yes / no" no)
            opts+=(--mtdd-web-direct "$answer")
        fi
        if [[ $mode == manager && $cert != off && ( $proxy == mtproto || ${answer:-} == yes ) ]]; then
            opts+=(--mtdd-own-tls "$(read_choice "свой TLS mtdd yes / no" no)")
        fi
    fi
    opts+=(--fix "$(read_choice "профиль v3.1 / v6 / v5 / v4 / v3 / v2 / v1 / dec2026 / meko / classic / off" v3.1)")
    opts+=(--branch "$(read_choice "ветку MTProxyL main / dev" main)")
    _builder_render text --mode "$mode" --engine "$engine" --proxy-mode "$proxy" "${opts[@]}"
}

handle_builder_command() {
    case "${1:-}" in
        -h|--help)
            cat <<'HELP'
mtproxyl builder — мастер новой установки без запуска
mtproxyl builder --templates — список шаблонов
mtproxyl builder --template telemt --port 5443 — шаблон с заменой параметров
mtproxyl builder --expert [--branch main|dev] [--version X.Y.Z] [--forced] -- <аргументы установки>
mtproxyl builder --expert --help — все параметры. Без аргументов — построчный ввод.
--forced восстанавливает код, --force после разделителя разрешает переустановку.
mtproxyl builder --engine mtdd --sni example.org --selfmask-cert selfsigned --mtdd-own-tls yes
  --branch main|dev   --mode manager|reanimator   --engine binary|docker|mtdd
  --proxy-mode mtproto|web|combined   --port 443   --host IPv4|домен
  --sni домен   --selfmask-cert letsencrypt|selfsigned   --selfmask-template stub|filemanager|catrunner|mekorunner|mekodoom
  --web-domain домен   --web-decoy empty|site|mekodoom   --front nginx|caddy|haproxy
  --mtdd-channel main|dev   --mtdd-net-opt yes|no   --mtdd-web-direct yes|no   --mtdd-own-tls yes|no
  --fix v3.1|v6|v5|v4|v3|v2|v1|dec2026|meko|classic|off
Реаниматор ставит только mtdd с MTProto. Для Selfmask используется имя из --sni.
HELP
            ;;
        --templates) _builder_templates | jq -r '.[] | .id + "\t" + .name' ;;
        --template) shift; _builder_template "$@" ;;
        --expert) shift; _builder_expert "$@" ;;
        --json)
            local data
            local -a opts=()
            [[ $# == 1 ]] || return 1
            data=$(jq -sr '
              if length == 1 and (.[0] | type == "object" and
                all(to_entries[]; (.key | test("\\A[a-z][a-z0-9-]{0,40}\\z")) and
                  (.value | type == "string" and test("\\A[a-zA-Z0-9][a-zA-Z0-9.-]{0,252}\\z"))))
              then .[0] | to_entries[] | ("--"+.key), .value
              else error("Проверьте параметры установки") end' 2>/dev/null) || {
                log_error "Неверные поля конструктора"; return 1; }
            [[ -z $data ]] || mapfile -t opts <<< "$data"
            _builder_render json "${opts[@]}" || return 2
            ;;
        '') _builder_menu ;;
        *) _builder_render text "$@" ;;
    esac
}

# Общие заготовки для CLI и панели. В них нет данных текущей установки.
_builder_templates() {
    cat <<'JSON'
[
  {"id":"telemt","name":"Telemt · MTProto","fields":{"--mode":"manager","--engine":"binary","--proxy-mode":"mtproto","--port":"443","--zapret2":"v3.1","--syn-limiter":"off"}},
  {"id":"mtdd-selfmask","name":"mtdd · Selfmask и свой TLS","fields":{"--mode":"manager","--engine":"mtdd","--proxy-mode":"mtproto","--port":"443","--sni":"proxy.example.org","--mask":"on","--selfmask":"proxy.example.org","--selfmask-cert":"selfsigned","--mtdd-own-tls":"yes","--front":"nginx"}},
  {"id":"mtdd-external","name":"mtdd · Внешний сертификат","fields":{"--mode":"manager","--engine":"mtdd","--proxy-mode":"mtproto","--port":"443","--sni":"proxy.example.org","--mask":"on","--selfmask":"proxy.example.org","--selfmask-cert":"external","--selfmask-cert-dir":"/srv/certs/proxy.example.org","--front":"nginx","--mtdd-own-tls":"yes","--nginx-worker-connections":"16384","--nginx-worker-rlimit-nofile":"65535"}},
  {"id":"web","name":"mtdd · Только WEB","fields":{"--mode":"manager","--engine":"mtdd","--proxy-mode":"web","--web-domain":"web.example.org","--web-layout":"shared","--mtdd-web-direct":"yes","--front":"nginx"}},
  {"id":"combined","name":"Telemt · MTProto и WEB на разных портах","fields":{"--mode":"manager","--engine":"binary","--proxy-mode":"combined","--port":"5443","--sni":"proxy.example.org","--web-domain":"web.example.org","--web-layout":"split","--front":"nginx"}},
  {"id":"reanimator","name":"Реаниматор · mtdd","fields":{"--mode":"reanimator","--target":"mtdd","--mtdd-channel":"main","--port":"443"}}
]
JSON
}

_builder_template() {
    local id=${1:-} data i arg key
    local -a args defaults=() loader=() install=()
    data=$(_builder_templates | jq -er --arg id "$id" '.[] | select(.id==$id) | .fields | to_entries[] | .key,.value') || {
        log_error 'Выберите шаблон из mtproxyl builder --templates'; return 1; }
    mapfile -t args <<< "$data"
    shift
    echo 'Перед установкой замените демонстрационные домены example.org и пути на свои.' >&2
    while (( $# )); do
        case "$1" in
            --branch|-b|--version|-v)
                (( $# >= 2 )) || { log_error "Нужно значение для $1"; return 1; }
                loader+=("$1" "$2"); shift ;;
            --branch=*|--version=*|--forced) loader+=("$1") ;;
            *) install+=("$1") ;;
        esac
        shift
    done
    for ((i=0; i<${#args[@]}; i+=2)); do
        for arg in "${install[@]}"; do
            key=${arg%%=*}
            [[ $key != --domain ]] || key=--sni
            if [[ $key == "${args[i]}" ]]; then continue 2; fi
        done
        defaults+=("${args[i]}" "${args[i+1]}")
    done
    _builder_expert "${loader[@]}" -- "${defaults[@]}" "${install[@]}"
}

# Статические описания. Ни значения настроек, ни база пользователей не нужны.
_parameter_rows() {
    local group row section key desc rest
    for group in settings selfmask web nft telemt mtdd; do
        case $group in
            settings) set -- "${_SETTINGS_SETTABLE[@]}" ;;
            selfmask) set -- "${_SELFMASK_SETTABLE[@]}" ;;
            web) set -- "${_WEB_SETTABLE[@]}" ;;
            nft) set -- "${_NFT_SETTABLE[@]}" ;;
            telemt) set -- "${_EXPERT_CATALOG[@]}" ;;
            mtdd) set -- "${_MTDD_CATALOG[@]}" ;;
        esac
        for row; do
            section=''
            if [[ $group == telemt || $group == mtdd ]]; then
                IFS='|' read -r section key _ _ _ _ _ desc <<< "$row"
            else
                key=${row%%|*}
                rest=${row#*|}
                desc=${rest#*|}
            fi
            printf '%s\t%s\t%s\t%s\n' "$group" "$section" "$key" "$desc"
        done
    done
}

parameter_search() {
    local text group row hit word found=0
    local -a words
    if [[ -z ${1:-} || $1 == --help || $1 == -h ]]; then
        echo 'mtproxyl search <слово или ключ> — поиск по настройкам обоих движков и аргументам установки'
        return 0
    fi
    read -ra words <<< "$*"
    while IFS= read -r row; do
        group=${row%%$'\t'*}
        row=${row#*$'\t'}
        text=${row,,}
        text="${group,,} ${text//[-_.]/ }"
        hit=yes
        for word in "${words[@]}"; do
            word=${word,,}
            [[ $text == *"${word//[-_.]/ }"* ]] || { hit=no; break; }
        done
        [[ $hit == yes ]] || continue
        printf '[%s] %s\n' "$group" "${row//$'\t'/ }"
        found=1
    done < <(_parameter_rows
        printf 'install\t--branch Ветка MTProxyL\ninstall\t--version Версия MTProxyL\ninstall\t--forced Восстановить код загрузчиком\n'
        install_args_help | awk '/^    --/{print "install\t" substr($0,5)}'
        printf 'users\tdata_quota_bytes\tКвота трафика пользователя\nusers\texpiration_rfc3339\tСрок действия пользователя\n'
        printf 'users\tmax_unique_ips\tЛимит IP пользователя\nusers\tmax_tcp_conns\tЛимит TCP пользователя\n')
    [[ $found == 1 ]] || echo 'Параметры не найдены'
}
