#!/bin/bash
# Опциональный тюнинг mtdd: sysctl, fq и NAPI, с журналом исходных значений.
MTDD_NET_UNIT="${MTDD_NET_UNIT:-/etc/systemd/system/mtproxyl-mtdd-net.service}"
MTDD_NET_CONF="${MTDD_NET_CONF:-/etc/sysctl.d/99-mtproxyl-mtdd-net.conf}"
MTDD_NET_STATE="${MTDD_NET_STATE:-${INSTALL_DIR}/mtdd-net-opt}"

mtdd_net_is_enabled() {
    [ -f "$MTDD_NET_UNIT" ] && systemctl is-enabled --quiet mtproxyl-mtdd-net.service 2>/dev/null
}

_mtdd_net_worker() {
    python3 -I - "$1" "$MTDD_NET_STATE" "${MTDD_NET_PROC_ROOT:-/proc}" \
        "${MTDD_NET_SYS_ROOT:-/sys}" "$MTDD_NET_CONF" "${MTDD_NET_IFACES:-}" <<'PY'
import errno, fcntl, hashlib, json, os, re, shutil, subprocess, sys, tempfile
from pathlib import Path

action, directory, proc, sysfs, config, forced_ifaces = sys.argv[1:]
directory, proc, sysfs, config = map(Path, (directory, proc, sysfs, config))
if action == 'stop' and not directory.exists():
    sys.exit(0)
directory.mkdir(parents=True, exist_ok=True, mode=0o700)
os.chmod(directory, 0o700)
lock = (directory / 'lock').open('a')
fcntl.flock(lock, fcntl.LOCK_EX)
path = directory / 'state.json'
try:
    state = json.loads(path.read_text()) if path.exists() else {'sysctl': {}, 'interfaces': {}}
    if isinstance(state, dict):
        state.setdefault('qdiscs', {})
        state.setdefault('skipped', {})
    if not isinstance(state, dict) or any(not isinstance(state.get(k), dict) for k in ('sysctl', 'interfaces', 'qdiscs', 'skipped')):
        raise ValueError('неверный формат журнала')
except (OSError, ValueError) as error:
    sys.exit(f'Сетевая оптимизация mtdd: не удалось прочитать {path}: {error}')

def atomic(target, data, mode):
    target.parent.mkdir(parents=True, exist_ok=True)
    fd, name = tempfile.mkstemp(dir=target.parent, prefix='.mtdd-net-')
    try:
        with os.fdopen(fd, 'w') as out:
            os.fchmod(out.fileno(), mode)
            out.write(data)
            out.flush()
            os.fsync(out.fileno())
        os.replace(name, target)
    finally:
        if os.path.exists(name): os.unlink(name)

def save():
    atomic(path, json.dumps(state, indent=2) + '\n', 0o600)

def read(target):
    try:
        values = target.read_text().split()
        if target.name == 'default_qdisc': return values
        return [int(x) for x in values]
    except FileNotFoundError: return None

def write(target, values):
    try:
        target.write_text(' '.join(map(str, values)) + '\n')
    except OSError as error:
        # write(2) в /proc/sys возвращает errno без имени файла (напр. ENOENT без модуля sch_fq).
        if not error.filename:
            raise OSError(error.errno, error.strerror, str(target)) from error
        raise

def setting(group, key, target, desired):
    current = read(target)
    if current is None: return True
    record = state[group].get(key)
    if record:
        if current == record['new']: return True
        if current != record['old']:
            del state[group][key]
            save()
            return True
    if current == desired and key != 'net.core.default_qdisc': return True
    prev = dict(record) if record else None
    state[group][key] = {'old': record['old'] if record else current, 'new': desired}
    save()
    if current != desired:
        try:
            write(target, desired)
        except OSError as error:
            if key == 'net.core.default_qdisc' and desired == ['fq'] and error.errno in (errno.ENOENT, errno.EINVAL, errno.EOPNOTSUPP):
                if prev is not None: state[group][key] = prev
                else: state[group].pop(key, None)
                state['skipped']['sch_fq'] = 'модуль ядра sch_fq недоступен'
                save()
                print('Сетевая оптимизация mtdd: модуль ядра sch_fq недоступен — очередь fq пропущена (на Ubuntu: apt install linux-modules-extra-$(uname -r)); остальные параметры применяются', file=sys.stderr)
                return False
            if group == 'interfaces' and error.errno in (errno.EOPNOTSUPP, errno.EINVAL, errno.ENOENT, errno.EACCES, errno.EROFS):
                if prev is not None: state[group][key] = prev
                else: state[group].pop(key, None)
                save()
                print(f'Сетевая оптимизация mtdd: {key} пропущен ({error.strerror})', file=sys.stderr)
                return False
            raise
    if key == 'net.core.default_qdisc' and desired == ['fq']:
        if state['skipped'].pop('sch_fq', None) is not None:
            save()
    return True

def interface_path(key):
    dev, knob = key.split('/', 1)
    if not re.fullmatch(r'[a-zA-Z0-9_.:@-]+', dev) or knob not in ('napi_defer_hard_irqs', 'gro_flush_timeout'):
        raise ValueError('Некорректный интерфейс в журнале')
    return sysfs / 'class/net' / dev / knob

def qdiscs(dev):
    rows = json.loads(subprocess.check_output(['tc', '-j', 'qdisc', 'show', 'dev', dev], text=True))
    for row in rows: row.pop('refcnt', None)
    root = next((r for r in rows if r.get('root') or r.get('parent') == 'root'), None)
    if not root: return {}
    if root['kind'] == 'mq':
        major = root['handle'].rstrip(':') or '0'
        return {r['parent']: r for r in rows if ':' in r.get('parent', '')
                and (r['parent'].split(':')[0] or '0') == major}
    return {'root': root}

def replace(dev, parent, args):
    where = ['root'] if parent == 'root' else ['parent', parent]
    res = subprocess.run(['tc', 'qdisc', 'replace', 'dev', dev, *where, *args], capture_output=True, text=True)
    if res.returncode != 0:
        err = (res.stderr or '').strip()
        raise subprocess.CalledProcessError(res.returncode, res.args, output=res.stdout, stderr=err)

def restore_args(row):
    args = []
    if row['handle'] != '0:': args += ['handle', row['handle']]
    args.append(row['kind'])
    if row['kind'] == 'fq_codel':
        options = row.get('options', {})
        for name, value in options.items():
            if name in ('limit', 'flows', 'quantum', 'memory_limit', 'drop_batch'):
                args += [name, str(value)]
            elif name in ('target', 'interval', 'ce_threshold'):
                # CoDel хранит время с шагом 1024 нс, tc выводит целые микросекунды.
                args += [name, f'{value + int(value % 128 != 0)}us']
            elif name == 'ecn':
                args.append('ecn' if value else 'noecn')
            else:
                raise ValueError(f'неизвестный параметр fq_codel: {name}')
        if 'ecn' not in options: args.append('noecn')
    return args

def _is_missing_fq_error(error):
    msg = (getattr(error, 'stderr', '') or '').lower()
    return any(s in msg for s in ('specified qdisc kind is unknown', 'qdisc kind is unknown', 'no such file or directory', 'not found'))

def apply_fq(dev):
    if 'sch_fq' in state['skipped']:
        return
    for parent, row in qdiscs(dev).items():
        key = f'{dev}/{parent}'
        record = state['qdiscs'].get(key)
        if record and row != record['old']: continue
        if row['kind'] not in ('fq_codel', 'pfifo_fast'): continue
        try:
            args = restore_args(row)
        except ValueError as error:
            print(f'{dev}: {error}, очередь сохранена', file=sys.stderr)
            continue
        state['qdiscs'][key] = {'old': row, 'args': args}
        save()
        try:
            replace(dev, parent, ['fq'])
        except subprocess.CalledProcessError as error:
            if _is_missing_fq_error(error):
                state['qdiscs'].pop(key, None)
                state['skipped']['sch_fq'] = 'модуль ядра sch_fq недоступен'
                save()
                print(f'Сетевая оптимизация mtdd: {dev}: модуль ядра sch_fq недоступен — очередь fq пропущена (на Ubuntu: apt install linux-modules-extra-$(uname -r))', file=sys.stderr)
                return
            raise
        current = qdiscs(dev).get(parent)
        if not current or current['kind'] != 'fq':
            raise ValueError(f'{dev}: не удалось применить fq')
        state['qdiscs'][key]['new'] = current
        save()

def stop():
    failed = False
    for group in ('sysctl', 'interfaces'):
        for key, record in list(state[group].items()):
            try:
                target = proc / 'sys' / key.replace('.', '/') if group == 'sysctl' else interface_path(key)
                if read(target) == record['new']: write(target, record['old'])
                del state[group][key]
                save()
            except OSError as error:
                failed = True
                print(f'Не удалось восстановить {key}: {error}', file=sys.stderr)
    for key, record in list(state['qdiscs'].items()):
        dev, parent = key.split('/', 1)
        try:
            if (sysfs / 'class/net' / dev).exists():
                current = qdiscs(dev).get(parent)
                if current and current['kind'] == 'fq' and current == record.get('new', current):
                    replace(dev, parent, record['args'])
            del state['qdiscs'][key]
            save()
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            failed = True
            print(f'Не удалось восстановить очередь {key}: {error}', file=sys.stderr)
    if not failed and config.exists():
        if hashlib.sha256(config.read_bytes()).hexdigest() in (state.get('conf_sha256'), state.get('conf_previous_sha256')):
            config.unlink()
        else:
            print(f'{config} изменён вручную, файл сохранён', file=sys.stderr)
    if not failed:
        state.pop('conf_sha256', None)
        state.pop('conf_previous_sha256', None)
        state['skipped'].clear()
        save()
    return not failed

def memory_restricted(ram):
    # В контейнере с лимитом cgroup общие лимиты ядра хоста по MemTotal не подбираем.
    root = sysfs / 'fs/cgroup'
    paths = {root: '', root / 'memory': ''}
    try:
        groups = (proc / 'self/cgroup').read_text().splitlines()
    except FileNotFoundError:
        groups = []
    for line in groups:
        parts = line.split(':', 2)
        if len(parts) != 3:
            continue
        _, names, rel = parts
        if not names or 'memory' in names.split(','):
            if '..' in Path(rel).parts:
                return True
            paths[root / 'memory' if names else root] = rel.lstrip('/')
    for base, relative in paths.items():
        filename = 'memory.max' if base == root else 'memory.limit_in_bytes'
        directory = base / relative
        while True:
            try:
                limit = (directory / filename).read_text().strip()
                if limit != 'max' and int(limit) <= ram:
                    return True
            except (FileNotFoundError, OSError, ValueError):
                pass
            if directory == base:
                break
            directory = directory.parent
    return False

def start():
    if config.exists() and hashlib.sha256(config.read_bytes()).hexdigest() not in (state.get('conf_sha256'), state.get('conf_previous_sha256')):
        raise ValueError(f'{config} не принадлежит текущему журналу; файл не изменён')
    pages = 0
    ram_mib = 0
    try:
        ram = 0
        for line in (proc / 'meminfo').read_text().splitlines():
            if line.startswith('MemTotal:'):
                ram = int(line.split()[1]) * 1024
                break
        page_size = os.sysconf('SC_PAGE_SIZE')
        if ram > 0 and page_size > 0 and not memory_restricted(ram):
            pages = ram // page_size
            ram_mib = ram // (1024 * 1024)
    except (OSError, ValueError, IndexError):
        pages = 0
        ram_mib = 0
    wanted = {
        'net.core.netdev_budget': ('max', [600]),
        'net.core.netdev_budget_usecs': ('max', [8000]),
        'net.core.default_qdisc': ('set', ['fq']),
        'net.core.somaxconn': ('max', [16384]),
        'net.ipv4.tcp_max_syn_backlog': ('max', [16384]),
        'net.core.netdev_max_backlog': ('max', [16384]),
        'net.ipv4.tcp_orphan_retries': ('low', [3]),
        'net.ipv4.tcp_fin_timeout': ('min', [15]),
        'net.ipv4.tcp_tw_reuse': ('reuse', [2]),
        'net.ipv4.tcp_slow_start_after_idle': ('zero', [0]),
        'net.ipv4.tcp_notsent_lowat': ('low', [32768]),
        'net.ipv4.tcp_mtu_probing': ('reuse', [1]),
        'net.ipv4.tcp_syncookies': ('reuse', [1]),
        'net.ipv4.ip_local_port_range': ('range', [10240, 65535]),
    }
    if pages:
        wanted['net.ipv4.tcp_max_orphans'] = ('max', [max(16384, min(ram_mib * 32, 262144))])
        wanted['net.ipv4.tcp_max_tw_buckets'] = ('max', [max(65536, min(ram_mib * 64, 262144))])
        wanted['net.ipv4.tcp_mem'] = ('max', [pages // 16, pages // 8, pages // 4])
        buffer_max = 4 << 20 if ram_mib >= 1024 else 2 << 20
        wanted['net.core.rmem_max'] = ('max', [buffer_max])
        wanted['net.core.wmem_max'] = ('max', [buffer_max])
    for key, (mode, values) in wanted.items():
        target = proc / 'sys' / key.replace('.', '/')
        current = read(target)
        if current is None or len(current) != len(values): continue
        record = state['sysctl'].get(key)
        base = record['old'] if (record and current == record['new'] and len(record['old']) == len(values)) else current
        if mode == 'max': desired = [max(c, v) for c, v in zip(base, values)]
        elif mode == 'set': desired = values
        elif mode == 'min': desired = [min(base[0], values[0])]
        elif mode == 'low': desired = [v if c == 0 or c > v else c for c, v in zip(base, values)]
        elif mode == 'zero': desired = [0]
        elif mode == 'range': desired = [min(base[0], values[0]), max(base[1], values[1])]
        else: desired = values if base[0] == 0 else base
        if record and current == record['new'] and desired != record['new']:
            write(target, desired)
            if desired == record['old'] and key != 'net.core.default_qdisc':
                del state['sysctl'][key]
            else:
                state['sysctl'][key]['new'] = desired
            save()
            continue
        setting('sysctl', key, target, desired)
    for key, record in list(state['sysctl'].items()):
        if key in wanted: continue
        target = proc / 'sys' / key.replace('.', '/')
        if read(target) == record['new']:
            write(target, record['old'])
        del state['sysctl'][key]
        save()
    devices = set(forced_ifaces.split(',')) if forced_ifaces else set()
    if not forced_ifaces:
        for family in ('-4', '-6'):
            try:
                rows = json.loads(subprocess.check_output(['ip', family, '-j', 'route', 'show', 'default'], text=True, stderr=subprocess.DEVNULL))
            except (OSError, ValueError, subprocess.SubprocessError):
                continue
            devices.update(row['dev'] for row in rows if row.get('dev'))
    for dev in sorted(devices):
        for knob, value in (('napi_defer_hard_irqs', 2), ('gro_flush_timeout', 1000000)):
            key = f'{dev}/{knob}'
            target = interface_path(key)
            current = read(target)
            if current == [0] or key in state['interfaces']:
                setting('interfaces', key, target, [value])
        apply_fq(dev)
    data = '# Managed by MTProxyL mtdd network optimization\n'
    data += ''.join(f"{key} = {' '.join(map(str, record['new']))}\n" for key, record in sorted(state['sysctl'].items()))
    state['conf_previous_sha256'] = state.get('conf_sha256')
    state['conf_sha256'] = hashlib.sha256(data.encode()).hexdigest()
    save()
    atomic(config, data, 0o644)
    state.pop('conf_previous_sha256', None)
    save()

def show_status():
    if not any(state[k] for k in ('sysctl', 'interfaces', 'qdiscs', 'skipped')):
        print('  Нет сохранённых изменений параметров.')
        return
    width = max(40, shutil.get_terminal_size((80, 24)).columns)
    print('\n  Изменения профиля: было → применено')
    def row(key, record, unit=''):
        old = ' '.join(map(str, record['old']))
        new = ' '.join(map(str, record['new']))
        values = f'{old} → {new}{unit}'
        line = f'    {key}: {values}'
        if len(line) <= width:
            print(line)
        else:
            print(f'    {key}:')
            print(f'      Было: {old}{unit}')
            print(f'      Применено: {new}{unit}')
    if state['sysctl']:
        print('  Ядро:')
        for key, record in sorted(state['sysctl'].items()):
            row(key, record)
    for key, record in sorted(state['qdiscs'].items()):
        print(f"    tc {key}: {record['old']['kind']} → fq")
    if state['skipped'].get('sch_fq'):
        print('  ! Пропущено: fq (модуль ядра sch_fq недоступен; на Ubuntu: apt install linux-modules-extra-$(uname -r))')
    cc_path = proc / 'sys/net/ipv4/tcp_congestion_control'
    cc_val = cc_path.read_text().strip() if cc_path.exists() else ''
    if cc_val == 'bbr' and shutil.which('tc'):
        devs = set(forced_ifaces.split(',')) if forced_ifaces else set()
        if not devs and shutil.which('ip'):
            for fam in ('-4', '-6'):
                try:
                    for r in json.loads(subprocess.check_output(['ip', fam, '-j', 'route', 'show', 'default'], text=True)):
                        if r.get('dev'): devs.add(r['dev'])
                except Exception:
                    pass
        for dev in sorted(devs):
            try:
                live = qdiscs(dev)
            except Exception:
                continue
            bad = [f"{p}={row.get('kind','?')}" for p, row in sorted(live.items()) if row.get('kind') != 'fq']
            if bad:
                print(f"  ! Внимание ({dev}): при BBR активен не fq ({', '.join(bad[:4])}); перепримените профиль")
    previous = None
    for key, record in sorted(state['interfaces'].items()):
        dev, knob = key.split('/', 1)
        if dev != previous:
            print(f'  Интерфейс {dev}:')
            previous = dev
        row(knob, record, ' нс' if knob == 'gro_flush_timeout' else '')

try:
    if action == 'start':
        try: start()
        except Exception:
            stop()
            raise
    elif action == 'stop':
        if not stop(): sys.exit(1)
    elif action == 'status':
        show_status()
    else: raise ValueError('Команда: start, stop или status')
except (OSError, ValueError, subprocess.SubprocessError) as error:
    detail = f' ({error.stderr})' if isinstance(error, subprocess.CalledProcessError) and getattr(error, 'stderr', '') else ''
    print(f'Сетевая оптимизация mtdd: {error}{detail}', file=sys.stderr)
    sys.exit(1)
PY
}

mtdd_net_enable() {
    engine_is_mtdd || { log_error 'Сетевая оптимизация доступна только для mtdd'; return 1; }
    check_root || return 1
    command -v python3 >/dev/null && command -v ip >/dev/null && command -v tc >/dev/null && command -v systemctl >/dev/null || {
        log_error 'Нужны python3, iproute2 и systemd'; return 1; }
    mkdir -p "${MTDD_NET_UNIT%/*}" || return 1
    cat > "$MTDD_NET_UNIT" <<EOF
[Unit]
Description=MTProxyL mtdd network optimization
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=${INSTALL_DIR}/mtproxyl.sh engine net-opt apply
ExecStop=${INSTALL_DIR}/mtproxyl.sh engine net-opt restore

[Install]
WantedBy=multi-user.target
EOF
    chmod 644 "$MTDD_NET_UNIT"
    systemctl daemon-reload || return 1
    if ! systemctl enable mtproxyl-mtdd-net.service || ! systemctl restart mtproxyl-mtdd-net.service; then
        mtdd_net_disable || true
        log_error 'Оптимизация mtdd не применена; проверьте journalctl -u mtproxyl-mtdd-net.service'
        return 1
    fi
    if grep -q '"sch_fq"' "${MTDD_NET_STATE}/state.json" 2>/dev/null; then
        log_warn 'Модуль ядра sch_fq недоступен — очередь fq пропущена (на Ubuntu: apt install linux-modules-extra-$(uname -r)); остальные параметры применены'
    fi
    log_success 'Сетевая оптимизация mtdd включена'
}

mtdd_net_disable() {
    check_root || return 1
    if [ -f "$MTDD_NET_UNIT" ]; then
        systemctl disable --now mtproxyl-mtdd-net.service >/dev/null 2>&1 || true
    fi
    _mtdd_net_worker stop || { log_error 'Не все значения восстановлены; журнал оставлен для повторного отключения'; return 1; }
    rm -f "$MTDD_NET_UNIT"
    rm -rf "$MTDD_NET_STATE"
    systemctl daemon-reload >/dev/null 2>&1 || true
    return 0
}

mtdd_net_status() {
    echo -e "  ${BOLD}Сетевая оптимизация mtdd:${NC} $(mtdd_net_is_enabled && echo включена || echo выключена)"
    if [ -f "${MTDD_NET_STATE}/state.json" ]; then _mtdd_net_worker status || return 1; fi
    return 0
}

handle_mtdd_net_command() {
    case "${1:-status}" in
        on) mtdd_net_enable ;;
        off) mtdd_net_disable ;;
        status) mtdd_net_status ;;
        apply) engine_is_mtdd && _mtdd_net_worker start ;;
        restore) _mtdd_net_worker stop ;;
        *) log_error 'Использование: mtproxyl engine net-opt on|off|status'; return 1 ;;
    esac
}

