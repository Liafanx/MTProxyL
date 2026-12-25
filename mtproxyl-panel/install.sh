#!/bin/sh
set -eu

# ── Constants ────────────────────────────────────────────────────────────────
REPO="Liafanx/MTProxyL"
# Панель живёт в репозитории MTProxyL, но выпускается отдельно — её релизы
# помечаются собственным префиксом тега.
RELEASE_TAG_PREFIX="mtproxyl-panel-v"
BINARY_NAME="mtproxyl-panel"
SERVICE_NAME="mtproxyl-panel"
SYSTEM_USER="mtproxyl-panel"
BIN_DIR="/usr/local/bin"
PANEL_BINARY_PATH="${BIN_DIR}/${BINARY_NAME}"
CONFIG_DIR="/etc/mtproxyl-panel"
CONFIG_FILE="${CONFIG_DIR}/config.toml"
DATA_DIR="/var/lib/mtproxyl-panel"
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
SUDOERS_FILE="/etc/sudoers.d/${SERVICE_NAME}"
MTPROXYL_SUDOERS_FILE="/etc/sudoers.d/${SERVICE_NAME}-mtproxyl"
QUIET_SUDOERS_FILE="/etc/sudoers.d/${SERVICE_NAME}-quiet"
MTPROXYL_SCRIPT="/opt/mtproxyl/mtproxyl.sh"
MTPROXYL_INSTALL_DIR="/opt/mtproxyl"
LEGACY_BIN_DIR="/opt/bin/telemt"
LEGACY_CONFIG_DIR="/opt/etc/mtproxyl-panel"

# Conventional installation paths with a non-root service user

# ── Utilities ────────────────────────────────────────────────────────────────
say()  { printf '[ИНФО]  %s\n' "$*"; }
die()  { printf '[ОШИБКА] %s\n' "$*" >&2; exit 1; }

POLICY_DIR="/usr/lib/mtproxyl-panel"

# sudo-rs не принимает маски в середине аргументов. Точные команды остаются
# в sudoers, тот же перечень для переменных аргументов проверяет root-обёртка.
uses_sudo_rs() {
  [ -n "$1" ] && "$1" -V 2>&1 | grep -q 'visudo-rs'
}

make_rs_policy() {
  _policy_type="$1"
  _policy_src="$2"
  uses_sudo_rs "$_visudo" || return 0
  _allow="$TEMP_DIR/$_policy_type.allow"
  awk -v kind="$_policy_type" -v user="$SYSTEM_USER" '
    $1==user && $2=="ALL=(root)" && $3=="NOPASSWD:" {
      if (kind=="logs" && $4 !~ /\/(journalctl|docker)$/) next
      sub(/^.*NOPASSWD: /,"")
      print
    }' "$_policy_src" >"$_allow"
  [ -s "$_allow" ] || die "Нет правил для $_policy_type"
  awk '!/NOPASSWD: .*\*/' "$_policy_src" >"$_policy_src.fixed"
  printf '%s ALL=(root) NOPASSWD: %s/exec\n' "$SYSTEM_USER" "$POLICY_DIR" >>"$_policy_src.fixed"
  mv -f "$_policy_src.fixed" "$_policy_src"

  cat >"$TEMP_DIR/exec" <<'GATE'
#!/bin/sh
set -efu
# Шаблоны читаются как данные. Сохраняем stdin и исходные границы аргументов.
[ "$#" -ge 2 ] || exit 1
request=$1
shift
case "$1" in *[[:space:]]*) exit 1 ;; esac
for policy in /usr/lib/mtproxyl-panel/cli.allow /usr/lib/mtproxyl-panel/logs.allow /usr/lib/mtproxyl-panel/engine.allow; do
  [ -r "$policy" ] || continue
  while IFS=' ' read -r program pattern <&3; do
    case "$request" in
      /*) [ "$program" = "$request" ] || continue ;;
      docker|journalctl) [ "${program##*/}" = "$request" ] || continue ;;
      *) exit 1 ;;
    esac
    case "$*" in
      $pattern) exec "$program" "$@" 3<&- ;;
    esac
  done 3<"$policy"
done
echo 'not allowed to execute this panel command' >&2
exit 1
GATE
}

# Устанавливаем разрешения только после успешной проверки visudo.
publish_rs_policy() {
  _policy_type="$1"
  _allow="$TEMP_DIR/$_policy_type.allow"
  [ -s "$_allow" ] || return 0
  $SUDO install -d -m 0755 "$POLICY_DIR"
  $SUDO install -m 0600 "$_allow" "$POLICY_DIR/$_policy_type.allow.new.$$"
  $SUDO mv -f "$POLICY_DIR/$_policy_type.allow.new.$$" "$POLICY_DIR/$_policy_type.allow"
  $SUDO install -m 0755 "$TEMP_DIR/exec" "$POLICY_DIR/exec.new.$$"
  $SUDO mv -f "$POLICY_DIR/exec.new.$$" "$POLICY_DIR/exec"
}

remove_rs_policy() {
  $SUDO rm -f "$POLICY_DIR/exec" "$POLICY_DIR/logs.allow" "$POLICY_DIR/cli.allow" "$POLICY_DIR/engine.allow"
}

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
  SUDO="sudo"
fi

write_root() {
  $SUDO tee "$1" >/dev/null
}

TEMP_DIR=""
cleanup() {
  if [ -n "$TEMP_DIR" ] && [ -d "$TEMP_DIR" ]; then
    rm -rf -- "$TEMP_DIR"
  fi
}
trap cleanup EXIT INT TERM

ensure_temp_dir() {
  if [ -z "$TEMP_DIR" ]; then
    TEMP_DIR=$(mktemp -d)
  fi
}

command_path() {
  _path=$(command -v "$1" 2>/dev/null || true)
  [ -n "$_path" ] || die "Не найдена команда '$1'. Установите её и повторите запуск."
  echo "$_path"
}

toml_escape() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr -d '\r\n'
}

toml_value() {
  _file="$1"
  _section="$2"
  _key="$3"
  awk -v section="[$_section]" -v key="$_key" '
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*\[[^[]/ {
      in_section = ($0 == section)
      next
    }
    in_section {
      line = $0
      sub(/[[:space:]]*#.*/, "", line)
      split(line, parts, "=")
      current_key = parts[1]
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", current_key)
      if (current_key == key) {
        value = substr(line, index(line, "=") + 1)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
        # Одинарные кавычки в TOML — такая же строка, как двойные (литеральная).
        # Мы их не пишем, но конфиг правят и руками, а неснятая кавычка потом
        # уезжает в sudoers, и visudo отвергает файл целиком.
        gsub(/^"|"$/, "", value)
        gsub(/^'"'"'|'"'"'$/, "", value)
        print value
        exit
      }
    }
  ' "$_file"
}

# ── Architecture ─────────────────────────────────────────────────────────────
detect_arch() {
  _arch=$(uname -m)
  case "$_arch" in
    x86_64)  echo "x86_64"  ;;
    aarch64) echo "aarch64" ;;
    *)       die "Неподдерживаемая архитектура: $_arch" ;;
  esac
}

# ── Telemt binary location ───────────────────────────────────────────────────
detect_telemt() {
  # Свой бинарник MTProxyL ищем первым только в режиме Manager: в Reanimator
  # цель чужая, и подсунуть вместо неё движок менеджера нельзя.
  _own_first=""
  [ "${MTPROXYL_MODE_DETECTED:-}" = "manager" ] && _own_first="$MTPROXYL_INSTALL_DIR/engine/${ENGINE_SERVICE_DETECTED:-mtproxyl-telemt}"
  for _candidate in \
    $_own_first \
    "$BIN_DIR/telemt" \
    "$LEGACY_BIN_DIR/telemt" \
    /bin/telemt \
    /usr/bin/telemt \
    /usr/local/bin/telemt; do
    if [ -x "$_candidate" ]; then
      echo "$_candidate"
      return
    fi
  done
  echo "/bin/telemt"
}

# Имя systemd-службы движка. Оно не всегда "telemt": установки бывают под
# разными именами, а панель по этому имени перезапускает движок — ошибиться
# здесь значит получить нерабочую кнопку перезапуска.
detect_telemt_service() {
  _units="telemt mtproxy-telemt telemt-server"
  [ "${MTPROXYL_MODE_DETECTED:-}" = "manager" ] && _units="${ENGINE_SERVICE_DETECTED:-mtproxyl-telemt} $_units"
  for _unit in $_units; do
    if systemctl list-unit-files "${_unit}.service" 2>/dev/null | grep -q "^${_unit}.service"; then
      echo "$_unit"
      return
    fi
  done
  echo ""
}

# Слушает ли кто-нибудь порт. Коды: 0 — да, 1 — нет, 2 — проверить нечем.
# Последние два путать нельзя: без ss и netstat это не «порт закрыт».
port_is_listening() {
  _p="$1"
  if command -v ss >/dev/null 2>&1; then
    ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${_p}\$" && return 0
    return 1
  fi
  if command -v netstat >/dev/null 2>&1; then
    netstat -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${_p}\$" && return 0
    return 1
  fi
  # Ни ss, ни netstat — пробуем подключиться. curl отдаёт код 7 именно на
  # «соединение не установлено», а любой ответ означает, что порт занят.
  if command -v curl >/dev/null 2>&1; then
    curl -s -o /dev/null --max-time 3 --connect-timeout 2 --noproxy '*' \
      "http://127.0.0.1:${_p}/" 2>/dev/null
    [ "$?" -eq 7 ] && return 1
    return 0
  fi
  return 2
}

# Работает ли движок вообще: в режиме менеджера это контейнер Docker, иначе
# systemd-служба. Нужно, чтобы сказать «включите движок», а не просто
# «API не отвечает».
engine_looks_running() {
  if [ "$MTPROXYL_MODE_DETECTED" = "manager" ]; then
    # В Manager движок бывает и контейнером, и службой MTProxyL-Telemt —
    # что именно, говорит сам MTProxyL в 'mode --json'.
    if [ "${LOG_KIND_DETECTED:-docker}" = "service" ]; then
      command -v systemctl >/dev/null 2>&1 || return 2
      $SUDO systemctl is-active --quiet "${LOG_TARGET_DETECTED:-${ENGINE_SERVICE_DETECTED:-mtproxyl-telemt}}" 2>/dev/null && return 0
      return 1
    fi
    command -v docker >/dev/null 2>&1 || return 2
    $SUDO docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "mtproxyl" && return 0
    return 1
  fi
  [ -n "${TELEMT_SERVICE:-}" ] || return 2
  command -v systemctl >/dev/null 2>&1 || return 2
  $SUDO systemctl is-active --quiet "$TELEMT_SERVICE" 2>/dev/null && return 0
  return 1
}

# Живой ли API по указанному адресу. Проверяем до записи конфига: иначе
# неверный адрес всплывёт только пустым дашбордом после установки.
probe_telemt_api() {
  _url="$1"
  _auth="$2"
  command -v curl >/dev/null 2>&1 || return 0  # нечем проверить — не мешаем
  if [ -n "$_auth" ]; then
    _body=$(curl -fsS --max-time 4 --connect-timeout 2 --noproxy '*' \
      -H "Authorization: $_auth" "${_url%/}/v1/health" 2>/dev/null) || return 1
  else
    _body=$(curl -fsS --max-time 4 --connect-timeout 2 --noproxy '*' \
      "${_url%/}/v1/health" 2>/dev/null) || return 1
  fi
  # Движок отвечает конвертом {"ok":true,"data":{...}}; довольно самого факта
  # валидного ответа — версии отличаются составом полей.
  case "$_body" in
    *'"ok"'*|*'"status"'*) return 0 ;;
    *) return 1 ;;
  esac
}

# ── Install helper ───────────────────────────────────────────────────────────
install_binary() {
  _src="$1"
  _dst="$2"
  $SUDO install -m 0755 "$_src" "$_dst"
}

# ── Create system user ───────────────────────────────────────────────────────
create_system_user() {
  if id "$SYSTEM_USER" >/dev/null 2>&1; then
    say "Системный пользователь '$SYSTEM_USER' уже существует"
  else
    $SUDO useradd --system --shell /usr/sbin/nologin --home /nonexistent "$SYSTEM_USER" 2>/dev/null \
      || $SUDO adduser --system --shell /usr/sbin/nologin --home /nonexistent --disabled-password "$SYSTEM_USER" 2>/dev/null \
      || die "Не удалось создать пользователя '$SYSTEM_USER'. Создайте его вручную и повторите."
    say "Создан системный пользователь '$SYSTEM_USER'"
  fi
}

