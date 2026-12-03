#!/bin/bash
# Привязка двух движков и фронтендов к одному IP, HTTP-01 и восстановление адреса.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d /tmp/mtproxyl-listen.XXXXXX)
trap 'rm -rf "$t"' EXIT
export INSTALL_DIR="$t"
VERSION=test
for lib in colors utils settings detect secrets upstream awg mtdd mtdd_mgr mtdd_web config docker binengine selfmask front api web expert_catalog expert_mode settings_cli nft geoblock install_args; do
    source "$repo/lib/$lib.sh" || true
done
CONFIG_DIR="$t/config"; mkdir -p "$CONFIG_DIR" "$t/web-empty" "$t/cert" "$t/site/.well-known/acme-challenge"
SETTINGS_FILE="$t/settings.conf"; SECRETS_FILE="$t/secrets.conf"; UPSTREAMS_FILE="$t/upstreams.conf"
SUPEREXPERT_FILE="$t/super.toml"; EXPERT_FILE="$t/expert.conf"; _TUNE_FILE="$t/tune.conf"
touch "$t/web-empty/index.html"
SECRET=$(openssl rand -hex 16)
printf 'test|%s|1|true|0|0|0|0\n' "$SECRET" > "$SECRETS_FILE"
_mktemp() { mktemp "${1:-$t}/.tmp.XXXXXX"; }
load_secrets; load_upstreams
MTPROXYL_MODE=manager; ENGINE_BACKEND=binary
PROXY_DOMAIN=mask.example.org; CUSTOM_IP=""; PROXY_BIND_IP=203.0.113.12
PROXY_PORT=443; PROXY_MODE=mtproto; WEB_ENABLED=false
PROXY_API_PORT=29091; PROXY_METRICS_PORT=29090
WEB_DOMAIN=web.example.org; WEB_PUBLIC_PORT=443; WEB_BASE_PATH=""
WEB_DECOY_MODE=empty; WEB_LAYOUT=shared; WEB_FRONTEND=nginx
WEB_LISTEN_ADDR=127.0.0.1; WEB_LISTEN_PORT=15080; WEB_TLS_PORT=15444; WEB_MTPROXY_PORT=15443
SELFMASK_ENABLED=false; SELFMASK_CERT_MODE=letsencrypt
SELFMASK_DOMAIN=mask.example.org; SELFMASK_SITE_DIR="$t/site"
SELFMASK_NGINX_BACKEND_PORT=8444
printf 'challenge-body\n' > "$t/site/.well-known/acme-challenge/probe"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 \
    -subj /CN=web.example.org -addext 'subjectAltName=DNS:mask.example.org,DNS:web.example.org' \
    -keyout "$t/cert/privkey.pem" -out "$t/cert/fullchain.pem" 2>/dev/null
_selfmask_cert_dir() { echo "$t/cert"; }; web_cert_dir() { echo "$t/cert"; }
web_domain_ips() { echo 203.0.113.12; }
web_engine_version() { echo 3.5.17; }; engine_current_version() { echo 3.5.17; }
selfmask_prepare_web_decoy() { :; }
web_mtdd_native_tls() { [ "$ENGINE_KIND" = mtdd ]; }
_selfmask_nginx_access_log() { echo 'access_log off;'; }
_selfmask_panel_proxy_params() { return 1; }
_nginx_conf_needs_stream() { grep -q '^stream {' "$1"; }
_nginx_bin_has_static_stream() { return 0; }
_selfmask_activate_nginx_conf() { cp "$1" "$t/rendered.nginx"; }
FRONT_CADDY_ADMIN="$t/caddy-admin.sock"
SELFMASK_PQ_PREFIX="$t/nginx"; mkdir -p "$t/nginx/conf" "$t/nginx/logs"
MTDD_MGR_DIR="$t/mtdd"; MTDD_MGR_STATE="$t/state"; mkdir -p "$MTDD_MGR_STATE" "$MTDD_MGR_DIR"
MTDD_MGR_TUNE="$t/mtdd/tune.json"; MTDD_MGR_CONFIG="$t/mtdd/config.json"
_mtdd_mgr_route_state() { echo '0|'; }; _mtdd_mgr_upstream_rows() { :; }
# Только синтетические данные; ключи рабочих прокси не читаются.
for engine in telemt mtdd; do
    ENGINE_KIND="$engine"
    for mode in mtproto shared split web split-pp web-split; do
        PROXY_MODE=combined; WEB_ENABLED=true; WEB_LAYOUT=shared; PROXY_PORT=443; PROXY_PROTOCOL=false
        case "$mode" in
            mtproto) PROXY_MODE=mtproto; WEB_ENABLED=false ;;
            split) WEB_LAYOUT=split; PROXY_PORT=8443 ;;
            web) PROXY_MODE=web ;;
            split-pp) WEB_LAYOUT=split; PROXY_PORT=8443; PROXY_PROTOCOL=true ;;
            web-split) PROXY_MODE=web; WEB_LAYOUT=split; PROXY_PORT=8443 ;;
        esac
        name="$engine-$mode"
        mkdir -p "$t/$name"
        if [ "$engine" = mtdd ]; then
            jq -n --arg cert "$t/cert/fullchain.pem" --arg key "$t/cert/privkey.pem" \
                '{direct_fallback_enabled:true,direct_fallback_dcs:[1,2,3,4,5,-1,-2,-3,-4,-5],web:{tls_cert_path:$cert,tls_key_path:$key}}' > "$MTDD_MGR_TUNE"
            _mtdd_mgr_render "$t/$name/engine.json"
        else
            generate_telemt_config
            cp "$(engine_config_path)" "$t/$name/engine.toml"
            python3 - "$t/$name/engine.toml" <<'PY'
