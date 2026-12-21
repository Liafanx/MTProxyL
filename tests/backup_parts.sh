#!/bin/bash
set -eo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
INSTALL_DIR=$tmp/data
BACKUP_DIR=$tmp/archives
STATS_DIR=$tmp/stats
GEOBLOCK_CACHE_DIR=$tmp/geo
export VERSION="test"
mkdir -p "$INSTALL_DIR/availability" "$BACKUP_DIR"
source lib/backup.sh
_mktemp() { mktemp "$tmp/meta.XXXXXX"; }
log_error() { echo "$*" >&2; }
log_info() { :; }
log_success() { :; }
check_root() { :; }
_require_manager_mode() { :; }
_require_no_superexpert() { :; }
read_line() { printf -v "$1" '%s' y; }
json_escape() { printf %s "$1"; }
is_proxy_running() { true; }
load_secrets() { users=1; }
load_upstreams() { routes=1; }
reload_proxy_config() { [ "$users$routes" = 11 ] && ! grep -q rejected "$INSTALL_DIR/upstreams.conf"; }
pw=$(openssl rand -hex 16)
echo "PROXY_PORT='443'" > "$INSTALL_DIR/settings.conf"
printf 'sample|%s|123|true|25|3|0|0|private_note||\n' "$(openssl rand -hex 16)" > "$INSTALL_DIR/secrets.conf"
echo 'direct|direct||||10||true|' > "$INSTALL_DIR/upstreams.conf"
echo '{}' > "$INSTALL_DIR/availability/last.json"
printf '%s\n%s\n' "$pw" "$pw" | backup_create_encrypted --stdin
name=$(list_backups_json | jq -er '.[0].name|select(endswith(".enc"))')
[ "$(stat -c %a "$BACKUP_DIR/$name")" = 600 ]
echo "PROXY_PORT='8443'" > "$INSTALL_DIR/settings.conf"
echo 'current' > "$INSTALL_DIR/secrets.conf"
echo 'untouched' > "$INSTALL_DIR/upstreams.conf"
echo '{"current":true}' > "$INSTALL_DIR/availability/last.json"
if backup_verify_json "$name" <<< wrong; then exit 1; fi
result=$(backup_verify_json "$name" <<< "$pw")
jq -e '.changes==["PROXY_PORT"] and .users==1 and .upstreams==1 and (.parts|length)==3' <<< "$result" >/dev/null
if grep -Eq 'sample|private_note|direct' <<< "$result"; then exit 1; fi
id=$(jq -er .digest <<< "$result")
if handle_restore_command --checked users "$name" <<< $'wrong\nwrong'; then exit 1; fi
if handle_restore_command --checked users "$name" <<< "$id"$'\nwrong'; then exit 1; fi
grep -qx current "$INSTALL_DIR/secrets.conf"
handle_restore_command --checked users "$name" <<< "$id"$'\n'"$pw"
grep -q '|25|3|' "$INSTALL_DIR/secrets.conf"
grep -q 8443 "$INSTALL_DIR/settings.conf"
grep -qx untouched "$INSTALL_DIR/upstreams.conf"
grep -q current "$INSTALL_DIR/availability/last.json"
[ "$(stat -c %a "$INSTALL_DIR/secrets.conf")" = 600 ]
[ "$(find "$BACKUP_DIR" -name '*.tar.gz'|wc -l)" = 1 ]
[ -z "$(find "$INSTALL_DIR" "$BACKUP_DIR" -name '.restore.*' -o -name '.encrypt.*')" ]
echo 'Encrypted preview and selective restore OK'
if handle_restore_command --checked users "$name" <<< "$(printf '%064d' 0)"$'\n'"$pw"; then exit 1; fi
if handle_restore_command --only unknown "$BACKUP_DIR/$name"; then exit 1; fi
original="$tmp/ordinary.tar.gz"
mkdir "$tmp/fixture"
echo "PROXY_PORT='80'" > "$tmp/fixture/settings.conf"
echo 'rejected|direct||||10||true|' > "$tmp/fixture/upstreams.conf"
tar czf "$original" -C "$tmp/fixture" settings.conf upstreams.conf
if handle_restore_command --only users "$original"; then exit 1; fi
sleep 1
if handle_restore_command --only upstreams "$original"; then exit 1; fi
grep -qx untouched "$INSTALL_DIR/upstreams.conf"
sleep 1
handle_restore_command --only availability "$BACKUP_DIR/$name" <<< "$pw"
grep -qx '{}' "$INSTALL_DIR/availability/last.json"
grep -qx untouched "$INSTALL_DIR/upstreams.conf"
sleep 1
handle_restore_command --only upstreams "$BACKUP_DIR/$name" <<< "$pw"
grep -q '^direct|' "$INSTALL_DIR/upstreams.conf"
grep -q 8443 "$INSTALL_DIR/settings.conf"
[ -z "$(find "$INSTALL_DIR" "$BACKUP_DIR" -name '.restore.*' -o -name '.encrypt.*')" ]
echo 'Changed, missing, failed and successful sections OK'

# Полное восстановление с тестовыми службами.
export SETTINGS_FILE="$INSTALL_DIR/settings.conf" SECRETS_FILE="$INSTALL_DIR/secrets.conf"
_warp_account() { echo "$INSTALL_DIR/warp/account.json"; }
_warp_state() { echo "$INSTALL_DIR/warp/state.json"; }
_warp_health_file() { echo "$INSTALL_DIR/warp/health.json"; }
load_settings() { :; }
load_detect_settings() { :; }
load_nft_settings() { :; }
availability_history_compact() { :; }
shaping_config() { echo '{"enabled":false}'; }
shaping_stop_runtime() { :; }
geoblock_remove_service() { :; }
engine_clear_other_carrier() { :; }
install_autostart_unit() { :; }
engine_backend_title() { echo test; }
proxy_transport_mode_title() { echo test; }
web_is_enabled() { return 1; }
_backup_apply_restored_runtime() { [ "$users$routes" = 11 ]; }
users=0 routes=0
sleep 1
handle_restore_command --checked all "$name" <<< "$id"$'\n'"$pw" >/dev/null
grep -qx "PROXY_PORT='443'" "$SETTINGS_FILE"
grep -q '|25|3|' "$SECRETS_FILE"
echo 'Full encrypted restore OK'
