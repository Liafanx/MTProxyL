#!/bin/bash
# Совместимость существующего и скачанного mtdd до остановки текущего движка.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
INSTALL_DIR="$t/install"; VERSION=test
mkdir -p "$INSTALL_DIR"
for lib in colors utils settings detect selfmask mtdd mtdd_mgr mtdd_web; do source "$repo/lib/$lib.sh" || true; done
MTDD_MGR_DIR="$INSTALL_DIR/mtdd"; MTDD_MGR_CONFIG="$MTDD_MGR_DIR/config.json"
MTDD_MGR_TUNE="$MTDD_MGR_DIR/tune.json"; MTDD_CHANNEL_FILE="$INSTALL_DIR/mtdd.channel"
mkdir -p "$MTDD_MGR_DIR"
mtdd_mgr_names
mtdd_mgr_unsupported_reason() { return 0; }
MTDD_FETCH_DATE='2026-12-01T00:00:00Z'
write_binary() {
    local file="$1" version="$2" result="$3"
    cat > "$file" <<BIN
#!/bin/sh
case "\$*" in
  --version) echo 'mtdd $version' ;;
  *--check-config*) exit $result ;;
  *) exit 99 ;;
esac
BIN
    chmod 755 "$file"
}
write_binary "$t/old" 1.0.0 1
write_binary "$t/current" 1.0.1 0
write_binary "$t/unsupported" 1.0.1 1
fetch_source="$t/current"; fail_download=false
_mtdd_fetch_channel() {
    echo "$1" >> "$t/fetched"
    [ "$fail_download" != true ] || return 1
    cp "$fetch_source" "$2/$MTDD_ASSET"
}
WEB_ENABLED=false
printf '{"checkpoint":"preserved"}\n' > "$MTDD_MGR_CONFIG"
printf 'dev\n' > "$MTDD_CHANNEL_FILE"
cp "$t/old" "$MTDD_MGR_BIN"
mtdd_mgr_ensure_installed
[ ! -f "$t/fetched" ]
mtdd_mgr_ensure_installed --current >/dev/null
cmp "$t/current" "$MTDD_MGR_BIN"
cmp "$t/old" "$MTDD_MGR_DIR/prev/mtdd.prev"
[ "$(cat "$t/fetched")" = dev ]
[ "$(cat "$MTDD_MGR_DIR/prev/mtdd.prev.label")" = '1.0.0 (dev)' ]
mtdd_mgr_ensure_installed --current >/dev/null
[ "$(wc -l < "$t/fetched")" -eq 1 ]
# WEB сам требует новую схему; совместимая сборка работает без скачивания.
WEB_ENABLED=true
cp "$t/old" "$MTDD_MGR_BIN"
mtdd_mgr_ensure_installed >/dev/null
cmp "$t/current" "$MTDD_MGR_BIN"
[ "$(wc -l < "$t/fetched")" -eq 2 ]
# Сбой сети, старая сборка в канале и ложная версия сохраняют исходный файл.
for kind in network old unsupported; do
    cp "$t/old" "$MTDD_MGR_BIN"
    fail_download=false; fetch_source="$t/current"
    case "$kind" in network) fail_download=true ;; old) fetch_source="$t/old" ;; unsupported) fetch_source="$t/unsupported" ;; esac
    if mtdd_mgr_ensure_installed --current >/dev/null 2>&1; then echo "FAIL: $kind accepted"; exit 1; fi
    cmp "$t/old" "$MTDD_MGR_BIN"
    grep -q checkpoint "$MTDD_MGR_CONFIG"
    [ "$(cat "$MTDD_CHANNEL_FILE")" = dev ]
done
# Падение установки кандидата не удаляет исходный бинарник и его копию.
fail_download=false; fetch_source="$t/current"
install() { return 1; }
if mtdd_mgr_ensure_installed --current >/dev/null 2>&1; then echo 'FAIL: install failure accepted'; exit 1; fi
cmp "$t/old" "$MTDD_MGR_BIN"
cmp "$t/old" "$MTDD_MGR_DIR/prev/mtdd.prev"
unset -f install
[ -z "$(find "$MTDD_MGR_DIR" -maxdepth 1 -name '.compat.*' -print -quit)" ]
# Сборки dev без номера проверяются по схеме, а не только по выводу --version.
write_binary "$t/dev" dev-b5e9c62 0
write_binary "$t/unknown" nonsense 0
_mtdd_mgr_current_binary_ok "$t/dev"
if _mtdd_mgr_current_binary_ok "$t/unknown"; then exit 1; fi
if _mtdd_mgr_current_binary_ok "$t/old"; then exit 1; fi
[[ "$_MTDD_COMPAT_ERROR" == *1.0.1* ]]
write_binary "$t/bad-dev" dev-abcdef0 9
sed -i 's/exit 9 ;;/echo "unknown field modes" >\&2; exit 9 ;;/' "$t/bad-dev"
if _mtdd_mgr_current_binary_ok "$t/bad-dev"; then exit 1; fi
[[ "$_MTDD_COMPAT_ERROR" == *'unknown field modes'* ]]
cp "$t/dev" "$MTDD_MGR_BIN"
fetch_source="$t/current"
mtdd_mgr_ensure_installed --current main > /dev/null
cmp "$t/current" "$MTDD_MGR_BIN"
cmp "$t/dev" "$MTDD_MGR_DIR/prev/mtdd.prev"
[ "$(cat "$MTDD_CHANNEL_FILE")" = main ]
fetch_source="$t/bad-dev"
if mtdd_mgr_ensure_installed --current dev > "$t/error" 2>&1; then exit 1; fi
grep -q 'unknown field modes' "$t/error"
cmp "$t/current" "$MTDD_MGR_BIN"
[ "$(cat "$MTDD_CHANNEL_FILE")" = main ]
ENGINE_KIND=mtdd
if mtdd_mgr_fetch dev --own-tls > "$t/error" 2>&1; then exit 1; fi
grep -q 'own_tls' "$t/error"
cmp "$t/current" "$MTDD_MGR_BIN"
[ "$(cat "$MTDD_CHANNEL_FILE")" = main ]
fetch_source="$t/dev"
mtdd_mgr_fetch dev --own-tls >/dev/null
cmp "$t/dev" "$MTDD_MGR_BIN"
if [ -n "${MTPROXYL_TEST_MTDD_BIN:-}" ]; then
    _mtdd_mgr_current_binary_ok "$MTPROXYL_TEST_MTDD_BIN"
fi
echo 'OK mtdd_manager_binary'