# ── Join telemt group for config access ─────────────────────────────────────
join_telemt_group() {
  _telemt_group=""
  # Detect telemt group from its config directory
  if [ -d "/etc/telemt" ]; then
    _telemt_group=$(stat -c '%G' /etc/telemt 2>/dev/null || true)
  fi
  # Fallback: check if 'telemt' group exists directly
  if [ -z "$_telemt_group" ] || [ "$_telemt_group" = "root" ]; then
    if command -v getent >/dev/null 2>&1; then
      getent group telemt >/dev/null 2>&1 && _telemt_group="telemt"
    elif grep -q "^telemt:" /etc/group 2>/dev/null; then
      _telemt_group="telemt"
    fi
  fi

  if [ -n "$_telemt_group" ] && [ "$_telemt_group" != "root" ]; then
    if id -nG "$SYSTEM_USER" 2>/dev/null | tr ' ' '\n' | grep -qx "$_telemt_group"; then
      say "Пользователь '$SYSTEM_USER' уже в группе '$_telemt_group'"
    else
      $SUDO usermod -aG "$_telemt_group" "$SYSTEM_USER" 2>/dev/null \
        || $SUDO adduser "$SYSTEM_USER" "$_telemt_group" 2>/dev/null \
        || { say "ВНИМАНИЕ: не удалось добавить '$SYSTEM_USER' в группу '$_telemt_group' — добавьте вручную для доступа к конфигу telemt"; return; }
      say "Пользователь '$SYSTEM_USER' добавлен в группу '$_telemt_group' для доступа к конфигу telemt"
    fi
  elif [ "$MTPROXYL_MODE_DETECTED" = "manager" ]; then
    # В режиме Manager движок наш: ни группы telemt, ни её конфига на хосте
    # нет и быть не должно. Панель читает конфиг через CLI MTProxyL, а логи —
    # из контейнера либо из журнала mtproxyl-telemt.service.
    :
  else
    say "ВНИМАНИЕ: группа telemt не найдена — панель не получит доступ к конфигу telemt"
    say "После установки telemt повторите установку или выполните: sudo usermod -aG telemt $SYSTEM_USER"
  fi
}

# ── Journal access for engine logs ──────────────────────────────────────────
# Без членства в systemd-journal журнал юнита панели не виден, причём молча:
# journalctl отдаёт пустой вывод с кодом 0.
join_journal_group() {
  _journal_group=""
  if command -v getent >/dev/null 2>&1; then
    getent group systemd-journal >/dev/null 2>&1 && _journal_group="systemd-journal"
  elif grep -q "^systemd-journal:" /etc/group 2>/dev/null; then
    _journal_group="systemd-journal"
  fi

  [ -n "$_journal_group" ] || return 0

  if id -nG "$SYSTEM_USER" 2>/dev/null | tr ' ' '\n' | grep -qx "$_journal_group"; then
    say "Пользователь '$SYSTEM_USER' уже в группе '$_journal_group'"
    return 0
  fi

  $SUDO usermod -aG "$_journal_group" "$SYSTEM_USER" 2>/dev/null \
    || $SUDO adduser "$SYSTEM_USER" "$_journal_group" 2>/dev/null \
    || { say "ВНИМАНИЕ: не удалось добавить '$SYSTEM_USER' в '$_journal_group' — логи движка будут пустыми"; return 0; }
  say "Пользователь '$SYSTEM_USER' добавлен в группу '$_journal_group' для чтения логов движка"
}

# ── Existing certificates ───────────────────────────────────────────────────
# Файлы на месте, домен покрыт, до истечения больше 30 дней. Наличия файла
# мало: просроченный никуда не девается, а браузер его уже не примет.
cert_is_valid() {
  _dir="$1"
  _domain="$2"
  [ -f "$_dir/fullchain.pem" ] && [ -f "$_dir/privkey.pem" ] || return 1
  command -v openssl >/dev/null 2>&1 || return 1
  $SUDO openssl x509 -in "$_dir/fullchain.pem" -noout -checkend 2592000 >/dev/null 2>&1 || return 1
  # Домен сверяем по SAN точным совпадением: поиск подстроки принял бы и
  # чужой сертификат, где наш домен — лишь часть другого имени.
  $SUDO openssl x509 -in "$_dir/fullchain.pem" -noout -text 2>/dev/null \
    | grep -oE 'DNS:[^,[:space:]]+' | cut -d: -f2 | grep -Fxq "$_domain"
}

# Копирует найденный сертификат в каталог панели и сообщает, удалось ли.
# Панель работает под своим непривилегированным пользователем и читать
# /etc/letsencrypt не может — поэтому именно копия, а не путь напрямую.
adopt_existing_cert() {
  _domain="$1"
  _src="/etc/letsencrypt/live/$_domain"
  cert_is_valid "$_src" "$_domain" || return 1

  _until=$($SUDO openssl x509 -in "$_src/fullchain.pem" -noout -enddate 2>/dev/null | cut -d= -f2)
  say "Найден сертификат Let's Encrypt для $_domain — используем его"
  [ -n "$_until" ] && say "Действителен до: $_until"

  $SUDO mkdir -p "$DATA_DIR/certs"
  $SUDO install -o "$SYSTEM_USER" -g "$SYSTEM_USER" -m 0644 \
    "$_src/fullchain.pem" "$DATA_DIR/certs/panel.crt" 2>/dev/null || return 1
  $SUDO install -o "$SYSTEM_USER" -g "$SYSTEM_USER" -m 0600 \
    "$_src/privkey.pem" "$DATA_DIR/certs/panel.key" 2>/dev/null || return 1
  say "Порт 80 панели не понадобится — продлевает certbot"
  return 0
}

# Есть ли на сервере MTProxyL. Каталог /opt/mtproxyl закрыт от посторонних,
# поэтому проверка [ -x ] от обычного пользователя врёт — спрашиваем через sudo.
mtproxyl_present() {
  [ -x "$MTPROXYL_SCRIPT" ] && return 0
  $SUDO test -x "$MTPROXYL_SCRIPT" 2>/dev/null
}

port80_busy() {
  if command -v ss >/dev/null 2>&1; then
    ss -tln 2>/dev/null | awk '{print $4}' | grep -qE '(^|:|])80$'
  elif command -v netstat >/dev/null 2>&1; then
    netstat -tln 2>/dev/null | awk '{print $4}' | grep -qE '(^|:|])80$'
  else
    return 1
  fi
}

# ── Check required commands ──────────────────────────────────────────────────
check_deps() {
  for _cmd in curl tar openssl systemctl; do
    command -v "$_cmd" >/dev/null 2>&1 || die "Не найдена команда '$_cmd'. Установите её и повторите запуск."
  done
  # sha256sum is optional (used for checksum verification)
  if ! command -v sha256sum >/dev/null 2>&1; then
    say "ВНИМАНИЕ: sha256sum не найден — проверка контрольной суммы будет пропущена"
  fi
}

# jq уже входит в зависимости MTProxyL. На перенесённом вручную CLI без
# него WEB выдаёт неполный JSON. Автономная панель от jq не зависит.
check_bridge_deps() {
  command -v jq >/dev/null 2>&1 && return 0
  if [ -f "$CONFIG_FILE" ]; then
    [ "$(toml_value "$CONFIG_FILE" mtproxyl enabled)" = true ] || return 0
  else
    mtproxyl_present || return 0
  fi
  if command -v apt-get >/dev/null 2>&1; then
    say "Для команд MTProxyL требуется jq. Установка пакета..."
    $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends jq || {
      $SUDO apt-get update -qq &&
      $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends jq
    } || die "Не удалось установить jq для MTProxyL. Установите jq и повторите установку панели."
  else
    say "Для WEB и других команд MTProxyL установите jq из репозитория системы."
  fi
}

# ── Set up directories ──────────────────────────────────────────────────────
setup_directories() {
  say "Создание каталогов..."
  $SUDO mkdir -p "$BIN_DIR"
  $SUDO mkdir -p "$CONFIG_DIR"
  $SUDO mkdir -p "$DATA_DIR/staging"
  # Сюда панель кладёт самоподписанный сертификат и кеш ACME. Приватный ключ
  # не должен читаться никем, кроме неё.
  $SUDO mkdir -p "$DATA_DIR/certs"
  $SUDO chown "$SYSTEM_USER:$SYSTEM_USER" "$CONFIG_DIR"
  $SUDO chown "$SYSTEM_USER:$SYSTEM_USER" "$DATA_DIR"
  $SUDO chown "$SYSTEM_USER:$SYSTEM_USER" "$DATA_DIR/staging"
  $SUDO chown "$SYSTEM_USER:$SYSTEM_USER" "$DATA_DIR/certs"
  $SUDO chmod 700 "$DATA_DIR/certs"
}

warn_legacy_install() {
  if [ -e "$LEGACY_BIN_DIR/$BINARY_NAME" ] || [ -d "$LEGACY_CONFIG_DIR" ]; then
    say "ВНИМАНИЕ: обнаружена старая установка в /opt."
    say "Установщик теперь использует $PANEL_BINARY_PATH и $CONFIG_FILE."
    say "Удалите старые пути в /opt вручную, убедившись что новая установка работает."
  fi
}

