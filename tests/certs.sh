#!/bin/bash
# Тест модуля lib/certs.sh: инвентаризация, сверка ключа/SAN/живого порта,
# копии mtdd/панели и deploy-hook rev 2.
set -euo pipefail
cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
live_pid=""
cleanup() {
    [ -n "$live_pid" ] && kill "$live_pid" 2>/dev/null || true
    rm -rf "$tmp"
}
trap cleanup EXIT

make_cert() {
    local dir="$1" cn="$2" days="${3:-60}"
    mkdir -p "$dir"
    openssl req -x509 -newkey rsa:2048 -nodes -days "$days" \
        -keyout "$dir/privkey.pem" -out "$dir/fullchain.pem" \
        -subj "/CN=${cn}" -addext "subjectAltName=DNS:${cn}" >/dev/null 2>&1
}

make_cert "$tmp/c_ok" "example.org" 60
make_cert "$tmp/c_other" "other.example.org" 60
make_cert "$tmp/c_soon" "example.org" 10
make_cert "$tmp/c_badkey" "example.org" 60
cp "$tmp/c_other/privkey.pem" "$tmp/c_badkey/privkey.pem"

# Поднимаем локальный TLS-сервер с c_ok на свободном порту для проверки live_check.
port_file="$tmp/port"
python3 - "$tmp/c_ok/fullchain.pem" "$tmp/c_ok/privkey.pem" "$port_file" <<'PY' &
import socket, ssl, sys
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(sys.argv[1], sys.argv[2])
srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("127.0.0.1", 0))
srv.listen(8)
with open(sys.argv[3], "w") as f:
    f.write(str(srv.getsockname()[1]))
while True:
    try:
        conn, _ = srv.accept()
        try:
            with ctx.wrap_socket(conn, server_side=True) as s:
                s.settimeout(0.5)
                try: s.recv(1)
                except Exception: pass
        except Exception:
            conn.close()
    except Exception:
        break
PY
live_pid=$!
for _ in $(seq 1 40); do
    [ -s "$port_file" ] && break
    sleep 0.1
done
live_port=$(cat "$port_file")
[ -n "$live_port" ]

# 1. Нормальный сертификат + совпадение живого порта + актуальный deploy-hook.
out1=$(
    _SETTINGS_READ_ONLY=1
    INSTALL_DIR="$tmp/opt"
    PANEL_CONFIG_DIR="$tmp/panel_empty"
    SELFMASK_DEPLOY_HOOK="$tmp/deploy-hook.sh"
    CERTS_LE_RENEWAL_DIR="$tmp/renewal"
    mkdir -p "$INSTALL_DIR" "$PANEL_CONFIG_DIR" "$CERTS_LE_RENEWAL_DIR"
    set +e
    source lib/colors.sh
    source lib/utils.sh
    source lib/selfmask.sh
    source lib/certs.sh
    set -e
    _selfmask_install_deploy_hook
    SELFMASK_ENABLED=true
    SELFMASK_DOMAIN=example.org
    SELFMASK_CERT_MODE=external
    SELFMASK_CERT_DIR="$tmp/c_ok"
    PROXY_PORT="$live_port"
    PROXY_BIND_IP=127.0.0.1
    MTDD_OWN_TLS=false
    MTDD_WEB_DIRECT=false
    API_TLS=off
    certs_status_json
)
jq -e '
    .summary.total == 1 and
    .summary.ok == 1 and
    .certs[0].status == "ok" and
    .certs[0].key_matches == true and
    .certs[0].san_ok == true and
    .certs[0].live_check == "match" and
    .renewal.deploy_hook_exists == true and
    .renewal.deploy_hook_current == true
' <<< "$out1" >/dev/null
grep -q 'MTPROXYL_DEPLOY_HOOK_REV=2' "$tmp/deploy-hook.sh"
grep -q 'certs apply --from-hook' "$tmp/deploy-hook.sh"

# 2. Несовпадение ключа + рассинхронизация копии mtdd_own_tls + mismatch живого порта.
mkdir -p "$tmp/opt/mtdd/own-tls/current"
cp "$tmp/c_other/fullchain.pem" "$tmp/opt/mtdd/own-tls/current/fullchain.pem"
cp "$tmp/c_other/privkey.pem" "$tmp/opt/mtdd/own-tls/current/privkey.pem"
out2=$(
    _SETTINGS_READ_ONLY=1
    INSTALL_DIR="$tmp/opt"
    PANEL_CONFIG_DIR="$tmp/panel_empty"
    SELFMASK_DEPLOY_HOOK="$tmp/missing-hook.sh"
    CERTS_LE_RENEWAL_DIR="$tmp/renewal"
    set +e
    source lib/colors.sh
    source lib/utils.sh
    source lib/selfmask.sh
    source lib/certs.sh
    set -e
    mtdd_mgr_active() { return 0; }
    SELFMASK_ENABLED=true
    SELFMASK_DOMAIN=example.org
    SELFMASK_CERT_MODE=external
    SELFMASK_CERT_DIR="$tmp/c_badkey"
    PROXY_PORT="$live_port"
    PROXY_BIND_IP=127.0.0.1
    MTDD_OWN_TLS=true
    MTDD_MGR_DIR="$tmp/opt/mtdd"
    MTDD_WEB_DIRECT=false
    API_TLS=off
    certs_status_json
)
jq -e '
    .summary.total == 2 and
    (.certs[] | select(.id=="selfmask") | .status == "error" and .key_matches == false and .live_check == "mismatch") and
    (.certs[] | select(.id=="mtdd_own_tls") | .source_synced == false and .san_ok == false) and
    .renewal.deploy_hook_exists == false
