#!/bin/bash
# Модель конфигурации Telemt 3.5.18. Опционально сверяем парсер релизных бинарников.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
INSTALL_DIR=$d
for lib in utils expert_catalog expert_mode; do source "$repo/lib/$lib.sh"; done
log_error() { echo "$*" >&2; }
log_warn() { echo "$*" >&2; }
_mktemp() { mktemp "$1/override.XXXXXX"; }
engine=3.5.18-70e3ecc
web_engine_version() { echo "$engine"; }
ENGINE_BIN_PATH=''
cat > "$d/base" <<'TOML'
[general]
config_strict = true
[server]
port = 8443
[server.api]
enabled = false
[access.users]
TOML
printf 'test = "%s"\n' "$(openssl rand -hex 16)" >> "$d/base"

apply() {
    cp "$d/base" "$d/config"
    _apply_expert_overrides "$d/config"
}
reject() {
    if apply 2>"$d/error"; then echo "Принята неверная комбинация $1" >&2; exit 1; fi
    grep -q "$1" "$d/error"
    cmp "$d/config" "$d/base"
}
check18() {
    if [ -n "${TELEMT_3518_BIN:-}" ]; then
        (cd "$d"; "$TELEMT_3518_BIN" healthcheck config)
    fi
}

save_expert_override server client_mss_prefix server-hello
reject client_mss_bulk
save_expert_override server client_mss_bulk 1400
reject client_mss
save_expert_override server client_mss 1400
reject client_mss_bulk
save_expert_override server client_mss 1440
reject client_mss_bulk
save_expert_override server client_mss 512
save_expert_override general me_c2me_channel_capacity 64
for prefix in full server-hello 1 256 65535; do
    save_expert_override server client_mss_prefix "$prefix"
    apply
    grep -Fxq "client_mss_prefix = \"$prefix\"" "$d/config"
    grep -Fxq 'me_c2me_channel_capacity = 64' "$d/config"
    check18
done
for bad in 0 65536 -1 hello; do
    if _expert_validate typed:prefix "$bad" >/dev/null 2>&1; then exit 1; fi
done

engine=3.5.17
apply 2>"$d/warning"
grep -q client_mss_prefix "$d/warning"
if grep -q '^client_mss_prefix' "$d/config"; then exit 1; fi
[ "$(get_expert_override_value server client_mss_prefix)" = 65535 ]
if [ -n "${TELEMT_3517_BIN:-}" ]; then
    (cd "$d"; "$TELEMT_3517_BIN" healthcheck config)
fi
engine=v3.5.18
apply
grep -Fxq 'client_mss_prefix = "65535"' "$d/config"
check18

# Per-listener без ip не должен создавать нерабочий вход.
delete_expert_override server client_mss
save_expert_override server.listeners client_mss 2in8
reject server.listeners.client_mss

# Параметр у входа важнее общего. Второй вход без своего MSS наследует общий.
cat >> "$d/base" <<'TOML'
[[server.listeners]]
ip = "127.0.0.1"
port = 8443
[[server.listeners]]
ip = "127.0.0.1"
port = 9443
TOML
apply
check18
save_expert_override server client_mss_bulk 256
reject client_mss_bulk
save_expert_override server client_mss_bulk 1400
save_expert_override server client_mss 1500
reject client_mss_bulk
printf 'client_mss = "512"\n' >> "$d/base"
apply
grep -Fxq 'client_mss = "512"' "$d/config"
check18
# У числового значения в tune также должны остаться кавычки.
for lib in colors settings secrets upstream config detect web binengine selfmask; do
    # shellcheck source=/dev/null
    source "$repo/lib/$lib.sh"
