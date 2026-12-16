#!/bin/bash
# Первая установка из панели и терминала: реальные конфиги, готовность и отказы.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d /tmp/mtproxyl-selfmask-apply.XXXXXX)
nginx_pid=''
cleanup() {
    [ -z "$nginx_pid" ] || kill "$nginx_pid" 2>/dev/null || true
    [ -z "$nginx_pid" ] || wait "$nginx_pid" 2>/dev/null || true
    rm -rf "$t"
}
trap cleanup EXIT
INSTALL_DIR="$t"; CONFIG_DIR="$t/config"; SETTINGS_FILE="$t/settings.conf"; VERSION=test
mkdir -p "$CONFIG_DIR" "$t/cert" "$t/web-cert" "$t/site" "$t/nginx/conf" "$t/nginx/logs"
for lib in colors utils settings detect secrets selfmask front web; do source "$repo/lib/$lib.sh" || true; done
SELFMASK_PQ_PREFIX="$t/nginx"
SELFMASK_DOMAIN=mask.example.org; WEB_DOMAIN=web.example.org
SELFMASK_SITE_DIR="$t/site"; SELFMASK_SITE_SOURCE=stub; SELFMASK_CERT_MODE=selfsigned
SELFMASK_NGINX_BACKEND_PORT=$(python3 - <<'PY'
import socket
with socket.socket() as s:
    s.bind(('127.0.0.1',0));print(s.getsockname()[1])
PY
)
NGINX_CUSTOM_ENABLED=false; PANEL_SELFMASK_ENABLED=false
WEB_FRONTEND=nginx; WEB_DECOY_MODE=empty; WEB_LAYOUT=shared; PROXY_MODE=combined
PROXY_PORT=443; MTPROXYL_NONINTERACTIVE=true
printf 'selfmask-apply-test\n' > "$t/site/index.html"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 \
    -subj /CN=mask.example.org -keyout "$t/cert/privkey.pem" -out "$t/cert/fullchain.pem" 2>/dev/null
cp "$t/cert/"*.pem "$t/web-cert/"
nginx_bin=/opt/mtproxyl-nginx/sbin/nginx
_selfmask_cert_dir() { echo "$t/cert"; }
web_cert_dir() { echo "$t/web-cert"; }
_selfmask_nginx_access_log() { echo 'access_log off;'; }
check_root() { :; }; selfmask_supported_os() { return 0; }
_selfmask_install_deps() { echo deps >> "$t/trace"; }
_selfmask_install_pq_nginx() { :; }
_selfmask_deploy_site() { :; }
_selfmask_generate_selfsigned_cert() { :; }
_selfmask_obtain_cert() { :; }
_selfmask_setup_renewal() { :; }
_selfmask_handoff_cert_to_panel() { :; }
_selfmask_restore_port80_holders() { :; }
_selfmask_web_decoy_notice() { :; }
_selfmask_show_links_tail() { :; }
_selfmask_activate_nginx_conf() {
    cp "$1" "$t/active.conf"
    if [ -x "$nginx_bin" ]; then
        "$nginx_bin" -t -p "$t/nginx/" -c "$t/active.conf" > "$t/nginx-check.log" 2>&1 || { cat "$t/nginx-check.log"; return 1; }
    fi
}
front_configure_alt() {
    _front_context || return 1
    [ "$_FC_SELFMASK" = true ] && [ "$_FC_CERT_DIR" = "$t/cert" ] || return 1
    case "$FRONT_SERVER" in
        caddy) _front_caddy_conf > "$t/active.conf" ;;
        haproxy) _front_haproxy_conf > "$t/active.conf" ;;
    esac
}
manager_apply=$(declare -f _selfmask_apply_mtproxyl_settings)
_selfmask_apply_mtproxyl_settings() {
    [ "$SELFMASK_ENABLED" = false ] || return 1
    case "$FRONT_SERVER" in
        nginx) grep -q "listen 127.0.0.1:${SELFMASK_NGINX_BACKEND_PORT} ssl" "$t/active.conf" ;;
        caddy) grep -q "https://${SELFMASK_DOMAIN}:${SELFMASK_NGINX_BACKEND_PORT}" "$t/active.conf" ;;
        haproxy) grep -q 'frontend mtproxyl_selfmask' "$t/active.conf" ;;
    esac || return 1
    SELFMASK_ENABLED=true
    echo applied >> "$t/trace"
}
verify_ok=true
selfmask_verify() { echo verify >> "$t/trace"; [ "$verify_ok" = true ]; }
for FRONT_SERVER in nginx caddy haproxy; do
    for WEB_ENABLED in false true; do
        for SELFMASK_CERT_MODE in selfsigned letsencrypt; do
            for command in selfmask_setup selfmask_apply; do
                SELFMASK_ENABLED=false; : > "$t/trace"
                "$command" > "$t/out" 2>&1 || { cat "$t/out"; exit 1; }
                [ "$(tr '\n' ' ' < "$t/trace")" = 'deps applied verify ' ]
                [ "${SELFMASK_CONFIGURE_ACTIVE:-false}" = false ]
            done
        done
    done
