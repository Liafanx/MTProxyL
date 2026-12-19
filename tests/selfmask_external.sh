#!/bin/bash
# Внешние PEM и лимиты nginx на ноде без DNS. Все записи в тестовом каталоге.
set -eo pipefail
cd "$(dirname "$0")/.."
tmpdir=$(mktemp -d)
trap 'rm -rf -- "$tmpdir"' EXIT
INSTALL_DIR="$tmpdir/install"; CONFIG_DIR="$tmpdir/config"; SETTINGS_FILE="$INSTALL_DIR/settings.conf"
VERSION=test
mkdir -p "$INSTALL_DIR" "$CONFIG_DIR" "$tmpdir"/{pem,nginx/conf,nginx/logs,site}
for f in lib/*.sh; do source "$f" >/dev/null 2>&1 || :; done
_mktemp() { mktemp "$1/.tmp.XXXXXXXX"; }
mint() {
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 \
        -subj /CN=mask.example.org -addext subjectAltName=DNS:mask.example.org \
        -keyout "$tmpdir/pem/privkey.pem" -out "$tmpdir/pem/fullchain.pem" 2>/dev/null
}
fail() { echo "FAIL $*" >&2; exit 1; }
args=(--mode manager --engine mtdd --proxy-mode mtproto --sni mask.example.org --mask on
      --selfmask mask.example.org --front nginx --mtdd-own-tls yes
      --selfmask-cert external --selfmask-cert-dir "$tmpdir/pem"
      --nginx-worker-connections 16384 --nginx-worker-rlimit-nofile 65536)
parse() {
    source lib/install_args.sh
    _install_args_parse "$@" && _install_args_validate
}
reject() { if (parse "$@") >/dev/null 2>&1; then fail "unexpected success: $*"; fi; }
reject "${args[@]}"
mint
cp "$tmpdir/pem/privkey.pem" "$tmpdir/other"
mint
reject "${args[@]}" --nginx-worker-connections '12;'
reject "${args[@]}" --nginx-worker-connections 0
reject "${args[@]}" --nginx-worker-rlimit-nofile 8192
reject "${args[@]}" --selfmask-cert selfsigned
reject --selfmask mask.example.org --selfmask-cert external
reject --selfmask other.example.org --selfmask-cert external --selfmask-cert-dir "$tmpdir/pem"
reject --nginx-worker-connections 4096 --selfmask mask.example.org --front caddy
parse "${args[@]}"
_install_args_nginx_limits
SELFMASK_PQ_PREFIX="$tmpdir/nginx"
SELFMASK_SITE_DIR="$tmpdir/site"
PROXY_DOMAIN=mask.example.org; ENGINE_KIND=mtdd; MTPROXYL_NONINTERACTIVE=true
NGINX_CUSTOM_ENABLED=false; WEB_ENABLED=false; PROXY_MODE=mtproto
MTPROXYL_MODE=manager; PROXY_PORT=443
check_root() { :; }; selfmask_supported_os() { return 0; }
_selfmask_install_deps() { :; }; _selfmask_install_pq_nginx() { :; }
_selfmask_deploy_site() { :; }; _selfmask_restore_port80_holders() { :; }
_selfmask_check_dns() { fail DNS; }; certbot() { fail certbot; }
_selfmask_setup_renewal() { fail renewal; }
_selfmask_generate_selfsigned_cert() { fail selfsigned; }
_selfmask_activate_nginx_conf() {
    cp "$1" "$tmpdir/result"
    grep -qx '    worker_connections 16384;' "$1" || fail connections
    grep -qx 'worker_rlimit_nofile 65536;' "$1" || fail nofile
    if [ -x /opt/mtproxyl-nginx/sbin/nginx ]; then
        /opt/mtproxyl-nginx/sbin/nginx -t -p "$tmpdir/nginx/" -c "$1" || fail nginx
    fi
}
selfmask_verify() { :; }; is_proxy_running() { return 1; }
auto_set_fake_cert_len() { [ "$2" = "$tmpdir/pem/fullchain.pem" ] || fail cert; }
mtdd_own_tls_command() { [ "$1" = on ] || fail own; MTDD_OWN_TLS=true; save_settings; }
mtdd_supports() { return 0; }
mtdd_web_direct_sync_cert() { [ "$2" = own ] || fail sync; }
_selfmask_setup_finish() { :; }
_install_args_sites
! grep -Eq 'listen .*80[ ;]' "$tmpdir/result" || fail HTTP
grep -Fq "$tmpdir/pem/fullchain.pem" "$tmpdir/result"
SELFMASK_CERT_MODE=letsencrypt; SELFMASK_CERT_DIR=""
NGINX_WORKER_CONNECTIONS=; NGINX_WORKER_RLIMIT_NOFILE=
load_settings
[ "$(_selfmask_cert_dir)" = "$tmpdir/pem" ]
[ "$NGINX_WORKER_CONNECTIONS:$NGINX_WORKER_RLIMIT_NOFILE" = 16384:65536 ]
mtdd_own_tls_active
selfmask_apply
for ENGINE_KIND in telemt mtdd; do
    _selfmask_refresh_after_engine_switch
    _selfmask_configure_nginx
done
WEB_ENABLED=true; WEB_DOMAIN=web.example.org; WEB_FRONTEND=nginx; PROXY_MODE=combined
[ "$(web_cert_dir)" = "/etc/letsencrypt/live/web.example.org" ]
front_needs_http80
(
    _selfmask_obtain_cert() { [ "$SELFMASK_CERT_MODE:$SELFMASK_DOMAIN" = letsencrypt:web.example.org ]; }
    _web_obtain_cert
    web_own_cert_dir() { echo "$tmpdir/web"; }
    mkdir -p "$tmpdir/web"
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 \
        -subj /CN=web.example.org -keyout "$tmpdir/web/privkey.pem" -out "$tmpdir/web/fullchain.pem" 2>/dev/null
    WEB_LAYOUT=shared; MTDD_WEB_DIRECT=true
    _selfmask_configure_nginx
    grep -Fq "$tmpdir/web/fullchain.pem" "$tmpdir/result"
    grep -Fq "$tmpdir/pem/fullchain.pem" "$tmpdir/result"
)
WEB_ENABLED=false
cp "$tmpdir/result" "$tmpdir/before"
cp "$tmpdir/other" "$tmpdir/pem/privkey.pem"
reject "${args[@]}"
if selfmask_apply >/dev/null 2>&1; then fail mismatch; fi
cmp "$tmpdir/result" "$tmpdir/before"
echo 'OK selfmask_external'
