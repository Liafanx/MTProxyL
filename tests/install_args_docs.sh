#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash tests/parameter_catalog.sh
python3 -I tests/builder_catalog.py --check
python3 -I - <<'PYTHON'
import re
from pathlib import Path

source = Path('lib/install_args.sh').read_text()
parser = source.split('_install_args_parse() {', 1)[1].split('\n}', 1)[0]
labels = re.findall(r'(?m)^\s*((?:--?[a-z][a-z0-9-]*\|?)+)\)', parser)
flags = {name for label in labels for name in label.split('|')}
assert '--mode' in flags and '--mtdd-channel' in flags and '-h' in flags
docs = Path('README.md').read_text().split('### Что можно задать', 1)[1].split('\n## ', 1)[0]
help_text = source.split('install_args_help() {', 1)[1].split('\nEOF', 1)[0]
for title, names in [
    ('README', re.findall(r'`(--?[a-z][a-z0-9-]*)`', docs)),
    ('install --help', re.findall(r'(?<![\w-])--?[a-z][a-z0-9-]*', help_text)),
]:
    missing = flags.difference(names)
    if missing:
        raise SystemExit(f'{title} — пропущены {", ".join(sorted(missing))}')
print(f'OK install_args_docs — {len(flags)} имён аргументов')
PYTHON