mtdd_net_install_wizard() {
    if ! engine_is_mtdd; then
        if [ -f "$MTDD_NET_UNIT" ] || [ -d "$MTDD_NET_STATE" ]; then mtdd_net_disable; return; fi
        return 0
    fi
    local _answer="${1:-}"
    case "$_answer" in
        yes) mtdd_net_enable; return ;;
        no) mtdd_net_disable; return ;;
    esac
    mtdd_net_is_enabled && return 0
    if [ "${MTPROXYL_ASSUME_YES:-}" = 1 ] || [ "${MTPROXYL_NONINTERACTIVE:-false}" = true ]; then
        return 0
    fi
    [ "${_MTDD_NET_ASKED:-false}" != true ] || return 0
    _MTDD_NET_ASKED=true
    echo -e "  ${BOLD}Сетевая оптимизация mtdd${NC}"
    echo -e "  ${DIM}Очереди TCP, fq, лимиты ядра и NAPI.${NC}"
    echo -e "  ${DIM}Исходные значения сохраняются для отключения. Меню: Движок → Сетевая оптимизация.${NC}"
    echo -en "  ${BOLD}Применить сетевую оптимизацию mtdd? [y/N]:${NC} "
    _fix_read _answer n
    [[ "$_answer" =~ ^[yYдД] ]] || return 0
    mtdd_net_enable
}

