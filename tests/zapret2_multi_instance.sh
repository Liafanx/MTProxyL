#!/bin/bash
# Проверка распределения TCP-портов. nft работает в отдельном netns, systemd заменён заглушкой.
set -uo pipefail

cases=(legacy_ports limiter_after_zapret2 smart_after_zapret2 zapret2_after_limiter
    same_port_limiter same_port_smart same_port_zapret2 extra_port_conflicts explicit_limiter_port
    instance_lifecycle instance_v6 instance_conflicts instance_and_limiter instance_failed_start instance_concurrent_add
    bridge_dnat_ports)

if [ "$#" -eq 0 ]; then
    unshare -n true || exit 2
    parent_netns=$(readlink /proc/self/ns/net) || exit 2
    failed=0
    for scenario in "${cases[@]}"; do
        if output=$(unshare -n bash "$0" --case "$scenario" "$parent_netns" 2>&1); then
            printf 'OK %s\n' "$scenario"
        else
            printf 'FAIL %s\n%s\n' "$scenario" "$output" >&2
            failed=1
        fi
    done
    exit "$failed"
fi

if [ "$#" -ne 3 ] || [ "$1" != --case ] || [[ "$3" != net:\[*\] ]] ||
   [ "$(readlink /proc/self/ns/net)" = "$3" ]; then
    echo 'Запустите тест без аргументов для создания отдельного netns' >&2
    exit 2
fi

set -eE
trap 'printf "Ошибка в строке %s (%s)\n" "$LINENO" "$BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")/.."
INSTALL_DIR=$(mktemp -d)
trap 'rm -rf -- "$INSTALL_DIR"' EXIT
source lib/colors.sh || true
for lib in utils settings expert_catalog front nft web; do source "lib/$lib.sh"; done

PROXY_MODE=web WEB_ENABLED=true WEB_LAYOUT=split WEB_FRONTEND=nginx
WEB_PUBLIC_PORT=443 PROXY_PORT=9443
NFT_SCRIPT_FILE="$INSTALL_DIR/limiter.sh"
ZAPRET2_BIN=/bin/true
ZAPRET2_ETC_DIR="$INSTALL_DIR/zapret2"
ZAPRET2_CONF="$ZAPRET2_ETC_DIR/mtproto.conf"
ZAPRET2_START_SCRIPT="$INSTALL_DIR/zapret2-start.sh"
ZAPRET2_INSTANCE_DIR="$ZAPRET2_ETC_DIR/instances"
ZAPRET2_UNIT_DIR="$INSTALL_DIR/units"
ZAPRET2_PROFILE=v2 ZAPRET2_PORT=9443 ZAPRET2_INSTANCES=1
mkdir -p "$ZAPRET2_UNIT_DIR" "$INSTALL_DIR/systemd"

_mktemp() { mktemp "$1/.test.XXXXXX"; }
log_info() { :; }; log_success() { :; }; log_warn() { :; }
log_error() { printf '%s\n' "$*" >&2; }
read_line() { printf -v "$1" 'y'; }
sleep() { :; }
pgrep() { return 1; }
pkill() { echo 'Глобальная остановка процессов запрещена в тесте' >&2; exit 2; }
sysctl() { :; }
zapret2_apply_sysctl() { :; }
zapret2_remove_sysctl() { :; }
zapret2_conntrack_acct() { :; }
zapret2_write_lua() { :; }
zapret2_download_bundle() { echo 'Тест использует локальный бинарник' >&2; return 1; }
journalctl() { :; }

systemctl() {
    local action=$1 unit=${!#} state="$INSTALL_DIR/systemd"
    case "$action" in
        daemon-reload|reset-failed) ;;
        is-active) [ -f "$state/$unit.active" ] ;;
        is-enabled) [ -f "$state/$unit.enabled" ] ;;
        enable) touch "$state/$unit.enabled" ;;
        start|restart)
            [ "$unit" != "${fail_start_unit:-}" ] || return 1
            touch "$state/$unit.active" ;;
        stop) rm -f -- "$state/$unit.active" ;;
        disable)
            rm -f -- "$state/$unit.enabled"
            if [ "${2:-}" = --now ]; then rm -f -- "$state/$unit.active"; fi ;;
        *) echo "Неожиданный вызов systemctl: $*" >&2; return 1 ;;
    esac
}

