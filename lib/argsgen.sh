#!/bin/bash
# MTProxyL — сборка команды установки аргументами из текущей конфигурации.
# Переезд по SSH умеет не всё: на новый сервер бывает не достучаться отсюда,
# а параметры повторить в точности всё равно надо. Здесь та же выжимка, но
# в виде строки, которую можно скопировать и выполнить на другой машине.

# Что включено в команду. Заполняется _argsgen_defaults из текущих настроек.
declare -A _AG_ON=()
declare -A _AG_VAL=()

# Пункты в порядке показа: ключ|подпись|можно ли править значение.
_AG_ITEMS=(
    "engine|Движок|yes"
    "proxy_mode|Транспорт|no"
    "port|Порт прокси|yes"
    "ports|Порты метрик и API|no"
    "host|Домен в ссылках|yes"
    "sni|FakeTLS SNI|yes"
    "secrets|Пользователи и лимиты|no"
    "adtag|Рекламная метка|no"
    "mask|Маскировка и SNI-политика|no"
    "fixes|Zapret2 или SYN-лимитер|no"
    "meko|Базовая сетевая оптимизация|no"
    "selfmask|Selfmask|yes"
    "web|WEB Proxy|yes"
    "shaping|Шейпинг по IPv4|no"
    "mtdd_tune|Параметры и медиа-лимиты mtdd|no"
    "mtdd_net|Сетевая оптимизация mtdd|no"
    "geoip|База GeoIP|no"
    "api|API управления (новый ключ)|no"
    "block|Список блокировок|no"
    "dcrestart|Перезапуск при падении DC|no"
    "force|Ставить поверх существующей|no"
)

# Цель mtdd в реаниматоре: команда ставит тот же mtdd с теми же
# пользователями, а не менеджер с telemt.
_argsgen_is_mtdd() { [ "${MTPROXYL_MODE:-manager}" = "reanimator" ] && _target_is_mtdd; }
# Пользователи mtdd строками secrets.conf; заполняется в _argsgen_defaults.
_AG_MTDD_USERS=()
_AG_MTDD_OPTIONS=()

_argsgen_defaults_mtdd() {
    local _ch _guess="" _host _mask _name _en _sec _mc _mi _q _ex _note _ru _rd _rest _now
    _ch=$(cat "$MTDD_CHANNEL_FILE" 2>/dev/null)
    # Канал неизвестен (mtdd ставили без MTProxyL) — main: с 1.0.0 это
    # нумерованный релиз с полным API (лимиты, сроки, выключенные переносятся).
    case "$_ch" in
        main|dev) ;;
        *) _mtdd_valid_version "$_ch" || { _ch="main"; _guess=" (версия неизвестна, взяли main)"; } ;;
    esac
    _AG_ON[engine]="yes"; _AG_VAL[engine]="mtdd:${_ch}"; _AG_VAL[engine_note]="$_guess"
    _AG_ON[proxy_mode]="no"; _AG_VAL[proxy_mode]="режим цели сохраняется её настройками WEB"
    _AG_ON[port]="yes";     _AG_VAL[port]="$(mtdd_cfg_get proxy_port 2>/dev/null || echo "${PROXY_PORT:-443}")"
    _AG_ON[ports]="no";     _AG_VAL[ports]="у mtdd свои, не переносятся"
    _AG_ON[sni]="yes";      _AG_VAL[sni]="$(mtdd_cfg_get tls_domain 2>/dev/null)"
    _host=$(mtdd_cfg_get public_host 2>/dev/null)
    if [ -n "$_host" ] && ! validate_ip_literal "$_host"; then
        _AG_ON[host]="yes"; _AG_VAL[host]="$_host"
    else
        _AG_ON[host]="no";  _AG_VAL[host]=""
    fi
    _AG_MTDD_USERS=(); _now=$(date +%s)
    local _rows _err
    # Без пользователей команда переноса бесполезна, а с частью — опасна:
    # недостающие клиенты потеряют ссылки. Поэтому сбой — громко.
    if ! _rows=$(_mtdd_py users-tsv 2>&1); then
        _err="$_rows"; _rows=""
        log_error "Пользователи mtdd не прочитаны: ${_err}"
    fi
    while IFS='|' read -r _name _en _sec _mc _mi _q _ex _note _ru _rd _rest; do
        [ -n "$_name" ] && [ -n "$_sec" ] || continue
        local _rt="" _uat=""
        { [ "${_ru:-0}" != 0 ] || [ "${_rd:-0}" != 0 ]; } && _rt="${_ru:-0}:${_rd:-0}"
        # Поле 19 users-tsv — свой рекламный тег пользователя (mtdd 1.0.0+).
        _uat=$(cut -d'|' -f9 <<< "$_rest")
        [[ "$_uat" =~ ^[0-9a-fA-F]{32}$ ]] || _uat=""
        _AG_MTDD_USERS+=("${_name}|${_sec}|${_now}|${_en}|${_mc:-0}|${_mi:-0}|${_q:-0}|${_ex:-0}|${_note}|${_uat}|${_rt}")
    done <<< "$_rows"
    _AG_ON[secrets]="yes"; _AG_VAL[secrets]="${#_AG_MTDD_USERS[@]}"
    [ -n "${_err:-}" ] && _AG_VAL[secrets]="ОШИБКА чтения — команда неполная"
    local _tag; _tag=$(mtdd_cfg_get ad_tag 2>/dev/null)
    # Тег сервера переносится как есть: задан — тот же, нет — без тега.
    _AG_ON[adtag]="yes"; _AG_VAL[adtag]="${_tag:-нет}"
    _mask=$(mtdd_cfg_get masking 2>/dev/null)
    _AG_ON[mask]="yes"; _AG_VAL[mask]="$([ "$_mask" = "false" ] && echo "выкл" || echo "вкл")"
    _AG_ON[web]="no"; _AG_VAL[web]="WEB цели настроен отдельно"
    if web_target_managed; then _AG_ON[web]="yes"; _AG_VAL[web]="WEB mtdd"; fi
    _AG_ON[dcrestart]="no"; _AG_VAL[dcrestart]="у mtdd нет"
}

