"""Обновление автономного каталога панели из парсера и справки установщика."""
import json
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
source = (root / 'lib/install_args.sh').read_text()
help_text = source.split('install_args_help() {', 1)[1].split('  Другие имена аргументов', 1)[0]
parser = source.split('_install_args_parse() {', 1)[1].split('\n}', 1)[0]
labels = re.findall(r'^            ((?:--?[a-z][a-z0-9-]*\|?)+)\)(.*)', parser, re.M)
aliases = {}
repeat = set()
for label, action in labels:
    names = label.split('|')
    if '--help' in names:
        continue
    aliases[names[0]] = names[1:]
    if '+=(' in action:
        repeat.add(names[0])
options = {}
section = 'Режим установки'
current = None
for line in help_text.splitlines():
    if re.match(r'^  \S', line):
        section = line.strip().split(' (')[0]
        if section == 'Установка аргументами':
            section = 'Режим установки'
        elif section == 'Обход блокировок':
            section = 'Zapret2 и лимитер'
        current = None
    elif line.startswith('    --'):
        name, rest = line.strip().split(' ', 1)
        name = name.rstrip(',')
        if name == '--help':
            continue
        if name == '--force':
            hint, desc = '', 'Разрешить установку поверх существующей конфигурации'
        elif name == '--user':
            hint, desc = rest.strip("'"), ''
        else:
            hint, _, desc = rest.replace('32 hex', '32_hex').partition(' ')
            hint = hint.replace('32_hex', '32 hex')
            desc = desc.strip().replace('32_hex', '32 hex')
        if name in options:
            current = options[name]
            current['hint'] += '|' + hint
            current['description'] += '. ' + desc
            continue
        group = section
        if name.startswith('--mtdd-media') or name in ('--mtdd-tune', '--mtdd-net-opt', '--mtdd-channel'):
            group = 'mtdd и медиа'
        elif name.startswith('--block'):
            group = 'Блокировка IP адресов'
        elif name.startswith('--tgbot'):
            group = 'Telegram-бот'
        current = dict(name=name, group=group, hint=hint, description=desc,
                       aliases=aliases[name], repeat=name in repeat)
        options[name] = current
    elif current and line.strip():
        current['description'] = (current['description'] + ' ' + line.strip()).strip()
if set(options) != set(aliases):
    raise SystemExit(f'Расхождение параметров: {set(options) ^ set(aliases)}')
options['--sni-policy']['hint'] = 'reject_handshake|mask|drop|accept'
options['--web-decoy-resolve']['hint'] = 'never|startup'
options['--web-carriers']['hint'] = 'https,websocket'
options['--mtdd-tune']['description'] += '. Доступность ключа зависит от режима и версии mtdd.'
expert = (root / 'lib/mtdd_expert.sh').read_text().split('_MTDD_CATALOG=(', 1)[1].split('\n)', 1)[0]
tune = re.findall(r'^"[^|]+\|([^|]+)\|', expert, re.M)
out = root / 'mtproxyl-panel/frontend/src/lib/installCatalog.json'
text = json.dumps(dict(options=list(options.values()), tune=tune), indent=2, ensure_ascii=False) + '\n'
if '--check' in sys.argv:
    if out.read_text() != text:
        raise SystemExit('Обновите каталог установки командой python3 tests/builder_catalog.py')
else:
    out.write_text(text)
print(f'OK builder catalog: {len(options)} параметров, {sum(map(len, aliases.values()))} синонимов, {len(tune)} ключей mtdd')