# Эти операции пишут юнит прямо в /etc. Проверяем правила и состояние службы через заглушку.
install_nft_service() {
    systemctl enable "$NFT_SYSTEMD_UNIT" && systemctl start "$NFT_SYSTEMD_UNIT" || return 1
    NFT_ENABLED=true
    save_nft_settings
}

remove_nft_service() {
    systemctl disable --now "$NFT_SYSTEMD_UNIT" || return 1
    NFT_ENABLED=false
    save_nft_settings
}

expect_failure() {
    if "$@"; then
        printf 'Ожидался отказ от %s\n' "$*" >&2
        return 1
    fi
}

assert_limiter_port() {
    local rules
    rules=$(nft -nn list table inet "$NFT_TABLE")
    grep -Eq "tcp dport $1([[:space:]]|$)" <<< "$rules"
}

assert_zapret2_port() {
    local rules
    rules=$(nft -nn list table ip "$1")
    grep -Eq "tcp dport $2([[:space:]]|$).*queue" <<< "$rules"
    grep -Eq "tcp sport $2([[:space:]]|$).*queue" <<< "$rules"
}

assert_same_rules() {
    [ "$(nft -nn list ruleset)" = "$1" ]
}

start_limiter() {
    apply_nft_rules
    install_nft_service
}

legacy_ports() {
    PROXY_MODE=combined ZAPRET2_PORT=''
    [ "$(web_public_port)" = 443 ]
    [ "$(nft_default_port)" = 9443 ]
    zapret2_start_existing
    assert_zapret2_port "$ZAPRET2_NFT_TABLE" 9443
    zapret2_stop
    expect_failure systemctl is-active "$ZAPRET2_SERVICE"
    expect_failure systemctl is-enabled "$ZAPRET2_SERVICE"
    expect_failure nft list table ip "$ZAPRET2_NFT_TABLE"
}

limiter_after_zapret2() {
    zapret2_start_existing
    start_limiter
    assert_limiter_port 443
    systemctl is-active "$ZAPRET2_SERVICE"
    assert_zapret2_port "$ZAPRET2_NFT_TABLE" 9443
}

smart_after_zapret2() {
    zapret2_start_existing
    for mode in enable_smart_mode enable_smart_dec2026_mode; do
        "$mode"
        assert_limiter_port 443
        assert_zapret2_port "$ZAPRET2_NFT_TABLE" 9443
        systemctl is-active "$ZAPRET2_SERVICE"
        systemctl is-active "$NFT_SYSTEMD_UNIT"
    done
}

zapret2_after_limiter() {
    start_limiter
    zapret2_start_existing
    systemctl is-active "$NFT_SYSTEMD_UNIT"
    assert_limiter_port 443
    assert_zapret2_port "$ZAPRET2_NFT_TABLE" 9443
}

same_port_limiter() {
    ZAPRET2_PORT=443
    zapret2_start_existing
    local before
    before=$(nft -nn list ruleset)
    expect_failure apply_nft_rules
    assert_same_rules "$before"
    systemctl is-active "$ZAPRET2_SERVICE"
}

same_port_smart() {
    ZAPRET2_PORT=443
    zapret2_start_existing
    local before
    before=$(nft -nn list ruleset)
    expect_failure enable_smart_dec2026_mode
    assert_same_rules "$before"
    systemctl is-active "$ZAPRET2_SERVICE"
}

same_port_zapret2() {
    ZAPRET2_PORT=443
    start_limiter
    local before
    before=$(nft -nn list ruleset)
    expect_failure zapret2_start_existing
    assert_same_rules "$before"
    systemctl is-active "$NFT_SYSTEMD_UNIT"
}

extra_port_conflicts() {
    NFT_EXTRA_COUNT=1 NFT_EXTRA_PORT[1]=9443
    start_limiter
    expect_failure zapret2_start_existing
    systemctl is-active "$NFT_SYSTEMD_UNIT"
    assert_limiter_port 9443
    remove_nft_rules
    remove_nft_service
    NFT_EXTRA_COUNT=0 ZAPRET2_EXTRA_PORTS=440-450,10443
    zapret2_start_existing
    expect_failure apply_nft_rules
    systemctl is-active "$ZAPRET2_SERVICE"
}

