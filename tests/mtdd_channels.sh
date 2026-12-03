#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PYTEST'
import contextlib, io, json, pathlib, sys, urllib.request
source=pathlib.Path('lib/mtdd.sh').read_text()
code=source.split('_mtdd_channels_fetch() {',1)[1].split("<<'PY'\n",1)[1].split('\nPY\n}',1)[0]
asset='mtdd-linux-x86_64'
original=urllib.request.urlopen
for repo,version,available in [('ugDeDe/mtdd','v1.0.1',True),('ugDeDe/mtdd','v1.0.1',False),('ugDeDe/mtdd','v1.0.2',True),('example/mtdd','v1.0.1',True)]:
 calls=[]
 def fetch(req,timeout):
  url=req.full_url;calls.append(url)
  patched='Liafanx/MTProxyL' in url
  if patched and not available:raise OSError('missing build')
  return io.BytesIO(json.dumps({'tag_name':'mtdd-1.0.1-mtproxyl.1' if patched else version,'body':'build: dev-test','assets':[{'name':asset,'browser_download_url':url+'/bin','size':1},{'name':'SHA256SUMS','browser_download_url':url+'/sum'}]}).encode())
 urllib.request.urlopen=fetch;sys.argv=['test',repo,asset]
 try:
  out=io.StringIO()
  with contextlib.redirect_stdout(out):exec(code,{})
 finally:urllib.request.urlopen=original
 main=[s for s in out.getvalue().splitlines() if s.startswith('main|')]
 needs_patch=repo=='ugDeDe/mtdd' and version=='v1.0.1'
 if needs_patch and not available:assert not main
 else:
  assert len(main)==1
  assert ('Liafanx/MTProxyL' in main[0])==needs_patch
  assert main[0].endswith('|1.0.1-mtproxyl.1' if needs_patch else '|'+version[1:])
 assert len([s for s in out.getvalue().splitlines() if s.startswith('dev|')])==1
def release(tag,checksum=True):
 return {'tag_name':tag,'assets':[{'name':asset,'browser_download_url':'https://example.org/'+tag+'/bin','size':1}]+([{'name':'SHA256SUMS','browser_download_url':'https://example.org/'+tag+'/sum'}] if checksum else [])}
for want,tag,checksum,expected in [('1.0.1','v1.0.1',True,'1.0.1'),('v1.0.0','v1.0.0',True,'1.0.0'),('1.0.1-mtproxyl.1','mtdd-1.0.1-mtproxyl.1',True,'1.0.1-mtproxyl.1'),('1.0.1','v1.0.2',True,None),('1.0.1','v1.0.1',False,None),('../bad','v1.0.1',True,None)]:
 calls=[]
 def fetch(req,timeout):
  calls.append(req.full_url)
  return io.BytesIO(json.dumps(release(tag,checksum)).encode())
 urllib.request.urlopen=fetch;sys.argv=['test','ugDeDe/mtdd',asset,want]
 try:
  out=io.StringIO()
  with contextlib.redirect_stdout(out):exec(code,{})
 finally:urllib.request.urlopen=original
 rows=out.getvalue().splitlines()
 if expected:assert len(rows)==1 and rows[0].startswith(expected+'|') and rows[0].endswith('|'+expected),rows
 else:assert not rows,rows
 if want=='../bad':assert not calls
# Номерной релиз берётся напрямую и никогда не подменяется исправленной сборкой.
# Каталог включает номерные релизы, пропускает черновики и сборки без суммы.
def fetch_catalog(req,timeout):
 url=req.full_url
 if '?per_page=' in url:
  assert '/releases?' in url,url
  records=[release('v1.0.2'),release('v1.0.1'),dict(release('v1.0.0'),draft=True),release('v0.9.9',False)]
 elif url.endswith('channel-dev'):records=dict(release('channel-dev'),body='build: dev-test')
 else:records=release('v1.0.2')
 return io.BytesIO(json.dumps(records).encode())
urllib.request.urlopen=fetch_catalog;sys.argv=['test','ugDeDe/mtdd',asset]
try:
 out=io.StringIO()
 with contextlib.redirect_stdout(out):exec(code,{})
finally:urllib.request.urlopen=original
assert [line.split('|')[0] for line in out.getvalue().splitlines()]==['main','dev','1.0.2','1.0.1'],out.getvalue()
print('OK mtdd channels and pinned releases: exact version, tag, checksums and input validation')
PYTEST

t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
INSTALL_DIR="$t"
source lib/colors.sh || true
source lib/utils.sh || true
source lib/mtdd.sh || true
_mtdd_valid_version 1.0.1
_mtdd_valid_version v1.0.1-mtproxyl.1
! _mtdd_valid_version ../bad
log_error() { echo "$*" >&2; }
log_info() { :; }
check_root() { :; }
mtdd_engine_unsupported_reason() { :; }
mtdd_mgr_active() { return 0; }
mtdd_bin() { echo "$t/mtdd"; }
printf '#!/bin/sh\necho "mtdd 1.0.1-mtproxyl.1"\n' > "$t/mtdd"
chmod 755 "$t/mtdd"
mtdd_build_label() { echo 'main 1.0.1-mtproxyl.1 от 03.12.2026'; }
mtdd_channels() { printf '%s\n' 'main|2026-12-03|1|https://example.org/bin|https://example.org/sum|1.0.1-mtproxyl.1' '1.0.1|2026-12-01|1|https://example.org/bin|https://example.org/sum|1.0.1'; }
MTDD_UNIT=mtproxyl-mtdd; MTDD_PREV_BIN="$t/missing"
mtdd_engine_versions_json | jq -e '.current_version == "1.0.1-mtproxyl.1" and .releases[1].tag == "1.0.1" and .releases[0].version == "1.0.1-mtproxyl.1"' >/dev/null
mtdd_engine_unsupported_reason() { echo unavailable; }
mtdd_engine_versions_json | jq -e '.supported == false and .current_version == ""' >/dev/null
echo 'OK mtdd versions JSON'
