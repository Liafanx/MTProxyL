#!/bin/bash
# mtdd как движок Manager (lib/mtdd_mgr.sh): конфиг из настроек менеджера и
# tune.json с проверкой бинарником, синхронизация secrets.conf → API mtdd
# (создание с ключами, удаление лишних, политики, ротация, выключение),
# сборка без полного API, метрики пользователей для базы трафика, гарды.
set -uo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
command -v python3 >/dev/null || { echo "SKIP mtdd_manager: нет python3"; exit 0; }
command -v jq >/dev/null || { echo "SKIP mtdd_manager: нет jq"; exit 0; }
t=$(mktemp -d)
mock_pid=""
trap '[ -n "$mock_pid" ] && kill "$mock_pid" 2>/dev/null; rm -rf "$t"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

TOKEN=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
echo full > "$t/mock_mode"
python3 -I "$repo/tests/mtdd_mock_api.py" "$t" "$TOKEN" &
mock_pid=$!
for _ in $(seq 50); do [ -s "$t/mock_port" ] && break; sleep 0.1; done
port=$(cat "$t/mock_port" 2>/dev/null) || fail "mock не поднялся"

INSTALL_DIR="$t/install"; VERSION=test
MTDD_NET_UNIT="$t/mtproxyl-mtdd-net.service"; MTDD_NET_STATE="$t/net-state"
mkdir -p "$INSTALL_DIR/relay_stats"
source "$repo/lib/colors.sh" || true
for _lib in utils settings detect mtdd mtdd_mgr mtdd_web mtdd_net secrets config docker binengine traffic stats shaping settings_cli expert_catalog expert_mode mtdd_expert; do
    source "$repo/lib/$_lib.sh" || fail "source $_lib"
done
SETTINGS_FILE="$INSTALL_DIR/settings.conf"; SECRETS_FILE="$INSTALL_DIR/secrets.conf"
CONFIG_DIR="$t/cfg"; BACKUP_DIR="$t/backups"; mkdir -p "$BACKUP_DIR"
MTDD_CHANNEL_FILE="$INSTALL_DIR/mtdd.channel"
# Каталог mtdd менеджера — во временной папке; состояние совпадает с каталогом
# мока: там он пишет users.json, по которому помощник берёт секреты.
MTDD_MGR_DIR="$t/mtdd"; MTDD_MGR_STATE="$t"; MTDD_MGR_CONFIG="$t/mtdd/config.json"
MTDD_MGR_ENV="$t/mtdd/credentials.env"; MTDD_MGR_TUNE="$t/mtdd/tune.json"
mkdir -p "$MTDD_MGR_DIR"; echo "MTDD_API_TOKEN=${TOKEN}" > "$MTDD_MGR_ENV"
_mtdd_mgr_prepare_dirs() { mkdir -p "$MTDD_MGR_DIR"; }
chown() { :; }
_running=true
systemctl() {
    case "$1" in
        is-active) [ "$_running" = true ] ;;
        show) return 1 ;;
        *) echo "systemctl $*" >> "$t/systemctl.log"; return 0 ;;
    esac
}
journalctl() { :; }
check_root() { :; }
_mktemp() { mktemp "${1:-$t}/.tmp.XXXXXX"; }
get_public_ip() { echo 203.0.113.10; }
shaping_config() { echo '{"enabled":false}'; }

# Бинарник для --check-config: отказ, пока есть файл check_fail или в конфиге
# есть usage_state_path при файле no_usage (сборка до квот).
cat > "$t/fakebin" <<EOF
#!/bin/sh
case "\$*" in
  *--check-config*)
    [ -f "$t/check_fail" ] && { echo "bad key" >&2; exit 1; }
    cfg=\$(echo "\$*" | sed 's/.*--config \([^ ]*\).*/\1/')
    [ -f "$t/no_usage" ] && grep -q usage_state_path "\$cfg" && { echo "mtdd: unknown configuration option: usage_state_path" >&2; exit 1; }
    [ -f "$t/no_usage" ] && grep -q metrics_host "\$cfg" && { echo "mtdd: unknown configuration option: metrics_host" >&2; exit 1; }
    [ -f "$t/no_usage" ] && grep -q metrics_port "\$cfg" && { echo "mtdd: unknown configuration option: metrics_port" >&2; exit 1; }
    # Как сборка без квот: unique_ip_stats_path она знает, формат файла свой.
    grep -q '"bogus_key"' "\$cfg" && { echo "mtdd: unknown configuration option: bogus_key" >&2; exit 1; }
    exit 0 ;;
  *--version*) echo "mtdd 0.9.0" ;;
esac
EOF
chmod +x "$t/fakebin"

S1_UNIT="$MTDD_UNIT"
MTPROXYL_MODE=manager; ENGINE_KIND=mtdd
PROXY_PORT=443; PROXY_API_PORT="$port"; PROXY_METRICS_PORT=9190; PROXY_DOMAIN=example.org
AD_TAG=0123456789abcdef0123456789abcdef; MASKING_ENABLED=true; MASKING_HOST=""; MASKING_PORT=443
mtdd_mgr_ctx
cp "$t/fakebin" "$MTDD_MGR_BIN"

# ── Предикаты ────────────────────────────────────────────────
mtdd_mgr_active || fail "mtdd_mgr_active"
engine_is_mtdd || fail "engine_is_mtdd в Manager"
_target_is_mtdd && fail "_target_is_mtdd в Manager"
[ "$DETECTED_CONFIG_PATH" = "$MTDD_MGR_CONFIG" ] || fail "контекст: путь конфига $DETECTED_CONFIG_PATH"
[ "$MTDD_UNIT" = "mtproxyl-mtdd.service" ] || fail "контекст: служба $MTDD_UNIT"
[ "$(engine_config_path)" = "$MTDD_MGR_CONFIG" ] || fail "engine_config_path"
[ "$(engine_link_modes)" = tls ] || fail "виды ссылок у mtdd: $(engine_link_modes)"
MASKING_ENABLED=false; [ "$(engine_link_modes)" = tls ] || fail "dd-ссылки при выключенной маскировке"; MASKING_ENABLED=true

