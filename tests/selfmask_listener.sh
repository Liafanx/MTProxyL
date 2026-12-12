#!/bin/bash
# Настоящий HTTPS и отложенный запуск TCP-входа в отдельной сети.
set -euo pipefail
for tool in curl openssl socat ip unshare; do
    command -v "$tool" >/dev/null || { echo "SKIP: $tool"; exit 0; }
done
if [ "$EUID" != 0 ] || ! unshare -n true 2>/dev/null; then
    echo 'SKIP: нужен доступ к сетевым пространствам'
    exit 0
fi
repo=$(cd "$(dirname "$0")/.." && pwd)
exec unshare -n bash -eu -o pipefail -s "$repo" <<'NET'
export LC_ALL=C
ip link set lo up
INSTALL_DIR="$1"
source "$1/lib/selfmask.sh"
t=$(mktemp -d)
trap 'kill $(jobs -pr) 2>/dev/null || true; wait || true; rm -rf "$t"' EXIT
log_success(){ echo "OK $*"; }
log_warn(){ echo "WARN $*"; }
log_info(){ echo "INFO $*"; }
web_is_only_mode(){ return 1; }
SELFMASK_DOMAIN=example.org
SELFMASK_CERT_MODE=letsencrypt
export CURL_CA_BUNDLE="$t/cert.pem"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 \
    -subj /CN=example.org -addext subjectAltName=DNS:example.org \
    -keyout "$t/key.pem" -out "$CURL_CA_BUNDLE" 2>/dev/null
openssl s_server -quiet -www -accept 127.0.0.1:8444 -key "$t/key.pem" -cert "$CURL_CA_BUNDLE" >"$t/tls.log" 2>&1 &
# В изолированной сети заменяем только DNS. Локальный --resolve оставляем как есть.
curl(){
    if [[ " $* " == *' --resolve '* ]]; then command curl "$@"
    else command curl "$@" --resolve "$SELFMASK_DOMAIN:$PROXY_PORT:${test_ip:-127.0.0.2}"; fi
}
command curl -q --noproxy '*' -fs --retry 3 --retry-connrefused --resolve example.org:8444:127.0.0.1 \
    -o /dev/null -w 'backend HTTP %{http_code}\n' https://example.org:8444/
for PROXY_PORT in 443 37412; do
    (sleep 1.4; exec socat TCP4-LISTEN:"$PROXY_PORT",reuseaddr,fork TCP4:127.0.0.1:8444 2>"$t/socat-$PROXY_PORT.log") &
    out=$(_selfmask_verify_public_listener) || { echo "$out"; exit 1; }
    grep -q "OK Вход прокси example.org:$PROXY_PORT отвечает (HTTP 200" <<<"$out"
    echo "$out"
done
SELFMASK_DOMAIN=wrong.example.org
if out=$(_selfmask_verify_public_listener); then exit 1; fi
grep -q "HTTP 000" <<<"$out"
grep -qi "certificate" <<<"$out"
SELFMASK_DOMAIN=example.org
test_ip=192.0.2.1
out=$(_selfmask_verify_public_listener)
grep -q 'OK Вход прокси локально' <<<"$out"
grep -q 'WARN Внешний запрос' <<<"$out"
PROXY_PORT=10443
if out=$(_selfmask_verify_public_listener); then exit 1; fi
grep -q 'WARN Локальный вход 127.0.0.1:10443' <<<"$out"
grep -q 'HTTP 000' <<<"$out"
echo 'OK delayed listener, local fallback, closed port'
NET
