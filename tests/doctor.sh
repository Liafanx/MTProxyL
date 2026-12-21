#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source lib/doctor.sh
source lib/backup.sh
log_error() { echo "$*" >&2; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
INSTALL_DIR=$tmp
BACKUP_DIR=$tmp
VERSION=1.8.33
tar() { if [ "${fail_tar:-false}" = true ]; then return 1; fi; command tar "$@"; }
PROXY_PORT=443
TELEMT_MIN_VERSION=3.5.13
MTDD_MGR_CURRENT_MIN_VERSION=1.0.1
SECRETS_ENABLED=(true false)
SECRETS_LABELS=(private_user private_2)
SELFMASK_DOMAIN=example.org
panel_installed() { return 1; }
ss() { printf 'LISTEN 0 128 *:443 *:*\n'; }
engine_config_path() { echo "$tmp/config"; }
mtdd_mgr_active() { [ "${engine:-}" = mtdd ]; }
mtdd_mgr_version() { echo 1.0.3; }
engine_is_binary() { return 1; }
_version_ge() { return 0; }
mtproto_is_enabled() { [ "${PROXY_MODE:-}" != web ]; }
web_is_only_mode() { ! mtproto_is_enabled; }
web_is_enabled() { [ "${WEB_ENABLED:-}" = true ]; }
web_is_reanimator() { [ "${MTPROXYL_MODE:-}" = reanimator ]; }
web_frontend_has_haproxy() { return 0; }
web_domain() { echo example.org; }
web_dns_check_disabled() { return 0; }
mtdd_web_direct_active() { return 1; }
web_layout_is_split() { return 1; }
web_public_port() { echo 443; }
_toml_get_string_in_section() { echo 443; }
is_proxy_running() { return 0; }
dc_status_json() { echo '{"verdict":"off","error":"private_error"}'; }
echo 'port = 443' > "$tmp/config"
result=$(doctor_run --json)
! grep -Eq 'private_|example.org' <<< "$result" || exit 1
jq -e 'any(.checks[]; .title=="TCP 443" and .status=="ok") and any(.checks[]; .title=="Дата-центры" and .status=="skip")' <<< "$result" >/dev/null
if doctor_run --fix 2>/dev/null; then exit 1; fi
_doctor_resource disk 9 hint | grep -q warn
_doctor_resource disk 10 hint | grep -q ok
listeners=443
_doctor_listener group 8443 | grep -q error
engine=mtdd PROXY_MODE=web WEB_ENABLED=true
echo '{"proxy_port":15443}' > "$tmp/config"
doctor_run --json | jq -e 'any(.checks[]; .title=="Конфигурация" and .status=="ok") and all(.checks[]; .title!="TCP 443")' >/dev/null
echo '{"proxy_port":443}' > "$tmp/config"
doctor_run --json | jq -e 'any(.checks[]; .title=="Конфигурация" and .status=="warn")' >/dev/null
MTPROXYL_MODE=reanimator WEB_ENABLED=false PROXY_MODE=mtproto DETECTED_PORT=8443
doctor_run --json | jq -e 'any(.checks[]; .title=="TCP 8443" and .status=="error") and all(.checks[]; .title!="Пользователи")' >/dev/null
TOOLS_ONLY=true
doctor_run --json | jq -e 'all(.checks[]; .title!="Дата-центры")' >/dev/null

name=mtproxyl-20261221-100000.tar.gz
mkdir -p "$tmp/warp"
echo "PROXY_PORT='443'" > "$tmp/settings.conf"
echo "PRIVATE_USER" > "$tmp/secrets.conf"
touch "$tmp/warp/account.json"
command tar czf "$tmp/$name" -C "$tmp" settings.conf secrets.conf warp/account.json warp/account.json
echo "PROXY_PORT='8443'" > "$tmp/settings.conf"
result=$(backup_verify_json "$name")
jq -e '.changes==["PROXY_PORT"] and .users==1 and .upstreams==null' <<< "$result" >/dev/null
! grep -Eq 'PRIVATE_USER|443' <<< "$(jq 'del(.digest)' <<< "$result")" || exit 1
grep -q 8443 "$tmp/settings.conf"
if backup_verify_json "../$name"; then exit 1; fi
truncate -s -6 "$tmp/$name"
if backup_verify_json "$name"; then exit 1; fi
ln -s settings.conf "$tmp/expert.conf"
command tar czf "$tmp/$name" -C "$tmp" settings.conf expert.conf
if backup_verify_json "$name"; then exit 1; fi
echo 'Doctor OK'
STATS_DIR=$tmp/relay_stats
GEOBLOCK_CACHE_DIR=$tmp/geoblock
_mktemp() { mktemp "$tmp/meta.XXXXXX"; }
log_success() { :; }
log_error() { :; }
rm "$tmp/expert.conf"
new=$(create_backup)
[ "$(command tar tzf "$new" | grep -cx 'warp/account.json')" = 1 ]
[ "$(stat -c %a "$new")" = 600 ]
backup_verify_json "${new##*/}" | jq -e '.changes==[]' >/dev/null
before=$(cksum "$new")
fail_tar=true
if create_backup; then exit 1; fi
[ "$(cksum "$new")" = "$before" ]
echo 'Backup verification OK'
fail_tar=false
read_line() { printf -v "$1" '%s' y; }
YELLOW="" BOLD="" NC=""
log_info() { :; }
create_backup() { return 1; }
log_error() { echo "$*"; }
msg=$(restore_backup "$new" || :)
[[ "$msg" == *"Восстановление отменено"* ]]
echo 'Restore guard OK'