# ── Конфиг ───────────────────────────────────────────────────
generate_mtdd_config || fail "generate_mtdd_config"
[ "$MTDD_MGR_CONFIG_CHANGE" = restart ] || fail "первая генерация: $MTDD_MGR_CONFIG_CHANGE"
cfg() { jq -r "$1" "$MTDD_MGR_CONFIG"; }
[ "$(cfg .proxy_port)" = 443 ] && [ "$(cfg .tls_domain)" = example.org ] && [ "$(cfg .control_port)" = "$port" ] \
    || fail "ключи конфига: $(cat "$MTDD_MGR_CONFIG")"
[ "$(cfg .ad_tag)" = "$AD_TAG" ] && [ "$(cfg .masking)" = true ] && [ "$(cfg .public_host)" = 203.0.113.10 ] || fail "ad_tag/masking/public_host"
[ "$(cfg .users_path)" = "$t/users.json" ] && [ "$(cfg .usage_state_path)" = "$t/usage.json" ] || fail "пути состояния"
[ "$(cfg '.fallback_port // "нет"')" = нет ] || fail "fallback без своей маскировки"
generate_mtdd_config && [ "$MTDD_MGR_CONFIG_CHANGE" = same ] || fail "повторная генерация без изменений: $MTDD_MGR_CONFIG_CHANGE"
MASKING_HOST=127.0.0.1; MASKING_PORT=8444
generate_mtdd_config && [ "$MTDD_MGR_CONFIG_CHANGE" = restart ] || fail "смена маскировки"
[ "$(cfg .fallback_host):$(cfg .fallback_port)" = 127.0.0.1:8444 ] || fail "fallback Selfmask"
MASKING_HOST=""; MASKING_PORT=443; generate_mtdd_config
touch "$t/no_usage"; generate_mtdd_config || fail "сборка без квот"
[ "$(cfg '.usage_state_path // "нет"')|$(cfg '.metrics_port // "нет"')|$(cfg '.metrics_host // "нет"')|$(cfg '.unique_ip_stats_path // "нет"')" = "нет|нет|нет|нет" ] \
    || fail "ключи, которых не знает старая сборка, остались (или файл истории IP, который она не прочтёт)"
mtdd_config_set 'bogus_key=1' >/dev/null 2>&1 && fail "неизвестный ключ из tune.json принят"
jq -e 'has("bogus_key") | not' "$MTDD_MGR_TUNE" >/dev/null 2>&1 || [ ! -f "$MTDD_MGR_TUNE" ] || fail "tune.json не откатился после bogus_key"
rm -f "$t/no_usage"; generate_mtdd_config
touch "$t/check_fail"; cp "$MTDD_MGR_CONFIG" "$t/cfg.before"; PROXY_PORT=8443
generate_mtdd_config 2>/dev/null && fail "непринятый конфиг записан"
cmp -s "$MTDD_MGR_CONFIG" "$t/cfg.before" || fail "конфиг изменён, хотя бинарник его отверг"
rm -f "$t/check_fail"; PROXY_PORT=443
# Тег необязателен (mtdd 1.0.0+): без него ключа ad_tag в конфиге нет.
AD_TAG=""; generate_mtdd_config 2>/dev/null || fail "конфиг без ad-tag не собран"
jq -e 'has("ad_tag") | not' "$MTDD_MGR_CONFIG" >/dev/null || fail "пустой ad_tag попал в конфиг"
AD_TAG=0123456789abcdef0123456789abcdef; generate_mtdd_config || fail "конфиг с тегом не собран"
[ "$(cfg .unique_ip_stats_path)" = "$t/unique_ips.json" ] || fail "история уникальных IP не сохраняется"

# ── Маршруты, PROXY protocol (mtdd 1.0.0+) ────────────────────
jq -e 'has("upstreams") or has("masking_scope") or has("me_nat_ip") or has("proxy_protocol") | not' "$MTDD_MGR_CONFIG" >/dev/null \
    || fail "лишние ключи маршрутов в простом конфиге: $(cat "$MTDD_MGR_CONFIG")"
UPSTREAM_NAMES=(direct donor donorlocal); UPSTREAM_TYPES=(direct socks5 direct); UPSTREAM_ADDRS=("" "10.200.0.1:1080" "")
UPSTREAM_USERS=("" u ""); UPSTREAM_PASSES=("" p ""); UPSTREAM_WEIGHTS=(10 10 1); UPSTREAM_IFACES=("" "" "")
UPSTREAM_ENABLED=(false true true); UPSTREAM_SCOPES=("" "" local)
generate_mtdd_config || fail "конфиг с донором"
jq -e '.upstreams == [{"name":"donor","type":"socks5","weight":10,"address":"10.200.0.1:1080","username":"u","password":"p"},
                      {"name":"donorlocal","type":"direct","weight":1,"scopes":["local"]}] and .masking_scope == "local"' \
    "$MTDD_MGR_CONFIG" >/dev/null || fail "upstreams донора: $(jq -c '{upstreams,masking_scope}' "$MTDD_MGR_CONFIG")"
UPSTREAM_TYPES=(direct socks4 direct)
generate_mtdd_config 2>/dev/null && fail "socks4 принят для mtdd"
UPSTREAM_NAMES=(direct); UPSTREAM_TYPES=(direct); UPSTREAM_ADDRS=(""); UPSTREAM_USERS=(""); UPSTREAM_PASSES=("")
UPSTREAM_WEIGHTS=(10); UPSTREAM_IFACES=(""); UPSTREAM_ENABLED=(true); UPSTREAM_SCOPES=("")
# direct_fallback из tune — за пользователем, пока нет WARP/AWG без ME.
cp "$MTDD_MGR_TUNE" "$t/tune.bak" 2>/dev/null || echo '{}' > "$t/tune.bak"
jq '. + {"direct_fallback_enabled": true, "direct_fallback_dcs": [2]}' "$t/tune.bak" > "$MTDD_MGR_TUNE"
generate_mtdd_config && jq -e '.direct_fallback_dcs == [2]' "$MTDD_MGR_CONFIG" >/dev/null \
    || fail "direct_fallback из tune потерян без WARP: $(jq -c .direct_fallback_dcs "$MTDD_MGR_CONFIG")"