_argsgen_defaults() {
    load_nft_settings 2>/dev/null || true
    load_selfmask_settings 2>/dev/null || true

    _AG_ON=(); _AG_VAL=()

    _AG_ON[engine]="yes"
    if _argsgen_is_mtdd; then
        :
    elif mtdd_mgr_active; then
        # Движок Manager — mtdd: на новом сервере тот же канал сборки.
        local _mch; _mch=$(cat "$MTDD_CHANNEL_FILE" 2>/dev/null)
        case "$_mch" in main|dev) ;; *) _mtdd_valid_version "$_mch" || _mch=main ;; esac
        _AG_VAL[engine]="mtdd:${_mch}"
    elif [ "$(engine_backend)" = "binary" ] && binengine_is_custom; then
        _AG_VAL[engine]="custom"
    elif [ "$(engine_backend)" = "binary" ]; then
        local _ev; _ev=$(binengine_version)
        [ -n "$_ev" ] && [ "$_ev" != "unknown" ] && _AG_VAL[engine]="binary:${_ev}" || _AG_VAL[engine]="binary"
    else
        _AG_VAL[engine]="docker"
    fi
    _AG_ON[proxy_mode]="yes"; _AG_VAL[proxy_mode]="${PROXY_MODE:-mtproto}"
    _AG_ON[port]="yes";   _AG_VAL[port]="${PROXY_PORT:-443}"
    _AG_ON[ports]="no";   _AG_VAL[ports]="${PROXY_METRICS_PORT:-9090}/${PROXY_API_PORT:-9091}"
    _AG_ON[sni]="yes";    _AG_VAL[sni]="${PROXY_DOMAIN:-autoscout24.ru}"

    # Литеральный IP в ссылках привязан к этой машине: на новой он вёл бы в
    # никуда, поэтому предлагаем его только как домен.
    if [ -n "${CUSTOM_IP:-}" ] && ! validate_ip_literal "${CUSTOM_IP}"; then
        _AG_ON[host]="yes"; _AG_VAL[host]="${CUSTOM_IP}"
    else
        _AG_ON[host]="no";  _AG_VAL[host]=""
    fi

    _AG_ON[secrets]="yes"; _AG_VAL[secrets]="${#SECRETS_LABELS[@]}"
    if [ -n "${AD_TAG:-}" ]; then _AG_ON[adtag]="yes"; else _AG_ON[adtag]="no"; fi
    _AG_VAL[adtag]="${AD_TAG:-нет}"

    _AG_ON[mask]="yes"
    _AG_VAL[mask]="$([ "${MASKING_ENABLED:-true}" = "false" ] && echo "выкл" || echo "вкл"), ${UNKNOWN_SNI_ACTION:-reject_handshake}"

    _AG_ON[fixes]="yes"
    if zapret2_in_effect; then
        _AG_VAL[fixes]="zapret2"
    elif [ "${NFT_ENABLED:-false}" = "true" ]; then
        _AG_VAL[fixes]="SYN-лимитер ${NFT_MODE:-classic}"
    else
        _AG_VAL[fixes]="ничего"
    fi

    _AG_ON[meko]="yes"
    _AG_VAL[meko]="$([ "${MEKO_OPT_APPLIED:-false}" = "true" ] && echo "вкл" || echo "выкл")"

    if [ "${SELFMASK_ENABLED:-false}" = "true" ] && [ -n "${SELFMASK_DOMAIN:-}" ]; then
        _AG_ON[selfmask]="yes"
        _AG_VAL[selfmask]="${SELFMASK_DOMAIN} (${SELFMASK_CERT_MODE:-letsencrypt})"
    else
        _AG_ON[selfmask]="no"; _AG_VAL[selfmask]="выключен"
    fi

    if web_is_enabled 2>/dev/null; then
        _AG_ON[web]="yes"
        _AG_VAL[web]="$(web_domain 2>/dev/null) (${WEB_FRONTEND:-nginx}, ${WEB_LAYOUT:-shared}, ${WEB_CARRIER:-websocket}, ${WEB_DECOY_MODE:-empty})"
    else
        _AG_ON[web]="no"; _AG_VAL[web]="выключен"
    fi

    local _shaping_cfg
    _shaping_cfg=$(shaping_config 2>/dev/null) || _shaping_cfg='{}'
    if [ "$(printf '%s\n' "$_shaping_cfg" | jq -r '.enabled // false')" = true ]; then
        _AG_ON[shaping]="yes"
        _AG_VAL[shaping]=$(printf '%s\n' "$_shaping_cfg" | jq -r '
            if .mode == "manual" then "вручную, \(.manual_ip_mbps) Мбит/с на IP"
            else "\(.mode), \(.channel_mbps) Мбит/с, резерв \(.reserve_percent)%" end')
    else
        _AG_ON[shaping]="no"; _AG_VAL[shaping]="выключен"
    fi

    _AG_ON[api]="$(api_is_enabled 2>/dev/null && echo yes || echo no)"
    _AG_VAL[api]="$(api_is_enabled 2>/dev/null && echo "${API_LISTEN:-127.0.0.1:9190}" || echo "выключен")"
    _AG_ON[geoip]="$(geoip_installed 2>/dev/null && echo yes || echo no)"
    _AG_VAL[geoip]="$(geoip_installed 2>/dev/null && echo "установлена" || echo "нет")"

    local _bn; _bn=$(ipblock_count 2>/dev/null || echo 0)
    if [ "${IPBLOCK_ENABLED:-false}" = "true" ] && [ "$_bn" -gt 0 ]; then
        _AG_ON[block]="yes"; _AG_VAL[block]="${_bn} записей, ${IPBLOCK_ACTION}"
    else
        _AG_ON[block]="no"; _AG_VAL[block]="$([ "$_bn" -gt 0 ] && echo "${_bn} записей, выключен" || echo "пусто")"
    fi

    if [ "${DC_RESTART_ENABLED:-false}" = "true" ]; then
        _AG_ON[dcrestart]="yes"; _AG_VAL[dcrestart]="ниже ${DC_RESTART_THRESHOLD:-50}%, охлаждение ${DC_RESTART_COOLDOWN:-5} мин"
    else
        _AG_ON[dcrestart]="no"; _AG_VAL[dcrestart]="выключен"
    fi

    _AG_ON[force]="no"; _AG_VAL[force]="--force"
    # Поверх общего: то, что у mtdd иначе или чего у него нет.
    _argsgen_is_mtdd && _argsgen_defaults_mtdd
    _AG_ON[mtdd_tune]=no; _AG_VAL[mtdd_tune]='только mtdd'; _AG_MTDD_OPTIONS=()
    _AG_ON[mtdd_net]=no; _AG_VAL[mtdd_net]='только mtdd'
    if mtdd_mgr_active || _argsgen_is_mtdd; then
        _mtdd_install_export_args || return 1
        _AG_MTDD_OPTIONS=("${_MTDD_INSTALL_ARGS[@]}")
        _AG_ON[mtdd_tune]=yes; _AG_VAL[mtdd_tune]='медиа и каталог expert'
        if mtdd_net_is_enabled; then
            _AG_ON[mtdd_net]=yes; _AG_VAL[mtdd_net]='включена'
        else
            _AG_VAL[mtdd_net]='выключена'
        fi
    fi
    return 0
}

