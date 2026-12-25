#!/bin/bash
# Права панели проверяются только в каталоге теста, без изменения /etc.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
chmod 755 "$tmp"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/panel-1.5.1" <<'STUB'
#!/bin/sh
echo "mtproxyl-panel 1.5.1"
STUB
cat > "$tmp/panel-1.5.0" <<'STUB'
#!/bin/sh
echo "mtproxyl-panel 1.5.0"
STUB
cat > "$tmp/panel-1.10.0" <<'STUB'
#!/bin/sh
echo "mtproxyl-panel 1.10.0"
STUB
cat > "$tmp/panel-src-old" <<'STUB'
#!/bin/sh
echo "mtproxyl-panel source-dev"
STUB
cat > "$tmp/panel-src-new" <<'STUB'
#!/bin/sh
# --remove-destination
echo "mtproxyl-panel source-dev"
STUB
chmod 755 "$tmp"/panel-*
cat > "$tmp/bin/visudo" <<'STUB'
#!/bin/sh
if [ "$1" = -V ];then echo 'visudo-rs 0.2.13';exit;fi
[ -z "${REJECT_POLICY:-}" ] || exit 1
if grep -E '^mtproxyl-panel .*NOPASSWD: .*[*]' "$2";then echo 'wildcards in sudo-rs' >&2;exit 1;fi
exit 0
STUB
cat > "$tmp/cli" <<'STUB'
#!/bin/sh
printf '<%s>' "$@"
if [ "$1" = target-config ];then cat;fi
STUB
chmod 755 "$tmp/bin/visudo" "$tmp/cli"
for cmd in systemctl journalctl docker;do cp "$tmp/cli" "$tmp/bin/$cmd";done
sed -e '/^_cmd=/,$d' -e "s#/usr/lib/mtproxyl-panel#$tmp/policy#g" mtproxyl-panel/install.sh >"$tmp/lib"
(
 # shellcheck source=/dev/null
 source "$tmp/lib"
 SUDO=""
 PATH="$tmp/bin:$PATH"
 PANEL_BINARY_PATH="$tmp/panel-1.5.1"
 SUDOERS_FILE="$tmp/panel"
 MTPROXYL_SUDOERS_FILE="$tmp/bridge"
 QUIET_SUDOERS_FILE="$tmp/quiet"
 MTPROXYL_ENABLED=true
 install_sudoers_dropin /usr/local/bin/telemt demo
 install_mtproxyl_sudoers "$tmp/cli" "$tmp"
)
grep -Fq "NOPASSWD: $tmp/cli mode --json" "$tmp/bridge"
gate="$tmp/policy/exec"
grep -Fq "NOPASSWD: $tmp/cli doctor --json" "$tmp/bridge"
grep -Fxq "mtproxyl-panel ALL=(root) NOPASSWD: $tmp/cli builder --json" "$tmp/bridge"
[ -x "$gate" ]
[ "$("$gate" "$tmp/cli" builder --json)" = "<builder><--json>" ]
[ "$("$gate" "$tmp/cli" certs status --json)" = "<certs><status><--json>" ]
[ "$("$gate" "$tmp/cli" certs renew --force)" = "<certs><renew><--force>" ]
[ "$("$gate" "$tmp/cli" doctor --backup mtproxyl-20261221-100000.tar.gz)" = "<doctor><--backup><mtproxyl-20261221-100000.tar.gz>" ]
[ "$("$gate" "$tmp/cli" settings set PROXY_LOG_LEVEL verbose)" = '<settings><set><PROXY_LOG_LEVEL><verbose>' ]
[ "$("$gate" "$tmp/cli" web set WEB_DOMAIN example.org)" = '<web><set><WEB_DOMAIN><example.org>' ]
[ "$(printf test | "$gate" "$tmp/cli" target-config write)" = '<target-config><write>test' ]
[ "$("$gate" journalctl -u demo -n 40 --no-pager -o short-iso)" = '<-u><demo><-n><40><--no-pager><-o><short-iso>' ]
[ "$("$gate" docker ps --quiet --filter name=demo)" = '<ps><--quiet><--filter><name=demo>' ]
deny(){
 if "$gate" "$@" >/dev/null 2>&1;then echo "unexpected grant $*" >&2;exit 1;fi
}
archive=mtproxyl-20261221-101010.tar.gz.enc
[ "$("$gate" "$tmp/cli" doctor --backup "$archive")" = "<doctor><--backup><$archive>" ]
[ "$("$gate" "$tmp/cli" restore --checked users "$archive")" = "<restore><--checked><users><$archive>" ]
deny "$tmp/cli" restore --checked unknown "$archive"
deny /usr/bin/id
deny "$tmp/cli" update
deny "$tmp/cli" doctor --fix
deny "$tmp/cli" certs apply --from-hook /etc/shadow
deny "$tmp/cli" builder --force
deny "$tmp/cli" changes expire abcdefabcdefabcdefabcdef
[ "$("$gate" "$tmp/cli" changes confirm abcdefabcdefabcdefabcdef)" = "<changes><confirm><abcdefabcdefabcdefabcdef>" ]
[ "$("$gate" "$tmp/cli" panel path /new --guard)" = "<panel><path></new><--guard>" ]
deny "$tmp/cli" mode manager unexpected
deny "$tmp/cli" settings set invalid value
deny journalctl -u other -n 40 --no-pager -o short-iso
deny docker run demo
deny "$tmp/cli" 'mode --json'
deny "$tmp/bin/cli" mode --json
# При отказе visudo в силе остаётся прежняя политика.
printf 'previous\n' >"$tmp/policy/cli.allow"
if (
 # shellcheck source=/dev/null
 source "$tmp/lib"
 SUDO=""
 PATH="$tmp/bin:$PATH"
 export REJECT_POLICY=1
 MTPROXYL_SUDOERS_FILE="$tmp/bridge"
 install_mtproxyl_sudoers "$tmp/cli" "$tmp"
) >"$tmp/rejected" 2>&1;then echo 'accepted rejected policy' >&2;exit 1;fi
grep -qx 'previous' "$tmp/policy/cli.allow" || { echo 'policy overwritten before validation' >&2; exit 1; }
# Современная панель 1.5.1+ получает только --remove-destination, без legacy cp -f.
grep -Fq "cp --remove-destination -f $tmp/panel-1.5.1 " "$tmp/panel"
if grep -Fq "cp -f $tmp/panel-1.5.1 " "$tmp/panel"; then
 echo "unexpected legacy cp -f rule for 1.5.1" >&2; exit 1