_cfgget_orig=$(declare -f mtdd_cfg_get)
mtdd_cfg_get() { jq -r --arg k "$1" '.[$k] // empty | tostring' "$MTDD_MGR_CONFIG"; }
mtdd_handle_tune list | grep -E ' direct_fallback_dcs ' | grep -q "задаёт MTProxyL" && fail "direct_fallback помечен без WARP"
WARP_ENABLED=true; generate_mtdd_config || fail "конфиг с WARP"
jq -e '.direct_fallback_enabled == true and (.direct_fallback_dcs | length) == 10' "$MTDD_MGR_CONFIG" >/dev/null || fail "WARP: не все DC на Direct"
mtdd_handle_tune list | grep -E ' direct_fallback_dcs ' | grep -q "задаёт MTProxyL" || fail "direct_fallback при WARP не помечен"
eval "$_cfgget_orig"
WARP_ENABLED=false
VLESS_ENABLED=true; generate_mtdd_config || fail "конфиг с VLESS"
jq -e '.direct_fallback_enabled == true and (.direct_fallback_dcs | length) == 10' "$MTDD_MGR_CONFIG" >/dev/null || fail "VLESS: не все DC на Direct"
VLESS_DANTE_PORT=1080
generate_mtdd_config && jq -e '.direct_fallback_dcs == [2]' "$MTDD_MGR_CONFIG" >/dev/null || fail "Dante изменил Direct"
VLESS_DANTE_PORT=0
VLESS_ENABLED=false; cp "$t/tune.bak" "$MTDD_MGR_TUNE"
_route_orig=$(declare -f _mtdd_mgr_route_state)
_mtdd_mgr_route_state() { echo "0|198.51.100.20"; }
generate_mtdd_config && [ "$(cfg .me_nat_ip)" = 198.51.100.20 ] || fail "AWG: me_nat_ip"
eval "$_route_orig"
PROXY_PROTOCOL=true; PROXY_PROTOCOL_TRUSTED_CIDRS="10.0.0.5/32, 127.0.0.1/32"
generate_mtdd_config && jq -e '.proxy_protocol == true and .proxy_protocol_allow == ["10.0.0.5/32","127.0.0.1/32"]' "$MTDD_MGR_CONFIG" >/dev/null \
    || fail "PROXY protocol: $(jq -c '{proxy_protocol,proxy_protocol_allow}' "$MTDD_MGR_CONFIG")"
PROXY_PROTOCOL=false; PROXY_PROTOCOL_TRUSTED_CIDRS=""; generate_mtdd_config
declare -F _validate_settings_adtag >/dev/null || fail "нет _validate_settings_adtag"
generate_telemt_config || fail "generate_telemt_config при mtdd"
jq -e '.tls_domain == "example.org"' "$MTDD_MGR_CONFIG" >/dev/null 2>&1 || fail "generate_telemt_config записал не JSON mtdd: $(head -3 "$MTDD_MGR_CONFIG")"
_validate_settings_adtag "" >/dev/null || fail "пустой ad-tag для mtdd отвергнут"
_validate_settings_adtag "$AD_TAG" >/dev/null || fail "верный ad-tag для mtdd отвергнут"
_validate_settings_adtag 00000000000000000000000000000000 >/dev/null && fail "нулевой ad-tag для mtdd принят"

# Тюнинг: свои ключи — в tune.json; ключи менеджера — отказ; отказ бинарника — откат.
mtdd_config_set "me_clients_per_writer=300" >/dev/null 2>&1 || fail "tune me_clients_per_writer"
[ "$(cfg .me_clients_per_writer)" = 300 ] && [ "$(jq -r .me_clients_per_writer "$MTDD_MGR_TUNE")" = 300 ] || fail "tune не дошёл до конфига"
[ "$MTDD_MGR_CONFIG_CHANGE" = hot ] || fail "me_clients_per_writer — горячий ключ: $MTDD_MGR_CONFIG_CHANGE"
mtdd_config_set "proxy_port=1" >/dev/null 2>&1 && fail "tune пустил ключ менеджера"
touch "$t/check_fail"
mtdd_config_set "workers=4" >/dev/null 2>&1 && fail "tune при отказе бинарника прошёл"
rm -f "$t/check_fail"
jq -e 'has("workers") | not' "$MTDD_MGR_TUNE" >/dev/null || fail "tune.json не откатился"
mtdd_config_set "media_user_rate_kbps=0" >/dev/null 2>&1 || fail "legacy media seed"
mtdd_media_set 2.5 500 >/dev/null 2>&1 || fail "media set"
[ "$(cfg .shaping.media_download.user_kbps)" = 2500 ] || fail "медиа-лимит не в конфиге"
jq -e '(has("media_user_rate_kbps") | not) and (has("media_total_rate_kbps") | not)' "$MTDD_MGR_CONFIG" >/dev/null || fail "legacy ключи остались при shaping.media_download"
generate_mtdd_config; [ "$(cfg .shaping.media_download.user_kbps)" = 2500 ] || fail "медиа-лимит пропал при перегенерации"