# Версия установленной панели без запуска бинарника от root.
panel_installed_version() {
  [ -f "$PANEL_BINARY_PATH" ] && [ -x "$PANEL_BINARY_PATH" ] && [ ! -L "$PANEL_BINARY_PATH" ] || return 1
  case "$PANEL_BINARY_PATH" in
    *[!A-Za-z0-9/._+-]*|'') return 1 ;;
    /*) ;;
    *) return 1 ;;
  esac
  _out=""
  if [ "$(id -u)" -eq 0 ] && id "$SYSTEM_USER" >/dev/null 2>&1; then
    if command -v runuser >/dev/null 2>&1; then
      _out=$(runuser -u "$SYSTEM_USER" -- "$PANEL_BINARY_PATH" version 2>/dev/null || true)
    else
      _out=$(su -s /bin/sh "$SYSTEM_USER" -c "$PANEL_BINARY_PATH version" 2>/dev/null || true)
    fi
  else
    _out=$("$PANEL_BINARY_PATH" version 2>/dev/null || true)
  fi
  printf '%s\n' "$_out" | awk 'NR==1 { v=$2; sub(/^v/, "", v); print v }'
}

# Проверяем, что бинарник — настоящий ELF-файл (не текстовый скрипт и не симлинк).
panel_is_elf() {
  [ -f "$1" ] && [ -x "$1" ] && [ ! -L "$1" ] || return 1
  _magic=$(od -An -tx1 -N4 "$1" 2>/dev/null | tr -d ' 	
')
  [ "$_magic" = "7f454c46" ]
}

# Панели <= 1.5.0 при самообновлении делают резервную копию через `sudo cp -f`.
# Переходное правило выдаётся только для реального ELF-бинарника < 1.5.1 без
# `--remove-destination` (работает и при обновлении MTProxyL из самой панели,
# и при откате на 1.5.0) и сразу снимается после перехода на 1.5.1+.
panel_needs_legacy_backup_rule() {
  panel_is_elf "$PANEL_BINARY_PATH" || return 1
  ! grep -Fqa -- '--remove-destination' "$PANEL_BINARY_PATH" 2>/dev/null || return 1
  _pver=$(panel_installed_version) || return 1
  case "$_pver" in
    [0-9]*.[0-9]*.[0-9]*)
      awk -v v="$_pver" 'BEGIN {
        split(v, a, ".")
        maj = a[1] + 0; min = a[2] + 0; pat = a[3] + 0
        if (maj < 1) exit 0
        if (maj == 1 && min < 5) exit 0
        if (maj == 1 && min == 5 && pat < 1) exit 0
        exit 1
      }'
      ;;
    source-*)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

install_sudoers_dropin() {
  _telemt_path="$1"
  _telemt_service="$2"
  _telemt_config="${3:-/etc/telemt/telemt.toml}"
  _container_name="${4:-mtproxyl}"
  case "$_container_name" in *[!A-Za-z0-9._-]*|'') _container_name="mtproxyl" ;; esac

  [ -n "$_telemt_path" ] || _telemt_path=$(detect_telemt)
  [ -n "$_telemt_service" ] || _telemt_service="telemt"

  case "$_telemt_path" in
    *[!A-Za-z0-9/._+-]*|'') die "Некорректный путь к движку" ;;
    /*) ;;
    *) die "Укажите абсолютный путь к бинарнику движка" ;;
  esac
  for _unit_name in "$_telemt_service" "${ENGINE_SERVICE_DETECTED:-telemt}"; do
    case "$_unit_name" in *[!A-Za-z0-9@._+-]*|-*) die "Некорректное имя службы движка" ;; esac
  done

  _cp=$(command_path cp)
  _mv=$(command_path mv)
  _chmod=$(command_path chmod)
  _rm=$(command_path rm)
  _tee=$(command_path tee)
  _systemctl=$(command_path systemctl)
  _journalctl=$(command_path journalctl)
  # docker может отсутствовать (режим Reanimator без контейнера) — тогда
  # правило просто не пишем, а не валим установку.
  _docker=$(command -v docker 2>/dev/null || echo /usr/bin/docker)
  _visudo=$(command -v visudo 2>/dev/null || true)

  _panel_tmp="${BIN_DIR}/.${BINARY_NAME}.tmp"
  _panel_backup="${DATA_DIR}/staging/${BINARY_NAME}.bak"
  _telemt_name=$(basename "$_telemt_path")
  _telemt_dir=$(dirname "$_telemt_path")
  _telemt_tmp="${_telemt_dir}/.${_telemt_name}.tmp"
  _telemt_backup="${DATA_DIR}/staging/${_telemt_name}.bak"

  say "Установка прав sudo для обновления..."
  ensure_temp_dir
  _tmp="$TEMP_DIR/sudoers"
  cat >"$_tmp" <<EOF
$SYSTEM_USER ALL=(root) NOPASSWD: $_cp --remove-destination -f $PANEL_BINARY_PATH $_panel_backup
$SYSTEM_USER ALL=(root) NOPASSWD: $_cp --remove-destination -f $_telemt_path $_telemt_backup
$SYSTEM_USER ALL=(root) NOPASSWD: $_cp -f ${DATA_DIR}/staging/${BINARY_NAME} $_panel_tmp
$SYSTEM_USER ALL=(root) NOPASSWD: $_cp -f ${DATA_DIR}/staging/$_telemt_name $_telemt_tmp
$SYSTEM_USER ALL=(root) NOPASSWD: $_chmod 0755 $_panel_tmp
$SYSTEM_USER ALL=(root) NOPASSWD: $_chmod 0755 $_telemt_tmp
$SYSTEM_USER ALL=(root) NOPASSWD: $_mv -f $_panel_tmp $PANEL_BINARY_PATH
$SYSTEM_USER ALL=(root) NOPASSWD: $_mv -f $_telemt_tmp $_telemt_path
$SYSTEM_USER ALL=(root) NOPASSWD: $_rm -f $_panel_tmp
$SYSTEM_USER ALL=(root) NOPASSWD: $_rm -f $_telemt_tmp
$SYSTEM_USER ALL=(root) NOPASSWD: $_systemctl restart $SERVICE_NAME
$SYSTEM_USER ALL=(root) NOPASSWD: $_systemctl restart $_telemt_service
$SYSTEM_USER ALL=(root) NOPASSWD: $_systemctl start $SERVICE_NAME
$SYSTEM_USER ALL=(root) NOPASSWD: $_systemctl start $_telemt_service
$SYSTEM_USER ALL=(root) NOPASSWD: $_journalctl -u $_telemt_service -n * --no-pager -o short-iso
# Логи движка в режиме Manager лежат в контейнере Docker. Членство в группе
# docker равносильно root на хосте, поэтому разрешаем только чтение логов
# контейнера прокси и проверку его наличия.
$SYSTEM_USER ALL=(root) NOPASSWD: $_docker logs -f --timestamps $_container_name
$SYSTEM_USER ALL=(root) NOPASSWD: $_docker logs -f --since [0-9]* --timestamps $_container_name
$SYSTEM_USER ALL=(root) NOPASSWD: $_docker logs --tail [0-9]* --timestamps $_container_name
$SYSTEM_USER ALL=(root) NOPASSWD: $_docker logs --tail [0-9]* --since [0-9]* --timestamps $_container_name
$SYSTEM_USER ALL=(root) NOPASSWD: $_docker ps --quiet --filter name=*
$SYSTEM_USER ALL=(root) NOPASSWD: $_journalctl -u $_telemt_service -n * --since * --no-pager -o short-iso
$SYSTEM_USER ALL=(root) NOPASSWD: $_journalctl -u $_telemt_service -f --no-pager -o short-iso
$SYSTEM_USER ALL=(root) NOPASSWD: $_journalctl -u $_telemt_service -f --since * --no-pager -o short-iso
EOF

  if panel_needs_legacy_backup_rule; then
    cat >>"$_tmp" <<EOF
# Временная совместимость для самообновления панелей <= 1.5.0; после
# обновления до 1.5.1+ RefreshSudoers вызовет grant и снимет эти строки.
$SYSTEM_USER ALL=(root) NOPASSWD: $_cp -f $PANEL_BINARY_PATH $_panel_backup
$SYSTEM_USER ALL=(root) NOPASSWD: $_cp -f $_telemt_path $_telemt_backup
EOF
  fi

  # Движок Manager'а можно переключить с Docker на бинарник уже после
  # установки панели — тогда логи придут из службы движка. Её имя бывает
  # случайным; после переименования права обновляет сам MTProxyL.
  _engine_unit="${ENGINE_SERVICE_DETECTED:-mtproxyl-telemt}"
  if [ "$_telemt_service" != "$_engine_unit" ]; then
    cat >>"$_tmp" <<EOF
$SYSTEM_USER ALL=(root) NOPASSWD: $_systemctl restart $_engine_unit
$SYSTEM_USER ALL=(root) NOPASSWD: $_systemctl start $_engine_unit
$SYSTEM_USER ALL=(root) NOPASSWD: $_journalctl -u $_engine_unit -n * --no-pager -o short-iso
$SYSTEM_USER ALL=(root) NOPASSWD: $_journalctl -u $_engine_unit -n * --since * --no-pager -o short-iso
$SYSTEM_USER ALL=(root) NOPASSWD: $_journalctl -u $_engine_unit -f --no-pager -o short-iso
$SYSTEM_USER ALL=(root) NOPASSWD: $_journalctl -u $_engine_unit -f --since * --no-pager -o short-iso
EOF
  fi

  # Прямая запись конфига движка нужна только без MTProxyL: с ним панель идёт
  # через 'target-config write', а тот проверяет текст и делает резервную копию.
  if [ "${MTPROXYL_ENABLED:-false}" != "true" ]; then
    printf '%s\n' "$SYSTEM_USER ALL=(root) NOPASSWD: $_tee $_telemt_config" >>"$_tmp"
  fi

  make_rs_policy logs "$_tmp"
  if [ -n "$_visudo" ]; then
    $SUDO "$_visudo" -cf "$_tmp" >/dev/null || { die "Сгенерированный файл sudoers некорректен"; }
  fi

  $SUDO mkdir -p "$(dirname "$SUDOERS_FILE")"
  publish_rs_policy logs
  $SUDO install -m 0440 "$_tmp" "$SUDOERS_FILE.new.$$"
  $SUDO mv -f "$SUDOERS_FILE.new.$$" "$SUDOERS_FILE"
  say "Права sudo установлены: $SUDOERS_FILE"
  install_quiet_sudoers "$_visudo"
}

# Панель зовёт sudo каждые несколько секунд, и каждый вызов — три строки в
# журнале. Отдельным файлом: если visudo не примет флаги, права не страдают.
install_quiet_sudoers() {
  _tmp="$TEMP_DIR/sudoers-quiet"
  printf 'Defaults:%s !syslog, !pam_session\n' "$SYSTEM_USER" >"$_tmp"
  if [ -n "$1" ] && ! $SUDO "$1" -cf "$_tmp" >/dev/null 2>&1; then
    $SUDO rm -f "$QUIET_SUDOERS_FILE"
    return 0
  fi
  $SUDO install -m 0440 "$_tmp" "$QUIET_SUDOERS_FILE"
}

# ── Sudoers for the MTProxyL bridge ─────────────────────────────────────────
# Отдельный drop-in: интеграция опциональна, и её снятие не должно трогать
# права на обновление.
install_mtproxyl_sudoers() {
  _script="$1"
  _install_dir="$2"

  [ -n "$_script" ] || _script="/opt/mtproxyl/mtproxyl.sh"
  [ -n "$_install_dir" ] || _install_dir="/opt/mtproxyl"

  # Пути идут в sudoers как есть, а он принимает только абсолютный путь без
  # пробелов и кавычек. Проверяем здесь: иначе visudo забракует сотню строк
  # разом, и в этом потоке не разглядеть, что виноват один ключ конфига.
  for _p in "$_script:script_path" "$_install_dir:install_dir"; do
    _v=${_p%:*}; _k=${_p##*:}
    if [ -n "$(printf '%s' "$_v" | tr -d 'A-Za-z0-9/._-')" ]; then
      die "В $CONFIG_FILE ключ mtproxyl.$_k = $_v — кавычки, пробелы и прочие лишние знаки в пути sudoers не принимает"
    fi
    case "$_v" in
      /*) ;;
      *) die "В $CONFIG_FILE ключ mtproxyl.$_k = $_v — нужен абсолютный путь" ;;
    esac
  done

  _visudo=$(command -v visudo 2>/dev/null || true)

  say "Установка прав sudo для команд MTProxyL..."
  ensure_temp_dir
  _tmp="$TEMP_DIR/sudoers-mtproxyl"

  # Разрешены только вызываемые панелью подкоманды, не `mtproxyl` целиком.
  # Арность правила не фиксируют: хвостовой `*` в sudoers жадный и допускает
  # лишние аргументы — их отбрасывает уже сам скрипт по своему каталогу.
  # env_keep обязателен: без MTPROXYL_ASSUME_YES скрипт зависнет на вопросе.
  cat >"$_tmp" <<EOF
Defaults:$SYSTEM_USER env_keep += "MTPROXYL_ASSUME_YES"

$SYSTEM_USER ALL=(root) NOPASSWD: $_script mode
$SYSTEM_USER ALL=(root) NOPASSWD: $_script mode --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script mode manager
$SYSTEM_USER ALL=(root) NOPASSWD: $_script mode reanimator remove
$SYSTEM_USER ALL=(root) NOPASSWD: $_script mode reanimator stop
$SYSTEM_USER ALL=(root) NOPASSWD: $_script mode reanimator keep
$SYSTEM_USER ALL=(root) NOPASSWD: $_script start
$SYSTEM_USER ALL=(root) NOPASSWD: $_script stop
$SYSTEM_USER ALL=(root) NOPASSWD: $_script restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script traffic --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask setup
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask apply
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask pq-install
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask settable
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask set SELFMASK_[A-Z_]* *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask verify
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask disable
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask nginx-config show
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask nginx-config write
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask nginx-config on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask nginx-config off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask nginx-config test
$SYSTEM_USER ALL=(root) NOPASSWD: $_script selfmask nginx-config reset
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web settable
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web links
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web haproxy-config
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web set WEB_[A-Z_]* *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web tls /* /*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web tls off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web enable
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web disable
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web direct on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web direct off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web mode web
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web mode combined
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web sync
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web frontend nginx
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web frontend caddy
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web frontend haproxy
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web frontend external
$SYSTEM_USER ALL=(root) NOPASSWD: $_script web frontend external-nginx
$SYSTEM_USER ALL=(root) NOPASSWD: $_script front status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script front set nginx
$SYSTEM_USER ALL=(root) NOPASSWD: $_script front set caddy
$SYSTEM_USER ALL=(root) NOPASSWD: $_script front set haproxy
$SYSTEM_USER ALL=(root) NOPASSWD: $_script certs status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script certs check
$SYSTEM_USER ALL=(root) NOPASSWD: $_script certs renew
$SYSTEM_USER ALL=(root) NOPASSWD: $_script certs renew --force
$SYSTEM_USER ALL=(root) NOPASSWD: $_script certs apply
$SYSTEM_USER ALL=(root) NOPASSWD: $_script certs repair-renew
$SYSTEM_USER ALL=(root) NOPASSWD: $_script api status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot proxy-candidates
$SYSTEM_USER ALL=(root) NOPASSWD: $_script api on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script api off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script api key
$SYSTEM_USER ALL=(root) NOPASSWD: $_script api set API_LISTEN [0-9[]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script api set API_ALLOW [0-9a-fA-F-]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script api set API_TLS off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script api set API_TLS selfmask
$SYSTEM_USER ALL=(root) NOPASSWD: $_script backup
$SYSTEM_USER ALL=(root) NOPASSWD: $_script shaping status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script shaping apply
# Пользователи и настройки MTProxyL: в режиме Manager конфиг движка
# примонтирован только для чтения, менять их может лишь MTProxyL.
$SYSTEM_USER ALL=(root) NOPASSWD: $_script settings list --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script settings set [A-Z]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script settings set [A-Z]* *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret list --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret add [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret add [A-Za-z0-9]* [0-9a-fA-F]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret remove [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret rotate [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret enable [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret disable [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret rename [A-Za-z0-9]* [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret setlimits [A-Za-z0-9]* * * * *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret adtag [A-Za-z0-9]* *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret note [A-Za-z0-9]* *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret setrate [A-Za-z0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret setdevices [A-Za-z0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret reset-quota [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret export -
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret import -
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel api-auth --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel api-auth set -
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel api-auth clear
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel access --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel port [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel port [0-9]* --defer-restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel path -
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel path - --defer-restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel path /*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel path /* --defer-restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel user [A-Za-z0-9._-]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel user [A-Za-z0-9._-]* --defer-restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel password --stdin
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel password --stdin --defer-restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script dc status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script target-api snapshot
$SYSTEM_USER ALL=(root) NOPASSWD: $_script media status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script media set [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script media set --*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script media off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script metrics ips --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script suspects status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script suspects on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script suspects off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script suspects ban [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script suspects block [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script suspects unblock
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless config show
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless config check
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless config write
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless dante off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless dante [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless on --yes
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless on --allow-disable-me
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless on --yes --allow-disable-me
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless on --defer-restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless on --yes --defer-restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless on --allow-disable-me --defer-restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless on --yes --allow-disable-me --defer-restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless off --defer-restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless test --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless link add *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless link add * *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless link use [0-9a-f]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless link remove [0-9a-f]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless sub set *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless sub refresh
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless sub ua *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless hwid show
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless hwid regen
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless hwid on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless hwid off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless sub off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless update
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless rollback
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless recover
$SYSTEM_USER ALL=(root) NOPASSWD: $_script vless recover --defer-restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script adtag show
$SYSTEM_USER ALL=(root) NOPASSWD: $_script adtag show --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script adtag set [0-9a-fA-F]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script adtag reset
$SYSTEM_USER ALL=(root) NOPASSWD: $_script events --limit [0-9]* --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret domain [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret domain [A-Za-z0-9]* [a-zA-Z0-9.-]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret domain [A-Za-z0-9]* remove
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret canary [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret canary [A-Za-z0-9]* on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script secret canary [A-Za-z0-9]* off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script backup list --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script backup cat mtproxyl-[0-9]*.tar.gz
$SYSTEM_USER ALL=(root) NOPASSWD: $_script restore ${_install_dir}/backups/mtproxyl-[0-9]*.tar.gz
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft settable
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft set [A-Z]* *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft apply
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft remove
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft service
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft smart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft smart-dec2026
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft drop
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft preset classic
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft preset smart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft preset smart_dec2026
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft ios1
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft ios1-off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft ios2
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft ios2-off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-start
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-stop
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-instance add [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-instance start [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-instance stop [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-instance remove [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-rm
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-wscale
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v2 on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v2 off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v2 set [0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v2 ios on [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v2 ios off [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-ios status
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-ios set bypass [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-ios set exclude [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-ios set split [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-ios set normal [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v4 on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v4 off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v4 set [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3.1 on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3.1 off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3.1 set [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* on badsum [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3.1 set [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* on datanoack [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3.1 set [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* on badseq [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3.1 set [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* on badack [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3.1 set [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* on chop [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3.1 set [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* off badsum [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3.1 set [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* off datanoack [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3.1 set [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* off badseq [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3.1 set [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* off badack [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3.1 set [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* off chop [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v6 on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v6 off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v5 on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v5 off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v5 set [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* on [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v5 set [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* [0-9]* off [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3 on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3 off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3 set [0-9]* [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3 set [0-9]* [0-9]* [0-9]* on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-v3 set [0-9]* [0-9]* [0-9]* off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-exclude list
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-exclude add [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script nft zapret2-exclude remove [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script geoblock list --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script geoblock add [a-z][a-z]
$SYSTEM_USER ALL=(root) NOPASSWD: $_script geoblock remove [a-z][a-z]
$SYSTEM_USER ALL=(root) NOPASSWD: $_script geoblock mode blacklist
$SYSTEM_USER ALL=(root) NOPASSWD: $_script geoblock mode whitelist
$SYSTEM_USER ALL=(root) NOPASSWD: $_script geoblock reapply
$SYSTEM_USER ALL=(root) NOPASSWD: $_script block status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script block export
$SYSTEM_USER ALL=(root) NOPASSWD: $_script block hits --tsv
$SYSTEM_USER ALL=(root) NOPASSWD: $_script block on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script block off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script block action drop
$SYSTEM_USER ALL=(root) NOPASSWD: $_script block action reject
$SYSTEM_USER ALL=(root) NOPASSWD: $_script block add *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script block add * *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script block del *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script block import - replace
$SYSTEM_USER ALL=(root) NOPASSWD: $_script block import - append
$SYSTEM_USER ALL=(root) NOPASSWD: $_script geoip status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script geoip install
$SYSTEM_USER ALL=(root) NOPASSWD: $_script upstream list --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script upstream overlay --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script upstream add [A-Za-z0-9]* * * * * * * *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script upstream remove [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script upstream enable [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script upstream disable [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script upstream test [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script expert list --catalog
$SYSTEM_USER ALL=(root) NOPASSWD: $_script expert list --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script expert set [a-z]* [a-z]* * --no-apply
$SYSTEM_USER ALL=(root) NOPASSWD: $_script expert clear [a-z]* [a-z]* --no-apply
$SYSTEM_USER ALL=(root) NOPASSWD: $_script expert apply
$SYSTEM_USER ALL=(root) NOPASSWD: $_script superexpert status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script superexpert show
$SYSTEM_USER ALL=(root) NOPASSWD: $_script superexpert write
$SYSTEM_USER ALL=(root) NOPASSWD: $_script superexpert on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script superexpert off
# Конфиг цели реаниматора. Он принадлежит самой цели (у systemd-установки это
# telemt:telemt в каталоге 750), поэтому непривилегированная панель читает и
# пишет его только через MTProxyL.
$SYSTEM_USER ALL=(root) NOPASSWD: $_script target-config show
$SYSTEM_USER ALL=(root) NOPASSWD: $_script target-config write
$SYSTEM_USER ALL=(root) NOPASSWD: $_script target-config write --restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script pq-check
$SYSTEM_USER ALL=(root) NOPASSWD: $_script pq-check [A-Za-z0-9]*
# Обновление самого MTProxyL из панели. --no-restart обязателен: без него
# скрипт заканчивает работу exec в интерактивное меню.
$SYSTEM_USER ALL=(root) NOPASSWD: $_script update-check
$SYSTEM_USER ALL=(root) NOPASSWD: $_script doctor --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script builder --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script changes --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script changes confirm [a-f0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script changes undo [a-f0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel port [0-9]* --guard
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel path - --guard
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel path /* --guard
$SYSTEM_USER ALL=(root) NOPASSWD: $_script doctor --backup mtproxyl-[0-9]*.tar.gz
$SYSTEM_USER ALL=(root) NOPASSWD: $_script backup encrypt --stdin
$SYSTEM_USER ALL=(root) NOPASSWD: $_script backup cat mtproxyl-[0-9]*.tar.gz.enc
$SYSTEM_USER ALL=(root) NOPASSWD: $_script doctor --backup mtproxyl-[0-9]*.tar.gz.enc
$SYSTEM_USER ALL=(root) NOPASSWD: $_script restore --checked all mtproxyl-[0-9]*.tar.gz
$SYSTEM_USER ALL=(root) NOPASSWD: $_script restore --checked all mtproxyl-[0-9]*.tar.gz.enc
$SYSTEM_USER ALL=(root) NOPASSWD: $_script restore --checked users mtproxyl-[0-9]*.tar.gz
$SYSTEM_USER ALL=(root) NOPASSWD: $_script restore --checked users mtproxyl-[0-9]*.tar.gz.enc
$SYSTEM_USER ALL=(root) NOPASSWD: $_script restore --checked upstreams mtproxyl-[0-9]*.tar.gz
$SYSTEM_USER ALL=(root) NOPASSWD: $_script restore --checked upstreams mtproxyl-[0-9]*.tar.gz.enc
$SYSTEM_USER ALL=(root) NOPASSWD: $_script restore --checked availability mtproxyl-[0-9]*.tar.gz
$SYSTEM_USER ALL=(root) NOPASSWD: $_script restore --checked availability mtproxyl-[0-9]*.tar.gz.enc
$SYSTEM_USER ALL=(root) NOPASSWD: $_script update --no-restart
# Версия движка: список, установка и откат. Откат без аргумента — на
# предыдущую, с аргументом — на образ, который уже лежит на диске.
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine kind mtdd --plan
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine kind telemt --plan
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine kind mtdd --yes
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine kind mtdd --mtdd-channel main --yes
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine kind mtdd --mtdd-channel dev --yes
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine kind mtdd --mtdd-channel [0-9]* --yes
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine kind telemt --yes
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine versions
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine cleanup --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine cleanup --yes
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine update [A-Za-z0-9._-]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine rollback --yes
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine service-name random
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine service-name standard
$SYSTEM_USER ALL=(root) NOPASSWD: $_script engine rollback [A-Za-z0-9._-]*
# Сброс накопленной статистики. Настройки и пользователи не затрагиваются.
$SYSTEM_USER ALL=(root) NOPASSWD: $_script stats --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script stats reset all
$SYSTEM_USER ALL=(root) NOPASSWD: $_script stats reset traffic
$SYSTEM_USER ALL=(root) NOPASSWD: $_script stats reset ips
$SYSTEM_USER ALL=(root) NOPASSWD: $_script stats reset orphans
$SYSTEM_USER ALL=(root) NOPASSWD: $_script stats reset user *
# Доступность из России. Проверку ведёт MTProxyL — тем же результатом
# пользуются телеграм-бот и меню, а панель только показывает и просит проверить.
$SYSTEM_USER ALL=(root) NOPASSWD: $_script availability status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script availability details
$SYSTEM_USER ALL=(root) NOPASSWD: $_script availability history
$SYSTEM_USER ALL=(root) NOPASSWD: $_script availability check --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script availability on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script availability off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script availability token *
# Маршрут до Telegram через WARP. Включение уводит минуты на разведку
# эндпоинтов Cloudflare, поэтому панель зовёт его фоновой операцией.
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp preflight socks --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp preflight iface --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp preflight upstream --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp on socks
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp on socks --allow-disable-me
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp on iface
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp on iface --allow-disable-me
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp on upstream
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp on upstream --allow-disable-me
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp on upstream --allow-disable-default-upstreams
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp on upstream --allow-disable-me --allow-disable-default-upstreams
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp on [a-z]* --replace
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp scan
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp scan --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp scan socks
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp scan iface
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp scan upstream
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp scan --deep
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp scan socks --deep
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp scan iface --deep
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp scan upstream --deep
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp settings *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp recover
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp watchdog on
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp watchdog off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp apply
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp install
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp reapply
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp location [A-Za-z]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp endpoint [0-9a-fA-F]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp endpoint clear
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp endpoint \[*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script warp proto [a-z]*
# Туннель AWG до сервера-донора. Пароль донора идёт через stdin, не аргументом;
# аргументы строго проверяет сам MTProxyL.
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor hostkey [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor setup [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor manual [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor manual-script
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor host [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor i1 default
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor i1 off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor i1 quic [A-Za-z0-9.-]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor i1 dtls [A-Za-z0-9.-]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor i1 dns [A-Za-z0-9.-]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor i1 custom --stdin
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor finish [A-Za-z0-9+/]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor check --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor on --yes
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor on --yes --allow-disable-default-upstreams
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor on --yes --replace
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor on --yes --allow-disable-default-upstreams --replace
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor remove --yes
$SYSTEM_USER ALL=(root) NOPASSWD: $_script donor remove --yes --remote --password-stdin
# Выход через свой AWG. Конфиг с ключом идёт через stdin; имена и пути
# строго проверяет сам MTProxyL, ключи он не печатает.
$SYSTEM_USER ALL=(root) NOPASSWD: $_script awg status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script awg scan --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script awg import - --name [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script awg on [A-Za-z0-9]* --yes
$SYSTEM_USER ALL=(root) NOPASSWD: $_script awg on [A-Za-z0-9]* --yes --*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script awg order [A-Za-z0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script awg timers [0-9]* [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script egress --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script awg off
$SYSTEM_USER ALL=(root) NOPASSWD: $_script awg check --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script awg remove [A-Za-z0-9]*
# Телеграм-бот. Токен передаётся аргументом установки, поэтому правило на неё
# отдельное и с ним же ограничен формат: только то, что похоже на токен.
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot status --json
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot logs --json [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot install --token-stdin --admin [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot install
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot update
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot start
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot stop
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot restart
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot uninstall --yes
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot admin-add [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot admin-rm [0-9]*
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot set [a-z]*.[a-z_]* *
# proxy — единственная настройка без точки в имени, под шаблон выше она
# не подходила, и панель не могла её задать.
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot set proxy *
$SYSTEM_USER ALL=(root) NOPASSWD: $_script tgbot set proxy
# Список разрешений устаревает, как только панель обновилась и стала звать
# новые команды. Разрешаем ей перевыпустить его самой — иначе после каждого
# обновления пришлось бы идти за правами в терминал руками.
$SYSTEM_USER ALL=(root) NOPASSWD: $_script panel grant
EOF

  make_rs_policy cli "$_tmp"
  if [ -n "$_visudo" ]; then
    $SUDO "$_visudo" -cf "$_tmp" >/dev/null || { die "Сгенерированный файл sudoers для MTProxyL некорректен"; }
  fi

  $SUDO mkdir -p "$(dirname "$MTPROXYL_SUDOERS_FILE")"
  publish_rs_policy cli
  $SUDO install -m 0440 "$_tmp" "$MTPROXYL_SUDOERS_FILE.new.$$"
  $SUDO mv -f "$MTPROXYL_SUDOERS_FILE.new.$$" "$MTPROXYL_SUDOERS_FILE"
  say "Права sudo для MTProxyL установлены: $MTPROXYL_SUDOERS_FILE"
}

# ── Systemd unit (non-root service with sudoers-backed updates) ─────────────
generate_service() {
  cat <<EOF
[Unit]
Description=MTProxyL-Panel
After=network.target

[Service]
Type=simple
User=$SYSTEM_USER
ExecStart=$PANEL_BINARY_PATH --config $CONFIG_FILE
Restart=on-failure
RestartSec=5
LimitNOFILE=65536

# Порт 80 для HTTP-01-challenge Let's Encrypt: панель непривилегированная.
# CapabilityBoundingSet не задаём — он урезал бы и sudo, которым панель
# вызывает CLI MTProxyL (тот падает без setuid/setgid и CAP_AUDIT_WRITE).
AmbientCapabilities=CAP_NET_BIND_SERVICE

# ProtectHome и PrivateTmp не задаём: их песочницу наследует и sudo-вызов CLI
# MTProxyL, а конфиг чужого прокси в реаниматоре обычно лежит в /root или
# /home — из юнита он выглядит несуществующим.

[Install]
WantedBy=multi-user.target
EOF
}

# ── Read a value with default ────────────────────────────────────────────────
prompt() {
  _prompt="$1"
  _default="$2"
  if [ -n "$_default" ]; then
    printf '%s [%s]: ' "$_prompt" "$_default" >&2
  else
    printf '%s: ' "$_prompt" >&2
  fi
  read -r _val < /dev/tty
  echo "${_val:-$_default}"
}

# Возвращает 1 при EOF, чтобы вызывающий отличил «ничего не ввели» от
# «терминал кончился»: иначе цикл переспрашивания крутился бы вечно на
# неинтерактивном запуске.
prompt_secret() {
  _prompt="$1"
  printf '%s: ' "$_prompt" >&2
  stty -echo 2>/dev/null || true
  read -r _val < /dev/tty
  _rc=$?
  stty echo 2>/dev/null || true
  printf '\n' >&2
  echo "$_val"
  return $_rc
}

# Пароль вводится вслепую — спрашиваем дважды. Число попыток ограничено:
# иначе запуск без терминала крутился бы на EOF бесконечно.
prompt_password_confirmed() {
  _tries=0
  while [ "$_tries" -lt 5 ]; do
    _tries=$((_tries + 1))
    if ! _p1=$(prompt_secret "Пароль администратора"); then
      die "Ввод прерван — установщику нужен терминал"
    fi
    if [ -z "$_p1" ]; then
      printf '  Пароль не может быть пустым\n' >&2
      continue
    fi
    # Меряем байтами: wc -m считает символы только при UTF-8 локали, а какая
    # локаль на сервере — заранее неизвестно. Поэтому и в тексте не обещаем
    # «символов»: для латиницы это одно и то же, для кириллицы порог мягче.
    if [ "$(printf '%s' "$_p1" | wc -c)" -lt 8 ]; then
      printf '  Слишком короткий пароль — сделайте подлиннее\n' >&2
      continue
    fi
    if ! _p2=$(prompt_secret "Повторите пароль"); then
      die "Ввод прерван — установщику нужен терминал"
    fi
    if [ "$_p1" = "$_p2" ]; then
      echo "$_p1"
      return 0
    fi
    printf '  Пароли не совпадают, попробуйте ещё раз\n' >&2
  done
  die "Не удалось задать пароль за 5 попыток"
}

# ── Автоопределение параметров у установленного MTProxyL ─────────────────────
# Адрес API зависит от режима: у реаниматора это конфиг чужой цели со своим
# портом. Заполняет MTPROXYL_MODE_DETECTED, API_PORT_DETECTED, API_ENABLED_DETECTED.
detect_from_mtproxyl() {
  MTPROXYL_MODE_DETECTED=""
  API_PORT_DETECTED=""
  API_ENABLED_DETECTED=""
  LOG_KIND_DETECTED=""
  LOG_TARGET_DETECTED=""
  ENGINE_KIND_DETECTED=""

  mtproxyl_present || return 1

  _json=$(MTPROXYL_ASSUME_YES=1 $SUDO "$MTPROXYL_SCRIPT" mode --json 2>/dev/null) || return 1
  # Берём первую строку, похожую на JSON: скрипт может напечатать лог раньше.
  _json=$(printf '%s\n' "$_json" | grep -m1 '^{' ) || return 1
  [ -n "$_json" ] || return 1

  MTPROXYL_MODE_DETECTED=$(printf '%s' "$_json" | sed -n 's/.*"mode"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  API_PORT_DETECTED=$(printf '%s' "$_json" | sed -n 's/.*"api_port"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p')
  API_ENABLED_DETECTED=$(printf '%s' "$_json" | sed -n 's/.*"api_enabled"[[:space:]]*:[[:space:]]*\(true\|false\).*/\1/p')
  ENGINE_CONFIG_DETECTED=$(printf '%s' "$_json" | sed -n 's/.*"engine_config"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  LOG_KIND_DETECTED=$(printf '%s' "$_json" | sed -n 's/.*"log_kind"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  LOG_TARGET_DETECTED=$(printf '%s' "$_json" | sed -n 's/.*"log_target"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  # telemt или mtdd: у mtdd другой API, панель говорит с ним через MTProxyL.
  ENGINE_KIND_DETECTED=$(printf '%s' "$_json" | sed -n 's/.*"engine_kind"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  # Имя службы движка-бинарника: у новых установок оно случайное.
  ENGINE_SERVICE_DETECTED=$(printf '%s' "$_json" | sed -n 's/.*"engine_service"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')

  # Заголовок авторизации читаем прямо из конфига движка, а не из вывода
  # 'mode --json': панель опрашивает его постоянно, и секрету незачем
  # оказываться в чужих логах.
  API_AUTH_DETECTED=""
  if [ -n "$ENGINE_CONFIG_DETECTED" ] && $SUDO test -f "$ENGINE_CONFIG_DETECTED" 2>/dev/null; then
    API_AUTH_DETECTED=$($SUDO cat -- "$ENGINE_CONFIG_DETECTED" 2>/dev/null \
      | sed -n "/^[[:space:]]*\[server\.api\]/,/^[[:space:]]*\[/p" \
      | sed -n "s/^[[:space:]]*auth_header[[:space:]]*=[[:space:]]*['\"]\(.*\)['\"].*/\1/p" \
      | head -1)
  fi

  [ -n "$API_PORT_DETECTED" ] || return 1
  return 0
}

# ── Usage ────────────────────────────────────────────────────────────────────
usage() {
  cat <<EOF
Установщик MTProxyL-Panel

Создаёт отдельного системного пользователя '$SYSTEM_USER', ставит панель в
стандартные пути Linux и настраивает узкие права sudo для обновления и
для команд MTProxyL.

Использование: $0 <команда> [параметры]

Команды:
  install [версия]        Установить или обновить (по умолчанию — последний релиз)
  install --from-source[=ветка]
                          Собрать из исходников (Docker либо Go+Node)
  grant                   Перевыпустить права sudo по текущему конфигу
  uninstall               Удалить бинарник, службу и права sudo
  purge                   Удалить всё, включая конфиг, данные и пользователя
  --help                  Показать эту справку

Примеры:
  $0 install                            Последний релиз панели
  $0 install ${RELEASE_TAG_PREFIX}1.0.2        Конкретная версия
  $0 install --from-source=dev          Сборка из ветки dev
  $0 uninstall                          Удалить службу и бинарник
  $0 purge                              Удалить всё

Каталоги:
  Бинарник: $PANEL_BINARY_PATH
  Конфиг:   $CONFIG_FILE
  Данные:   $DATA_DIR
EOF
}

# ═════════════════════════════════════════════════════════════════════════════
#  INSTALL
# ═════════════════════════════════════════════════════════════════════════════
do_install() {
  _version="${1:-}"

  printf '\n  Установка MTProxyL-Panel\n\n'

  # ── Stage 0: Check dependencies ────────────────────────────────────────
  check_deps
  check_bridge_deps

  # ── Stage 1: Create system user and directories ─────────────────────────
  warn_legacy_install
  create_system_user
  # Режим нужен уже здесь: в Manager группы telemt на хосте нет по устройству
  # (движок в Docker), и предупреждать о её отсутствии не о чем. Позже мастер
  # настройки вызовет детект ещё раз — он дешёвый и без побочных эффектов.
  detect_from_mtproxyl >/dev/null 2>&1 || true
  join_telemt_group
  join_journal_group
  setup_directories

  # ── Stage 2: Detect architecture ─────────────────────────────────────────
  say "Определение архитектуры..."
  ARCH=$(detect_arch)
  say "Архитектура: $ARCH"

  # ── Stage 3: Obtain the binary ───────────────────────────────────────────
  FROM_SOURCE=false
  if [ "${_version#--from-source}" != "$_version" ]; then
    # --from-source[=ветка]
    FROM_SOURCE=true
    _branch="${_version#--from-source}"
    _branch="${_branch#=}"
    build_from_source "${_branch:-main}"
  elif [ -n "$_version" ]; then
    TAG="$_version"
    say "Запрошенная версия: $TAG"
  else
    say "Поиск последнего релиза..."
    # The panel shares a repository with MTProxyL, so /releases/latest would
    # return an MTProxyL release that carries no panel assets. Pick the newest
    # tag with the panel prefix instead.
    _releases=$(curl -fsSL "https://api.github.com/repos/$REPO/releases?per_page=100") \
      || die "Не удалось обратиться к API GitHub"
    # Пустой результат — это «релизов панели пока нет», а не сбой сети:
    # grep вернул бы ненулевой код и увёл в неверное сообщение.
    TAG=$(printf '%s\n' "$_releases" | grep '"tag_name"' | cut -d'"' -f4 \
      | grep "^${RELEASE_TAG_PREFIX}" | head -1 || true)
    if [ -z "$TAG" ]; then
      say "Релизов ${RELEASE_TAG_PREFIX}* в $REPO не найдено."
      say "Панель выпускается отдельно от MTProxyL. Опубликуйте тег"
      say "'${RELEASE_TAG_PREFIX}X.Y.Z' либо укажите версию явно:"
      say "  sh install.sh install ${RELEASE_TAG_PREFIX}1.0.2"
      say "Либо соберите прямо из ветки:"
      say "  sh install.sh install --from-source=dev"
      die "Нет доступного релиза панели"
    fi
    say "Последняя версия: $TAG"
  fi

  if [ "$FROM_SOURCE" = "false" ]; then
  TARBALL="mtproxyl-panel-${ARCH}-linux-gnu.tar.gz"
  URL="https://github.com/$REPO/releases/download/$TAG/$TARBALL"
  ensure_temp_dir
  TMP_TAR="$TEMP_DIR/$TARBALL"

  say "Скачивание $TARBALL..."
  curl -fSL "$URL" -o "$TMP_TAR" \
    || die "Скачивание не удалось. Проверьте, что версия $TAG существует."

  # Verify SHA256 checksum if available
  if command -v sha256sum >/dev/null 2>&1; then
    CHECKSUM_URL="https://github.com/$REPO/releases/download/$TAG/checksums.txt"
    TMP_CHECKSUMS="$TEMP_DIR/checksums.txt"
    if curl -fsSL "$CHECKSUM_URL" -o "$TMP_CHECKSUMS" 2>/dev/null; then
      say "Проверка контрольной суммы SHA256..."
      EXPECTED=$(grep "$TARBALL" "$TMP_CHECKSUMS" | awk '{print $1}')
      if [ -n "$EXPECTED" ]; then
        ACTUAL=$(sha256sum "$TMP_TAR" | awk '{print $1}')
        if [ "$EXPECTED" != "$ACTUAL" ]; then
          die "Контрольная сумма не совпала! Ожидалась: $EXPECTED, получена: $ACTUAL"
        fi
        say "Контрольная сумма верна"
      else
        die "В файле контрольных сумм нет записи для $TARBALL — установка отменена"
      fi
    else
      die "Файл контрольных сумм недоступен — установка отменена"
    fi
  fi

  say "Распаковка..."
  tar -xzf "$TMP_TAR" -C "$TEMP_DIR"
  EXTRACTED="$TEMP_DIR/mtproxyl-panel-${ARCH}-linux"

  install_binary "$EXTRACTED" "$PANEL_BINARY_PATH"
  say "Установлено: $PANEL_BINARY_PATH ($TAG)"
  fi

  # ── Stage 4: Configure ──────────────────────────────────────────────────
  if [ -f "$CONFIG_FILE" ]; then
    say "Конфиг уже существует ($CONFIG_FILE) — мастер настройки пропущен"
    TELEMT_PATH=$(toml_value "$CONFIG_FILE" telemt binary_path || true)
    TELEMT_SERVICE=$(toml_value "$CONFIG_FILE" telemt service_name || true)
    [ -n "${TELEMT_PATH:-}" ] || TELEMT_PATH=$(detect_telemt)
    [ -n "${TELEMT_SERVICE:-}" ] || TELEMT_SERVICE="telemt"
    # Honour whatever the existing config says rather than re-prompting, so a
    # re-run does not silently grant or revoke MTProxyL permissions.
    MTPROXYL_ENABLED=$(toml_value "$CONFIG_FILE" mtproxyl enabled || true)
    [ -n "${MTPROXYL_ENABLED:-}" ] || MTPROXYL_ENABLED="false"
    # Не читаем script_path и install_dir из config.toml (он принадлежит пользователю панели).
    MTPROXYL_INSTALL_DIR="/opt/mtproxyl"
    MTPROXYL_SCRIPT="${MTPROXYL_INSTALL_DIR}/mtproxyl.sh"
    _cfg_container=$(toml_value "$CONFIG_FILE" telemt container_name || true)
    [ -n "${_cfg_container:-}" ] || _cfg_container="mtproxyl"
    $SUDO chown "$SYSTEM_USER:$SYSTEM_USER" "$CONFIG_FILE"
    $SUDO chmod 600 "$CONFIG_FILE"
  else
    say "Первичная настройка..."
    echo ""

    # Всё, что можно определить самим, определяем и показываем на подтверждение
    # — параметры зависят от режима MTProxyL, и угадать их «по умолчанию»
    # нельзя: в реаниматоре порт API берётся из конфига чужой цели.
    API_URL_DEFAULT="http://127.0.0.1:9091"
    if detect_from_mtproxyl; then
      API_URL_DEFAULT="http://127.0.0.1:${API_PORT_DETECTED}"
      say "Обнаружен MTProxyL, режим: ${MTPROXYL_MODE_DETECTED:-неизвестен}"
      printf '  API движка этого режима: %s\n' "$API_URL_DEFAULT"
      if [ "$API_ENABLED_DETECTED" = "false" ]; then
        printf '  ВНИМАНИЕ: в конфиге движка [server.api] enabled = false — панель не получит данных\n'
        printf '            включите API и перезапустите движок, иначе панель будет пустой\n'
      fi
    fi
    if [ "${ENGINE_KIND_DETECTED:-}" = "mtdd" ]; then
      # Адрес и заголовок API telemt здесь не нужны: запросы к «telemt» панель
      # обслуживает сама из снимка MTProxyL (mtproxyl target-api snapshot), а
      # токен mtdd читает только root. Адрес оставляем API цели — по нему
      # панель сверяет, не сменился ли режим.
      say "Цель — mtdd: панель работает с ним через MTProxyL, API telemt не спрашиваем"
      TELEMT_URL="$API_URL_DEFAULT"
      TELEMT_AUTH=""
    else
    TELEMT_URL=$(prompt "Адрес API telemt" "$API_URL_DEFAULT")

    if [ -n "$API_AUTH_DETECTED" ]; then
      printf '  В конфиге движка задан заголовок авторизации — подставлен\n'
    fi
    TELEMT_AUTH=$(prompt "Заголовок авторизации API telemt (пусто, если нет)" "$API_AUTH_DETECTED")

    # Проверяем уже с заголовком — без него API с авторизацией ответил бы 401,
    # и проверка ругалась бы на совершенно верный адрес. Делаем это до записи
    # конфига: иначе ошибка всплывёт только пустым дашбордом после установки.
    if ! probe_telemt_api "$TELEMT_URL" "$TELEMT_AUTH"; then
      printf '  API по этому адресу не отвечает.\n'
      # Называем конкретную причину, а не общий отказ: «API выключен в
      # конфиге», «порт никто не слушает» и «движок стоит» лечатся по-разному.
      _probe_port=$(printf '%s' "$TELEMT_URL" | sed -n 's|.*:\([0-9]\{1,5\}\)/*$|\1|p')
      if [ "$API_ENABLED_DETECTED" = "false" ]; then
        printf '  Причина: [server.api] enabled = false в конфиге движка.\n'
        printf '           Включите API и перезапустите движок.\n'
      else
        port_is_listening "${_probe_port:-0}"
        case "$?" in
          1)
            printf '  Порт %s никто не слушает.\n' "${_probe_port:-?}"
            engine_looks_running
            # 0 — работает, 1 — остановлен, 2 — проверить нечем: в последнем
            # случае молчим, а не гадаем.
            case "$?" in
              0) printf '           Движок работает, но API на этом порту не поднят —\n'
                 printf '           проверьте [server.api] listen в конфиге движка.\n' ;;
              1) printf '           Движок не запущен. Запустите его и повторите установку.\n' ;;
            esac
            ;;
          0)
            printf '  Порт %s слушается, но ответ не похож на API telemt —\n' "${_probe_port:-?}"
            printf '           возможно, там другой сервис или нужен заголовок авторизации.\n'
            ;;
        esac
      fi
      _answer=$(prompt "Всё равно продолжить? [y/N]" "n")
      case "$_answer" in
        [yY]*) ;;
        *) die "Установка прервана — поправьте адрес API и запустите заново" ;;
      esac
    else
      say "API движка отвечает"
    fi
    fi

    echo ""
    say "Учётная запись администратора панели"
    ADMIN_USER=$(prompt "Логин администратора" "admin")
    ADMIN_PASS=$(prompt_password_confirmed)

    # В режиме менеджера движок живёт в Docker: ни бинарника на хосте, ни
    # systemd-службы у него нет, и спрашивать про них — сбивать с толку.
    # Встроенное обновление telemt там всё равно недоступно (см. README).
    if [ "$MTPROXYL_MODE_DETECTED" = "manager" ]; then
      say "Режим Manager: движок работает в Docker под управлением MTProxyL"
      printf '  Путь к бинарнику и systemd-служба не спрашиваются — их нет.\n'
      printf '  Обновление движка: mtproxyl engine\n'
      TELEMT_PATH=""
      TELEMT_SERVICE=""
    elif [ "${ENGINE_KIND_DETECTED:-}" = "mtdd" ]; then
      # Бинарник mtdd обновляет MTProxyL (mtproxyl engine update), встроенное
      # обновление telemt к нему не относится. Служба — для кнопки перезапуска.
      printf '  Цель mtdd: сборку меняет mtproxyl engine update, служба mtdd\n'
      TELEMT_PATH=""
      TELEMT_SERVICE="mtdd"
    else
      TELEMT_DETECTED=$(detect_telemt)
      if [ -x "$TELEMT_DETECTED" ]; then
        printf '  Найден бинарник telemt: %s\n' "$TELEMT_DETECTED"
      else
        printf '  Бинарник telemt не найден — укажите путь, если он есть\n'
      fi
      TELEMT_PATH=$(prompt "Путь к бинарнику telemt" "$TELEMT_DETECTED")

      TELEMT_SERVICE_DETECTED=$(detect_telemt_service)
      if [ -n "$TELEMT_SERVICE_DETECTED" ]; then
        printf '  Найдена systemd-служба: %s\n' "$TELEMT_SERVICE_DETECTED"
      else
        TELEMT_SERVICE_DETECTED="telemt"
        printf '  systemd-служба telemt не найдена\n'
      fi
      TELEMT_SERVICE=$(prompt "Имя systemd-службы telemt" "$TELEMT_SERVICE_DETECTED")
    fi

    echo ""
    say "Порт панели"
    PANEL_PORT=$(prompt "Порт, на котором слушает панель" "8080")
    case "$PANEL_PORT" in
      ''|*[!0-9]*) die "Порт должен быть числом" ;;
    esac
    if [ "$PANEL_PORT" -lt 1 ] || [ "$PANEL_PORT" -gt 65535 ]; then
      die "Порт должен быть в диапазоне 1-65535"
    fi

    # Доступ можно оставить только локальным и ходить через ssh-туннель:
    # тогда снаружи не видно ни порта, ни формы входа.
    echo ""
    say "Доступ к панели"
    printf '  1) Со всех интерфейсов — панель открыта из интернета\n'
    printf '  2) Только с этой машины (127.0.0.1) — снаружи недоступна, вход через ssh-туннель\n'
    PANEL_BEHIND_SELFMASK="false"
    PANEL_COMMON_PATH=""
    PANEL_CUSTOM_PATH_SUPPORTED="false"
    PANEL_WEB_PATH_SUPPORTED="false"
    SELFMASK_DOMAIN_DETECTED=""
    WEB_DOMAIN_DETECTED=""
    _selfmask_json=""
    _web_json=""
    # Старый MTProxyL знает Selfmask, но ещё не умеет безопасно сохранять и
    # откатывать маршрут панели. Не показываем нерабочий вариант до обновления.
    if mtproxyl_present &&
       grep -q 'handle_panel_selfmask_command' "${MTPROXYL_INSTALL_DIR}/lib/panel.sh" 2>/dev/null; then
      if grep -q '_panel_common_path_valid' "${MTPROXYL_INSTALL_DIR}/lib/panel.sh" 2>/dev/null; then
        PANEL_CUSTOM_PATH_SUPPORTED="true"
      fi
      if grep -q 'web_is_enabled && web_uses_managed_nginx' "${MTPROXYL_INSTALL_DIR}/lib/panel.sh" 2>/dev/null; then
        PANEL_WEB_PATH_SUPPORTED="true"
      fi
      _selfmask_json=$($SUDO "$MTPROXYL_SCRIPT" selfmask status --json 2>/dev/null || true)
      case "$_selfmask_json" in
        *'"enabled":true'*'"nginx_custom_enabled":false'*)
          SELFMASK_DOMAIN_DETECTED=$(printf '%s' "$_selfmask_json" \
            | sed -n 's/.*"domain"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
          ;;
      esac
      if [ "$PANEL_WEB_PATH_SUPPORTED" = "true" ]; then
        _web_json=$($SUDO "$MTPROXYL_SCRIPT" web json 2>/dev/null || true)
        case "$_web_json" in
          *'"enabled":true'*'"frontend":"nginx"'*|*'"enabled":true'*'"frontend":"haproxy-nginx"'*)
            WEB_DOMAIN_DETECTED=$(printf '%s' "$_web_json" \
              | sed -n 's/.*"domain"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
            ;;
        esac
      fi
      if [ -n "$SELFMASK_DOMAIN_DETECTED" ] && [ -n "$WEB_DOMAIN_DETECTED" ]; then
        printf '  3) Через Selfmask (%s) и WEB (%s) — общий путь, внешний порт закрыт\n' \
          "$SELFMASK_DOMAIN_DETECTED" "$WEB_DOMAIN_DETECTED"
      elif [ -n "$SELFMASK_DOMAIN_DETECTED" ]; then
        printf '  3) Через Selfmask (%s) — общий путь, внешний порт закрыт\n' "$SELFMASK_DOMAIN_DETECTED"
      elif [ -n "$WEB_DOMAIN_DETECTED" ]; then
        printf '  3) Через WEB (%s) — общий путь, внешний порт закрыт\n' "$WEB_DOMAIN_DETECTED"
      fi
    fi
    BIND_CHOICE=$(prompt "Вариант" "1")

    PANEL_LOCAL_ONLY="false"
    PANEL_BIND="0.0.0.0"
    if [ "$BIND_CHOICE" = "2" ]; then
      PANEL_LOCAL_ONLY="true"
      PANEL_BIND="127.0.0.1"
    elif [ "$BIND_CHOICE" = "3" ] && { [ -n "$SELFMASK_DOMAIN_DETECTED" ] || [ -n "$WEB_DOMAIN_DETECTED" ]; }; then
      PANEL_LOCAL_ONLY="true"
      PANEL_BEHIND_SELFMASK="true"
      PANEL_BIND="127.0.0.1"
      if [ "$PANEL_CUSTOM_PATH_SUPPORTED" = "true" ]; then
        printf '  1) Сгенерировать случайный путь (рекомендуется)\n'
        printf '  2) Указать свой путь\n'
        PANEL_PATH_CHOICE=$(prompt "Способ" "1")
        if [ "$PANEL_PATH_CHOICE" = "2" ]; then
          while :; do
            PANEL_COMMON_PATH=$(prompt "Путь панели" "/panel")
            case "$PANEL_COMMON_PATH" in /*) ;; *) PANEL_COMMON_PATH="/$PANEL_COMMON_PATH" ;; esac
            _panel_slug=${PANEL_COMMON_PATH#/}
            if [ -n "$_panel_slug" ] && [ "${#_panel_slug}" -le 64 ]; then
              case "$_panel_slug" in
                *[!A-Za-z0-9_-]*) ;;
                *) break ;;
              esac
            fi
            say "Путь должен содержать 1–64 латинских букв, цифр, _ или -"
          done
        fi
      fi
    elif [ "$BIND_CHOICE" = "3" ]; then
      die "Selfmask или WEB с управляемым nginx не включён — вариант 3 недоступен"
    fi

    TLS_BLOCK=""

    if [ "$PANEL_LOCAL_ONLY" = "true" ]; then
      # По петле трафик машину не покидает, канал даёт ssh — шифровать нечего.
      # Для Selfmask/WEB внешний TLS завершает nginx тем же сертификатом, что и
      # заглушка. В обоих случаях отдельный TLS backend панели не нужен.
      if [ "$PANEL_BEHIND_SELFMASK" = "true" ]; then
        say "Backend панели будет слушать 127.0.0.1:${PANEL_PORT}"
        say "Внешний HTTPS даст Selfmask/WEB; прямой порт панели останется закрыт"
      else
        say "Панель будет слушать 127.0.0.1:${PANEL_PORT} — снаружи недоступна"
        say "Шифрование не настраивается: соединение не выходит за пределы машины"
      fi
      TLS_CHOICE=""
    else

    # HTTPS по умолчанию: панель принимает пароль администратора и выдаёт токен
    # сессии, а сервер с прокси почти всегда торчит в интернет. По HTTP и то и
    # другое уходит открытым текстом.
    echo ""
    say "Шифрование соединения с панелью"
    printf '  1) Самоподписанный сертификат — работает сразу, браузер один раз предупредит\n'
    printf '  2) Let'"'"'s Encrypt — нужен домен с A-записью на этот сервер и свободный порт 80\n'
    printf '  3) Готовый сертификат — свои файлы .crt и .key\n'
    printf '  4) Без шифрования (HTTP) — пароль пойдёт открытым текстом\n'
    TLS_CHOICE=$(prompt "Вариант" "1")

    case "$TLS_CHOICE" in
      2)
        TLS_DOMAIN=$(prompt "Домен панели" "")
        [ -n "$TLS_DOMAIN" ] || die "Для Let's Encrypt нужен домен"
        # Сертификат мог уже выпустить certbot (обычно selfmask). Тогда свой
        # ACME не поднимаем: порт 80 занят его nginx, и панель осталась бы
        # без сертификата вовсе.
        if adopt_existing_cert "$TLS_DOMAIN"; then
          TLS_BLOCK="
[tls]
cert_file = \"$DATA_DIR/certs/panel.crt\"
key_file = \"$DATA_DIR/certs/panel.key\""
        elif port80_busy && mtproxyl_present; then
          # Порт 80 держит чужая служба (обычно nginx Selfmask): своё ACME
          # панели тут бесполезно. Выпуск отдаём MTProxyL — он либо отдаёт
          # проверку заглушке, либо освобождает порт на несколько секунд.
          say "Порт 80 занят — сертификат выпустит MTProxyL после установки службы"
          say "(заглушка Selfmask при этом либо не трогается, либо встанет на несколько секунд)"
          say "Email спросит он же — его можно не указывать"
          ISSUE_CERT_AFTER_INSTALL="yes"
          # До выпуска панель поднимаем на самоподписанном: без [tls] она
          # слушала бы открытый HTTP, а пароль администратора уходит в первом
          # же запросе. Домен в self_signed_hosts — чтобы MTProxyL знал, на что
          # выпускать, если выпуск придётся повторить.
          TLS_BLOCK="
[tls]
self_signed = true
self_signed_hosts = [\"$TLS_DOMAIN\"]
cert_file = \"$DATA_DIR/certs/panel.crt\"
key_file = \"$DATA_DIR/certs/panel.key\""
        else
          if port80_busy; then
            say "ВНИМАНИЕ: порт 80 уже занят — панель не сможет подтвердить домен сама"
            say "Освободите его, выберите вариант 1 или 3, либо выпустите сертификат"
            say "через MTProxyL: sudo mtproxyl panel cert $TLS_DOMAIN"
          fi
          TLS_BLOCK="
[tls]
acme_domain = \"$TLS_DOMAIN\"
acme_cache_dir = \"$DATA_DIR/certs\""
        fi
        ;;
      3)
        # Если на сервере уже есть сертификаты Let's Encrypt, показываем их
        # пути как подсказку: иначе на пустой ввод остаётся только "Нужны оба
        # пути" и установка обрывается, хотя всё нужное рядом.
        _cert_default=""
        _key_default=""
        if [ -d /etc/letsencrypt/live ]; then
          _found=$($SUDO sh -c 'ls -1 /etc/letsencrypt/live 2>/dev/null' | grep -v '^README$' | head -1)
          if [ -n "$_found" ]; then
            _cert_default="/etc/letsencrypt/live/$_found/fullchain.pem"
            _key_default="/etc/letsencrypt/live/$_found/privkey.pem"
            say "Найден сертификат для домена: $_found"
            printf '  ВАЖНО: панель работает под пользователем %s и читать /etc/letsencrypt не может.\n' "$SYSTEM_USER"
            printf '  Для этого домена лучше подходит вариант 2 — он сделает копию и настроит продление.\n'
          fi
        fi
        TLS_CERT=$(prompt "Путь к файлу сертификата" "$_cert_default")
        TLS_KEY=$(prompt "Путь к файлу ключа" "$_key_default")
        [ -n "$TLS_CERT" ] && [ -n "$TLS_KEY" ] || die "Нужны оба пути"
        TLS_BLOCK="
[tls]
cert_file = \"$TLS_CERT\"
key_file = \"$TLS_KEY\""
        ;;
      4)
        say "ВНИМАНИЕ: пароль и токен сессии будут передаваться открытым текстом"
        ;;
      *)
        # Кладём в сертификат внешний адрес сервера, иначе браузер ругается ещё
        # и на несовпадение имени, а не только на недоверенность.
        _host_ip=$(hostname -I 2>/dev/null | awk '{print $1}')
        TLS_HOSTS=$(prompt "Адрес или домен, по которому будете открывать панель" "${_host_ip:-127.0.0.1}")
        TLS_BLOCK="
[tls]
self_signed = true
cert_file = \"$DATA_DIR/certs/panel.crt\"
key_file = \"$DATA_DIR/certs/panel.key\"
self_signed_hosts = [\"$TLS_HOSTS\"]"
        ;;
    esac
    fi

    # Панель делалась под MTProxyL: при его наличии интеграция включается без
    # вопросов. Отключается в конфиге: [mtproxyl] enabled = false.
    MTPROXYL_ENABLED="false"
    if mtproxyl_present; then
      MTPROXYL_ENABLED="true"
      say "Обнаружен MTProxyL — интеграция включена: $MTPROXYL_SCRIPT"
    fi

    say "Вычисление хеша пароля..."
    # Use printf to pipe password to avoid heredoc indentation issues
    PASS_HASH=$(printf '%s\n' "$ADMIN_PASS" | "$PANEL_BINARY_PATH" hash-password) \
      || die "Не удалось вычислить хеш пароля"

    JWT_SECRET=$(openssl rand -hex 32)

    # Build config with standard paths
    _cfg="listen = \"${PANEL_BIND}:$PANEL_PORT\"
data_dir = \"$DATA_DIR\"

[telemt]
url = \"$TELEMT_URL\""

    if [ -n "$TELEMT_AUTH" ]; then
      _cfg="$_cfg
auth_header = \"$(toml_escape "$TELEMT_AUTH")\""
    fi

    if [ "$MTPROXYL_MODE_DETECTED" = "manager" ]; then
      # Движком владеет MTProxyL и держит его в Docker: systemd-службы нет,
      # а логи надо читать из контейнера, иначе журнал будет пустым.
      _cfg="$_cfg
container_name = \"mtproxyl\""
    else
      _cfg="$_cfg
binary_path = \"$TELEMT_PATH\"
service_name = \"$TELEMT_SERVICE\""
    fi

    _cfg="$_cfg

[panel]
binary_path = \"$PANEL_BINARY_PATH\"
service_name = \"$SERVICE_NAME\"

[mtproxyl]
enabled = $MTPROXYL_ENABLED
script_path = \"$MTPROXYL_SCRIPT\"
install_dir = \"$MTPROXYL_INSTALL_DIR\"
use_sudo = true

[auth]
username = \"$(toml_escape "$ADMIN_USER")\"
password_hash = \"$(toml_escape "$PASS_HASH")\"
jwt_secret = \"$(toml_escape "$JWT_SECRET")\"
session_ttl = \"24h\"${TLS_BLOCK}"

    printf '%s\n' "$_cfg" | write_root "$CONFIG_FILE"
    $SUDO chown "$SYSTEM_USER:$SYSTEM_USER" "$CONFIG_FILE"
    $SUDO chmod 600 "$CONFIG_FILE"
    say "Конфиг сохранён: $CONFIG_FILE"
  fi

  install_sudoers_dropin "$TELEMT_PATH" "$TELEMT_SERVICE" "/etc/telemt/telemt.toml" "${_cfg_container:-mtproxyl}"

  if [ "${MTPROXYL_ENABLED:-false}" = "true" ]; then
    install_mtproxyl_sudoers "$MTPROXYL_SCRIPT" "$MTPROXYL_INSTALL_DIR"
  else
    # Drop stale permissions if the integration was turned off.
    $SUDO rm -f "$MTPROXYL_SUDOERS_FILE" "$SUDOERS_FILE-engine" "$POLICY_DIR/cli.allow" "$POLICY_DIR/engine.allow"
  fi
  uses_sudo_rs "$_visudo" || remove_rs_policy

  # ── Stage 5: Install service ─────────────────────────────────────────────
  say "Установка systemd-службы..."
  generate_service | write_root "$SERVICE_FILE"
  $SUDO systemctl daemon-reload
  $SUDO systemctl enable "$SERVICE_NAME"
  # Именно restart: при повторной установке бинарник уже заменён, но старый
  # процесс держит прежний inode, и `start` для него — пустая команда.
  # Панель после этого продолжала показывать старую версию.
  $SUDO systemctl restart "$SERVICE_NAME"
  say "Служба $SERVICE_NAME запущена и включена в автозагрузку"

  # Отдельный, явный режим: обычный собственный домен панели не зависит от
  # Selfmask/WEB. Здесь же скрываем backend на loopback, задаём выбранный
  # base_path и просим управляемый nginx добавить proxy location.
  if [ "${PANEL_BEHIND_SELFMASK:-false}" = "true" ]; then
    _panel_route_rc=0
    if [ -n "${PANEL_COMMON_PATH:-}" ]; then
      if _panel_route_result=$($SUDO "$MTPROXYL_SCRIPT" panel selfmask on "$PANEL_COMMON_PATH" 2>&1); then
        :
      else
        _panel_route_rc=$?
      fi
    else
      if _panel_route_result=$($SUDO "$MTPROXYL_SCRIPT" panel selfmask on 2>&1); then
        :
      else
        _panel_route_rc=$?
      fi
    fi
    printf '%s\n' "$_panel_route_result"
    if [ "$_panel_route_rc" -eq 0 ]; then
      say "Панель опубликована по общему пути Selfmask/WEB"
    else
      say "ВНИМАНИЕ: не удалось добавить общий маршрут панели"
      say "Панель осталась доступна только локально: http://127.0.0.1:${PANEL_PORT}"
      say "Повторить: sudo mtproxyl panel selfmask on"
    fi
  fi

  # Порт 80 занят — выпуск сертификата умеет только MTProxyL (см. выше).
  # Делаем это уже после старта службы: команда сама перепишет [tls] в конфиге
  # панели на выпущенные файлы и перезапустит её.
  if [ "${ISSUE_CERT_AFTER_INSTALL:-}" = "yes" ]; then
    printf '\n'
    say "Выпуск сертификата Let's Encrypt для $TLS_DOMAIN..."
    if $SUDO "$MTPROXYL_SCRIPT" panel cert "$TLS_DOMAIN"; then
      say "Сертификат выпущен и передан панели"
    else
      say "ВНИМАНИЕ: выпустить сертификат не удалось — панель осталась на самоподписанном"
      say "Повторить позже: sudo mtproxyl panel cert $TLS_DOMAIN"
    fi
  fi

  # ── Stage 6: Done ───────────────────────────────────────────────────────
  _ip=$(hostname -I 2>/dev/null | awk '{print $1}') || _ip="<server-ip>"
  printf '\n'
  say "Установка завершена"
  printf '\n'
  # Схема, порт и домен — из конфига, а не из ответов мастера: при
  # переустановке поверх существующего конфига мастер не спрашивал ничего,
  # и переменные вроде PANEL_PORT/TLS_DOMAIN пусты.
  _scheme="http"
  _selfsigned=""
  _panel_port="8080"
  _host="$_ip"
  _base_path=""
  if [ -f "$CONFIG_FILE" ]; then
    _tls_cert=$($SUDO sh -c "cat '$CONFIG_FILE'" 2>/dev/null | sed -n 's/^[[:space:]]*cert_file[[:space:]]*=[[:space:]]*"\(.*\)".*/\1/p' | head -1)
    _tls_acme=$($SUDO sh -c "cat '$CONFIG_FILE'" 2>/dev/null | sed -n 's/^[[:space:]]*acme_domain[[:space:]]*=[[:space:]]*"\(.*\)".*/\1/p' | head -1)
    _selfsigned=$($SUDO sh -c "cat '$CONFIG_FILE'" 2>/dev/null | sed -n 's/^[[:space:]]*self_signed[[:space:]]*=[[:space:]]*\(true\).*/\1/p' | head -1)
    { [ -n "$_tls_cert" ] || [ -n "$_tls_acme" ]; } && _scheme="https"
    # Сертификат выписан на имя — показываем его, а не IP сервера, иначе адрес
    # в сообщении не совпадает с тем, на что сертификат реально есть.
    # acme_domain знает имя сразу; с готовым файлом (в том числе выпущенным
    # через 'mtproxyl panel cert') имя лежит только в самом сертификате.
    [ -n "$_tls_acme" ] && _host="$_tls_acme"
    if [ -z "$_tls_acme" ] && [ -n "$_tls_cert" ] && command -v openssl >/dev/null 2>&1; then
        _cert_cn=$($SUDO openssl x509 -in "$_tls_cert" -noout -text 2>/dev/null \
            | grep -oE 'DNS:[^,[:space:]]+' | cut -d: -f2 | grep -vFx 'localhost' | head -1)
        [ -n "$_cert_cn" ] && _host="$_cert_cn"
    fi
    _listen=$($SUDO sh -c "cat '$CONFIG_FILE'" 2>/dev/null | sed -n 's/^[[:space:]]*listen[[:space:]]*=[[:space:]]*"\(.*\)".*/\1/p' | head -1)
    _base_path=$($SUDO sh -c "cat '$CONFIG_FILE'" 2>/dev/null | sed -n 's/^[[:space:]]*base_path[[:space:]]*=[[:space:]]*"\(.*\)".*/\1/p' | head -1)
    _from_listen=$(printf '%s' "$_listen" | sed -n 's/.*:\([0-9]\{1,5\}\)$/\1/p')
    [ -n "$_from_listen" ] && _panel_port="$_from_listen"
    # Привязка к петле меняет и адрес, и смысл предупреждений: снаружи такой
    # панели нет, а незашифрованным соединение выглядит только изнутри машины.
    _bind=$(printf '%s' "$_listen" | sed 's/:[0-9]\{1,5\}$//')
    case "$_bind" in
      127.0.0.1|localhost|::1|"[::1]") _local_only="true"; _host="127.0.0.1" ;;
    esac
  fi
  if [ "${PANEL_BEHIND_SELFMASK:-false}" = "true" ] &&
     [ -n "$_base_path" ]; then
    [ -z "${WEB_DOMAIN_DETECTED:-}" ] || \
      printf '  Адрес WEB:     https://%s%s/\n' "$WEB_DOMAIN_DETECTED" "$_base_path"
    [ -z "${SELFMASK_DOMAIN_DETECTED:-}" ] || \
      printf '  Адрес Selfmask: https://%s%s/\n' "$SELFMASK_DOMAIN_DETECTED" "$_base_path"
    printf '  Путь панели:   %s\n' "$_base_path"
  else
    printf '  Адрес панели:  %s://%s:%s\n' "$_scheme" "$_host" "$_panel_port"
  fi
  if [ "${_local_only:-false}" = "true" ] && [ "${PANEL_BEHIND_SELFMASK:-false}" != "true" ]; then
    printf '                 доступна только с этой машины — снаружи порт не слушается\n'
    printf '\n'
    printf '  Открыть со своего компьютера — прокинуть порт по ssh:\n'
    printf '    ssh -L %s:127.0.0.1:%s <пользователь>@%s\n' "$_panel_port" "$_panel_port" "$_ip"
    printf '  и открыть %s://127.0.0.1:%s у себя в браузере.\n' "$_scheme" "$_panel_port"
  elif [ "$_selfsigned" = "true" ]; then
    printf '                 браузер предупредит о недоверенном сертификате — это ожидаемо\n'
  elif [ "$_scheme" = "http" ]; then
    printf '                 без шифрования: пароль и токен идут открытым текстом\n'
  fi
  printf '  Пользователь:  %s\n' "$SYSTEM_USER"
  printf '  Бинарник:      %s\n' "$PANEL_BINARY_PATH"
  printf '  Конфиг:        %s\n' "$CONFIG_FILE"
  printf '  Данные:        %s\n' "$DATA_DIR"
  printf '  Права sudo:    %s\n' "$SUDOERS_FILE"
  printf '  Служба:        %s\n' "$SERVICE_NAME"
  printf '\n'
  printf '  Полезные команды:\n'
  printf '    sudo systemctl status  %s\n' "$SERVICE_NAME"
  printf '    sudo systemctl restart %s\n' "$SERVICE_NAME"
  printf '    sudo journalctl -u %s -f\n' "$SERVICE_NAME"
  printf '\n'
}