# Аргументы одной строкой на stdout.
# Пользователь без лимитов и прочего — хватает короткого --secret.
_ag_user_plain() {
    local _i="$1"
    [ "${SECRETS_ENABLED[$_i]:-true}" = true ] && [ "${SECRETS_MAX_CONNS[$_i]:-0}" = 0 ] \
        && [ "${SECRETS_MAX_IPS[$_i]:-0}" = 0 ] && [ "${SECRETS_QUOTA[$_i]:-0}" = 0 ] \
        && [ "${SECRETS_EXPIRES[$_i]:-0}" = 0 ] && [ -z "${SECRETS_NOTES[$_i]:-}" ] \
        && [ -z "${SECRETS_ADTAG[$_i]:-}" ] && [ -z "${SECRETS_RATE[$_i]:-}" ]
}

_argsgen_build() {
    local -a _a=(--mode manager)
    local _mtdd=false _mgrmtdd=false
    mtdd_mgr_active && _mgrmtdd=true
    if _argsgen_is_mtdd; then
        _mtdd=true
        _a=(--mode reanimator --target mtdd --mtdd-channel "${_AG_VAL[engine]#mtdd:}")
    fi
    [ "${_AG_ON[force]}" = "yes" ] && _a+=(--force)
    if [ "${_AG_ON[mtdd_tune]:-no}" = yes ] \
       && { [ "$_mtdd" = true ] || { [ "${_AG_ON[engine]}" = yes ] && [[ "${_AG_VAL[engine]}" == mtdd:* ]]; }; }; then
        _a+=("${_AG_MTDD_OPTIONS[@]}")
    fi
    if [ "${_AG_ON[mtdd_net]:-no}" = yes ] \
       && { [ "$_mtdd" = true ] || { [ "${_AG_ON[engine]}" = yes ] && [[ "${_AG_VAL[engine]}" == mtdd:* ]]; }; }; then
        _a+=(--mtdd-net-opt yes)
    fi
    if [ "$_mtdd" = true ]; then
        :
    elif [ "${_AG_ON[engine]}" = "yes" ]; then
        case "${_AG_VAL[engine]}" in
            mtdd:*)
                _a+=(--engine mtdd --mtdd-channel "${_AG_VAL[engine]#mtdd:}")
                _a+=(--service-name "$([ -n "${MTDD_SERVICE_NAME:-}" ] && echo random || echo standard)") ;;
            custom)
                _a+=(--engine binary --engine-url "$(binengine_source)")
                [ -n "${ENGINE_CUSTOM_SHA256:-}" ] && _a+=(--engine-sha256 "$ENGINE_CUSTOM_SHA256") ;;
            binary:*) _a+=(--engine binary --engine-version "${_AG_VAL[engine]#binary:}") ;;
            binary)   _a+=(--engine binary) ;;
            *)        _a+=(--engine docker) ;;
        esac
        [ "$_mgrmtdd" = false ] && [ "${_AG_VAL[engine]}" != "docker" ] && [ -n "${ENGINE_SERVICE_NAMING:-}" ] \
            && _a+=(--service-name "$ENGINE_SERVICE_NAMING")
    fi
    [ "$_mtdd" = false ] && [ "${_AG_ON[proxy_mode]}" = "yes" ] && _a+=(--proxy-mode "${_AG_VAL[proxy_mode]}")
    if [ "$_mtdd" = false ]; then
        case "${PROXY_IPV6:-auto}" in true) _a+=(--ipv6 yes) ;; false) _a+=(--ipv6 no) ;; esac
    fi
    [ "${_AG_ON[port]}" = "yes" ] && _a+=(--port "${_AG_VAL[port]}")
    if [ "$_mtdd" = false ] && [ "${_AG_ON[ports]}" = "yes" ]; then
        _a+=(--metrics-port "${PROXY_METRICS_PORT:-9090}" --api-port "${PROXY_API_PORT:-9091}")
    fi
    [ "${_AG_ON[host]}" = "yes" ] && [ -n "${_AG_VAL[host]}" ] && _a+=(--host "${_AG_VAL[host]}")
    [ "${_AG_ON[sni]}" = "yes" ] && _a+=(--sni "${_AG_VAL[sni]}")

    if [ "$_mtdd" = true ] && [ "${_AG_ON[secrets]}" = "yes" ]; then
        local _u
        for _u in "${_AG_MTDD_USERS[@]}"; do _a+=(--user "$_u"); done
    elif [ "${_AG_ON[secrets]}" = "yes" ]; then
        local _i
        for _i in "${!SECRETS_LABELS[@]}"; do
            if _ag_user_plain "$_i"; then
                _a+=(--secret "${SECRETS_LABELS[$_i]}:${SECRETS_KEYS[$_i]}")
            else
                # Лимиты, квота, срок, заметка, метка, скорость, выключен —
                # строкой базы, как в secrets.conf.
                _a+=(--user "${SECRETS_LABELS[$_i]}|${SECRETS_KEYS[$_i]}|${SECRETS_CREATED[$_i]:-${EPOCHSECONDS:-$(date +%s)}}|${SECRETS_ENABLED[$_i]:-true}|${SECRETS_MAX_CONNS[$_i]:-0}|${SECRETS_MAX_IPS[$_i]:-0}|${SECRETS_QUOTA[$_i]:-0}|${SECRETS_EXPIRES[$_i]:-0}|${SECRETS_NOTES[$_i]:-}|${SECRETS_ADTAG[$_i]:-}|${SECRETS_RATE[$_i]:-}")
            fi
        done
    fi
    if [ "$_mtdd" = true ] || [ "$_mgrmtdd" = true ]; then
        # Тег сервера mtdd — как на этом сервере (задан или нет).
        [[ "${_AG_VAL[adtag]}" =~ ^[0-9a-fA-F]{32}$ ]] && _a+=(--ad-tag "${_AG_VAL[adtag]}")
    else
        [ "${_AG_ON[adtag]}" = "yes" ] && [ -n "${AD_TAG:-}" ] && _a+=(--ad-tag "$AD_TAG")
    fi

    if [ "$_mtdd" = true ]; then
        [ "${_AG_ON[mask]}" = "yes" ] && { [ "${_AG_VAL[mask]}" = "выкл" ] && _a+=(--mask off) || _a+=(--mask on); }
    elif [ "${_AG_ON[mask]}" = "yes" ]; then
        [ "${MASKING_ENABLED:-true}" = "false" ] && _a+=(--mask off) || _a+=(--mask on)
        [ "$_mgrmtdd" = true ] || _a+=(--sni-policy "${UNKNOWN_SNI_ACTION:-reject_handshake}")
    fi

    if [ "${_AG_ON[fixes]}" = "yes" ]; then
        if zapret2_in_effect; then
            _a+=(--zapret2 "${ZAPRET2_PROFILE:-v3.1}")
            case "${ZAPRET2_PROFILE:-v3.1}" in
                v6) ;;
                v3.1)
                    [ "${ZAPRET2_V31_HOLD}" != "${ZAPRET2_DEFAULT_V31_HOLD}" ] && _a+=(--zapret2-win "$ZAPRET2_V31_HOLD")
                    [ "${ZAPRET2_V31_TOTAL}" != "${ZAPRET2_DEFAULT_V31_TOTAL}" ] && _a+=(--zapret2-paws "$ZAPRET2_V31_TOTAL")
                    [ "${ZAPRET2_V31_CHOP}" != "${ZAPRET2_DEFAULT_V31_CHOP}" ] && _a+=(--zapret2-split "$ZAPRET2_V31_CHOP")
                    [ "${ZAPRET2_V31_SH_LIMIT}" != "${ZAPRET2_DEFAULT_V31_SH_LIMIT}" ] && _a+=(--zapret2-release "$ZAPRET2_V31_SH_LIMIT")
                    [ "${ZAPRET2_V31_NOTS}" != "${ZAPRET2_DEFAULT_V31_NOTS}" ] && _a+=(--zapret2-nots "$ZAPRET2_V31_NOTS")
                    [ "${ZAPRET2_V31_FB}" != "${ZAPRET2_DEFAULT_V31_FB}" ] && _a+=(--zapret2-fb "$([ "$ZAPRET2_V31_FB" = 1 ] && echo on || echo off)")
                    [ "${ZAPRET2_V31_IOS}" != "normal" ] && _a+=(--zapret2-ios "$ZAPRET2_V31_IOS")
                    if [ "${ZAPRET2_V31_IN_BYTES}" != "${ZAPRET2_DEFAULT_V31_IN_BYTES}" ] || [ "${ZAPRET2_V31_OUT_BYTES}" != "${ZAPRET2_DEFAULT_V31_OUT_BYTES}" ]; then
                        _a+=(--zapret2-queue-bytes "${ZAPRET2_V31_IN_BYTES},${ZAPRET2_V31_OUT_BYTES}")
                    fi
                    ;;
                v1)
                    [ "${ZAPRET2_WIN_SYNACK}" != "${ZAPRET2_DEFAULT_WIN_SYNACK}" ] && _a+=(--zapret2-win "$ZAPRET2_WIN_SYNACK")
                    [ "${ZAPRET2_WIN_ACK}" != "${ZAPRET2_DEFAULT_WIN_ACK}" ] && _a+=(--zapret2-ack-win "$ZAPRET2_WIN_ACK")
                    [ "${ZAPRET2_SPLIT_LEN}" != "${ZAPRET2_DEFAULT_SPLIT_LEN}" ] && _a+=(--zapret2-split "$ZAPRET2_SPLIT_LEN")
                    ;;
                v2)
                    [ "${ZAPRET2_V2_WIN}" != "${ZAPRET2_DEFAULT_V2_WIN}" ] && _a+=(--zapret2-win "$ZAPRET2_V2_WIN")
                    [ "${ZAPRET2_V2_LEN}" != "${ZAPRET2_DEFAULT_V2_LEN}" ] && _a+=(--zapret2-split "$ZAPRET2_V2_LEN")
                    [ "${ZAPRET2_V2_RELEASE}" != "${ZAPRET2_DEFAULT_V2_RELEASE}" ] && _a+=(--zapret2-release "$ZAPRET2_V2_RELEASE")
                    ;;
                v3)
                    [ "${ZAPRET2_V3_HOLD}" != "${ZAPRET2_DEFAULT_V3_HOLD}" ] && _a+=(--zapret2-win "$ZAPRET2_V3_HOLD")
                    [ "${ZAPRET2_V3_TOTAL}" != "${ZAPRET2_DEFAULT_V3_TOTAL}" ] && _a+=(--zapret2-paws "$ZAPRET2_V3_TOTAL")
                    [ "${ZAPRET2_V3_CHOP}" != "${ZAPRET2_DEFAULT_V3_CHOP}" ] && _a+=(--zapret2-split "$ZAPRET2_V3_CHOP")
                    ;;
                v4)
                    [ "${ZAPRET2_V4_WIN}" != "${ZAPRET2_DEFAULT_V4_WIN}" ] && _a+=(--zapret2-win "$ZAPRET2_V4_WIN")
                    [ "${ZAPRET2_V4_ACK_WIN}" != "${ZAPRET2_DEFAULT_V4_ACK_WIN}" ] && _a+=(--zapret2-ack-win "$ZAPRET2_V4_ACK_WIN")
                    [ "${ZAPRET2_V4_SPLIT}" != "${ZAPRET2_DEFAULT_V4_SPLIT}" ] && _a+=(--zapret2-split "$ZAPRET2_V4_SPLIT")
                    [ "${ZAPRET2_V4_RELEASE}" != "${ZAPRET2_DEFAULT_V4_RELEASE}" ] && _a+=(--zapret2-release "$ZAPRET2_V4_RELEASE")
                    if [ "${ZAPRET2_V4_TOTAL_MIN}" != "${ZAPRET2_DEFAULT_V4_TOTAL_MIN}" ] || [ "${ZAPRET2_V4_TOTAL_MAX}" != "${ZAPRET2_DEFAULT_V4_TOTAL_MAX}" ]; then
                        _a+=(--zapret2-paws "${ZAPRET2_V4_TOTAL_MIN}-${ZAPRET2_V4_TOTAL_MAX}")
                    fi
                    ;;
                v5)
                    [ "${ZAPRET2_V5_SH_CHOP}" != "${ZAPRET2_DEFAULT_V5_SH_CHOP}" ] && _a+=(--zapret2-split "$ZAPRET2_V5_SH_CHOP")
                    [ "${ZAPRET2_V5_SH_LIMIT}" != "${ZAPRET2_DEFAULT_V5_SH_LIMIT}" ] && _a+=(--zapret2-release "$ZAPRET2_V5_SH_LIMIT")
                    [ "${ZAPRET2_V5_IOS}" != "split" ] && _a+=(--zapret2-ios "$ZAPRET2_V5_IOS")
                    if [ "${ZAPRET2_V5_IN_BYTES}" != "${ZAPRET2_DEFAULT_V5_IN_BYTES}" ] || [ "${ZAPRET2_V5_OUT_BYTES}" != "${ZAPRET2_DEFAULT_V5_OUT_BYTES}" ]; then
                        _a+=(--zapret2-queue-bytes "${ZAPRET2_V5_IN_BYTES},${ZAPRET2_V5_OUT_BYTES}")
                    fi
                    ;;
            esac
        else
            _a+=(--zapret2 no)
            if [ "${NFT_ENABLED:-false}" != "true" ]; then
                _a+=(--syn-limiter off)
            else
                case "${NFT_MODE:-}" in
                    smart_dec2026) _a+=(--syn-limiter dec2026) ;;
                    smart)   _a+=(--syn-limiter meko) ;;
                    classic) _a+=(--syn-limiter classic) ;;
                    *)       _a+=(--syn-limiter off) ;;
                esac
                local _act="${NFT_OTHER_ACTION:-}"
                [ "${NFT_MODE:-}" = "smart_dec2026" ] && _act="${NFT_DEC2026_ACTION:-}"
                case "$_act" in
                    reject) _a+=(--limiter-action reject) ;;
                    drop)   _a+=(--limiter-action drop) ;;
                    icmp-host-unreachable) _a+=(--limiter-action icmp) ;;
                esac
            fi
        fi
    fi

    if [ "${_AG_ON[meko]}" = "yes" ]; then
        [ "${MEKO_OPT_APPLIED:-false}" = "true" ] && _a+=(--meko yes) || _a+=(--meko no)
    fi

    if [ "${_AG_ON[selfmask]}" = "yes" ] && [ -n "${SELFMASK_DOMAIN:-}" ]; then
        _a+=(--selfmask "$SELFMASK_DOMAIN")
        if [ "${_AG_ON[engine]}" = yes ] && [[ "${_AG_VAL[engine]}" == mtdd:* ]] && mtdd_own_tls_active; then
            _a+=(--mtdd-own-tls yes)
        fi
        _a+=(--selfmask-cert "${SELFMASK_CERT_MODE:-letsencrypt}")
        [ "${SELFMASK_CERT_MODE:-}" = external ] && _a+=(--selfmask-cert-dir "$SELFMASK_CERT_DIR")
        [ -n "${SELFMASK_CERT_EMAIL:-}" ] && _a+=(--selfmask-email "$SELFMASK_CERT_EMAIL")
        [ -n "${SELFMASK_SITE_SOURCE:-}" ] && _a+=(--selfmask-template "$SELFMASK_SITE_SOURCE")
        [ -n "${SELFMASK_NGINX_BACKEND_PORT:-}" ] && _a+=(--selfmask-backend-port "$SELFMASK_NGINX_BACKEND_PORT")
    fi

    if { [ "${_AG_ON[selfmask]}" = "yes" ] && [ -n "${SELFMASK_DOMAIN:-}" ]; } || [ "${_AG_ON[web]}" = "yes" ]; then
        if [ "${FRONT_SERVER:-nginx}" = nginx ]; then
            [ -z "${NGINX_WORKER_CONNECTIONS:-}" ] || _a+=(--nginx-worker-connections "$NGINX_WORKER_CONNECTIONS")
            [ -z "${NGINX_WORKER_RLIMIT_NOFILE:-}" ] || _a+=(--nginx-worker-rlimit-nofile "$NGINX_WORKER_RLIMIT_NOFILE")
        fi
        [ "${FRONT_SERVER:-nginx}" != "nginx" ] && _a+=(--front "$FRONT_SERVER")
    fi

    if [ "${_AG_ON[web]}" = "yes" ]; then
        _a+=(--web yes --web-layout "${WEB_LAYOUT:-shared}")
        if mtdd_web_direct_requested 2>/dev/null; then _a+=(--mtdd-web-direct yes); fi
        if mtdd_mgr_active 2>/dev/null; then
            [ "${WEB_MTDD_HTTP2:-auto}" = auto ] || _a+=(--mtdd-http2 "$WEB_MTDD_HTTP2")
            [ -z "${WEB_MTDD_RTC:-}" ] || _a+=(--mtdd-rtc "$WEB_MTDD_RTC")
        fi
        _a+=(--web-frontend "${WEB_FRONTEND:-nginx}")
        [ "${WEB_DNS_CHECK:-true}" = "false" ] && _a+=(--web-dns-check no)
        if [ "${WEB_FRONTEND:-nginx}" = "haproxy" ] && [ -n "${WEB_HAPROXY_CERT:-}" ]; then
            _a+=(--web-haproxy-cert "$WEB_HAPROXY_CERT")
        fi
        _a+=(--web-carrier "${WEB_CARRIER:-websocket}")
        [ -n "${WEB_CARRIERS:-}" ] && _a+=(--web-carriers "$WEB_CARRIERS")
        _a+=(--web-secret-mode "${WEB_SECRET_MODE:-dd}")
        [ -n "${WEB_DOMAIN:-}" ] && _a+=(--web-domain "$WEB_DOMAIN")
        [ -n "${WEB_HOSTS:-}" ] && _a+=(--web-hosts "$WEB_HOSTS")
        [ "${WEB_DECOY_RESOLVE:-never}" = startup ] && _a+=(--web-decoy-resolve startup)
        [ -n "${WEB_BASE_PATH:-}" ] && _a+=(--web-path "$WEB_BASE_PATH")
        case "${WEB_DECOY_MODE:-empty}" in
            static_directory) _a+=(--web-decoy site) ;;
            mekodoom) _a+=(--web-decoy mekodoom) ;;
            http_upstream)
                _a+=(--web-decoy upstream)
                [ -n "${WEB_DECOY_UPSTREAM:-}" ] \
                    && _a+=(--web-decoy-upstream "$WEB_DECOY_UPSTREAM") ;;
            *) _a+=(--web-decoy empty) ;;
        esac
        { [ "${WEB_FRONTEND:-nginx}" = "nginx" ] \
          && { web_is_only_mode || [ "${WEB_LAYOUT:-shared}" = "split" ]; }; } \
            && _a+=(--web-port "${WEB_PUBLIC_PORT:-443}")
        if [ "${_AG_ON[selfmask]}" != "yes" ]; then
            [ -n "${SELFMASK_CERT_EMAIL:-}" ] && _a+=(--selfmask-email "$SELFMASK_CERT_EMAIL")
            [ -n "${SELFMASK_SITE_SOURCE:-}" ] && _a+=(--selfmask-template "$SELFMASK_SITE_SOURCE")
        fi
    fi

    if [ "${_AG_ON[shaping]}" = "yes" ]; then
        local _shaping_cfg _mode _item
        _shaping_cfg=$(shaping_config)
        _mode=$(printf '%s\n' "$_shaping_cfg" | jq -r '.mode')
        _a+=(--shaping "$_mode")
        if [ "$_mode" = manual ]; then
            _a+=(--shaping-total "$(printf '%s\n' "$_shaping_cfg" | jq -r '.manual_total_mbps')")
            _a+=(--shaping-ip "$(printf '%s\n' "$_shaping_cfg" | jq -r '.manual_ip_mbps')")
        else
            _a+=(--shaping-channel "$(printf '%s\n' "$_shaping_cfg" | jq -r '.channel_mbps')")
            _a+=(--shaping-reserve "$(printf '%s\n' "$_shaping_cfg" | jq -r '.reserve_percent')")
            _a+=(--shaping-users "$(printf '%s\n' "$_shaping_cfg" | jq -r '.expected_users')")
        fi
        while IFS= read -r _item; do
            [ -n "$_item" ] && _a+=(--shaping-exempt-profile "$_item")
        done < <(printf '%s\n' "$_shaping_cfg" | jq -r '.profile_exempt[]')
        while IFS= read -r _item; do
            [ -n "$_item" ] && _a+=(--shaping-exempt-ip "$_item")
        done < <(printf '%s\n' "$_shaping_cfg" | jq -r '.ip_exempt[]')
    fi

    [ "${_AG_ON[geoip]}" = "yes" ] && _a+=(--geoip yes)
    if [ "${_AG_ON[api]:-no}" = "yes" ]; then
        _a+=(--api yes --api-listen "${API_LISTEN:-127.0.0.1:9190}")
        [ -n "${API_ALLOW:-}" ] && _a+=(--api-allow "$API_ALLOW")
        [ "${API_TLS:-off}" = "selfmask" ] && _a+=(--api-tls selfmask)
    fi

    if [ "${_AG_ON[block]}" = "yes" ]; then
        local _bl; _bl=$(ipblock_entries 2>/dev/null | paste -sd, -)
        if [ -n "$_bl" ]; then
            _a+=(--block "$_bl")
            [ "${IPBLOCK_ACTION:-drop}" = "reject" ] && _a+=(--block-action reject)
        fi
    fi

    if [ "$_mtdd" = false ] && [ "$_mgrmtdd" = false ] && [ "${_AG_ON[dcrestart]:-no}" = "yes" ]; then
        _a+=(--dc-restart "${DC_RESTART_THRESHOLD:-50}")
        [ "${DC_RESTART_COOLDOWN:-5}" = "5" ] || _a+=(--dc-restart-cooldown "$DC_RESTART_COOLDOWN")
    fi

    local _s
    for _s in "${_a[@]}"; do printf '%q ' "$_s"; done
}

