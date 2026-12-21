#!/bin/bash
set -eo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
INSTALL_DIR=$tmp
SETTINGS_FILE="$tmp/settings.conf"
export GITHUB_RAW=https://example.org
source lib/changes.sh
source lib/panel.sh
PANEL_CONFIG_DIR=$tmp
_CH_PENDING="$tmp/pending"
_mktemp() { mktemp "$1/.test.XXXXXX"; }
log_error() { echo "$*" >&2; }
log_info() { :; }
log_success() { :; }
check_root() { :; }
panel_installed() { :; }
chown() { :; }
systemctl() { :; }
systemd-run() { [ "$timer" = yes ]; }
_change_panel_pid() { echo "$panel_pid"; }
_panel_restart_action() { :; }
PANEL_SELFMASK_ENABLED=false
timer=yes
panel_pid=101
echo "PROXY_PORT='443'" > "$SETTINGS_FILE"
cat > "$tmp/config.toml" <<'EOT'
listen = "127.0.0.1:8080"
base_path = "/old"
[telemt]
listen = "unchanged"
EOT

SUDO_USER=mtproxyl-panel
_change_begin settings
printf "PROXY_PORT='8443'\nPROXY_DOMAIN='example.org'\n" > "$SETTINGS_FILE"
echo "private_user" > "$tmp/secrets.conf"
_change_end 0
changes_show --json | jq -e '.events[0] | .source=="panel" and any(.fields[];.before=="443" and .after=="8443")' >/dev/null
if grep -Eq 'private_user|example.org' "$tmp/.changes/history"; then exit 1; fi
[ "$(stat -c %a "$tmp/.changes/history")" = 600 ]
_change_begin settings
_change_end 0
[ "$(wc -l < "$tmp/.changes/history")" = 1 ]

_change_begin panel
_panel_config_set_access "127.0.0.1:8181" /old
_change_end 0
changes_show --json | jq -e '.events[0].fields==[{key:"Панель.listen",before:"",after:""}]' >/dev/null
_panel_config_set_access "127.0.0.1:8080" /old

timer=no
if _change_panel_guard path /new; then exit 1; fi
[ "$(_panel_config_value base_path)" = /old ]
timer=yes
_change_begin panel
_change_panel_guard path /new
_change_end 0
id=$(jq -r .id "$_CH_PENDING")
[ "$(_panel_config_value base_path)" = /new ]
if _change_panel_resolve confirm "$id"; then exit 1; fi
panel_pid=102
_change_panel_resolve confirm "$id"
_change_end 0
_change_panel_resolve expire "$id"
[ "$(_panel_config_value base_path)" = /new ]
_change_panel_guard path /next
id=$(jq -r .id "$_CH_PENDING")
echo 'other = "preserved"' >> "$tmp/config.toml"
_change_panel_resolve expire "$id"
_change_end 0
[ "$(_panel_config_value base_path)" = /new ]
grep -q preserved "$tmp/config.toml"
grep -q unchanged "$tmp/config.toml"
_change_panel_guard path /next
id=$(jq -r .id "$_CH_PENDING")
_panel_config_set_access "127.0.0.1:8080" /later
if _change_panel_resolve expire "$id"; then exit 1; fi
_change_end 1
[ "$(_panel_config_value base_path)" = /later ]
changes_show --json | jq -e '.events[0].status=="conflict" and .pending==null' >/dev/null
ss() { :; }
_change_begin panel
_change_panel_guard port 8181
_change_end 0
id=$(jq -r .id "$_CH_PENDING")
[ "$(_panel_config_value listen)" = 127.0.0.1:8181 ]
if _change_panel_resolve undo 000000000000000000000000; then exit 1; fi
_change_panel_resolve undo "$id"
_change_end 0
[ "$(_panel_config_value listen)" = 127.0.0.1:8080 ]
changes_show --json | jq -e '.events[0].status=="rollback" and .pending==null' >/dev/null

PANEL_SELFMASK_ENABLED=true
save_panel_selfmask_settings() { :; }
_panel_selfmask_refresh_nginx() { [ "$(_panel_config_value listen)" = 127.0.0.1:8080 ]; }
log_warn() { :; }
if _change_panel_guard port 8181; then exit 1; fi
_change_end 1
[ "$(_panel_config_value listen)" = 127.0.0.1:8080 ]
[ ! -f "$_CH_PENDING" ]
echo 'Panel timer and journal OK'

