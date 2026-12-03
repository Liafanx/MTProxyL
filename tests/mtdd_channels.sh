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
print('OK mtdd channels: fixed, newer official, missing build, custom repository')
PYTEST