# В значениях храним то, что уйдёт в аргументы; человеку показываем словами.
_ag_engine_label() {
    case "$1" in
        mtdd:*)   echo "mtdd, версия ${1#mtdd:}${_AG_VAL[engine_note]:-}" ;;
        custom)   echo "свой бинарник по той же ссылке" ;;
        binary:*) echo "бинарник ${1#binary:}" ;;
        binary)   echo "бинарник, последняя версия" ;;
        *)        echo "Docker-образ" ;;
    esac
}

# printf %-30s меряет байты, а кириллица двухбайтовая — колонки разъезжались.
_ag_pad() {
    local _s="$1" _w="$2" _len
    _len=$(printf '%s' "$_s" | wc -m)
    printf '%s' "$_s"
    while [ "$_len" -lt "$_w" ]; do printf ' '; _len=$((_len + 1)); done
}

_argsgen_print_command() {
    local _branch="${GITHUB_BRANCH:-main}"
    local _url="https://raw.githubusercontent.com/${GITHUB_REPO:-Liafanx/MTProxyL}/${_branch}/install.sh"
    local _branch_arg=""
    # Ветку указываем явно: список библиотек берётся из install.sh, и если он
    # с одной ветки, а файлы качаются с другой, установка падает на 404.
    [ "$_branch" != "main" ] && _branch_arg=" --branch ${_branch}"

    echo ""
    echo -e "  ${BOLD}Скопируйте это на новый сервер и выполните под root:${NC}"
    echo ""
    echo -e "${CYAN}wget -qO /tmp/mtproxyl-install.sh ${_url}${NC}"
    echo -e "${CYAN}bash /tmp/mtproxyl-install.sh${_branch_arg} -- $(_argsgen_build)${NC}"
    echo ""
}