load_settings() { :; }
load_secrets() { users=1; }
load_upstreams() { routes=1; }
is_proxy_running() { return 0; }
restart_proxy_container() { [ "$users" = 1 ] && [ "$routes" = 1 ] && restarted=yes; }
_change_ready() { :; }
fail_apply() {
    echo "PROXY_PORT='443'" > "$SETTINGS_FILE"
    _CH_WROTE=1
    _CH_EXPECT=$(_change_digest "$SETTINGS_FILE")
    if [ "$1" = concurrent ]; then echo "PROXY_PORT='9443'" > "$SETTINGS_FILE"; fi
    return 1
}
if _change_guard PROXY_PORT fail_apply normal; then exit 1; fi
[ "$restarted" = yes ] && [ "$_CH_RESULT" = rollback ] || exit 1
grep -q 8443 "$SETTINGS_FILE"
restarted=no
if _change_guard PROXY_PORT fail_apply concurrent; then exit 1; fi
[ "$restarted" = no ] && [ "$_CH_RESULT" = conflict ] || exit 1
grep -q 9443 "$SETTINGS_FILE"
echo "Engine rollback OK"

_change_begin settings
if _change_guard PROXY_PORT false; then exit 1; fi
_change_end 1
changes_show --json | jq -e '.events[0] | .status=="error" and .fields[0].key=="PROXY_PORT"' >/dev/null
jq -cn 'range(0;200) | {i:.}' > "$tmp/.changes/history"
_change_event '{"i":200}'
jq -se 'length==200 and .[0].i==1 and .[199].i==200' "$tmp/.changes/history" >/dev/null
echo 'Journal limit OK'

# Два последовательных сохранения из панели и частичное обновление через CLI.
source lib/secrets.sh
SECRETS_FILE="$tmp/secrets.conf"
export VERSION=test
_secret_apply() { :; }
parse_human_bytes() { echo "$1"; }
check_root() { :; }
_require_manager_mode() { :; }
_require_no_superexpert() { :; }
key=$(openssl rand -hex 16)
printf 'sample|%s|123|true|0|0|1234|0|private_note||\n' "$key" > "$SECRETS_FILE"
load_secrets
_change_begin secret
handle_secret_command setlimits sample 25 '' '' ''
_change_end 0
changes_show --json | jq -e '.events[0] | .source=="panel" and .fields==[{key:"Пользователь №1 · Лимит TCP-соединений",before:"без лимита",after:"25"}]' >/dev/null
_change_begin secret
handle_secret_command setlimits sample '' 3 '' ''
_change_end 0
changes_show --json | jq -e '.events[0].fields==[{key:"Пользователь №1 · Лимит IP-адресов",before:"без лимита",after:"3"}]' >/dev/null
grep -q '|true|25|3|1234|' "$SECRETS_FILE"
unset SUDO_USER
_CH_TUI=1
secret_set_limits sample 0 4
changes_show --json | jq -e '.events[0] | .source=="menu" and .total==2 and any(.fields[]; .before=="25" and .after=="без лимита") and any(.fields[]; .before=="3" and .after=="4")' >/dev/null
if grep -Eq "$key|sample|private_note" "$tmp/.changes/history"; then exit 1; fi
echo 'User limits OK'
SECRETS_LABELS[0]=renamed
SECRETS_RATE[0]=500:1000
SECRETS_NOTES[0]=hidden_note
SECRETS_EXPIRES[0]=2027-01-01
save_secrets
changes_show --json | jq -e '.events[0] | .total==5 and any(.fields[]; .key|endswith("Переименован")) and any(.fields[]; .after=="1000")' >/dev/null
if grep -Eq 'renamed|hidden_note' "$tmp/.changes/history"; then exit 1; fi
echo 'User fields OK'
load_secrets
[ "${SECRETS_LABELS[0]}" = renamed ] && [ "${SECRETS_RATE[0]}" = 500:1000 ] || exit 1
[ "${SECRETS_NOTES[0]}" = hidden_note ] && [ "${SECRETS_EXPIRES[0]}" = 2027-01-01 ] || exit 1