' <<< "$out2" >/dev/null

# 3. Скоро истекающий сертификат (< 14 дней => urgent).
out3=$(
    _SETTINGS_READ_ONLY=1
    INSTALL_DIR="$tmp/opt"
    PANEL_CONFIG_DIR="$tmp/panel_empty"
    SELFMASK_DEPLOY_HOOK="$tmp/deploy-hook.sh"
    CERTS_LE_RENEWAL_DIR="$tmp/renewal"
    set +e
    source lib/colors.sh
    source lib/utils.sh
    source lib/selfmask.sh
    source lib/certs.sh
    set -e
    SELFMASK_ENABLED=true
    SELFMASK_DOMAIN=example.org
    SELFMASK_CERT_MODE=external
    SELFMASK_CERT_DIR="$tmp/c_soon"
    PROXY_PORT=0
    MTDD_OWN_TLS=false
    MTDD_WEB_DIRECT=false
    API_TLS=off
    certs_status_json
)
jq -e '.certs[0].status == "urgent" and .summary.urgent == 1 and .summary.needs_attention == true' <<< "$out3" >/dev/null

# 4. Несовпадение SAN у внешнего сертификата.
out4=$(
    _SETTINGS_READ_ONLY=1
    INSTALL_DIR="$tmp/opt"
    PANEL_CONFIG_DIR="$tmp/panel_empty"
    SELFMASK_DEPLOY_HOOK="$tmp/deploy-hook.sh"
    CERTS_LE_RENEWAL_DIR="$tmp/renewal"
    set +e
    source lib/colors.sh
    source lib/utils.sh
    source lib/selfmask.sh
    source lib/certs.sh
    set -e
    SELFMASK_ENABLED=true
    SELFMASK_DOMAIN=example.org
    SELFMASK_CERT_MODE=external
    SELFMASK_CERT_DIR="$tmp/c_other"
    PROXY_PORT=0
    MTDD_OWN_TLS=false
    MTDD_WEB_DIRECT=false
    API_TLS=off
    certs_status_json
)
jq -e '.certs[0].status == "error" and .certs[0].san_ok == false' <<< "$out4" >/dev/null

# 5. certs_apply с подменой служб: обновляет только когда отпечаток изменился,
#    и при --from-hook чужого каталога не вызывает reload фронтенда.
calls_log="$tmp/calls.log"
mkdir -p "$tmp/panel_cfg" "$tmp/panel_certs"
cp "$tmp/c_soon/fullchain.pem" "$tmp/panel_certs/panel.crt"
cp "$tmp/c_soon/privkey.pem" "$tmp/panel_certs/panel.key"
cat > "$tmp/panel_cfg/config.toml" <<EOF
cert_file = "$tmp/panel_certs/panel.crt"
key_file = "$tmp/panel_certs/panel.key"
listen = "127.0.0.1:8080"
EOF
(
    _SETTINGS_READ_ONLY=1
    INSTALL_DIR="$tmp/opt"
    PANEL_CONFIG_DIR="$tmp/panel_cfg"
    PANEL_CERTS_DIR="$tmp/panel_certs"
    set +e
    source lib/colors.sh
    source lib/utils.sh
    source lib/selfmask.sh
    source lib/certs.sh
    set -e
    check_root() { return 0; }
    front_is_active() { return 0; }
    front_service() { echo nginx; }
    systemctl() { echo "systemctl $*" >> "$calls_log"; return 0; }
    install() {
        # Убираем -o/-g в тесте без root.
        local -a a=()
        while [ $# -gt 0 ]; do
            case "$1" in -o|-g) shift 2 ;; *) a+=("$1"); shift ;; esac
        done
        command install "${a[@]}"
    }
    SELFMASK_ENABLED=true
    SELFMASK_DOMAIN=example.org
    SELFMASK_CERT_MODE=external
    SELFMASK_CERT_DIR="$tmp/c_ok"
    MTPROXYL_MODE=reanimator
    MTDD_OWN_TLS=false
    MTDD_WEB_DIRECT=false
    API_TLS=off
    # Чужой lineage — фронтенд не трогаем, панель не трогаем.
    certs_apply --from-hook "$tmp/c_other" >/dev/null
    [ ! -s "$calls_log" ]
    # Наш lineage — фронтенд reload, панель обновляется и рестартует.
    certs_apply --from-hook "$tmp/c_ok" >/dev/null
    grep -q 'systemctl reload nginx' "$calls_log"
    grep -q 'systemctl restart mtproxyl-panel' "$calls_log"
    cmp -s "$tmp/c_ok/fullchain.pem" "$tmp/panel_certs/panel.crt"
    # Повторный apply — панель НЕ рестартует, так как отпечаток уже совпадает.
    : > "$calls_log"
    certs_apply >/dev/null
    grep -q 'systemctl reload nginx' "$calls_log"
    ! grep -q 'systemctl restart mtproxyl-panel' "$calls_log"
)

echo "OK certs"