_argsgen_edit() {
    local _key="$1" _v=""
    if _argsgen_is_mtdd || mtdd_mgr_active; then
        case "$_key" in
            engine)
                _v=$(mtdd_pick_channel) || return 1
                _AG_VAL[engine]="mtdd:${_v}"
                _AG_VAL[engine_note]=""
                return 0 ;;
            ports)
                _argsgen_is_mtdd && { log_info "У mtdd этот пункт не переносится или обязателен"; return 0; } ;;
            proxy_mode|dcrestart|adtag)
                log_info "У mtdd этот пункт не переносится или обязателен"; return 0 ;;
        esac
    fi
    case "$_key" in
        engine)
            echo -e "  ${DIM}Чем новый сервер будет держать движок.${NC}"
            echo -e "  ${DIM}[1]${NC} Docker-образ"
            echo -e "  ${DIM}[2]${NC} бинарник MTProxyL-Telemt, та же версия, что здесь"
            echo -e "  ${DIM}[3]${NC} бинарник MTProxyL-Telemt, последняя версия"
            local _ec; _ec=$(read_choice "выбор" "1")
            case "$_ec" in
                2)
                    local _ev; _ev=$(binengine_version)
                    if binengine_is_custom; then
                        _AG_VAL[engine]="custom"
                    elif [ -z "$_ev" ] || [ "$_ev" = "unknown" ]; then
                        log_warn "Версия здешнего бинарника неизвестна — возьмём последнюю"
                        _AG_VAL[engine]="binary"
                    else
                        _AG_VAL[engine]="binary:${_ev}"
                    fi ;;
                3) _AG_VAL[engine]="binary" ;;
                *) _AG_VAL[engine]="docker" ;;
            esac ;;
        port)
            echo -en "  ${BOLD}Порт прокси [${_AG_VAL[port]}]:${NC} "; read_line _v
            [ -n "$_v" ] || return 0
            validate_port "$_v" || { log_error "Порт: 1..65535"; return 1; }
            _AG_VAL[port]="$_v" ;;
        host)
            echo -e "  ${DIM}Что подставлять в ссылки. Пусто — новый сервер определит свой адрес.${NC}"
            echo -en "  ${BOLD}Домен [${_AG_VAL[host]:-нет}]:${NC} "; read_line _v
            if [ -z "$_v" ]; then _AG_ON[host]="no"; _AG_VAL[host]=""; return 0; fi
            validate_domain "$_v" || { log_error "Нужен домен, IP переносить бессмысленно"; return 1; }
            _AG_VAL[host]="$_v"; _AG_ON[host]="yes" ;;
        sni)
            echo -en "  ${BOLD}FakeTLS SNI [${_AG_VAL[sni]}]:${NC} "; read_line _v
            [ -n "$_v" ] || return 0
            validate_domain "$_v" || { log_error "Нужен домен"; return 1; }
            _AG_VAL[sni]="$_v" ;;
        selfmask)
            echo -e "  ${DIM}Домен и тип сертификата берутся из текущих настроек Selfmask.${NC}"
            echo -e "  ${DIM}Изменить их: меню «Дополнения» → Selfmask.${NC}" ;;
        web)
            echo -e "  ${DIM}Домен, раскладка и carrier берутся из текущих настроек WEB.${NC}"
            echo -e "  ${DIM}Изменить их: mtproxyl web set. Selfmask не обязателен.${NC}" ;;
        *) log_info "У этого пункта нечего править — он только включается и выключается" ;;
    esac
    return 0
}