# ═════════════════════════════════════════════════════════════════════════════
#  UNINSTALL
# ═════════════════════════════════════════════════════════════════════════════
do_uninstall() {
  printf '\n  Удаление MTProxyL-Panel\n\n'

  # Установщик можно запустить напрямую, минуя `mtproxyl panel uninstall`.
  # Если панель опубликована через Selfmask/WEB, сначала убираем proxy location и
  # восстанавливаем её прежние listen/base_path, пока бинарник и конфиг на месте.
  if [ -f "${MTPROXYL_INSTALL_DIR}/panel-selfmask.conf" ] &&
     grep -q "^PANEL_SELFMASK_ENABLED='true'" "${MTPROXYL_INSTALL_DIR}/panel-selfmask.conf" 2>/dev/null &&
     mtproxyl_present; then
    say "Отключение общего маршрута панели..."
    $SUDO "$MTPROXYL_SCRIPT" panel selfmask off || \
      die "Не удалось убрать общий маршрут — удаление отменено"
  fi

  if [ -f "$SERVICE_FILE" ]; then
    say "Остановка службы..."
    $SUDO systemctl stop "$SERVICE_NAME" 2>/dev/null || true
    $SUDO systemctl disable "$SERVICE_NAME" 2>/dev/null || true
    $SUDO rm -f "$SERVICE_FILE"
    $SUDO systemctl daemon-reload
    say "Служба удалена"
  else
    say "Служба не найдена — пропускаем"
  fi

  if [ -f "$BIN_DIR/$BINARY_NAME" ]; then
    $SUDO rm -f "$PANEL_BINARY_PATH"
    say "Бинарник удалён"
  else
    say "Бинарник не найден — пропускаем"
  fi

  if [ -f "$SUDOERS_FILE" ]; then
    $SUDO rm -f "$SUDOERS_FILE" "$QUIET_SUDOERS_FILE"
    say "Права sudo удалены"
  fi

  remove_rs_policy
  $SUDO rm -f "$SUDOERS_FILE-engine"
  $SUDO rm -f "/etc/sudoers.d/$SERVICE_NAME-engine"
  # Leaving this behind would keep granting root commands to a user that is
  # about to be removed.
  if [ -f "$MTPROXYL_SUDOERS_FILE" ]; then
    $SUDO rm -f "$MTPROXYL_SUDOERS_FILE"
    say "Права sudo для MTProxyL удалены"
  fi

  printf '\n'
  # При purge эти строки печатать нельзя: конфиг и данные будут удалены
  # следующим же шагом, и «сохранены» противоречит тому, что происходит
  # дальше на экране.
  if [ "${PURGING:-false}" != "true" ]; then
    say "Удаление завершено"
    say "Конфиг ($CONFIG_DIR) и данные ($DATA_DIR) сохранены"
    say "Полное удаление вместе с пользователем '$SYSTEM_USER': $0 purge"
    printf '\n'
  fi
}