# ── Синхронизация пользователей ──────────────────────────────
ALICE=0123456789abcdef0123456789abcdef; BOB=fedcba9876543210fedcba9876543210
cat > "$SECRETS_FILE" <<EOF
# MTProxyL — база секретов
alice|${ALICE}|1700000000|true|0|0|0|0||||
bob|${BOB}|1700000000|true|5|2|1073741824|2030-01-01T23:59:59+03:00|заметка||8192000:16384000
EOF
mtdd_mgr_sync_users || fail "sync"
rows=$(_mtdd_py users-tsv)
grep -q '^admin|' <<< "$rows" && fail "лишний пользователь mtdd не удалён"
[ "$(awk -F'|' '$1=="alice"{print $3}' <<< "$rows")" = "$ALICE" ] || fail "alice: ключ ($rows)"
[ "$(awk -F'|' '$1=="bob"{print $3"|"$4"|"$5"|"$6"|"$7"|"$8"|"$9"|"$10}' <<< "$rows")" = "${BOB}|5|2|1073741824|2030-01-01T20:59:59Z|заметка|8192000|16384000" ] \
    || fail "bob: политики ($(awk -F'|' '$1=="bob"' <<< "$rows"))"
echo 0 > "$t/mock_count"; mtdd_mgr_sync_users || fail "повторный sync"
[ "$(cat "$t/mock_count")" -le 3 ] || fail "повторный sync без изменений сделал $(cat "$t/mock_count") запросов"

NEWKEY=11111111111111111111111111111111
cat > "$SECRETS_FILE" <<EOF
alice|${NEWKEY}|1700000000|false|0|0|0|0||||
bob|${BOB}|1700000000|true|0|0|0|0||||
dave|22222222222222222222222222222222|1700000000|true|0|0|0|2030-01-01T23:59:59+0300|||
EOF
mtdd_mgr_sync_users || fail "sync изменений"
[ "$(_mtdd_py users-tsv --no-links | awk -F'|' '$1=="dave"{print $7}')" = 2030-01-01T20:59:59Z ] || fail "срок с +0300 не разобран"
rows=$(_mtdd_py users-tsv)
[ "$(awk -F'|' '$1=="alice"{print $2"|"$3}' <<< "$rows")" = "false|${NEWKEY}" ] || fail "alice: выключение/ротация ($rows)"
[ "$(awk -F'|' '$1=="bob"{print $4"|"$5"|"$6"|"$7"|"$8"|"$9}' <<< "$rows")" = "0|0|0|||0" ] || fail "bob: лимиты не сняты ($(awk -F'|' '$1=="bob"' <<< "$rows"))"

: > "$SECRETS_FILE"; echo "# пусто" > "$SECRETS_FILE"
mtdd_mgr_sync_users >/dev/null 2>&1 && fail "пустой secrets.conf снял всех пользователей"
[ "$(_mtdd_py users-tsv --no-links | wc -l)" -eq 3 ] || fail "пользователи удалены при пустом secrets.conf"

# Сборка без полного API: выключенный не заводится и снимается.
echo old > "$t/mock_mode"
cat > "$SECRETS_FILE" <<EOF
alice|${NEWKEY}|1700000000|false|0|0|0|0||||
bob|${BOB}|1700000000|true|3|0|0|0||||
carol|${ALICE}|1700000000|true|0|0|0|0||||
EOF
out=$(mtdd_mgr_sync_users 2>&1) || fail "sync на старой сборке: $out"
grep -q "в mtdd не заведены: alice" <<< "$out" || fail "нет предупреждения о выключенном: $out"
rows=$(_mtdd_py users-tsv)
grep -q '^alice|' <<< "$rows" && fail "выключенный остался на старой сборке"
[ "$(awk -F'|' '$1=="carol"{print $3}' <<< "$rows")" = "$ALICE" ] || fail "carol на старой сборке ($rows)"
[ "$(awk -F'|' '$1=="bob"{print $4}' <<< "$rows")" = 3 ] || fail "bob: лимит соединений пересозданием ($rows)"
echo full > "$t/mock_mode"

# ── Метрики пользователей в форме telemt (база трафика) ──────
_METRICS_CACHE=""
m=$(_fetch_metrics) || fail "_fetch_metrics для mtdd"
grep -q '^telemt_user_octets_from_client{user="bob"} ' <<< "$m" || fail "метрики: $m"
grep -q '^telemt_connections_current ' <<< "$m" || fail "нет суммы соединений: $m"

# ── Гарды функций, которых у mtdd нет ────────────────────────
load_secrets
# Свой тег пользователя (mtdd 1.0.0+) доходит до mtdd через sync.
secret_set_adtag bob "$ALICE" >/dev/null 2>&1 || fail "ad-tag на пользователя для mtdd отвергнут"
[ "$(_mtdd_py users-tsv --no-links | awk -F'|' '$1=="bob"{print $19}')" = "$ALICE" ] || fail "свой тег не дошёл до mtdd"
secret_set_adtag bob remove >/dev/null 2>&1 || fail "снять тег у пользователя mtdd нельзя"
[ -z "$(_mtdd_py users-tsv --no-links | awk -F'|' '$1=="bob"{print $19}')" ] || fail "свой тег не снят в mtdd"
# Лимит устройств: devices.conf → max_devices; переименование и удаление его переносят.
secret_set_devices bob 3 >/dev/null 2>&1 || fail "лимит устройств не задан"
[ "$(_mtdd_py users-tsv --no-links | awk -F'|' '$1=="bob"{print $17}')" = 3 ] || fail "max_devices не дошёл до mtdd"
grep -qx 'bob|3' "$INSTALL_DIR/devices.conf" || fail "devices.conf: $(cat "$INSTALL_DIR/devices.conf")"
secret_set_devices bob 2000000 >/dev/null 2>&1 && fail "лимит устройств вне 1..1000000 принят"
mtdd_devices_rename bob bob2 && grep -qx 'bob2|3' "$INSTALL_DIR/devices.conf" && ! grep -q '^bob|' "$INSTALL_DIR/devices.conf" \
    || fail "переименование не перенесло лимит устройств"
