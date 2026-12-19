#!/bin/bash
# Установка Manager с движком mtdd аргументами: отказ на то, чего у mtdd нет,
# «Перенос аргументами» и переезд на другой сервер дают команду, которую эта
# же установка принимает обратно; бинарник и имя службы выбираются как надо.
cd "$(dirname "$0")/.."
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
INSTALL_DIR="$test_dir"
for f in lib/*.sh; do source "$f" >/dev/null 2>&1; done
set -o pipefail
log_error() { printf 'ERR %s\n' "$*"; }
log_info() { :; }; log_success() { :; }; log_warn() { :; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
uname() { [ "${1:-}" = -m ] && echo x86_64 || command uname "$@"; }
systemctl() { return 1; }; useradd() { :; }
SETTINGS_FILE="$test_dir/settings.conf"; MTDD_CHANNEL_FILE="$test_dir/mtdd.channel"
TAG=0123456789abcdef0123456789abcdef

ia() {
    source lib/install_args.sh >/dev/null 2>&1
    _install_args_parse "$@" >/dev/null 2>&1 || { echo "PARSE"; return 1; }
    _install_args_validate 2>&1
}

# ── Проверки ────────────────────────────────────────────────
out=$(ia --mode manager --engine mtdd --ad-tag "$TAG") || fail "годный --engine mtdd отвергнут: $out"
source lib/install_args.sh >/dev/null 2>&1; _install_args_parse --engine mtdd --ad-tag "$TAG" >/dev/null 2>&1
[ "$_IA_ENGINE_KIND" = mtdd ] && [ -z "$_IA_ENGINE" ] || fail "--engine mtdd разобран как носитель"
out=$(ia --mode manager --engine mtdd) || fail "без --ad-tag отвергнуто: $out"
out=$(ia --mode manager --engine mtdd --ad-tag 00000000000000000000000000000000) && fail "нулевой тег принят"
out=$(ia --mode manager --engine mtdd --engine-version 1.0.1) || fail "номерная версия отклонена: $out"
out=$(ia --mode manager --engine mtdd --engine-version latest) || fail "latest отклонён: $out"
out=$(ia --mode manager --engine mtdd --engine-version 1.0.1 --mtdd-channel dev) && fail "конфликт версии и канала принят"
out=$(ia --mode manager --engine mtdd --engine-version bad) && fail "неверная версия принята"
for bad in "--sni-policy drop" "--dc-restart 50" "--engine-url https://example.org/t"; do
    # shellcheck disable=SC2086
    out=$(ia --mode manager --engine mtdd --ad-tag "$TAG" $bad) && fail "принят ${bad}"
    [[ "$out" == *"у mtdd этого нет"* ]] || fail "${bad}: нет причины: $out"
done
out=$(ia --mode manager --engine mtdd --ad-tag "$TAG" --web yes --web-domain w.example.org) || fail "--web отклонён: $out"
out=$(ia --engine mtdd --web yes --web-domain w.example.org --mtdd-web-direct yes) || fail "прямой WEB отклонён: $out"
own=(--engine mtdd --selfmask example.org --selfmask-cert selfsigned --mtdd-own-tls yes)
out=$(ia "${own[@]}" --proxy-mode mtproto --sni example.org --mask on --front nginx) || fail "Selfmask own_tls: $out"
out=$(ia "${own[@]}" --proxy-mode combined --web-domain w.example.org --mtdd-web-direct yes) || fail "own_tls с WEB: $out"
out=$(ia --engine mtdd --mtdd-own-tls=no) || fail "отключение own_tls: $out"
for invalid in '--mask off' '--sni other.example.org' '--proxy-mode web --mtdd-web-direct yes' '--proxy-mode combined' '--mtdd-own-tls maybe'; do
    read -ra flags <<< "$invalid"
    out=$(ia "${own[@]}" "${flags[@]}") && fail "own_tls: принято $invalid"
done
out=$(ia --engine mtdd --mtdd-own-tls yes) && fail "own_tls без Selfmask"
out=$(ia --engine binary --selfmask example.org --mtdd-own-tls yes) && fail "own_tls с telemt"
out=$(ia --mode reanimator --target mtdd --mtdd-own-tls no) && fail "own_tls в Reanimator"
out=$(PANEL_SELFMASK_ENABLED=true ia "${own[@]}") && fail "own_tls с путём панели"

(
    selfmask_setup() { echo selfmask; [ "${1:-}" = --defer-verify ] || _selfmask_setup_finish; }
    _selfmask_setup_finish() { echo verify; }
    _install_args_web() { echo web; }
    mtdd_own_tls_command() { echo "$1"; }
    _IA_SELFMASK_DOMAIN=example.org; _IA_SELFMASK_CERT=selfsigned; _IA_WEB=yes; MTDD_OWN_TLS=true
    draw_header() { :; }
    load_selfmask_settings() { :; }
    sites() { _IA_MTDD_OWN_TLS="$1" _install_args_sites | sed '/^$/d'; }
    [[ "$(sites on)" == $'selfmask\nweb\non\nverify' ]] || fail "порядок включения own_tls"
    [[ "$(sites off)" == $'off\nselfmask\nverify\nweb' ]] || fail "порядок отключения own_tls"
    [[ "$(sites '')" == $'selfmask\nverify\nweb' ]] || fail "own_tls без аргумента"
    _IA_MTDD_OWN_TLS=on
    mtdd_own_tls_command() { return 1; }
    if _install_args_sites >/dev/null; then fail "ошибка own_tls проигнорирована"; fi
    mtdd_own_tls_command() { return 0; }
    _selfmask_setup_finish() { return 1; }
    if _install_args_sites >/dev/null; then fail "ошибка проверки Selfmask проигнорирована"; fi
    selfmask_setup() { return 1; }
    if _install_args_sites >/dev/null; then fail "ошибка Selfmask проигнорирована"; fi
    _IA_MTDD_OWN_TLS=''
    _install_args_sites >/dev/null || fail "изменена установка без own_tls"
) || exit 1
for front in nginx caddy haproxy; do
    out=$(ia --engine mtdd --front "$front" --web yes --web-domain w.example.org \
        --selfmask mask.example.org --selfmask-cert selfsigned --mtdd-web-direct yes) || fail "$front: $out"
done
out=$(ia --engine mtdd --proxy-mode web --web-domain w.example.org --mask off --mtdd-web-direct yes) || fail "прямой WEB-only отклонён: $out"
for invalid in '--engine binary' '--engine mtdd --web-layout split' '--engine mtdd --web-frontend haproxy' '--engine mtdd --mask off'; do
    # shellcheck disable=SC2086
    out=$(ia $invalid --web yes --web-domain w.example.org --mtdd-web-direct yes) && fail "принято: $invalid"
done
out=$(ia --mode manager --engine mtdd --ad-tag "$TAG" --proxy-mode combined --web-domain w.example.org) || fail "--proxy-mode combined отклонён: $out"
out=$(ia --mode manager --engine mtdd --ad-tag "$TAG" --user "slow|${TAG}|1700000000|true|0|0|0|0|||4000:0") && fail "скорость 4000 бит/с принята"
[[ "$out" == *"8192"* ]] || fail "нет причины про скорость: $out"
out=$(ia --mode manager --engine mtdd --ad-tag "$TAG" --user "ok|${TAG}|1700000000|true|0|0|0|0|||16384:0") || fail "скорость 16384 отвергнута: $out"
out=$(ia --mode manager --engine binary --mtdd-channel dev) && fail "--mtdd-channel без --engine mtdd принят"
out=$(ia --mode manager --engine mtdd --ad-tag "$TAG" --mtdd-channel dev --service-name standard) || fail "канал и имя службы: $out"
uname() { [ "${1:-}" = -m ] && echo aarch64 || command uname "$@"; }
out=$(ia --mode manager --engine mtdd --ad-tag "$TAG") && fail "mtdd на aarch64 принят"
uname() { [ "${1:-}" = -m ] && echo x86_64 || command uname "$@"; }
# Установка поверх mtdd без --engine берёт тег из настроек.
AD_TAG="$TAG"
out=$(ia --mode manager --engine mtdd) || fail "тег из настроек не засчитан: $out"
AD_TAG=""

# Привязка входящих портов доступна обоим движкам Manager.
for engine in binary mtdd; do
    out=$(ia --mode manager --engine "$engine" --listen-ip 127.0.0.1) || fail "--listen-ip $engine: $out"
    out=$(ia --mode manager --engine "$engine" --listen-ip all) || fail "--listen-ip all $engine: $out"
    out=$(ia --mode manager --engine "$engine" --listen-ip 192.0.2.254) && fail "принят неназначенный IP"
    out=$(ia --mode manager --engine "$engine" --listen-ip example.org) && fail "принят домен вместо IP"
done
out=$(ia --mode reanimator --target mtdd --listen-ip 127.0.0.1) && fail "listener принят в Reanimator"

# ── Бинарник и имя службы ───────────────────────────────────
mtdd_mgr_fetch() { echo "$1" > "$test_dir/fetched"; }
binengine_random_name() { echo netrelayd; }
source lib/install_args.sh >/dev/null 2>&1
_install_args_parse --engine mtdd --ad-tag "$TAG" --mtdd-channel dev >/dev/null 2>&1
MTPROXYL_MODE=manager; MTDD_SERVICE_NAME=""; rm -f "$SETTINGS_FILE"
_install_args_engine_mtdd || fail "_install_args_engine_mtdd"
[ "$(cat "$test_dir/fetched")" = dev ] || fail "скачан не тот канал"
[ "$ENGINE_KIND" = mtdd ] && mtdd_mgr_active && [ "$MTDD_MGR_SERVICE" = netrelayd ] \
    || fail "новая установка: служба ${MTDD_MGR_SERVICE}, вид ${ENGINE_KIND}"
source lib/install_args.sh >/dev/null 2>&1
_install_args_parse --engine mtdd --ad-tag "$TAG" --service-name standard >/dev/null 2>&1
echo main > "$MTDD_CHANNEL_FILE"
_install_args_engine_mtdd || fail "standard"
[ "$MTDD_MGR_SERVICE" = mtproxyl-mtdd ] && [ "$(cat "$test_dir/fetched")" = main ] || fail "стандартное имя/канал из файла: $MTDD_MGR_SERVICE"
touch "$SETTINGS_FILE"; MTDD_SERVICE_NAME=oldname
source lib/install_args.sh >/dev/null 2>&1
_install_args_parse --engine mtdd --ad-tag "$TAG" >/dev/null 2>&1
_install_args_engine_mtdd; [ "$MTDD_MGR_SERVICE" = oldname ] || fail "прежнее имя службы не сохранено: $MTDD_MGR_SERVICE"

# ── Перенос аргументами ─────────────────────────────────────
MTDD_SERVICE_NAME=netrelayd; ENGINE_KIND=mtdd; MTPROXYL_MODE=manager; mtdd_mgr_ctx
echo dev > "$MTDD_CHANNEL_FILE"; AD_TAG="$TAG"; PROXY_MODE=mtproto; UNKNOWN_SNI_ACTION=drop
DC_RESTART_ENABLED=true; WEB_ENABLED=false
SECRETS_LABELS=(alice); SECRETS_KEYS=("$TAG"); SECRETS_CREATED=(1700000000); SECRETS_ENABLED=(true)
SECRETS_MAX_CONNS=(0); SECRETS_MAX_IPS=(0); SECRETS_QUOTA=(0); SECRETS_EXPIRES=(0); SECRETS_NOTES=(""); SECRETS_ADTAG=(""); SECRETS_RATE=("")
zapret2_in_effect() { return 1; }
mkdir -p "$MTDD_MGR_DIR"
echo '{"workers":2,"media_user_rate_kbps":20000,"media_total_rate_kbps":500000}' > "$MTDD_MGR_TUNE"
mtdd_net_is_enabled() { [ "${_net_enabled:-false}" = true ]; }
_net_enabled=true
_argsgen_defaults >/dev/null 2>&1
_AG_ON[dcrestart]=yes; _AG_ON[adtag]=no
cmd=$(_argsgen_build)
[[ "$cmd" == *"--mtdd-net-opt yes"* ]] || fail "argsgen: оптимизация сети потеряна: $cmd"
[[ "$cmd" == *"--engine mtdd --mtdd-channel dev --service-name random"* ]] || fail "argsgen: движок: $cmd"
[[ "$cmd" == *"--ad-tag $TAG"* ]] || fail "argsgen: тег mtdd обязателен: $cmd"
[[ "$cmd" == *"--mtdd-media-user-mbps 20.000"* && "$cmd" == *"--mtdd-media-total-mbps 500.000"* && "$cmd" == *"workers=2"* ]] || fail "argsgen: медиа и параметры: $cmd"
[[ "$cmd" != *"--sni-policy"* && "$cmd" != *"--dc-restart"* && "$cmd" != *"--web"* ]] || fail "argsgen: лишние флаги: $cmd"
eval "args=($cmd)"
out=$(ia "${args[@]}") || fail "argsgen: команда не принимается установкой: $out"
source lib/install_args.sh >/dev/null 2>&1; _install_args_parse "${args[@]}" >/dev/null 2>&1
[ "$_IA_MTDD_CHANNEL" = dev ] && [ "$_IA_SERVICE_NAME" = random ] && [ "$_IA_ENGINE_KIND" = mtdd ] || fail "argsgen: обратный разбор"

# ── Переезд ─────────────────────────────────────────────────
binengine_is_custom() { return 1; }
m=$(_mig_build_args | tr '\n' ' ')
[[ "$m" == *"--mtdd-net-opt yes"* ]] || fail "migrate: оптимизация сети потеряна: $m"
[[ "$m" == *"--engine mtdd --mtdd-channel dev --service-name random"* ]] || fail "migrate: движок: $m"
[[ "$m" == *"--mtdd-media-user-mbps 20.000"* && "$m" == *"--mtdd-media-total-mbps 500.000"* && "$m" == *"workers=2"* ]] || fail "migrate: медиа и параметры: $m"
[[ "$m" != *"--sni-policy"* && "$m" != *"--dc-restart"* ]] || fail "migrate: лишние флаги: $m"
_net_enabled=false
m=$(_mig_build_args | tr '\n' ' ')
[[ "$m" == *"--mtdd-net-opt no"* ]] || fail "migrate: выключенная оптимизация: $m"
_argsgen_defaults >/dev/null 2>&1
[[ "$(_argsgen_build)" != *"--mtdd-net-opt"* ]] || fail "argsgen: выключенная оптимизация включилась"

(
    load_selfmask_settings() { :; }
    mtdd_supports() { [ "$1" = own_tls ]; }
    SELFMASK_ENABLED=true; SELFMASK_DOMAIN=example.org; PROXY_DOMAIN=example.org
    SELFMASK_CERT_MODE=selfsigned; MASKING_ENABLED=true; MTDD_OWN_TLS=true
    _argsgen_defaults >/dev/null 2>&1
    cmd=$(_argsgen_build)
    [[ "$cmd" == *"--mtdd-own-tls yes"* ]] || fail "argsgen потерял own_tls"
    eval "args=($cmd)"
    out=$(ia "${args[@]}") || fail "argsgen own_tls: $out"
    [[ "$(_mig_build_args | tr '\n' ' ')" == *"--mtdd-own-tls yes"* ]] || fail "переезд потерял own_tls"
    SELFMASK_CERT_MODE=external; SELFMASK_CERT_DIR=/etc/mtproxyl-certs/node
    NGINX_WORKER_CONNECTIONS=16384; NGINX_WORKER_RLIMIT_NOFILE=65536
    for cmd in "$(_argsgen_build)" "$(_mig_build_args | tr '\n' ' ')"; do
        [[ "$cmd" == *"--selfmask-cert-dir /etc/mtproxyl-certs/node"* &&
           "$cmd" == *"--nginx-worker-connections 16384"* &&
           "$cmd" == *"--nginx-worker-rlimit-nofile 65536"* ]] || fail "экспорт Selfmask и nginx: $cmd"
    done
    _AG_ON[selfmask]=no
    [[ "$(_argsgen_build)" != *"--mtdd-own-tls"* ]] || fail "экспорт own_tls без Selfmask"
) || exit 1

# telemt не задет: та же команда без mtdd.
echo 1.0.1 > "$MTDD_CHANNEL_FILE"
_argsgen_defaults >/dev/null 2>&1
[[ "$(_argsgen_build)" == *"--mtdd-channel 1.0.1"* ]] || fail "argsgen потерял номер версии"
[[ "$(_mig_build_args | tr '\n' ' ')" == *"--mtdd-channel 1.0.1"* ]] || fail "migrate потерял номер версии"
ENGINE_KIND=telemt; mtdd_mgr_ctx
engine_backend() { echo docker; }
_argsgen_defaults >/dev/null 2>&1
cmd=$(_argsgen_build)
[[ "$cmd" != *"mtdd"* ]] || fail "argsgen telemt: $cmd"

_install_args_parse --engine mtdd --engine-version v1.0.1 >/dev/null 2>&1
_install_args_engine_mtdd || fail "установка номерной версии"
[ "$(cat "$test_dir/fetched")" = 1.0.1 ] || fail "номер заменён каналом"
echo "OK mtdd_manager_install"
