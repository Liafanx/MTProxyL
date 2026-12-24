#!/bin/bash
# Тест поддержки новых возможностей mtdd (dev / 1.0.4+ / 1.1.0+):
# - 13 новых ключей каталога и валидатор worker_cpus
# - отозванные секреты (/v1/stats/revoked) + обратная совместимость на старых сборках
# - _doctor_mtdd_runtime (/v1/ready/dns и счётчики сбоев /v1/status)
# - включение mtdd/users.json.revoked в список бэкапа
set -euo pipefail
cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# 1. Каталог mtdd_expert.sh и валидация worker_cpus / новых ключей.
(
    set +e
    _SETTINGS_READ_ONLY=1
    INSTALL_DIR="$tmp/opt"
    mkdir -p "$INSTALL_DIR"
    source lib/colors.sh
    source lib/utils.sh
    source lib/mtdd_expert.sh
    set -e

    for k in reactor_backend worker_cpus accept_steering me_wait_limit me_stall_reserve \
             me_media_spare me_output_progress hello_throttle_scan_interval_ms \
             revoked_secrets_retention_days web.idle_grace_seconds web.queue_high_water_bytes \
             web.tls_session_tickets web.node_id; do
        _mtdd_expert_find "$k" >/dev/null || { echo "Missing catalog key: $k"; exit 1; }
    done

    _mtdd_valid_worker_cpus ""
    _mtdd_valid_worker_cpus "0,2-3,16"
    ! _mtdd_valid_worker_cpus "4-2" >/dev/null 2>&1
    ! _mtdd_valid_worker_cpus "1,1" >/dev/null 2>&1
    ! _mtdd_valid_worker_cpus "0 1" >/dev/null 2>&1
    ! _mtdd_valid_worker_cpus "abc" >/dev/null 2>&1
)

# 2. mtdd_suspects_status_json: новый mtdd с /v1/stats/revoked и старый mtdd без него.
(
    set +e
    _SETTINGS_READ_ONLY=1
    INSTALL_DIR="$tmp/opt"
    DETECTED_CONFIG_PATH="$tmp/mtdd.json"
    printf '{"suspects":true,"fingerprint":true,"suspect_ban_score":80,"suspect_watch_score":60,"proxy_protocol":false}\n' > "$DETECTED_CONFIG_PATH"
    source lib/colors.sh
    source lib/utils.sh
    source lib/mtdd.sh
    set -e
    mtdd_suspects_blocked() { :; }

    # Новый mtdd с /v1/stats/revoked
    _mtdd_call() {
        case "$2" in
            /v1/suspects*) echo '{"total":0,"watched":0,"shadow_banned":0,"by_matches":{},"suspects":[]}' ;;
            /v1/stats/revoked*) echo '{"attempts_total":{"deleted":5,"rotated":2,"disabled":1},"total":1,"secrets":[{"name":"bob","reason":"deleted","revision":31,"attempts":5,"last_attempt_at":"2026-12-24T10:00:00Z","revoked_at":"2026-12-20T00:00:00Z"}]}' ;;
            *) return 1 ;;
        esac
    }
    out_new=$(mtdd_suspects_status_json)
    jq -e '.available == true and .revoked.available == true and .revoked.attempts_total.deleted == 5 and .revoked.secrets[0].name == "bob"' <<< "$out_new" >/dev/null

    # Старый mtdd без /v1/stats/revoked (404)
    _mtdd_call() {
        case "$2" in
            /v1/suspects*) echo '{"total":0,"watched":0,"shadow_banned":0,"by_matches":{},"suspects":[]}' ;;
            *) MTDD_LAST_ERROR="не знает маршрут"; return 1 ;;
        esac
    }
    out_old=$(mtdd_suspects_status_json)
    jq -e '.available == true and .revoked.available == false and (.revoked.secrets | length) == 0' <<< "$out_old" >/dev/null
)

# 3. _doctor_mtdd_runtime: здоровые и деградированные ответы /v1/ready/dns и /v1/status.
(
    set +e
    _SETTINGS_READ_ONLY=1
    INSTALL_DIR="$tmp/opt"
    source lib/colors.sh
    source lib/utils.sh
    source lib/doctor.sh
    set -e

    _mtdd_call() {
        case "$2" in
            /v1/ready/dns) echo '{"ready":true,"workers":4,"stale_workers":0}' ;;
            /v1/status) echo '{"quota_checkpoint_failures":0,"metadata_refresh_failures":0,"metadata_ipv6_failures":0}' ;;
        esac
    }
    doc_ok=$(_doctor_mtdd_runtime)
    grep -q $'Прокси\tok\tРеакторы mtdd\tВсе 4 реакторов отвечают' <<< "$doc_ok"
    grep -q $'Прокси\tok\tСлужебные счётчики mtdd' <<< "$doc_ok"

    _mtdd_call() {
        case "$2" in
            /v1/ready/dns) echo '{"ready":false,"workers":4,"stale_workers":2}' ;;
            /v1/status) echo '{"quota_checkpoint_failures":3,"metadata_refresh_failures":1,"metadata_ipv6_failures":0}' ;;
        esac
    }
    doc_warn=$(_doctor_mtdd_runtime)
    grep -q $'Прокси\twarn\tРеакторы mtdd' <<< "$doc_warn"
    grep -q $'Прокси\twarn\tСлужебные счётчики mtdd\tошибок квот: 3, метаданных: 1, IPv6 метаданных: 0' <<< "$doc_warn"

    # Старый mtdd без этих эндпоинтов/полей — тихо пропускает (пустой вывод)
    _mtdd_call() { return 1; }
    doc_old=$(_doctor_mtdd_runtime)
    [ -z "$doc_old" ]
)

# 4. Бэкап включает mtdd/users.json.revoked
grep -q 'mtdd/users\.json\.revoked' lib/backup.sh

echo "OK mtdd_dev_features"