explicit_limiter_port() {
    PROXY_MODE=combined
    nft_set_param NFT_PORT 443
    NFT_PORT=''
    load_nft_settings
    [ "$(nft_default_port)" = 443 ]
    apply_nft_rules
    assert_limiter_port 443
    nft_set_param NFT_PORT ''
    [ "$(nft_default_port)" = 9443 ]
}

instance() {
    declare -F zapret2_instance_command >/dev/null || {
        echo 'Ожидается команда nft zapret2-instance' >&2
        return 1
    }
    zapret2_instance_command "$@"
}

queue_id() {
    nft -j list table ip "$1" | jq -er '[.nftables[].rule.expr[]?.queue.num | select(type == "number")] | unique | if length == 1 then .[0] else error("expected one queue") end'
}

instance_lifecycle() {
    ZAPRET2_PORT=443
    zapret2_start_existing
    local primary_rules primary_queue secondary_rules secondary_queue unit=mtproxyl-zapret2@9443.service
    primary_rules=$(nft -nn list table ip "$ZAPRET2_NFT_TABLE")
    primary_queue=$(queue_id "$ZAPRET2_NFT_TABLE")

    instance add 9443 v5
    instance status --json | jq -e 'any(.[]; .port == 9443 and .profile == "v5" and .service_active == false)'
    expect_failure systemctl is-active "$unit"
    instance start 9443
    systemctl is-active "$unit"
    systemctl is-enabled "$unit"
    instance status --json | jq -e 'any(.[]; .port == 9443 and .profile == "v5" and .service_active == true)'
    assert_zapret2_port MTProtoL_9443 9443
    grep -qxF -- "--lua-init=@${ZAPRET2_INSTANCE_DIR}/9443/mtproto.lua" "$ZAPRET2_INSTANCE_DIR/9443/mtproto.conf"
    grep -qxF -- "--lua-init=@${ZAPRET2_LUA}" "$ZAPRET2_CONF"
    secondary_queue=$(queue_id MTProtoL_9443)
    [ "$secondary_queue" != "$primary_queue" ]
    secondary_rules=$(nft -nn list table ip MTProtoL_9443)
    zapret2_stop
    systemctl is-active "$unit"
    [ "$(nft -nn list table ip MTProtoL_9443)" = "$secondary_rules" ]
    zapret2_start_existing

    instance stop 9443
    instance stop 9443
    expect_failure systemctl is-active "$unit"
    expect_failure systemctl is-enabled "$unit"
    expect_failure nft list table ip MTProtoL_9443
    instance start 9443
    systemctl is-active "$unit"
    instance remove 9443
    expect_failure systemctl is-active "$unit"
    expect_failure systemctl is-enabled "$unit"
    expect_failure nft list table ip MTProtoL_9443
    instance status --json | jq -e 'all(.[]; .port != 9443)'
    systemctl is-active "$ZAPRET2_SERVICE"
    [ "$(nft -nn list table ip "$ZAPRET2_NFT_TABLE")" = "$primary_rules" ]
}

instance_v6() {
    ZAPRET2_PORT=443
    zapret2_start_existing
    local primary_rules dir
    primary_rules=$(nft -nn list table ip "$ZAPRET2_NFT_TABLE")
    dir="$(zapret2_instances_dir)/9443"
    instance add 9443 v6
    expect_failure instance add 9443 v3
    instance start 9443
    nft -nn list table ip MTProtoL_9443 | grep -q 'tcp sport 9443 .*queue'
    grep -qxF -- '--lua-desync=seq0' "$dir/mtproto.conf"
    instance stop 9443
    expect_failure nft list table ip MTProtoL_9443
    instance remove 9443
    [ "$(nft -nn list table ip "$ZAPRET2_NFT_TABLE")" = "$primary_rules" ]
}