mtdd_devices_rename bob2 bob
# Лимит виден в терминале (текст лимитов списка «СЕКРЕТЫ») и панели (list --json).
secret_set_devices bob 3 >/dev/null 2>&1
out=$(secret_list 2>&1); grep -E '^ +[0-9]+ +bob ' <<< "$out" | grep -q "устр 3" || fail "в списке нет лимита устройств: $(grep bob <<< "$out")"
out=$(secret_show_limits 2>&1); grep -q "УСТР" <<< "$out" || fail "в таблице лимитов нет колонки устройств"
j=$(secret_list_json); jq -e '(.[] | select(.label == "bob") | .max_devices) == 3 and (.[] | select(.label == "alice") | .max_devices) == 0' <<< "$j" >/dev/null \
    || fail "max_devices в list --json: $(jq -c '[.[] | {l: .label, d: .max_devices}]' <<< "$j")"
secret_set_devices bob 0 >/dev/null 2>&1 || fail "лимит устройств не снят"
[ "$(_mtdd_py users-tsv --no-links | awk -F'|' '$1=="bob"{print $17}')" = 0 ] || fail "max_devices не снят в mtdd"
out=$(secret_show_devices bob 2>&1) && grep -q "198.51.100.7" <<< "$out" || fail "устройства: $out"

# Персональный домен и ловушка (mtdd 1.0.0+): поля 3 и 4 devices.conf.
secret_set_domain bob sub.example.org >/dev/null 2>&1 || fail "домен не задан"
[ "$(_mtdd_py users-tsv --no-links | awk -F'|' '$1=="bob"{print $16}')" = sub.example.org ] || fail "tls_domain не дошёл до mtdd"
grep -qx 'bob||sub.example.org' "$INSTALL_DIR/devices.conf" || fail "devices.conf домен: $(cat "$INSTALL_DIR/devices.conf")"
out=$(secret_list 2>&1); grep -E '^ +[0-9]+ +bob ' <<< "$out" | grep -q "домен sub.example.org" || fail "в списке нет домена: $(grep bob <<< "$out")"
j=$(secret_list_json); jq -e '(.[] | select(.label == "bob") | .tls_domain) == "sub.example.org"' <<< "$j" >/dev/null \
    || fail "tls_domain в list --json: $(jq -c '[.[] | {l: .label, d: .tls_domain}]' <<< "$j")"
secret_set_domain bob remove >/dev/null 2>&1 || fail "домен не снят"
[ -z "$(_mtdd_py users-tsv --no-links | awk -F'|' '$1=="bob"{print $16}')" ] || fail "tls_domain не снят в mtdd"
secret_set_domain bob 'не-домен' >/dev/null 2>&1 && fail "кривой домен принят"

secret_set_canary bob on >/dev/null 2>&1 || fail "ловушка не задана"
[ "$(_mtdd_py users-tsv --no-links | awk -F'|' '$1=="bob"{print $20}')" = true ] || fail "canary не дошёл до mtdd"
grep -qx 'bob|||1' "$INSTALL_DIR/devices.conf" || fail "devices.conf ловушка: $(cat "$INSTALL_DIR/devices.conf")"
j=$(secret_list_json); jq -e '(.[] | select(.label == "bob") | .canary) == true' <<< "$j" >/dev/null \
    || fail "canary в list --json: $(jq -c '[.[] | {l: .label, c: .canary}]' <<< "$j")"
echo 0 > "$t/mock_count"; mtdd_mgr_sync_users || fail "sync с ловушкой"
[ "$(cat "$t/mock_count")" -le 3 ] || fail "повторный sync с canary сделал $(cat "$t/mock_count") запросов"
secret_set_canary bob off >/dev/null 2>&1 || fail "ловушка не снята"
[ -z "$(_mtdd_py users-tsv --no-links | awk -F'|' '$1=="bob"{print $20}')" ] || fail "canary не выключен в mtdd"
secret_set_canary bob maybe >/dev/null 2>&1 && fail "неверное значение ловушки принято"

# Подмена рекламного тега: /v1/ad-tag.
TAG=abcdefabcdefabcdefabcdefabcdefab
mtdd_adtag_set "$TAG" >/dev/null || fail "adtag set"
[ "$(jq -r .override <<< "$(_mtdd_call GET /v1/ad-tag)")" = true ] || fail "подмена не включилась"
out=$(mtdd_adtag_show 2>&1); grep -q "$TAG" <<< "$out" || fail "adtag show: $out"
mtdd_adtag_reset >/dev/null || fail "adtag reset"
[ "$(jq -r .override <<< "$(_mtdd_call GET /v1/ad-tag)")" = false ] || fail "подмена не снята"
mtdd_adtag_set zz >/dev/null 2>&1 && fail "кривой тег принят"

# Журнал изменений: /v1/events.
out=$(mtdd_events --limit 5 --json) || fail "events"
[ "$(jq -r '.events[0].action' <<< "$out")" = user.update ] || fail "журнал: $out"
mtdd_events --limit 0 >/dev/null 2>&1 && fail "limit 0 принят"

# Списки адресов в экспертных параметрах.
_mtdd_valid_addrs "192.0.2.0/24, 2001:db8::/32" >/dev/null || fail "CIDR-список отвергнут"
_mtdd_valid_addrs "не-ip" >/dev/null 2>&1 && fail "мусор в списке адресов принят"
cat_json=$(mtdd_expert_catalog_json)
for k in watch_ips control_allow metrics_allow; do
    jq -e --arg k "$k" 'any(.[]; .key == $k)' <<< "$cat_json" >/dev/null || fail "нет ключа $k в каталоге"
done
# Список адресов в tune.json — JSON-массив строк, DC — числа.
mtdd_expert_set clients watch_ips "192.0.2.0/24,2001:db8::/32" --no-apply >/dev/null 2>&1 || fail "watch_ips не записан"
jq -e '.watch_ips == ["192.0.2.0/24", "2001:db8::/32"]' "$MTDD_MGR_TUNE" >/dev/null \
    || fail "watch_ips в tune.json: $(jq -c '.watch_ips' "$MTDD_MGR_TUNE" 2>/dev/null)"