import sys,tomllib
c=tomllib.load(open(sys.argv[1],'rb'))
listeners=c['server']['listeners']
assert all(x['ip'] in ('203.0.113.12','127.0.0.1') for x in listeners)
assert c['general']['links']['public_host']=='203.0.113.12'
PY
        fi
        [ "$mode" = mtproto ] && continue
        for FRONT_SERVER in nginx caddy haproxy; do
            if [ "$FRONT_SERVER" = nginx ]; then
                _selfmask_configure_nginx >/dev/null
                cp "$t/rendered.nginx" "$t/$name/nginx.conf"
            else
                _front_context
                case "$FRONT_SERVER" in
                    caddy) _front_caddy_conf > "$t/$name/Caddyfile" ;;
                    haproxy) _front_haproxy_conf > "$t/$name/haproxy.cfg" ;;
                esac
            fi
        done
        FRONT_SERVER=nginx; WEB_FRONTEND=haproxy
        web_haproxy_config > "$t/$name/external.cfg"
        grep -q 'bind 203.0.113.12:443' "$t/$name/external.cfg"
        WEB_FRONTEND=nginx
    done
done
# Выпуск сертификата: перехватываем только внешние действия и certbot.
(
    PROXY_MODE=mtproto; WEB_ENABLED=false; SELFMASK_ENABLED=true
    _selfmask_cert_is_valid() { return 1; }
    _selfmask_cert_bind_dns() { :; }
    _selfmask_open_public_ports() { :; }; _selfmask_install_pq_service() { :; }
    _selfmask_free_ports() { :; }; _selfmask_restore_custom_service() { :; }
    _selfmask_nginx_bin() { command -v true; }
    _front_activate() { :; }
    front_generated_conf() { echo "$t/acme-current.conf"; }
    mkdir() { case "$*" in *"$t"*) command mkdir "$@" ;; esac; return 0; }
    rm() { case "$*" in *"$t"*) command rm "$@" ;; esac; return 0; }
    systemctl() { :; }
    certbot() {
        [[ "$*" = *"certonly --webroot -w $t/site"* ]]
        if [ "$FRONT_SERVER" = nginx ]; then cp "$(_selfmask_generated_pq_conf)" "$t/acme-nginx.conf"
        else cp "$t/acme-current.conf" "$t/acme-$FRONT_SERVER.conf"; fi
    }
    for FRONT_SERVER in nginx caddy haproxy; do _selfmask_obtain_cert >/dev/null; done
)
(
    WEB_DNS_CHECK=true; PROXY_BIND_IP=127.0.0.1
    _selfmask_cert_bind_dns 127.0.0.1
    ! _selfmask_cert_bind_dns 192.0.2.1 2>/dev/null
    ! _selfmask_cert_bind_dns ::1 2>/dev/null
    WEB_DNS_CHECK=false; _selfmask_cert_bind_dns 192.0.2.1
)
_validate_proxy_bind_ip 127.0.0.1
! _validate_proxy_bind_ip '127.0.0.1;true' >/dev/null
! _validate_proxy_bind_ip 0.0.0.0 >/dev/null
! _validate_proxy_bind_ip ::1 >/dev/null
! _validate_proxy_bind_ip 192.0.2.254 >/dev/null
[ "$(get_public_ip)" = 203.0.113.12 ]
[ "$(server_ips)" = 203.0.113.12 ]
SERVER_IPS=all
! server_ips_dynamic server
[ "$(zapret2_ip_match daddr)" = 'ip daddr 203.0.113.12 ' ]
NFT_SCRIPT_FILE="$t/limiter.sh"; NFT_MODE=classic; NFT_SERVER_IP=""
generate_nft_script
grep -q 'ip daddr 203.0.113.12 tcp dport' "$NFT_SCRIPT_FILE"
# Применение адреса и аварийный откат, без перезапуска служб хоста.
(
    ENGINE_KIND=telemt; PROXY_MODE=mtproto; WEB_ENABLED=false
    check_root() { :; }
    _validate_proxy_bind_ip() { :; }; is_proxy_running() { return 0; }
    load_secrets() { :; }; load_upstreams() { :; }; generate_telemt_config() { :; }
    stop_proxy_container() { echo stop >> "$t/transaction"; }
    restart_proxy_container() { echo "start:$PROXY_BIND_IP" >> "$t/transaction"; [ "$PROXY_BIND_IP" != 203.0.113.13 ]; }
    is_port_available() { return 0; }; save_settings() { printf '%s' "$PROXY_BIND_IP" > "$t/setting"; }
    load_nft_settings() { :; }; NFT_ENABLED=false; BLOCKLIST_COUNTRIES=""
    zapret2_in_effect() { return 1; }
    proxy_bind_ip_set 203.0.113.14
    [ "$PROXY_BIND_IP" = 203.0.113.14 ]
    ! proxy_bind_ip_set 203.0.113.13
    [ "$PROXY_BIND_IP" = 203.0.113.14 ]
    [ "$(cat "$t/setting")" = 203.0.113.14 ]
)
python3 "$repo/tests/listen_ip_live.py" "$t"
echo 'OK listen_ip: два движка, фронтенды, HTTP-01, сокеты, правила и откат'