# ═════════════════════════════════════════════════════════════════════════════
#  PURGE
# ═════════════════════════════════════════════════════════════════════════════
do_purge() {
  PURGING=true
  do_uninstall

  say "Удаление конфига и данных..."
  $SUDO rm -rf "$CONFIG_DIR"
  $SUDO rm -rf "$DATA_DIR"

  # Remove system user if no other processes depend on it
  if id "$SYSTEM_USER" >/dev/null 2>&1; then
    say "Удаление пользователя '$SYSTEM_USER'..."
    $SUDO userdel "$SYSTEM_USER" 2>/dev/null || true
  fi

  say "Полное удаление завершено — файлы mtproxyl-panel удалены"
  printf '\n'
}

# ── Build from source ────────────────────────────────────────────────────────
# Нужна, пока релиз не выпущен: позволяет собрать панель прямо из ветки
# репозитория и проверить её до публикации тега.
build_from_source() {
  _branch="${1:-main}"

  command -v git >/dev/null 2>&1 \
    || die "Для сборки из исходников нужен git. Установите его и повторите."

  ensure_temp_dir
  _src="$TEMP_DIR/src"

  say "Клонирование $REPO (ветка: $_branch)..."
  git clone --depth 1 --branch "$_branch" "https://github.com/${REPO}.git" "$_src" \
    || die "Клонирование не удалось. Проверьте имя ветки и доступ к сети."

  [ -d "$_src/mtproxyl-panel" ] || die "В ветке '$_branch' нет каталога mtproxyl-panel/"

  # Docker — предпочтительный путь: тулчейн живёт в контейнере и не остаётся
  # на сервере. MTProxyL так же собирает telemt, поэтому Docker обычно уже есть.
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    build_in_docker "$_src/mtproxyl-panel" "$_branch"
  elif command -v go >/dev/null 2>&1 && command -v npm >/dev/null 2>&1; then
    build_natively "$_src/mtproxyl-panel" "$_branch"
  else
    say "Не найдены ни Docker, ни Go/Node."
    say "Выберите один из вариантов:"
    say "  - установить Docker (MTProxyL умеет это сам), либо"
    say "  - установить Go 1.25+ и Node.js 20+, либо"
    say "  - опубликовать релиз ${RELEASE_TAG_PREFIX}X.Y.Z и ставить из него"
    die "Нет способа собрать из исходников"
  fi
}

