#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

INSTALL_DIR="$test_dir"
EXPERT_OVERRIDES_FILE="$test_dir/expert.conf"

# shellcheck source=../lib/utils.sh
source "$repo/lib/utils.sh"
# shellcheck source=../lib/expert_catalog.sh
source "$repo/lib/expert_catalog.sh"
# shellcheck source=../lib/expert_mode.sh
source "$repo/lib/expert_mode.sh"

printf '%s\n' 'general|log_level|debug' > "$EXPERT_OVERRIDES_FILE"
expert_catalog_json > "$test_dir/catalog.json"

jq -e 'length > 200' "$test_dir/catalog.json" >/dev/null
jq -e '.[] | select(.section == "general" and .key == "config_strict") | .hot_reload == false' \
    "$test_dir/catalog.json" >/dev/null
jq -e '.[] | select(.section == "general" and .key == "log_level") |
    .hot_reload == true and .has_override == true and .override == "debug"' \
    "$test_dir/catalog.json" >/dev/null

nat_key=middle_proxy_nat_ip
jq -e '[.[] | select(.section == "general" and .key == "middle_proxy_nat_ip")] |
    length == 1 and (.[0] | .type == "string" and .default == "" and
    .hot_reload == false and .has_override == false)' "$test_dir/catalog.json" >/dev/null

_mktemp() { mktemp "$1/tmp.XXXXXX"; }
_expert_parse "$(_expert_find general "$nat_key")"
validator=$EXPERT_P_VALIDATOR
for bad in '' example.org 256.0.0.1 192.0.2.01 192.0.2.1:443 192.0.2.1/32 '2001:::1' '[2001:db8::1]' 'fe80::1%eth0'; do
    if _expert_validate "$validator" "$bad" >/dev/null; then
        echo "Принят неверный адрес: $bad" >&2
        exit 1
    fi
done

cfg="$test_dir/config.toml"
printf '[general]\nmiddle_proxy_nat_ip = "192.0.2.1"\nmiddle_proxy_nat_probe = false\n[server]\nport = 443\n' > "$test_dir/generated"
for ip in 203.0.113.42 2001:db8::42; do
    _expert_validate "$validator" "$ip"
    save_expert_override general "$nat_key" "$ip"
    _expert_needs_restart
    expert_catalog_json | jq -e --arg ip "$ip" '.[] | select(.section == "general" and
        .key == "middle_proxy_nat_ip") | .has_override and .override == $ip' >/dev/null
    if [[ "$ip" == *:* ]]; then
        grep -v '^middle_proxy_nat_ip' "$test_dir/generated" > "$cfg"
    else
        cp "$test_dir/generated" "$cfg"
    fi
    _apply_expert_overrides "$cfg"
    [ "$(grep -c "^$nat_key =" "$cfg")" = 1 ]
    sed -n '/^\[general\]$/,/^\[server\]$/p' "$cfg" | grep -Fxq "$nat_key = \"$ip\""
    grep -Fxq 'middle_proxy_nat_probe = false' "$cfg"
done
delete_expert_override general "$nat_key"
cp "$test_dir/generated" "$cfg"
_apply_expert_overrides "$cfg"
grep -Fxq 'middle_proxy_nat_ip = "192.0.2.1"' "$cfg"
grep -Fxq 'log_level = "debug"' "$cfg"

echo "expert_catalog: ok"