mtdd_expert_set clients watch_ips "не-ip" --no-apply >/dev/null 2>&1 && fail "мусор в watch_ips принят"
mtdd_expert_clear watch_ips --no-apply >/dev/null 2>&1 || true
long=$(printf 'я%.0s' $(seq 150))
secret_set_note bob "$long" >/dev/null 2>&1 && fail "заметка 300 байт принята для mtdd"
secret_set_note bob "коротко" >/dev/null 2>&1 || fail "заметка"
[ "$(_mtdd_py users-tsv --no-links | awk -F'|' '$1=="bob"{print $8}')" = коротко ] || fail "заметка не дошла до mtdd"
secret_set_rate bob 1000 0 >/dev/null 2>&1 && fail "скорость ниже 8192 бит/с принята"
_target_toml_guard 2>/dev/null && fail "TOML-писатель пропущен для mtdd"

# ── settings set: ключи telemt у mtdd — отказ до любых действий ──
for k in PROXY_LOG_LEVEL:debug UNKNOWN_SNI_ACTION:drop FAKE_CERT_LEN:4096 PROXY_CONCURRENCY:100; do
    rm -f "$INSTALL_DIR/expert_overrides.conf"
    out=$(settings_set_param "${k%%:*}" "${k#*:}" 2>&1) && fail "settings set ${k%%:*} у mtdd принят: $out"
    grep -q "У mtdd этого нет" <<< "$out" || fail "${k%%:*}: $out"
    [ ! -s "$INSTALL_DIR/expert_overrides.conf" ] || fail "${k%%:*} записал оверрайд telemt"
done
grep -q "max_connections" <<< "$(settings_set_param PROXY_CONCURRENCY 100 2>&1)" || fail "нет подсказки про max_connections"
j=$(settings_settable_json)
jq -e '([.[] | select(.supported == false) | .key] | sort) == (["FAKE_CERT_LEN","PROXY_CONCURRENCY","PROXY_LOG_LEVEL","UNKNOWN_SNI_ACTION"])
       and ([.[] | select(.key == "PROXY_PORT")][0].supported == true)' <<< "$j" >/dev/null \
    || fail "supported в settings list: $(jq -c '[.[] | select(.supported == false) | .key]' <<< "$j")"

# Значение, которое сборка не приняла, не остаётся в настройках (раньше
# «✓» печаталось, а конфиг оставался прежним).
pp_before="${PROXY_PROTOCOL:-false}"; touch "$t/check_fail"
_save_orig=$(declare -f save_settings); save_settings() { echo "PROXY_PROTOCOL=${PROXY_PROTOCOL}" >> "$t/saved_pp"; }
out=$(settings_set_param PROXY_PROTOCOL true 2>&1) && fail "непринятый конфиг: settings set вернул успех: $out"
grep -q "не изменён" <<< "$out" && ! grep -q "✓.*PROXY_PROTOCOL" <<< "$out" || fail "сообщение об откате: $out"
[ "$(tail -1 "$t/saved_pp")" = "PROXY_PROTOCOL=${pp_before}" ] || fail "PROXY_PROTOCOL не откатан: $(cat "$t/saved_pp")"
eval "$_save_orig"
rm -f "$t/check_fail"

# ── Снимок для панели: путь конфига для показа, config_path пуст ──
snap=$(_mtdd_py snapshot) || fail "snapshot"
want_hash=$(sha256sum "$MTDD_MGR_CONFIG" | cut -d' ' -f1)
jq -e --arg p "$MTDD_MGR_CONFIG" --arg h "$want_hash" '.system_info.config_path == "" and .system_info.config_file == $p and .system_info.config_hash == $h' <<< "$snap" >/dev/null \
    || fail "system_info: $(jq -c .system_info <<< "$snap")"

# telemt-путь Manager не задет: без ENGINE_KIND=mtdd предикаты ложны.
ENGINE_KIND=telemt; mtdd_mgr_ctx
mtdd_mgr_active && fail "mtdd_mgr_active при telemt"
engine_is_mtdd && fail "engine_is_mtdd при telemt"
[ -z "$DETECTED_CONFIG_PATH" ] || fail "контекст mtdd не снят: $DETECTED_CONFIG_PATH"
[ "$MTDD_UNIT" = "$S1_UNIT" ] || fail "адаптер не вернулся к цели Reanimator: $MTDD_UNIT"
MASKING_ENABLED=false; [ "$(engine_link_modes | tr '\n' ' ')" = "secure tls " ] || fail "виды ссылок telemt: $(engine_link_modes)"


