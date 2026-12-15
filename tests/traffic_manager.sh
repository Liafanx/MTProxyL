#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
INSTALL_DIR=$(mktemp -d)
trap 'rm -rf "$INSTALL_DIR"' EXIT
source lib/utils.sh
source lib/traffic.sh
source lib/stats.sh
MTPROXYL_MODE=manager
SECRETS_LABELS=(alice bob)
SECRETS_ENABLED=(true true)
running=true
is_proxy_running() { "$running"; }
_superexpert_active() { return 1; }
engine_is_mtdd() { return 1; }
_engine_user_stats() { echo 'alice|true|1|1|0'; }
_fetch_metrics() {
    [ "$rx" != lost ] || return 1
    printf 'telemt_user_connections_current{user="alice"} 1\n'
    if [ "$rx" != absent ]; then
        printf 'telemt_user_octets_from_client{user="alice"} %s\n' "$rx"
        [ "$tx" = absent ] || printf 'telemt_user_octets_to_client{user="alice"} %s\n' "$tx"
    fi
    if [ "$bob" != absent ]; then
        printf 'telemt_user_octets_from_client{user="bob"} %s\ntelemt_user_octets_to_client{user="bob"} 0\n' "$bob"
    fi
}

sample() {
    rx=$1 tx=$2 bob=$3
    local actual
    actual=$(traffic_list_json | jq -cer '[.users[0].in,.users[0].out,.users[1].in,.totals.total,.users[0].session_in,.totals.session_out,.totals.connections]')
    if [ "$actual" != "$4" ]; then
        echo "FAIL $* — получено $actual" >&2
        exit 1
    fi
}

sample 100 8 20 '[100,8,20,128,100,8,1]'
sample 150 9 20 '[150,9,20,179,150,9,1]'
sample lost 0 absent '[150,9,20,179,0,0,0]'
sample 0 0 0 '[150,9,20,179,0,0,1]'
sample 3 4 2 '[153,13,22,188,3,4,1]'
flush_traffic_to_disk
sample 7 6 2 '[157,15,22,194,7,6,1]'
running=false
sample 7 6 2 '[157,15,22,194,0,0,0]'
running=true
sample 8 7 2 '[158,16,22,196,8,7,1]'
# Пропущенная метрика и реальный ноль имеют разный смысл.
sample absent absent 7 '[158,16,27,201,0,0,1]'
sample 9 absent absent '[159,16,27,202,9,0,1]'
sample 10 8 7 '[160,17,27,204,10,8,1]'
sample 0 9 30 '[160,18,50,228,0,9,1]'
rx=15 tx=10
_user_stats_bulk
sample lost 0 absent '[175,19,50,244,0,0,0]'
sample 15 10 30 '[175,19,50,244,15,10,1]'
[ "$(get_persistent_stats)" = '225 19 1' ]
[ "$(get_persistent_user_stats alice)" = '175 19 1' ]

# Сброс явно запрошен. Та же сессия не должна вернуться в базу.
[ "$(stats_reset_traffic user alice)" = 1 ]
sample 15 10 30 '[0,0,50,50,15,10,1]'
sample 17 10 31 '[2,0,51,53,17,10,1]'
[ "$(stats_reset_traffic all)" = 2 ]
sample 17 10 31 '[0,0,0,0,17,10,1]'
rx=100 tx=50
pids=()
for _ in {1..6}; do
    traffic_list_json > /dev/null & pids+=("$!")
    flush_traffic_to_disk & pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid"; done
sample 100 50 31 '[83,40,0,123,100,50,1]'
db="$INSTALL_DIR/relay_stats"
# Повторное чтение тех же счётчиков не переписывает файлы.
before=$(stat -c '%i %y' "$db"/{traffic_db,session_snapshot,user_session_snapshot})
flush_traffic_to_disk
[ "$before" = "$(stat -c '%i %y' "$db"/{traffic_db,session_snapshot,user_session_snapshot})" ]
# Обновление существующей установки и удалённые пользователи.
printf 'TOTAL|1000|50\nUSER|alice|900|50\nUSER|old|100|0\n' > "$db/traffic_db"
printf '100|10\n' > "$db/session_snapshot"
printf 'alice|100|10\n' > "$db/user_session_snapshot"
sample 105 13 absent '[905,53,0,1058,105,13,1]'
traffic_list_json | jq -e '.users[-1].deleted and .users[-1].total == 100' >/dev/null
# Сбой между переносом снимка и обновлением базы.
mv() {
    if [[ "${*: -1}" == "$db/traffic_db" ]]; then return 1; fi
    command mv "$@"
}
rx=109
if flush_traffic_to_disk; then echo 'FAIL: сбой записи пропущен'; exit 1; fi
unset -f mv
[ -f "$db/.traffic.pending/traffic_db" ]
sample 110 14 absent '[910,54,0,1064,110,14,1]'
[ ! -d "$db/.traffic.pending" ]
# Во время недоступности метрик сброс одного профиля не портит базу других.
rx=lost
[ "$(stats_reset_traffic user alice)" = 1 ]
sample 110 14 absent '[0,0,0,100,110,14,1]'
[ "$(stats_reset_traffic orphans)" = 1 ]
sample 111 15 absent '[1,1,0,2,111,15,1]'

# Таймер собирает трафик, даже если API истории IP не отвечает.
_engine_config_path() { echo "$INSTALL_DIR/config"; }
_get_telemt_users_json() { return 1; }
_USER_IPS_DB="$db/user_ips_db"
rx=120
ip_history_snapshot || true
sample lost 0 absent '[10,1,0,11,0,0,0]'
# У mtdd тот же учёт при пропуске отдельного направления и недоступности API.
source lib/traffic.sh
engine_is_mtdd() { return 0; }
mtdd_mgr_active() { return 0; }
_mtdd_py() {
    [[ "$*" == *--traffic* && "$rx" != lost ]] || return 1
    printf '{"data":[{"username":"alice","octets_from_client":%s,"octets_to_client":%s,"current_connections":1}]}\n' "$rx" "$tx"
}
sample 121 null absent '[11,1,0,12,121,0,1]'
sample lost 0 absent '[11,1,0,12,0,0,0]'
sample 123 16 absent '[13,2,0,15,123,16,1]'
sample 0 0 absent '[13,2,0,15,0,0,1]'
echo 'OK traffic_manager'
