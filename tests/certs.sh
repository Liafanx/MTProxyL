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


# 6. Изоляция certbot: чужие сайты системного nginx в renewal/ не трогаются ни
#    при certs status, ни при certs check, ни при certs renew [--force].
mkdir -p "$tmp/le/live/mtproto.example.org" "$tmp/le/live/web.example.org" \
         "$tmp/le/live/site1.example.org" "$tmp/le/live/other-site.example.org" \
         "$tmp/le/renewal"
make_cert "$tmp/le/live/mtproto.example.org" "mtproto.example.org" 60
make_cert "$tmp/le/live/web.example.org" "web.example.org" 60
make_cert "$tmp/le/live/site1.example.org" "site1.example.org" 60
make_cert "$tmp/le/live/other-site.example.org" "other-site.example.org" 60

cat > "$tmp/le/renewal/mtproto.example.org.conf" <<EOF
fullchain = $tmp/le/live/mtproto.example.org/fullchain.pem
[renewalparams]
authenticator = webroot
webroot_path = /var/www/mtproxyl-selfmask,
EOF
cat > "$tmp/le/renewal/web.example.org.conf" <<EOF
fullchain = $tmp/le/live/web.example.org/fullchain.pem
[renewalparams]
authenticator = webroot
webroot_path = /var/www/mtproxyl-selfmask,
EOF
cat > "$tmp/le/renewal/site1.example.org.conf" <<EOF
fullchain = $tmp/le/live/site1.example.org/fullchain.pem
[renewalparams]
authenticator = nginx
installer = nginx
EOF
cat > "$tmp/le/renewal/other-site.example.org.conf" <<EOF
fullchain = $tmp/le/live/other-site.example.org/fullchain.pem
[renewalparams]
authenticator = webroot
webroot_path = /var/www/html,
EOF

cb_log="$tmp/certbot.log"
(
    _SETTINGS_READ_ONLY=1
    INSTALL_DIR="$tmp/opt"
    PANEL_CONFIG_DIR="$tmp/panel_empty"
    SELFMASK_DEPLOY_HOOK="$tmp/deploy-hook.sh"
    CERTS_LE_RENEWAL_DIR="$tmp/le/renewal"
    CERTS_LE_LIVE_DIR="$tmp/le/live"
    set +e
    source lib/colors.sh
    source lib/utils.sh
    source lib/selfmask.sh
    source lib/certs.sh
    set -e
    check_root() { return 0; }
    _selfmask_cert_dir() { echo "$tmp/le/live/mtproto.example.org"; }
    web_is_enabled() { return 0; }
    web_uses_managed_nginx() { return 0; }
    web_needs_separate_cert() { return 0; }
    web_has_own_cert() { return 0; }
    web_domain() { echo "web.example.org"; }
    web_exact_hostnames() { echo "web.example.org"; }
    web_public_port() { echo 0; }
    web_cert_dir() { echo "$tmp/le/live/web.example.org"; }
    front_is_active() { return 1; }
    certs_apply() { echo "certs_apply" >> "$cb_log"; return 0; }
    certbot() { echo "certbot $*" >> "$cb_log"; return 0; }
    SELFMASK_ENABLED=true
    SELFMASK_DOMAIN=mtproto.example.org
    SELFMASK_CERT_MODE=letsencrypt
    PROXY_PORT=0
    MTDD_OWN_TLS=false
    MTDD_WEB_DIRECT=false
    API_TLS=off

    st=$(certs_status_json)
    jq -e '
        .renewal.renewal_configs == 2 and
        (.renewal.managed_certs | sort) == ["mtproto.example.org", "web.example.org"] and
        (.renewal.skipped_certs | length) == 0
    ' <<< "$st" >/dev/null

    : > "$cb_log"
    certs_check >/dev/null
    grep -Fxq 'certbot renew --dry-run --cert-name mtproto.example.org --no-directory-hooks --disable-renew-updates --no-random-sleep-on-renew' "$cb_log"
    grep -Fxq 'certbot renew --dry-run --cert-name web.example.org --no-directory-hooks --disable-renew-updates --no-random-sleep-on-renew' "$cb_log"
    ! grep -q 'site1.example.org' "$cb_log"
    ! grep -q 'other-site.example.org' "$cb_log"
    [ "$(wc -l < "$cb_log" | tr -d ' ')" -eq 2 ]

    : > "$cb_log"
    certs_renew >/dev/null
    grep -Fxq 'certbot renew --cert-name mtproto.example.org --no-directory-hooks --disable-renew-updates --no-random-sleep-on-renew' "$cb_log"
    grep -Fxq 'certbot renew --cert-name web.example.org --no-directory-hooks --disable-renew-updates --no-random-sleep-on-renew' "$cb_log"
    grep -Fxq 'certs_apply' "$cb_log"
    ! grep -q -- '--force-renewal' "$cb_log"
    ! grep -q 'site1.example.org' "$cb_log"

    : > "$cb_log"
    certs_renew --force >/dev/null
    grep -Fxq 'certbot renew --cert-name mtproto.example.org --no-directory-hooks --disable-renew-updates --no-random-sleep-on-renew --force-renewal' "$cb_log"
    grep -Fxq 'certbot renew --cert-name web.example.org --no-directory-hooks --disable-renew-updates --no-random-sleep-on-renew --force-renewal' "$cb_log"
    ! grep -q 'site1.example.org' "$cb_log"
)

