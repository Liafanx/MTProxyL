#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
INSTALL_DIR=/nonexistent
source "$repo/lib/front.sh"
source "$repo/lib/web.sh"
source "$repo/lib/selfmask.sh"

WEB_ENABLED=true
WEB_FRONTEND=nginx
WEB_LAYOUT=shared
WEB_DOMAIN=web.example.com
WEB_TLS_PORT=15444
WEB_LISTEN_PORT=15080
WEB_DECOY_MODE=empty
SELFMASK_DOMAIN=mask.example.com
SELFMASK_SITE_DIR=/var/www/my-mask-site
SELFMASK_NGINX_BACKEND_PORT=8444

server=$(web_nginx_http_server /tmp/test-cert)
[[ "$server" == *'listen 127.0.0.1:15444 ssl proxy_protocol;'* ]]
[[ "$server" == *'proxy_pass http://127.0.0.1:15080;'* ]]

log_warn() { printf '%s\n' "$*"; }
log_info() { printf '%s\n' "$*"; }
notice=$(_selfmask_web_decoy_notice)
[[ "$notice" == *'пустую заглушку'* ]]
[[ "$notice" == *'WEB_DECOY_MODE static_directory'* ]]
[[ "$notice" == *'/var/www/my-mask-site'* ]]

WEB_DECOY_MODE=static_directory
[[ -z "$(_selfmask_web_decoy_notice)" ]]
decoy=$(_web_decoy_toml)
[[ "$decoy" == *'mode = "static_directory"'* ]]
[[ "$decoy" == *'directory = "/var/www/my-mask-site"'* ]]

echo 'Selfmask and WEB decoy routing: OK'

source "$repo/lib/utils.sh"
PROXY_BIND_IP=
if grep -q '[[:xdigit:]]' /proc/net/if_inet6 2>/dev/null; then
    web_nginx_ipv6_available
fi
web_nginx_ipv6_available() { return 0; }
[[ "$(web_nginx_public_listen 80 default_server)" == *'listen [::]:80 default_server;'* ]]
stream=$(web_nginx_stream_block)
[[ "$stream" == *'listen 443;'* && "$stream" == *'listen [::]:443;'* ]]
server=$(web_nginx_http_server /tmp/test-cert)
[[ "$server" != *'[::]'* ]]
WEB_LAYOUT=split
server=$(web_nginx_http_server /tmp/test-cert)
[[ "$server" == *'listen [::]:443 ssl;'* && "$server" == *'listen [::]:443 ssl default_server;'* ]]
PROXY_BIND_IP=192.0.2.1
[[ "$(web_nginx_public_listen 80)" == 'listen 192.0.2.1:80;' ]]
[[ "$(web_nginx_http_server /tmp/test-cert)" != *'[::]'* ]]
PROXY_BIND_IP=
web_nginx_ipv6_available() { return 1; }
[[ "$(web_nginx_public_listen 443 ssl)" == 'listen 443 ssl;' ]]
echo 'nginx IPv4 and IPv6 listeners: OK'
