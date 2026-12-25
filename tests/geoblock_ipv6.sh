#!/bin/bash
# Проверка IPv4 + IPv6 гео-блокировки в изолированном сетевом пространстве.
set -euo pipefail
cd "$(dirname "$0")/.."
[ "${1:-}" = "--inside" ] || exec unshare -n bash "$0" --inside

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
INSTALL_DIR="$tmp"
PROXY_PORT=8443
PROXY_BIND_IP=""
BLOCKLIST_COUNTRIES="de"
GEOBLOCK_MODE="blacklist"

source lib/utils.sh
source lib/geoblock.sh

GEOBLOCK_UNIT="$tmp/mtproxyl-geoblock.service"
log_info() { :; }
log_warn() { :; }
log_success() { :; }
log_error() { echo "ERR: $*" >&2; }
save_settings() { :; }
systemctl() { :; }

mkdir -p "$GEOBLOCK_CACHE_DIR"
printf '192.0.2.0/24\n198.51.100.0/24\n' > "${GEOBLOCK_CACHE_DIR}/de.zone"
printf '2001:db8:1::/48\n2001:db8:2::/48\n' > "${GEOBLOCK_CACHE_DIR}/de.v6.zone"

# 1. Blacklist IPv4 + IPv6
geoblock_reapply_all
geoblock_rules_active
geoblock_rules_match_ports
iptables-save | grep -q 'mtproxyl_de src'
ip6tables-save | grep -q 'mtproxyl_de_v6 src'
ipset list mtproxyl_de | grep -q '192.0.2.0/24'
ipset list mtproxyl_de_v6 | grep -q '2001:db8:1::/48'

# 2. Whitelist IPv4 + IPv6 (локальные исключения + default DROP в обеих семьях)
GEOBLOCK_MODE="whitelist"
geoblock_remove_all
geoblock_reapply_all
geoblock_rules_active
iptables-save | grep -q 'mtproxyl-geoblock-default.*-j DROP'
ip6tables-save | grep -q 'mtproxyl-geoblock-default.*-j DROP'
ip6tables-save | grep -q '::1/128.*mtproxyl-geoblock-local.*-j ACCEPT'
ip6tables-save | grep -q 'mtproxyl_de_v6 src.*-j ACCEPT'

# 3. Очистка убирает все правила и ipset в обеих семьях
geoblock_remove_all
! iptables-save | grep -q 'mtproxyl-geoblock'
! ip6tables-save | grep -q 'mtproxyl-geoblock'
! ipset list -n | grep -q '^mtproxyl_'

# 4. Имя службы движка берётся динамически (без хардкода mtproxyl-telemt)
ENGINE_SERVICE=""
binengine_apply_names() { ENGINE_SERVICE="datapulsed"; }
geoblock_install_service
grep -q 'Before=mtproxyl.service datapulsed.service' "$GEOBLOCK_UNIT"

echo "geoblock ipv6 tests: ok"