# 7. Внешний сертификат Selfmask + чужие конфиги системного nginx в renewal/:
#    certbot вообще не запускается.
(
    _SETTINGS_READ_ONLY=1
    INSTALL_DIR="$tmp/opt"
    PANEL_CONFIG_DIR="$tmp/panel_empty"
    SELFMASK_DEPLOY_HOOK="$tmp/deploy-hook.sh"
    CERTS_LE_RENEWAL_DIR="$tmp/le/renewal"
    CERTS_LE_LIVE_DIR="$tmp/le/live"
    set +e
    source lib/colors.sh
    source lib/utils.sh
    source lib/selfmask.sh
    source lib/certs.sh
    set -e
    check_root() { return 0; }
    certbot() { echo "UNEXPECTED certbot $*" >> "$cb_log"; return 1; }
    SELFMASK_ENABLED=true
    SELFMASK_DOMAIN=site1.example.org
    SELFMASK_CERT_MODE=external
    SELFMASK_CERT_DIR="$tmp/le/live/site1.example.org"
    PROXY_PORT=0
    MTDD_OWN_TLS=false
    MTDD_WEB_DIRECT=false
    API_TLS=off

    st=$(certs_status_json)
    jq -e '.renewal.renewal_configs == 0 and (.renewal.managed_certs | length) == 0' <<< "$st" >/dev/null
    : > "$cb_log"
    certs_check >/dev/null
    [ ! -s "$cb_log" ]
    ! certs_renew >/dev/null 2>&1
    [ ! -s "$cb_log" ]
)

# 8. Даже если домен Selfmask совпадает с конфигом certbot системного nginx или
#    содержит pre_hook/post_hook — MTProxyL пропускает его и не дёргает certbot.
cat > "$tmp/le/renewal/hooked.example.org.conf" <<EOF
fullchain = $tmp/le/live/site1.example.org/fullchain.pem
[renewalparams]
authenticator = standalone
pre_hook = systemctl stop nginx
post_hook = systemctl start nginx
EOF
for bad_case in site1.example.org hooked.example.org; do
    (
        _SETTINGS_READ_ONLY=1
        INSTALL_DIR="$tmp/opt"
        PANEL_CONFIG_DIR="$tmp/panel_empty"
        SELFMASK_DEPLOY_HOOK="$tmp/deploy-hook.sh"
        CERTS_LE_RENEWAL_DIR="$tmp/le/renewal"
        CERTS_LE_LIVE_DIR="$tmp/le/live"
        set +e
        source lib/colors.sh
        source lib/utils.sh
        source lib/selfmask.sh
        source lib/certs.sh
        set -e
        check_root() { return 0; }
        if [ "$bad_case" = hooked.example.org ]; then
            mkdir -p "$tmp/le/live/hooked.example.org"
            cp "$tmp/le/live/site1.example.org/"*.pem "$tmp/le/live/hooked.example.org/"
            sed -i "s|site1.example.org|hooked.example.org|g" "$tmp/le/renewal/hooked.example.org.conf"
        fi
        _selfmask_cert_dir() { echo "$tmp/le/live/$bad_case"; }
        certbot() { echo "UNEXPECTED certbot $*" >> "$cb_log"; return 1; }
        SELFMASK_ENABLED=true
        SELFMASK_DOMAIN="$bad_case"
        SELFMASK_CERT_MODE=letsencrypt
        PROXY_PORT=0
        MTDD_OWN_TLS=false
        MTDD_WEB_DIRECT=false
        API_TLS=off

        st=$(certs_status_json)
        jq -e '.renewal.renewal_configs == 0 and (.renewal.skipped_certs | length) == 1' <<< "$st" >/dev/null
        : > "$cb_log"
        certs_check >/dev/null
        [ ! -s "$cb_log" ]
        ! certs_renew >/dev/null 2>&1
        [ ! -s "$cb_log" ]
    )
done

# 9. Отдельный сертификат веб-панели (подписан не самоподписанным CA): попадает
#    в managed_certs и обновляется; самоподписанный panel.crt — нет.
mkdir -p "$tmp/ca" "$tmp/le/live/panel.example.org" "$tmp/panel_sep_cfg" "$tmp/panel_sep_certs"
openssl req -x509 -newkey rsa:2048 -nodes -days 365 \
    -keyout "$tmp/ca/ca.key" -out "$tmp/ca/ca.crt" -subj "/CN=Test LE CA" >/dev/null 2>&1