instance_conflicts() {
    ZAPRET2_PORT=443 ZAPRET2_EXTRA_PORTS=9000-9100
    zapret2_start_existing
    instance add 9443 v5
    local before rules
    before=$(instance status --json)
    rules=$(nft -nn list ruleset)
    expect_failure instance add 443 v5
    expect_failure instance add 9000 v5
    expect_failure instance add 09000 v5
    expect_failure instance add 9443 v2
    expect_failure instance add 09443 v2
    expect_failure instance add 65536 v5
    expect_failure instance add 10443 unknown
    [ "$(instance status --json)" = "$before" ]
    assert_same_rules "$rules"
}

instance_and_limiter() {
    instance add 9443 v5
    start_limiter
    local before
    before=$(nft -nn list table inet "$NFT_TABLE")
    instance start 9443
    systemctl is-active "$NFT_SYSTEMD_UNIT"
    [ "$(nft -nn list table inet "$NFT_TABLE")" = "$before" ]
    NFT_EXTRA_COUNT=1 NFT_EXTRA_PORT[1]=9443
    expect_failure apply_nft_rules
    [ "$(nft -nn list table inet "$NFT_TABLE")" = "$before" ]
    systemctl is-active mtproxyl-zapret2@9443.service
    instance stop 9443
    apply_nft_rules
    assert_limiter_port 9443
    expect_failure instance start 9443
    systemctl is-active "$NFT_SYSTEMD_UNIT"
}

instance_failed_start() {
    ZAPRET2_PORT=443
    zapret2_start_existing
    instance add 9443 v5
    local before unit=mtproxyl-zapret2@9443.service
    before=$(nft -nn list ruleset)
    fail_start_unit=$unit expect_failure instance start 9443
    assert_same_rules "$before"
    expect_failure systemctl is-enabled "$unit"
    expect_failure systemctl is-active "$unit"
    systemctl is-active "$ZAPRET2_SERVICE"
    instance start 9443
    systemctl is-active "$unit"
}

instance_concurrent_add() {
    instance status --json | jq -e 'length == 0'
    local first second added=0
    instance add 9443 v2 > "$INSTALL_DIR/first.log" 2>&1 & first=$!
    instance add 9443 v5 > "$INSTALL_DIR/second.log" 2>&1 & second=$!
    if wait "$first"; then added=$((added + 1)); fi
    if wait "$second"; then added=$((added + 1)); fi
    [ "$added" -eq 1 ]
    instance status --json | jq -e 'length == 1 and .[0].port == 9443'
}

bridge_dnat_ports() {
    PROXY_MODE=combined
    DETECTED_NETWORK_MODE=bridge DETECTED_CONTAINER=fake-proxy
    ZAPRET2_PORT=9443
    docker() { printf '%s\n' '14443/tcp 9443' '14443/tcp 10443'; }
    zapret2_start_existing
    instance add 10443 v5
    instance start 10443

    local main extra
    main=$(nft -nn list table ip "$ZAPRET2_NFT_TABLE")
    extra=$(nft -nn list table ip MTProtoL_10443)
    grep -Eq 'ct original proto-dst 9443 .*queue' <<< "$main"
    grep -Eq 'ct original proto-dst 10443 .*queue' <<< "$extra"
    if grep -Eq 'ct original proto-dst (10443|14443) .*queue' <<< "$main" ||
       grep -Eq 'ct original proto-dst (9443|14443) .*queue' <<< "$extra"; then
        echo 'Очереди пересекаются по порту после DNAT' >&2
        return 1
    fi
    grep -Eq -- '--filter-tcp[= ]9443,14443([[:space:]]|$)' "$ZAPRET2_CONF"
    grep -Eq -- '--filter-tcp[= ]10443,14443([[:space:]]|$)' "$ZAPRET2_INSTANCE_DIR/10443/mtproto.conf"

    NFT_PORT=443
    for NFT_MODE in classic smart smart_dec2026; do
        apply_nft_rules
        assert_limiter_port 443
    done
    instance stop 10443
    systemctl is-active "$ZAPRET2_SERVICE"
    assert_limiter_port 443
}

for scenario in "${cases[@]}"; do
    if [ "$2" = "$scenario" ]; then
        "$scenario"
        exit 0
    fi
done
exit 2