done
SELFMASK_CERT_MODE=selfsigned
# При установке own_tls вход прокси проверяется после настройки движка.
SELFMASK_ENABLED=false; WEB_ENABLED=false; : > "$t/trace"
selfmask_setup --defer-verify > "$t/out" 2>&1
[ "$(tr '\n' ' ' < "$t/trace")" = 'deps applied ' ]
_selfmask_setup_finish >> "$t/out" 2>&1
[ "$(tr '\n' ' ' < "$t/trace")" = 'deps applied verify ' ]
# Конфликт доменов shared отклоняется до установки пакетов и записи конфига.
FRONT_SERVER=nginx; SELFMASK_ENABLED=false; WEB_ENABLED=true; SELFMASK_DOMAIN="$WEB_DOMAIN"
for command in selfmask_apply selfmask_setup; do
    : > "$t/trace"
    if "$command" > "$t/out" 2>&1; then echo 'FAIL shared domain accepted'; exit 1; fi
    [ ! -s "$t/trace" ] && [ "$SELFMASK_ENABLED" = false ]
done
SELFMASK_DOMAIN=mask.example.org; WEB_ENABLED=false
# Проверка готовности не может закончиться сообщением об успешной установке.
verify_ok=false
for command in selfmask_apply selfmask_setup; do
    SELFMASK_ENABLED=false
    if "$command" > "$t/out" 2>&1; then echo 'FAIL failed verify accepted'; exit 1; fi
    ! grep -q 'Selfmask настроен' "$t/out"
done
# Запуск отдельного nginx с созданным конфигом без изменения служб стенда.
if [ -x "$nginx_bin" ]; then
    "$nginx_bin" -p "$t/nginx/" -c "$t/active.conf" \
        -g "daemon off; pid $t/nginx.pid; error_log stderr;" > "$t/nginx-live.log" 2>&1 &
    nginx_pid=$!
    ready=false
    for _ in {1..30}; do
        if page=$(curl -sk --noproxy '*' --max-time 1 --resolve "${SELFMASK_DOMAIN}:${SELFMASK_NGINX_BACKEND_PORT}:127.0.0.1" \
            "https://${SELFMASK_DOMAIN}:${SELFMASK_NGINX_BACKEND_PORT}/"); then
            [ "$page" = selfmask-apply-test ] && ready=true && break
        fi
        sleep .1
    done
    [ "$ready" = true ] || { cat "$t/nginx-live.log"; exit 1; }
fi
# Отдельный процесс панели загружает пользователей и маршруты до перезапуска.
(
    eval "$manager_apply"
    MTPROXYL_MODE=manager; WEB_ENABLED=false
    SECRETS_LABELS=(); UPSTREAM_NAMES=()
    is_proxy_running() { return 0; }
    load_secrets() { SECRETS_LABELS=(alice bob); }
    load_upstreams() { UPSTREAM_NAMES=(direct donor); }
    save_settings() { :; }
    auto_set_fake_cert_len() { :; }
    restart_proxy_container() {
        [ "${SECRETS_LABELS[*]}" = 'alice bob' ] && [ "${UPSTREAM_NAMES[*]}" = 'direct donor' ]
    }
    _selfmask_apply_mtproxyl_settings > "$t/manager-apply.log" 2>&1
)
echo 'OK selfmask_apply: first setup/apply, nginx/Caddy/HAProxy, shared guard, failed readiness, live HTTPS'