# ── Смена движка telemt ⇄ mtdd ───────────────────────────────
# Selfmask после смены движка переприменяется: конфиг цели собирается заново,
# и без этого masking/fallback теряются.
: > "$t/selfmask.log"
SELFMASK_ENABLED=true; SELFMASK_DOMAIN=example.org
_selfmask_configure_nginx() { echo conf >> "$t/selfmask.log"; }
_selfmask_apply_mtproxyl_settings() { echo apply >> "$t/selfmask.log"; }
_selfmask_refresh_after_engine_switch
[ "$(tr '\n' ' ' < "$t/selfmask.log")" = "conf apply " ] || fail "Selfmask после смены движка: $(cat "$t/selfmask.log")"
SELFMASK_ENABLED=false; : > "$t/selfmask.log"
_selfmask_refresh_after_engine_switch
[ ! -s "$t/selfmask.log" ] || fail "Selfmask применён при SELFMASK_ENABLED=false"
for _lib in engine utils; do source "$repo/lib/$_lib.sh" || fail "source $_lib"; done
uname() { [ "${1:-}" = -m ] && echo x86_64 || command uname "$@"; }
save_settings() { echo "ENGINE_KIND=$ENGINE_KIND" >> "$t/saved"; }
read_line() { printf -v "$1" '%s' y; }
remove_own_container() { echo "remove:$ENGINE_KIND" >> "$t/switch.log"; }
shaping_restore() { :; }
_run_fail=""
run_proxy_container() {
    echo "run:$ENGINE_KIND:$(mtdd_mgr_active && echo mgr || echo tm)" >> "$t/switch.log"
    [ "$_run_fail" = "$ENGINE_KIND" ] && return 1; return 0
}
_fetch_fail=false
mtdd_mgr_ensure_installed() {
    [ "${1:-}" = --current ] || fail 'переход без проверки совместимости mtdd'
    echo "${2:-}" > "$t/channel"
    echo "fetch:$ENGINE_KIND" >> "$t/switch.log"
    [ "$_fetch_fail" != true ]
}
binengine_ensure_installed() { echo "fetch-telemt:$ENGINE_BACKEND" >> "$t/switch.log"; }
binengine_arch() { echo x86_64; }; binengine_resolve_naming() { :; }
install_autostart_unit() { echo "autostart:$ENGINE_KIND" >> "$t/switch.log"; }
ENGINE_BACKEND=docker
cat > "$SECRETS_FILE" <<EOF2
alice|${ALICE}|1700000000|true|0|0|0|0||||
bob|${BOB}|1700000000|true|0|0|0|0||${ALICE}|4000:0
EOF2
ENGINE_KIND=telemt; mtdd_mgr_ctx
WEB_ENABLED=true; PROXY_PROTOCOL=true
out=$(engine_switch_kind mtdd --yes 2>&1) && fail "переход при WEB: $out"
grep -q "скорость" <<< "$out" && grep -q "8192 бит/с у: bob" <<< "$out" || fail "причины отказа: $out"
grep -q "PROXY protocol" <<< "$out" && fail "PROXY protocol всё ещё мешает переходу: $out"
[ "$ENGINE_KIND" = telemt ] && [ ! -s "$t/switch.log" ] || fail "отказ всё же что-то сделал"
WEB_ENABLED=false; PROXY_PROTOCOL=false
sed -i 's/4000:0/16384:0/' "$SECRETS_FILE"
grep -q "рекламный тег" <<< "$(AD_TAG="" mtdd_mgr_switch_blockers)" && fail "переход без ad-tag отклоняется"
_fetch_fail=true
for channel in main dev 1.0.3 v1.0.2; do
    engine_switch_kind mtdd --mtdd-channel "$channel" --yes > "$t/out" 2>&1 && fail 'переход при недоступном канале'
    [ "$(cat "$t/channel")" = "${channel#v}" ] && [ "$ENGINE_KIND" = telemt ] || fail "канал $channel"
done
: > "$t/switch.log"
for args in 'mtdd --mtdd-channel beta' 'telemt --mtdd-channel dev' 'mtdd --mtdd-channel' 'mtdd --plan --yes' 'mtdd --mtdd-channel dev --mtdd-channel main'; do
    read -ra argv <<< "$args"
    if engine_switch_kind "${argv[@]}" > "$t/out" 2>&1; then fail "приняты $args"; fi
done
[ ! -s "$t/switch.log" ] || fail 'неверный ввод изменил движок'
engine_switch_kind mtdd --yes > "$t/out" 2>&1 && fail 'переход без совместимого бинарника'
[ "$ENGINE_KIND" = telemt ] && [ "$(cat "$t/switch.log")" = fetch:mtdd ] \
    && [ ! -s "$t/saved" ] || fail 'сбой загрузки остановил движок или сохранил настройки'
[ "$(cat "$t/channel")" = main ] || fail "канал по умолчанию"
_fetch_fail=false; : > "$t/switch.log"
engine_switch_kind mtdd --yes > "$t/out" 2>&1 || fail "переход на mtdd: $(cat "$t/out")"
[ "$(tr '\n' ' ' < "$t/switch.log")" = "fetch:mtdd remove:telemt autostart:mtdd run:mtdd:mgr " ] || fail "порядок перехода: $(cat "$t/switch.log")"
[ "$ENGINE_KIND" = mtdd ] && mtdd_mgr_active && [ "$(tail -1 "$t/saved")" = ENGINE_KIND=mtdd ] || fail "вид движка после перехода"
: > "$t/switch.log"; _run_fail=telemt
touch "$MTDD_NET_UNIT"
mtdd_net_is_enabled() { [ -f "$MTDD_NET_UNIT" ]; }
mtdd_net_disable() { echo net-off >> "$t/switch.log"; rm -f "$MTDD_NET_UNIT"; }
mtdd_net_enable() { echo "net-on:$ENGINE_KIND" >> "$t/switch.log"; touch "$MTDD_NET_UNIT"; }
# Без Docker в PATH telemt ставится бинарником, с Docker — остаётся в нём.
_no_docker=""; command -v docker >/dev/null 2>&1 || _no_docker="fetch-telemt:binary "
engine_switch_kind telemt --yes >/dev/null 2>&1 && fail "провал telemt не замечен"
[ "$(tr '\n' ' ' < "$t/switch.log")" = "${_no_docker}net-off remove:mtdd autostart:telemt run:telemt:tm remove:telemt autostart:mtdd run:mtdd:mgr net-on:mtdd " ] || fail "откат: $(cat "$t/switch.log")"
[ -f "$MTDD_NET_UNIT" ] || fail "профиль не возвращён после отката"
[ -z "$_no_docker" ] || [ "$ENGINE_BACKEND" = binary ] || fail "без Docker telemt не ушёл на бинарник: $ENGINE_BACKEND"
[ "$ENGINE_KIND" = mtdd ] && [ "$(tail -1 "$t/saved")" = ENGINE_KIND=mtdd ] || fail "после отката вид не mtdd"
: > "$t/switch.log"; _run_fail=""
_net_disable_orig=$(declare -f mtdd_net_disable)
mtdd_net_disable() { return 1; }
engine_switch_kind telemt --yes > "$t/out" 2>&1 && fail "переход при ошибке восстановления сети"
! grep -q '^remove:' "$t/switch.log" && [ "$ENGINE_KIND" = mtdd ] || fail "движок остановлен до восстановления сети"
eval "$_net_disable_orig"
: > "$t/switch.log"
engine_switch_kind telemt --yes >/dev/null 2>&1 || fail "обратно на telemt"
[ ! -e "$MTDD_NET_UNIT" ] && grep -q '^net-off$' "$t/switch.log" || fail "профиль остался у telemt"
[ "$ENGINE_KIND" = telemt ] && ! mtdd_mgr_active && [ -z "$DETECTED_CONFIG_PATH" ] || fail "контекст после возврата на telemt"
ENGINE_KIND=mtdd; mtdd_mgr_ctx
mkdir -p "$INSTALL_DIR/cache"; printf 'main|2026-10-29T00:00:00Z|1|u|s\n' > "$INSTALL_DIR/cache/mtdd_channels"
j=$(handle_engine_command status --json 2>/dev/null) || fail "engine status --json"
jq -e '.backend == "mtdd" and .target == false and .engine_kind == "mtdd" and .service == "mtproxyl-mtdd" and .supported == false and (.reason|test("Нет службы"))' <<< "$j" >/dev/null \
    || fail "JSON движка для панели: $j"