build_in_docker() {
  _dir="$1"
  _branch="$2"
  _img="mtproxyl-panel-build:${_branch}"
  # Собираем только стадию с бинарником — рантайм-образ нам не нужен.
  _arch=$(detect_arch)
  case "$_arch" in
    x86_64)  _goarch="amd64" ;;
    aarch64) _goarch="arm64" ;;
    *)       die "Неподдерживаемая архитектура для сборки: $_arch" ;;
  esac

  say "Сборка в Docker (несколько минут)..."
  docker build --target backend \
    --build-arg "TARGETARCH=${_goarch}" \
    --build-arg "VERSION=source-${_branch}" \
    -t "$_img" "$_dir" \
    || die "Сборка в Docker не удалась"

  # Бинарник достаём из промежуточного контейнера: запускать его не нужно.
  _cid=$(docker create "$_img") || die "Не удалось создать контейнер сборки"
  docker cp "${_cid}:/app/mtproxyl-panel" "$_dir/mtproxyl-panel" \
    || { docker rm -f "$_cid" >/dev/null 2>&1; die "Не удалось извлечь бинарник"; }
  docker rm -f "$_cid" >/dev/null 2>&1 || true
  docker rmi "$_img" >/dev/null 2>&1 || true

  install_binary "$_dir/mtproxyl-panel" "$PANEL_BINARY_PATH"
  say "Установлено: $PANEL_BINARY_PATH (собрано из ветки $_branch в Docker)"
}

