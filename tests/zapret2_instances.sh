#!/bin/bash
# Экземпляры nfqws2: число по ядрам или вручную, ряд очередей, конфиг на
# каждый экземпляр и запуск всех из одной службы.
set -u
cd "$(dirname "$0")/.." || exit 1
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
INSTALL_DIR="$d"
source lib/colors.sh 2>/dev/null; source lib/utils.sh 2>/dev/null; source lib/nft.sh 2>/dev/null
ZAPRET2_ETC_DIR="$d/etc"; ZAPRET2_CONF="$d/etc/mtproto.conf"
zapret2_filter_ports() { echo 443; }
log_success() { :; }
fail=0
ok() { if eval "$2"; then echo "OK $1"; else echo "FAIL $1"; fail=1; fi; }

nproc() { echo 4; }
ZAPRET2_PROFILE=v2; ZAPRET2_INSTANCES=auto; ZAPRET2_QNUM=200
ok "auto по ядрам" '[ "$(zapret2_instance_count)" = 4 ] && [ "$(zapret2_queue_spec)" = 200-203 ]'
nproc() { echo 32; }
ok "auto не больше 8" '[ "$(zapret2_instance_count)" = 8 ]'
nproc() { echo 1; }
ok "одно ядро — прежняя очередь" '[ "$(zapret2_queue_spec)" = 200 ]'
ok "один экземпляр — exec, как раньше" '[ "$(zapret2_start_exec_lines)" = "exec ${ZAPRET2_BIN} @${ZAPRET2_CONF}" ]'

ZAPRET2_INSTANCES=3
zapret2_write_conf
ok "конфиг на каждый экземпляр" '[ -f "$d/etc/mtproto.conf" ] && [ -f "$d/etc/mtproto-1.conf" ] && [ -f "$d/etc/mtproto-2.conf" ]'
ok "свой номер очереди" 'grep -qx -- "--qnum 202" "$d/etc/mtproto-2.conf" && grep -qx -- "--qnum 200" "$d/etc/mtproto.conf"'
ok "запуск всех в фоне" '[ "$(zapret2_start_exec_lines | grep -c "&$")" = 3 ] && zapret2_start_exec_lines | grep -q "^wait -n "'
ZAPRET2_INSTANCES=2
zapret2_write_conf
ok "лишние конфиги убраны" '[ ! -e "$d/etc/mtproto-2.conf" ] && [ -f "$d/etc/mtproto-1.conf" ]'

# В старых nft отдельный jhash проходит, но с counter правило не разбирается.
(
    unshare() { return 1; }
    nft() { ! grep -q 'counter queue flags bypass to jhash'; }
    uname() { echo 6.8; }
    _ZAPRET2_JHASH_QUEUE_OK=""
    ZAPRET2_PROFILE=v6
    ZAPRET2_INSTANCES=2
    [ "$(zapret2_queue_spec)" = 200 ]
) || { echo "FAIL проверка полного правила очереди"; fail=1; }

(
    ZAPRET2_INSTANCES=2 ZAPRET2_PROFILE=v2 ZAPRET2_BIN="$d/worker"
    printf '#!/bin/sh\nexec sleep 10\n' > "$ZAPRET2_BIN"
    chmod +x "$ZAPRET2_BIN"
    { echo 'set -eu'; zapret2_start_exec_lines; echo 'exit 1'; } > "$d/workers.sh"
    bash "$d/workers.sh" &
    pid=$!
    for _ in {1..100}; do
        [ "$(pgrep -P "$pid" -c)" = 2 ] && break
        sleep 0.02
    done
    kill -TERM "$pid"
    wait "$pid"
) || { echo "FAIL штатная остановка нескольких очередей"; fail=1; }

for _p in v3 v3.1 v4 v5 v6; do
    ZAPRET2_PROFILE="$_p"; ZAPRET2_INSTANCES=auto; nproc() { echo 2; }
    _ZAPRET2_JHASH_QUEUE_OK=1
    zapret2_write_conf
    ok "$_p использует ядра с jhash" '[ "$(zapret2_instance_count)" = 2 ] && [ "$(zapret2_queue_spec)" = 200-201 ] && [ -f "$d/etc/mtproto-1.conf" ]'
    _ZAPRET2_JHASH_QUEUE_OK=0
    zapret2_write_conf
    ok "$_p откатывается на 1 без jhash" '[ "$(zapret2_instance_count)" = 1 ] && [ "$(zapret2_queue_spec)" = 200 ] && [ ! -e "$d/etc/mtproto-1.conf" ]'
done
_ZAPRET2_JHASH_QUEUE_OK=""
ZAPRET2_PROFILE=v2; ZAPRET2_INSTANCES=2

zapret2_queue_in_use() { [ "$1" = 251 ]; }
ok "ряд очередей обходит занятую" '[ "$(zapret2_find_free_range 2)" = 252 ]'
ok "занятость ряда" 'zapret2_range_in_use 250 2 && ! zapret2_range_in_use 252 2'
ZAPRET2_QUEUE_LIMIT=64
ok "потолок пакетов в очереди" '[ "$(zapret2_limit_match)" = "tcp flags & (fin | syn | rst) == 0 ct packets > 64" ]'
ZAPRET2_QUEUE_LIMIT=0
ok "потолок выключается нулём" '[ -z "$(zapret2_limit_match)" ]'
exit "$fail"