openssl req -new -newkey rsa:2048 -nodes \
    -keyout "$tmp/le/live/panel.example.org/privkey.pem" -out "$tmp/ca/panel.csr" \
    -subj "/CN=panel.example.org" -addext "subjectAltName=DNS:panel.example.org" >/dev/null 2>&1
openssl x509 -req -in "$tmp/ca/panel.csr" -CA "$tmp/ca/ca.crt" -CAkey "$tmp/ca/ca.key" \
    -CAcreateserial -out "$tmp/le/live/panel.example.org/fullchain.pem" -days 60 \
    -copy_extensions copy >/dev/null 2>&1
cat > "$tmp/le/renewal/panel.example.org.conf" <<EOF
fullchain = $tmp/le/live/panel.example.org/fullchain.pem
[renewalparams]
authenticator = standalone
EOF
cp "$tmp/le/live/panel.example.org/fullchain.pem" "$tmp/panel_sep_certs/panel.crt"
cp "$tmp/le/live/panel.example.org/privkey.pem" "$tmp/panel_sep_certs/panel.key"
cat > "$tmp/panel_sep_cfg/config.toml" <<EOF
cert_file = "$tmp/panel_sep_certs/panel.crt"
key_file = "$tmp/panel_sep_certs/panel.key"
listen = "127.0.0.1:8080"
EOF
(
    _SETTINGS_READ_ONLY=1
    INSTALL_DIR="$tmp/opt"
    PANEL_CONFIG_DIR="$tmp/panel_sep_cfg"
    PANEL_CERTS_DIR="$tmp/panel_sep_certs"
    CERTS_LE_RENEWAL_DIR="$tmp/le/renewal"
    CERTS_LE_LIVE_DIR="$tmp/le/live"
    set +e
    source lib/colors.sh
    source lib/utils.sh
    source lib/selfmask.sh
    source lib/certs.sh
    set -e
    check_root() { return 0; }
    certbot() { echo "certbot $*" >> "$cb_log"; return 0; }
    SELFMASK_ENABLED=false
    PROXY_PORT=0
    MTDD_OWN_TLS=false
    MTDD_WEB_DIRECT=false
    API_TLS=off

    st=$(certs_status_json)
    jq -e '.renewal.renewal_configs == 1 and .renewal.managed_certs == ["panel.example.org"]' <<< "$st" >/dev/null
    : > "$cb_log"
    certs_check >/dev/null
    grep -Fxq 'certbot renew --dry-run --cert-name panel.example.org --no-directory-hooks --disable-renew-updates --no-random-sleep-on-renew' "$cb_log"
    [ "$(wc -l < "$cb_log" | tr -d ' ')" -eq 1 ]

    # Самоподписанный panel.crt не должен матчиться с renewal-конфигами.
    make_cert "$tmp/panel_self" "panel.example.org" 60
    cp "$tmp/panel_self/fullchain.pem" "$tmp/panel_sep_certs/panel.crt"
    cp "$tmp/panel_self/privkey.pem" "$tmp/panel_sep_certs/panel.key"
    st_ss=$(certs_status_json)
    jq -e '.renewal.renewal_configs == 0 and (.renewal.managed_certs | length) == 0' <<< "$st_ss" >/dev/null
)

# 10. Порт 80: системный nginx.service считается busy ("nginx (системный)"),
#     а mtproxyl-pq-nginx.service — managed ("nginx").
(
    _SETTINGS_READ_ONLY=1
    INSTALL_DIR="$tmp/opt"
    PANEL_CONFIG_DIR="$tmp/panel_empty"
    CERTS_LE_RENEWAL_DIR="$tmp/renewal"
    set +e
    source lib/colors.sh
    source lib/utils.sh
    source lib/selfmask.sh
    source lib/certs.sh
    set -e
    SELFMASK_ENABLED=false
    PROXY_PORT=0
    MTDD_OWN_TLS=false
    MTDD_WEB_DIRECT=false
    API_TLS=off
    ss() {
        printf 'State Recv-Q Send-Q Local Address:Port Peer Address:PortProcess\n'
        printf 'LISTEN 0 511 0.0.0.0:80 0.0.0.0:* users:(("nginx",pid=4242,fd=6))\n'
    }
    _certs_pid_unit() { echo "nginx.service"; }
    st_sys=$(certs_status_json)
    jq -e '.renewal.port80_status == "busy" and .renewal.port80_holder == "nginx (системный)"' <<< "$st_sys" >/dev/null

    _certs_pid_unit() { echo "mtproxyl-pq-nginx.service"; }
    st_own=$(certs_status_json)
    jq -e '.renewal.port80_status == "managed" and .renewal.port80_holder == "nginx"' <<< "$st_own" >/dev/null
)

echo "OK certs"
