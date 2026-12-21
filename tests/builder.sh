#!/bin/bash
set -eo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export INSTALL_DIR=$tmp
for lib in colors utils settings nft zapret2 mtdd mtdd_mgr secrets web web_hosts binengine install_args builder; do
    # shellcheck source=/dev/null
    source "lib/$lib.sh" || [[ $lib == colors ]]
done
load_settings() { echo "load_settings" >>"$tmp/unsafe"; }
load_secrets() { echo "load_secrets" >>"$tmp/unsafe"; }
run_installer_args() { echo "install" >>"$tmp/unsafe"; }
mtdd_unit_exists() { echo "unit" >>"$tmp/unsafe"; }
cli() { handle_builder_command --json <<<"$1"; }
reject() {
    if cli "$1" >"$tmp/out" 2>"$tmp/error"; then echo "Принято: $1"; exit 1; fi
    [[ ! -s $tmp/out && -s $tmp/error ]]
}
if [[ ${1:-} == --json ]]; then
    handle_builder_command --json
    [[ ! -e $tmp/unsafe ]]
    exit
fi
cmd=$(cli '{}' | jq -er '.command')
[[ $cmd == *'--branch main -- --mode manager --engine binary --proxy-mode mtproto --port 443 --zapret2 v3.1 --syn-limiter off'* ]]
[[ $cmd != *--force* && $cmd != *--secret* ]]
cmd=$(cli '{"engine":"mtdd","branch":"dev","sni":"example.org","selfmask-cert":"selfsigned","mtdd-own-tls":"yes","fix":"v6"}' | jq -er '.command')
bash -n <<<"$cmd"
# Проверяем команду без сети. Скачивание подменено локальным регистратором аргументов.
curl() {
    [[ $1 == -fsSL && $2 == https://raw.githubusercontent.com/Liafanx/MTProxyL/dev/install.sh && $3 == -o ]] || return 1
    printf '%s\n' 'printf "%s\n" "$@"' >"$4"
}
export -f curl
bash <<<"$cmd" >"$tmp/args"
mapfile -t argv <"$tmp/args"
[[ ${argv[*]:0:3} == '--branch dev --' ]]
( _install_args_parse "${argv[@]:3}"; _install_args_validate
  [[ $_IA_ENGINE_KIND == mtdd && $_IA_MTDD_OWN_TLS == on && $_IA_SELFMASK_DOMAIN == example.org && $_IA_ZAPRET2_PROFILE == v6 ]] )
unset -f curl
cli '{"mode":"reanimator","fix":"off"}' | jq -e '.command | contains("--target mtdd --port 443 --zapret2 no --syn-limiter off")' >/dev/null
cli '{"engine":"docker","port":"5443","proxy-mode":"combined","web-domain":"web.example.org","fix":"dec2026"}' |
    jq -e '.command | contains("--web-layout split") and contains("--zapret2 no --syn-limiter dec2026")' >/dev/null
cli '{"engine":"mtdd","proxy-mode":"web","web-domain":"web.example.org","mtdd-web-direct":"yes"}' |
    jq -e '.command | contains("--web-layout shared") and contains("--mtdd-web-direct yes")' >/dev/null
reject '{"sni":"example..org"}'
reject '{"web-domain":"192.0.2.3","proxy-mode":"web"}'
reject '{"host":"999.0.0.1"}'
reject '{"port":"0"}'
reject '{"port":"65536"}'
reject '{"port":"0443"}'
reject '{"selfmask-cert":"selfsigned"}'
reject '{"engine":"mtdd","mtdd-own-tls":"yes"}'
reject '{"proxy-mode":"combined","web-domain":"example.org","sni":"EXAMPLE.org"}'
reject '{"proxy-mode":"web","port":"8443","web-domain":"web.example.org"}'
reject '{"mode":"reanimator","engine":"docker"}'
reject '{"engine":"mtdd","proxy-mode":"combined","web-domain":"web.example.org","mtdd-web-direct":"yes","port":"8443"}'
reject '{"branch":"other"}'
reject '{"force":"yes"}'
reject '{"secret":"value"}'
reject '{"sni":"example.org\n--force"}'
reject '{"host":"$(false)"}'
reject '{"port":443}'
reject '{} {}'
reject '[]'
if handle_builder_command --port 443 --port 8443 2>/dev/null; then exit 1; fi
[[ ! -e $tmp/unsafe ]]
echo 'OK builder'