fi

# Текстовый скрипт (не ELF) никогда не получает переходное правило cp -f.
(
 # shellcheck source=/dev/null
 source "$tmp/lib"
 SUDO=""
 PATH="$tmp/bin:$PATH"
 PANEL_BINARY_PATH="$tmp/panel-1.5.0"
 SUDOERS_FILE="$tmp/panel-nonelf"
 MTPROXYL_ENABLED=true
 install_sudoers_dropin /usr/local/bin/telemt demo
 panel_is_elf "$(readlink -f /bin/sh)"
)
if grep -Fq "cp -f $tmp/panel-1.5.0 " "$tmp/panel-nonelf"; then
 echo "legacy cp -f granted for non-ELF script" >&2; exit 1
fi

# ELF-панель 1.5.0 получает переходное правило cp -f и при root-запуске, и при вызове из панели
# (mtproxyl update --no-restart из UI и RefreshSudoers после отката на 1.5.0).
(
 # shellcheck source=/dev/null
 source "$tmp/lib"
 panel_is_elf() { [ -f "$1" ] && [ -x "$1" ] && [ ! -L "$1" ]; }
 SUDO=""
 SUDO_USER=""
 PATH="$tmp/bin:$PATH"
 PANEL_BINARY_PATH="$tmp/panel-1.5.0"
 SUDOERS_FILE="$tmp/panel-legacy"
 MTPROXYL_ENABLED=true
 install_sudoers_dropin /usr/local/bin/telemt demo
 SUDO_USER="mtproxyl-panel"
 SUDOERS_FILE="$tmp/panel-from-panel"
 install_sudoers_dropin /usr/local/bin/telemt demo
)
grep -Fq "cp --remove-destination -f $tmp/panel-1.5.0 " "$tmp/panel-legacy"
grep -Fq "cp -f $tmp/panel-1.5.0 " "$tmp/panel-legacy"
grep -Fq "cp -f /usr/local/bin/telemt " "$tmp/panel-legacy"
grep -Fq "cp -f $tmp/panel-1.5.0 " "$tmp/panel-from-panel"

# После перехода на 1.5.1 / 1.10.0 или современную source-сборку правило cp -f снимается.
(
 # shellcheck source=/dev/null
 source "$tmp/lib"
 panel_is_elf() { [ -f "$1" ] && [ -x "$1" ] && [ ! -L "$1" ]; }
 SUDO=""
 SUDO_USER="mtproxyl-panel"
 PATH="$tmp/bin:$PATH"
 PANEL_BINARY_PATH="$tmp/panel-1.5.1"
 SUDOERS_FILE="$tmp/panel-151"
 install_sudoers_dropin /usr/local/bin/telemt demo
 PANEL_BINARY_PATH="$tmp/panel-1.10.0"
 SUDOERS_FILE="$tmp/panel-110"
 install_sudoers_dropin /usr/local/bin/telemt demo
 PANEL_BINARY_PATH="$tmp/panel-src-old"
 SUDOERS_FILE="$tmp/panel-src-old.s"
 install_sudoers_dropin /usr/local/bin/telemt demo
 PANEL_BINARY_PATH="$tmp/panel-src-new"
 SUDOERS_FILE="$tmp/panel-src-new.s"
 install_sudoers_dropin /usr/local/bin/telemt demo
)
if grep -Fq "cp -f $tmp/panel-1.5.1 " "$tmp/panel-151"; then
 echo "unexpected legacy cp -f for 1.5.1" >&2; exit 1
fi
if grep -Fq "cp -f $tmp/panel-1.10.0 " "$tmp/panel-110"; then
 echo "unexpected legacy cp -f for 1.10.0" >&2; exit 1
fi
grep -Fq "cp -f $tmp/panel-src-old " "$tmp/panel-src-old.s"
if grep -Fq "cp -f $tmp/panel-src-new " "$tmp/panel-src-new.s"; then
 echo "unexpected legacy cp -f for modern source build" >&2; exit 1
fi

echo 'OK sudo-rs'
