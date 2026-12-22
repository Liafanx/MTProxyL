#!/bin/bash
set -eo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export INSTALL_DIR=$tmp
for lib in colors utils settings settings_cli selfmask nft zapret2 mtdd mtdd_mgr mtdd_expert expert_catalog expert_mode shaping secrets web web_hosts binengine install_args builder; do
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
# Экспертный режим принимает исходные аргументы без подстановки данных с текущего узла.
_secret_key_owner() { echo "key" >>"$tmp/unsafe"; return 1; }
_selfmask_external_validate() { echo "cert" >>"$tmp/unsafe"; return 1; }
key=$(openssl rand -hex 16)
dir="/srv/keys with ' quotes and \$(false)"
args=(--mode manager --engine binary --listen-ip 192.0.2.1 --ip 192.0.2.1 --ram 512m
      --cpus 64 --selfmask example.org --selfmask-cert external --selfmask-cert-dir "$dir"
      --secret "first:$key" --secret "second:$(openssl rand -hex 16)"
      --user "third|$(openssl rand -hex 16)|0|1|0|0|0|0|тест с пробелами||"
      --shaping manual --shaping-total 80 --shaping-ip 5 --shaping-exempt-profile first
      --shaping-exempt-ip 192.0.2.0/24 --shaping-exempt-ip 198.51.100.1 --yes)
cmd=$(handle_builder_command --expert -b dev -v 1.8.32 --forced -- "${args[@]}" 2>"$tmp/notices")
grep -q 'Разрешена переустановка' "$tmp/notices"
! grep -q "$key" "$tmp/notices"
bash -n <<<"$cmd"
bash <<<"$cmd" >"$tmp/expert"
printf '%s\n' --branch dev --version 1.8.32 --forced -- "${args[@]}" >"$tmp/expected"
cmp "$tmp/expected" "$tmp/expert"
post=$(printf '%s\n' '--engine mtdd' '--mtdd-tune suspects=true' '--mtdd-tune me_connections_per_dc=1' '' |
       handle_builder_command --expert 2>/dev/null)
[[ $post == *'--mtdd-tune suspects=true --mtdd-tune me_connections_per_dc=1'* ]]
for arg in '--branch=../main' '--version=bogus' '--bad-option' '--port=65536' '--listen-ip=bad' '--engine=bad'; do
    if handle_builder_command --expert "$arg" --mode manager >"$tmp/out" 2>/dev/null; then exit 1; fi
    [[ ! -s $tmp/out ]]
done
unset -f curl
for id in telemt mtdd-selfmask mtdd-external web combined reanimator; do
    handle_builder_command --template "$id" >"$tmp/template" 2>"$tmp/notices"
    grep -q -- '--mode ' "$tmp/template"
    bash -n "$tmp/template"
done
if handle_builder_command --template unknown 2>/dev/null; then exit 1; fi
if handle_builder_command --template telemt --port 0 2>/dev/null; then exit 1; fi
cmd=$(handle_builder_command --template telemt --port 5443 --branch dev 2>/dev/null)
[[ $cmd == *'--branch dev '* && $cmd == *'--port 5443'* && $cmd != *'--port 443'* ]]
cmd=$(handle_builder_command --template combined --domain=sni.example.org 2>/dev/null)
[[ $cmd == *'--domain=sni.example.org'* && $cmd != *'--sni '* ]]
[[ $(parameter_search worker_connections) == *'--nginx-worker-connections'* ]]
[[ $(parameter_search лимит IP) == *max_unique_ips* ]]
[[ $(parameter_search PROXY_PORT) == *'[settings]'* ]]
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