ENGINE_KIND=telemt; mtdd_mgr_ctx
MTPROXYL_MODE=reanimator; engine_switch_kind mtdd --yes >/dev/null 2>&1 && fail "смена движка в Reanimator"
MTPROXYL_MODE=manager

# WEB-переход проверяет изменения до остановки и возвращает профиль при сбое.
rm -f "$INSTALL_DIR/cache/engine-web-mtdd.conf" "$INSTALL_DIR/cache/engine-web-telemt.conf"
source "$repo/lib/front.sh"
source "$repo/lib/web.sh"
WEB_ENABLED=true; PROXY_MODE=combined; WEB_CARRIER=stream; WEB_CARRIERS=stream,websocket; WEB_SECRET_MODE=plain
WEB_DOMAIN=web.example.org; WEB_HOSTS=""; WEB_BASE_PATH=""
ENGINE_KIND=telemt; mtdd_mgr_ctx
plan=$(engine_switch_kind mtdd --plan) || fail "WEB preview"
jq -e '.from == "telemt" and .to == "mtdd" and .mtdd_channel == "main" and (.blockers|length)==0 and (.changes|length)>0' <<< "$plan" >/dev/null || fail "WEB plan"
[ "$WEB_CARRIER" = stream ] || fail "preview изменил carrier"
generate_telemt_config() {
    [ "$ENGINE_KIND" = mtdd ] || return 0
    MTDD_MGR_CHECK_BIN="${MTPROXYL_TEST_MTDD_BIN:-$MTDD_MGR_BIN}" generate_mtdd_config
}
_web_fail=""
web_enable() { echo "web:$ENGINE_KIND:$WEB_CARRIER" >> "$t/switch.log"; [ "$_web_fail" != "$ENGINE_KIND" ]; }
engine_switch_kind mtdd --yes > "$t/out" 2>&1 || fail "WEB переход: $(cat "$t/out")"
[ "$ENGINE_KIND" = mtdd ] && [ "$WEB_CARRIER" = websocket ] && [ "$WEB_SECRET_MODE" = dd ] || fail "mtdd WEB профиль"
_web_fail=telemt
engine_switch_kind telemt --yes > "$t/out" 2>&1 && fail "сбой WEB не откатил движок"
[ "$ENGINE_KIND" = mtdd ] && [ "$WEB_CARRIER" = websocket ] || fail "WEB профиль после отката"
grep -q '^web:mtdd:websocket$' "$t/switch.log" || fail "WEB не восстановлен"
_web_fail=""
engine_switch_kind telemt --yes > "$t/out" 2>&1 || fail "WEB возврат telemt: $(cat "$t/out")"
[ "$WEB_CARRIER" = stream ] && [ "$WEB_CARRIERS" = stream,websocket ] && [ "$WEB_SECRET_MODE" = plain ] || fail "telemt WEB профиль потерян"
# Возврат к профилю без WEB освобождает публичный порт до старта движка.
WEB_ENABLED=false; PROXY_MODE=mtproto; engine_web_snapshot mtdd
engine_web_restore telemt
front_stop() { echo stop > "$t/front-stop"; }
engine_switch_kind mtdd --yes > "$t/out" 2>&1 || fail "WEB -> MTProto: $(cat "$t/out")"
[ "$WEB_ENABLED" = false ] && [ -f "$t/front-stop" ] || fail "публичный frontend не снят"
engine_switch_kind telemt --yes > "$t/out" 2>&1 || fail "MTProto -> WEB: $(cat "$t/out")"
[ "$WEB_ENABLED" = true ] || fail "WEB не восстановлен"
# Прямой WEB mtdd при переходе с telemt+WEB тоже должен освобождать :443 до старта движка.
rm -f "$t/front-stop"
MASKING_ENABLED=true; PROXY_PORT=443; WEB_PUBLIC_PORT=443; WEB_LAYOUT=shared; WEB_FRONTEND=nginx; WEB_ENABLED=true; PROXY_MODE=combined; MTDD_WEB_DIRECT=true; SELFMASK_ENABLED=false; WEB_CARRIER=websocket; WEB_CARRIERS=websocket,https; WEB_SECRET_MODE=dd
engine_web_snapshot mtdd
MTDD_WEB_DIRECT=false; engine_web_restore telemt
engine_switch_kind mtdd --yes > "$t/out" 2>&1 || fail "telemt WEB -> mtdd direct WEB: $(cat "$t/out")"
[ "$MTDD_WEB_DIRECT" = true ] && [ -f "$t/front-stop" ] || fail "фронтенд не снят с :443 перед прямым WEB mtdd"
echo "OK mtdd_manager"
