#!/bin/bash
# Настоящий tc только внутри сетевого пространства. Sysctl и NAPI — во временных файлах.
set -euo pipefail
cd "$(dirname "$0")/.."
if ! command -v tc >/dev/null || ! unshare -n true 2>/dev/null; then
    echo 'SKIP mtdd_net_qdisc: нужны tc и unshare -n'
    exit 0
fi
exec unshare -n bash -eu -o pipefail <<'NET'
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
INSTALL_DIR=$t
MTDD_NET_PROC_ROOT="$t/proc" MTDD_NET_SYS_ROOT="$t/sys" MTDD_NET_CONF="$t/sysctl.conf"
MTDD_NET_IFACES=one,many,shaped
source lib/mtdd_net.sh
mkdir -p "$t/proc/sys/net/core" "$t/sys/class/net/"{one,many,shaped}
echo "MemTotal: 1048576 kB" > "$t/proc/meminfo"
echo fq_codel > "$t/proc/sys/net/core/default_qdisc"
echo 300 > "$t/proc/sys/net/core/netdev_budget"
ip link add one type dummy
ip link add many numtxqueues 2 type dummy
ip link add shaped type dummy
tc qdisc replace dev one root handle 123: fq_codel limit 9999 noecn
tc qdisc replace dev many root handle 1: mq
tc qdisc replace dev many parent 1:1 fq_codel
tc qdisc replace dev many parent 1:2 fq
tc qdisc replace dev shaped root handle a11: htb default 20
tc -j qdisc show dev one > "$t/before.json"
_mtdd_net_worker start
_mtdd_net_worker start
tc qdisc show dev one | grep -q '^qdisc fq '
tc qdisc show dev many | grep -q '^qdisc mq '
[ "$(tc qdisc show dev many | grep -c '^qdisc fq ')" = 2 ]
tc qdisc show dev shaped | grep -q '^qdisc htb a11:'
_mtdd_net_worker stop
tc -j qdisc show dev one | cmp "$t/before.json" -
tc qdisc show dev one | grep -q '^qdisc fq_codel 123: root .*limit 9999p'
tc qdisc show dev many | grep -q '^qdisc fq_codel .*parent 1:1'
tc qdisc show dev many | grep -q '^qdisc fq .*parent 1:2'
tc qdisc show dev shaped | grep -q '^qdisc htb a11:'
[ "$(cat "$t/proc/sys/net/core/default_qdisc")" = fq_codel ]
[ "$(cat "$t/proc/sys/net/core/netdev_budget")" = 300 ]
echo 'OK mtdd_net_qdisc'
NET
