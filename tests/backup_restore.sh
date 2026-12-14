#!/bin/bash
# Проверка бэкапа перед восстановлением под pipefail: годный архив не должен
# считаться негодным, битый и без settings.conf — должны.
set -uo pipefail
cd "$(dirname "$0")/.."
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
INSTALL_DIR="$test_dir/install"
mkdir -p "$INSTALL_DIR" "$test_dir/src/relay_stats"
source lib/backup.sh
YELLOW=""; BOLD=""; NC=""
log_error() { printf 'ERR %s\n' "$*"; }
log_info() { :; }
read_line() { printf -v "$1" '%s' "no"; }
fail() { printf '%s\n' "$*" >&2; exit 1; }

# Длинный список файлов: tar успевает писать после выхода grep -q.
echo "PROXY_PORT='443'" > "$test_dir/src/settings.conf"
for i in $(seq 1 3000); do : > "$test_dir/src/relay_stats/u$i"; done
tar czf "$test_dir/good.tar.gz" -C "$test_dir/src" settings.conf relay_stats
for i in $(seq 1 20); do
    out=$(restore_backup "$test_dir/good.tar.gz")
    [[ "$out" != *ERR* ]] || fail "годный бэкап отвергнут: $out"
done

tar czf "$test_dir/nosettings.tar.gz" -C "$test_dir/src" relay_stats
[[ $(restore_backup "$test_dir/nosettings.tar.gz") == *"нет settings.conf"* ]] || fail 'архив без settings.conf принят'

head -c 4000 "$test_dir/good.tar.gz" > "$test_dir/broken.tar.gz"
[[ $(restore_backup "$test_dir/broken.tar.gz") == *"повреждён"* ]] || fail 'битый архив принят'

# Распаковывается только то, что кладёт create_backup: скрипт, библиотеки и
# ссылки из чужого архива не проходят.
mkdir -p "$test_dir/evil/lib" "$test_dir/evil/relay_stats" "$test_dir/evil/availability"
echo x > "$test_dir/evil/settings.conf"; echo x > "$test_dir/evil/mtproxyl.sh"
echo x > "$test_dir/evil/lib/utils.sh"; echo x > "$test_dir/evil/relay_stats/a"
echo x > "$test_dir/evil/availability/last.json"; echo x > "$test_dir/evil/availability/run.sh"
ln -s /etc "$test_dir/evil/relay_stats/etc"
tar czf "$test_dir/evil.tar.gz" -C "$test_dir/evil" settings.conf mtproxyl.sh lib relay_stats availability
allowed=$(_backup_allowed_members "$test_dir/evil.tar.gz" 2>/dev/null | sort | tr '\n' ' ')
[ "$allowed" = "availability/last.json relay_stats/a settings.conf " ] || fail "белый список: $allowed"

echo "backup restore: ok"

mkdir -p "$test_dir/src/quota-state"
printf '{"checkpoint":"retained"}\n' > "$test_dir/src/quota-state/telemt.limit.json"
tar czf "$test_dir/quota.tar.gz" -C "$test_dir/src" settings.conf quota-state/telemt.limit.json
_backup_allowed_members "$test_dir/quota.tar.gz" | grep -qx quota-state/telemt.limit.json || fail 'checkpoint квоты пропущен'

# Профили WEB и конфиг тюнинга входят в бэкап и перенос.
mkdir -p "$INSTALL_DIR/mtdd" "$INSTALL_DIR/cache" "$INSTALL_DIR/vless"
printf "PROXY_PORT='443'\n" > "$INSTALL_DIR/settings.conf"
for f in vless/config.json mtdd/tune.json cache/engine-web-telemt.conf cache/engine-web-mtdd.conf cache/mtdd-web-target-before.json; do
    printf '{}\n' > "$INSTALL_DIR/$f"
done
GEOBLOCK_CACHE_DIR="$test_dir/no-geoblock"; VERSION=test
log_success() { :; }
migrate_export "$test_dir/mtdd-migrate.tar.gz" || fail 'экспорт профилей WEB'
allowed=$(_backup_allowed_members "$test_dir/mtdd-migrate.tar.gz")
for f in vless/config.json mtdd/tune.json cache/engine-web-telemt.conf cache/engine-web-mtdd.conf cache/mtdd-web-target-before.json; do
    grep -qx "\./$f" <<< "$allowed" || grep -qx "$f" <<< "$allowed" || fail "нет $f в переносе"
done
printf 'backup mtdd WEB profiles: ok\n'