tui_mtdd_net_menu() {
    engine_is_mtdd || return 1
    while true; do
        clear_screen; draw_header 'СЕТЕВАЯ ОПТИМИЗАЦИЯ MTDD'
        mtdd_net_status
        tui_section "Управление"
        echo -e "  ${GREEN}[1]${NC}  Применить"
        echo -e "  ${YELLOW}[2]${NC}  Отключить и восстановить свои изменения"
        echo ""
        echo -e "  ${DIM}[0]${NC}  Назад"
        echo ""
        local _c; _c=$(read_choice выбор 0)
        case "$_c" in
            1) mtdd_net_enable; press_any_key ;;
            2) mtdd_net_disable; press_any_key ;;
            0|'') return 0 ;;
        esac
    done
}

# Оригинальный установщик меняет сеть без вопроса; профиль применяет MTProxyL.
_mtdd_installer_skip_network() {
    python3 -I - "$1" <<'PY'
import re, sys
from pathlib import Path
path = Path(sys.argv[1])
text = path.read_text()
if not re.search(r'(?m)^tune_(kernel|network)\s*\(\)', text):
    if re.search(r'sysctl|napi_defer_hard_irqs|gro_flush_timeout', text):
        sys.exit('Неизвестный формат сетевого тюнинга установщика mtdd, установка отменена')
    sys.exit(0)
pattern = r'(?m)^([ \t]*)tune_kernel[ \t]*\n\1tune_network[ \t]*$'
text, count = re.subn(pattern, r'\1: # Network tuning is managed by MTProxyL', text)
if count != 1:
    sys.exit('Формат установщика mtdd изменился: автоматический сетевой тюнинг не отключён, установка отменена')
path.write_text(text)
PY
}
