#!/bin/bash
# Права панели проверяются только в каталоге теста, без изменения /etc.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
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
echo 'OK sudo-rs'
