"""Сверка с переданным файлом docs/Config_params/CONFIG_PARAMS.ru.md из telemt."""
import argparse
from pathlib import Path
import re
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('reference', type=Path)
args = parser.parse_args()
repo = Path(__file__).resolve().parents[1]
output = subprocess.check_output(
    ['bash', '-c', 'source lib/expert_catalog.sh; printf "%s\\n" "${_EXPERT_CATALOG[@]}"'],
    cwd=repo, text=True)
catalog = set()
for line in output.splitlines():
    section, key, kind, default, hot, validator, hint, description = line.split('|')
    field = section + '.' + key
    assert field not in catalog and kind and validator and hot in ('✔','✘'), field
    catalog.add(field)

# В этих строках перечислены таблицы, старые имена и поля специальных редакторов.
other = {
    'root': 'include show_link logging beobachten beobachten_minutes beobachten_flush_secs beobachten_file',
    'server': 'api admin_api listeners conntrack_control',
    'web': 'enabled carrier debug limits timeouts vhosts',
    'web.debug': 'enabled sideband',
    'web.vhosts': 'host hosts base_path public_addr decoy profiles',
    'web.vhosts.decoy': 'http_upstream static_directory',
    'web.vhosts.profiles': 'user secret_mode',
    'censorship': 'tls_fetch',
    'access': 'users user_enabled user_ad_tags user_max_tcp_conns user_expirations user_data_quota user_max_unique_ips user_rate_limits',
    'upstreams': 'type weight enabled scopes interface force_bind url address user_id username password',
}
managed = {s + '.' + k for s, keys in other.items() for k in keys.split()}
documented = set()
section = 'root'
for line in args.reference.read_text(encoding='utf-8').splitlines():
    if line.startswith('# ['):
        section = line.strip('# []')
    match = re.match(r'^\|\s*\[?`([\w.-]+)`', line)
    if match:
        documented.add(section + '.' + match[1])
assert documented and not catalog.intersection(managed)
unknown = documented - catalog - managed
extra = (catalog | managed) - documented
if unknown or extra:
    raise SystemExit(f'Без обработки: {sorted(unknown)}\nНет в справочнике: {sorted(extra)}')
print(f'OK telemt: {len(documented)} строк, {len(catalog)} в каталоге, {len(managed)} учтено отдельно')