# Меню: сверху готовая команда, ниже — что в неё входит.
tui_args_export_menu() {
    _argsgen_is_mtdd || _require_manager_mode || { press_any_key; return 0; }
    _argsgen_defaults

    while true; do
        clear_screen
        draw_header "ПЕРЕНОС АРГУМЕНТАМИ"
        echo ""
        echo -e "  ${DIM}Готовая команда установки из текущей конфигурации. Пригодится,${NC}"
        echo -e "  ${DIM}когда до нового сервера отсюда не достучаться, а повторить${NC}"
        echo -e "  ${DIM}настройки надо в точности.${NC}"
        echo -e "  ${DIM}Токен Telegram-бота сюда намеренно не добавляется: команда видна на экране и в history.${NC}"
        _argsgen_print_command

        tui_section "Параметры команды"
        local _i=1 _row _key _label _editable _state
        for _row in "${_AG_ITEMS[@]}"; do
            IFS='|' read -r _key _label _editable <<< "$_row"
            if [ "${_AG_ON[$_key]}" = "yes" ]; then
                _state="${GREEN}вкл${NC} "
            else
                _state="${DIM}выкл${NC}"
            fi
            local _shown="${_AG_VAL[$_key]}"
            [ "$_key" = "engine" ] && _shown=$(_ag_engine_label "$_shown")
            echo -e "  ${CYAN}[$(printf '%2d' "$_i")]${NC} ${_state}  $(_ag_pad "$_label" 28)${DIM}${_shown}${NC}"
            _i=$((_i + 1))
        done
        echo ""
        echo -e "  ${DIM}Номер — включить или выключить пункт. «e» и номер (например e1) —${NC}"
        echo -e "  ${DIM}изменить значение. «r» — вернуть всё из текущей конфигурации.${NC}"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""

        local _c; _c=$(read_choice "выбор" "0")
        case "$_c" in
            0|"") return ;;
            r|R|с|С) _argsgen_defaults; log_success "Вернули значения из конфигурации"; press_any_key ;;
            e*|E*|у*|У*)
                local _n="${_c:1}"
                if ! [[ "$_n" =~ ^[0-9]+$ ]] || [ "$_n" -lt 1 ] || [ "$_n" -gt "${#_AG_ITEMS[@]}" ]; then
                    log_error "После «e» нужен номер пункта, например e1"; press_any_key; continue
                fi
                IFS='|' read -r _key _label _editable <<< "${_AG_ITEMS[$((_n - 1))]}"
                echo ""
                _argsgen_edit "$_key" || true
                press_any_key ;;
            *)
                if ! [[ "$_c" =~ ^[0-9]+$ ]] || [ "$_c" -gt "${#_AG_ITEMS[@]}" ]; then
                    log_error "Нет такого пункта"; press_any_key; continue
                fi
                IFS='|' read -r _key _label _editable <<< "${_AG_ITEMS[$((_c - 1))]}"
                if [ "$_key" = "host" ] && [ "${_AG_ON[host]}" != "yes" ] && [ -z "${_AG_VAL[host]}" ]; then
                    echo ""
                    log_info "В ссылках сейчас адрес сервера, а не домен — переносить нечего"
                    log_info "Задать домен для нового сервера: e4"
                    press_any_key; continue
                fi
                [ "${_AG_ON[$_key]}" = "yes" ] && _AG_ON[$_key]="no" || _AG_ON[$_key]="yes" ;;
        esac
    done
}