build_natively() {
  _dir="$1"
  _branch="$2"

  say "Сборка фронтенда (несколько минут)..."
  ( cd "$_dir/frontend" && npm ci --no-audit --no-fund && npm run build ) \
    || die "Сборка фронтенда не удалась"

  say "Сборка бинарника..."
  # Как в релизном Makefile: статический бинарник со встроенным фронтендом.
  case "$_branch" in *[!A-Za-z0-9._/-]*|'') die "Некорректное имя ветки: $_branch" ;; esac
  ( cd "$_dir" && CGO_ENABLED=0 go build -ldflags="-s -w -X main.version=source-${_branch}" -o mtproxyl-panel . ) \
    || die "Сборка бэкенда не удалась"

  install_binary "$_dir/mtproxyl-panel" "$PANEL_BINARY_PATH"
  say "Установлено: $PANEL_BINARY_PATH (собрано из ветки $_branch)"
}


# Только права: перевыпустить sudoers по уже установленному конфигу, не
# трогая бинарник и службу. Нужен после обновления — новая версия панели
# зовёт команды, которых в старом списке разрешений нет.
do_grant() {
  [ -f "$CONFIG_FILE" ] || die "Конфиг $CONFIG_FILE не найден — панель ещё не установлена"

  TELEMT_PATH=$(toml_value "$CONFIG_FILE" telemt binary_path || true)
  TELEMT_SERVICE=$(toml_value "$CONFIG_FILE" telemt service_name || true)
  [ -n "${TELEMT_PATH:-}" ] || TELEMT_PATH=$(detect_telemt)
  [ -n "${TELEMT_SERVICE:-}" ] || TELEMT_SERVICE="telemt"

  MTPROXYL_ENABLED=$(toml_value "$CONFIG_FILE" mtproxyl enabled || true)
  [ -n "${MTPROXYL_ENABLED:-}" ] || MTPROXYL_ENABLED="false"
  # script_path и install_dir не читаем из config.toml (он принадлежит пользователю панели):
  # используем только штатные пути установки MTProxyL, принадлежащие root.
  MTPROXYL_INSTALL_DIR="/opt/mtproxyl"
  MTPROXYL_SCRIPT="${MTPROXYL_INSTALL_DIR}/mtproxyl.sh"
  _cfg_container=$(toml_value "$CONFIG_FILE" telemt container_name || true)
  [ -n "${_cfg_container:-}" ] || _cfg_container="mtproxyl"

  install_sudoers_dropin "$TELEMT_PATH" "$TELEMT_SERVICE" "/etc/telemt/telemt.toml" "$_cfg_container"
  if [ "${MTPROXYL_ENABLED:-false}" = "true" ]; then
    install_mtproxyl_sudoers "$MTPROXYL_SCRIPT" "$MTPROXYL_INSTALL_DIR"
  else
    $SUDO rm -f "$MTPROXYL_SUDOERS_FILE" "$SUDOERS_FILE-engine" "$POLICY_DIR/cli.allow" "$POLICY_DIR/engine.allow"
  fi
  uses_sudo_rs "$_visudo" || remove_rs_policy
  say "Права sudo обновлены"
}

# ═════════════════════════════════════════════════════════════════════════════
#  MAIN
# ═════════════════════════════════════════════════════════════════════════════
_cmd="${1:-install}"
shift 2>/dev/null || true

case "$_cmd" in
  install)    do_install "${1:-}" ;;
  grant)      do_grant ;;
  uninstall)  do_uninstall ;;
  purge)      do_purge ;;
  --help|-h)  usage ;;
  *)          usage; exit 1 ;;
esac