done
CONFIG_DIR=$d/manager; SECRETS_FILE=$d/users; UPSTREAMS_FILE=$d/routes
printf 'alice|%s|1|true|0|0|0|0\n' "$(openssl rand -hex 16)" >"$SECRETS_FILE"
printf 'fixture|direct||||7||true|\n' >"$UPSTREAMS_FILE"
PROXY_DOMAIN=mask.example.org; PROXY_MODE=mtproto; PROXY_BIND_IP=127.0.0.1
WEB_ENABLED=false; ENGINE_BACKEND=binary
web_engine_version() { echo "$engine"; }
engine_current_version() { echo "$engine"; }
proxy_public_host() { echo proxy.example.org; }
draw_header() { :; }
check_root() { :; }
engine_is_mtdd() { return 1; }
_target_is_mtdd() { return 1; }
is_proxy_running() { return 1; }
log_success() { :; }
backup_target_config() { :; }
_mktemp() { mktemp "${1:-$d}/tmp.XXXXXX"; }
MTPROXYL_MODE=manager
clear_all_expert_overrides
tune_prefix() { handle_tune_command set client_mss_prefix "$1"; }
if tune_prefix 256 >"$d/err" 2>&1; then exit 1; fi
grep -q client_mss_bulk "$d/err"
[ ! -s "$_TUNE_FILE" ]
handle_tune_command set client_mss 512
handle_tune_command set client_mss_bulk 1400
tune_prefix 256
for bad in 0 65536 hello; do
    if tune_prefix "$bad" >"$d/err" 2>&1; then exit 1; fi
done
grep -Fxq 'client_mss_prefix|256' "$_TUNE_FILE"

# Отказ на этапе проверки не должен заменять ни настройки, ни рабочий TOML.
(
    load_secrets; load_upstreams
    generate_telemt_config
    cfg=$(engine_config_path)
    grep -Fxq 'client_mss_prefix = "256"' "$cfg"
    grep -q '^alice = ' "$cfg"
    grep -Fxq 'weight = 7' "$cfg"
    cp "$cfg" "$d/live"; cp "$_TUNE_FILE" "$d/previous"
    is_proxy_running() { return 0; }
    read_line() { printf -v "$1" '%s' y; }
    restart_proxy_container() { touch "$d/stopped"; return 1; }
    for args in 'set client_mss_bulk 512' 'set client_mss 8192' 'clear client_mss' 'clear client_mss_bulk'; do
        read -r -a cmd <<< "$args"
        if handle_tune_command "${cmd[@]}" >"$d/err" 2>&1; then
            echo "Неверная настройка принята: $args" >&2; exit 1
        fi
        grep -q 'client_mss' "$d/err"
        [ ! -e "$d/stopped" ]
        cmp "$_TUNE_FILE" "$d/previous"
        cmp "$cfg" "$d/live"
    done
    save_expert_override server client_mss 1100
    if handle_tune_command set client_mss_bulk 1024 >"$d/err" 2>&1; then exit 1; fi
    grep -q 'client_mss' "$d/err"
    [ ! -e "$d/stopped" ]
    cmp "$_TUNE_FILE" "$d/previous"
    delete_expert_override server client_mss
    read_line() { printf -v "$1" '%s' n; }
    tune_prefix 64 >/dev/null
    [ ! -e "$d/stopped" ]
    cmp "$cfg" "$d/live"
    read_line() { printf -v "$1" '%s' y; }
    if tune_prefix 128 >/dev/null 2>&1; then exit 1; fi
    [ -f "$d/stopped" ]
    handle_tune_command clear all
    handle_tune_command list >"$d/list"
    grep -q 'client_mss_prefix' "$d/list"
)

MTPROXYL_MODE=reanimator
DETECTED_MODE=local
DETECTED_CONFIG_PATH=$d/config
cp "$d/base" "$d/config"
if tune_prefix 64 >"$d/err" 2>&1; then exit 1; fi
cmp "$d/base" "$d/config"
sed '/^\[server\]$/a client_mss_bulk = "1400"\nclient_mss = "512"' "$d/base" > "$d/target"
cp "$d/target" "$d/config"
engine=3.5.17
if tune_prefix 64 >"$d/err" 2>&1; then exit 1; fi
grep -q '3.5.18' "$d/err"
cmp "$d/target" "$d/config"
engine=3.5.18
tune_prefix 64
grep -Fxq 'client_mss_prefix = "64"' "$d/config"
check18
echo 'OK telemt 3.5.18'
