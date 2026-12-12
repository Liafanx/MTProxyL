#!/usr/bin/env python3
# Изолированный WEB, ссылки и TLS настоящего mtdd на временных loopback-портах.
import ssl, sys, base64, hashlib, hmac, http.server, json, os, pathlib, secrets, socket, subprocess, tempfile, threading, time, urllib.request
binary=os.environ.get('MTPROXYL_TEST_MTDD_BIN')
if not binary:
 print('SKIP mtdd_web_live: задайте MTPROXYL_TEST_MTDD_BIN');sys.exit(0)
root=pathlib.Path(tempfile.mkdtemp(prefix='mtdd-web-live-'))
def port():
 with socket.socket() as s:
  s.bind(('127.0.0.1',0));return s.getsockname()[1]
api,proxy,web,decoy=[port() for _ in range(4)]
token=secrets.token_hex(32);secret=secrets.token_hex(16)
class Decoy(http.server.BaseHTTPRequestHandler):
 def do_GET(self):
  body=b'mtproxyl test decoy';self.send_response(200);self.send_header('Content-Length',str(len(body)));self.end_headers();self.wfile.write(body)
 def log_message(self,*a):pass
site=http.server.ThreadingHTTPServer(('127.0.0.1',decoy),Decoy)
threading.Thread(target=site.serve_forever,daemon=True).start()
config={'proxy_host':'127.0.0.1','proxy_port':proxy,'public_host':'example.org','control_host':'127.0.0.1','control_port':api,'api_token_env':'MTDD_TEST_TOKEN','tls_domain':'example.org','users_path':str(root/'users.json'),'workers':1,'masking':False,'modes':['ee','web'],'web':{'enabled':True,'listen':'127.0.0.1:'+str(web),'hosts':['web.example.org'],'decoy':'127.0.0.1:'+str(decoy),'base_path':'app/sync'}}
if 'web-only' in sys.argv:config['modes']=['web']
base_path='' if 'root' in sys.argv else 'app/sync'
if not base_path:del config['web']['base_path']
bridge_path='/'+base_path+'/' if base_path else '/'
config['metrics_port']=0;config['global_buffer_bytes']=67108864
if 'direct' in sys.argv:
 config['direct_fallback_enabled']=True;config['direct_fallback_dcs']=list(range(1,6))+list(range(-5,0))
if 'native' in sys.argv:
 config['masking']=True
 subprocess.run(['openssl','req','-x509','-newkey','ec','-pkeyopt','ec_paramgen_curve:prime256v1','-nodes','-keyout',str(root/'key.pem'),'-out',str(root/'cert.pem'),'-subj','/CN=web.example.org','-days','1'],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
 config['web']['tls_cert_path']=str(root/'cert.pem');config['web']['tls_key_path']=str(root/'key.pem')
if 'compat' in sys.argv:
 assert 'native' in sys.argv
 udp=[port(),port()]
 config['web'].update(http2=True,carriers=['websocket','webrtc','https'],rtc_public_ip='192.0.2.1',
                      rtc_listen=['127.0.0.1:'+str(p) for p in udp])
 subprocess.run(['openssl','req','-x509','-newkey','ec','-pkeyopt','ec_paramgen_curve:prime256v1','-nodes','-keyout',str(root/'own.key'),'-out',str(root/'own.pem'),'-subj','/CN=example.org','-addext','subjectAltName=DNS:example.org'],check=True,capture_output=True)
 config['own_tls']=dict(cert_path=str(root/'own.pem'),key_path=str(root/'own.key'),site='127.0.0.1:'+str(decoy))
if 'proxy-protocol' in sys.argv:
 config['proxy_protocol']=True;config['proxy_protocol_allow']=['127.0.0.1/32']
path=root/'config.json';path.write_text(json.dumps(config))
log=open(root/'engine.log','w')
p=subprocess.Popen([binary,'--config',str(path)],env=dict(os.environ,MTDD_TEST_TOKEN=token),stdout=log,stderr=log)
def call(method,path,body=None):
 req=urllib.request.Request('http://127.0.0.1:'+str(api)+path,data=None if body is None else json.dumps(body).encode(),headers={'Authorization':'Bearer '+token,'Content-Type':'application/json'},method=method)
 with urllib.request.urlopen(req,timeout=5) as r:
  d=json.load(r);return d.get('data',d)
try:
 for _ in range(100):
  if p.poll() is not None:raise RuntimeError('mtdd stopped; log '+str(root/'engine.log'))
  try:call('GET','/v1/users');break
  except OSError:time.sleep(.2)
 else:raise RuntimeError('API not ready')
 if 'direct' in sys.argv:
  repo=pathlib.Path(__file__).resolve().parents[1]
  helper=subprocess.check_output(['bash','-c','INSTALL_DIR="$1"; source "$2/lib/mtdd.sh"; _mtdd_py_src','test',str(root),str(repo)],text=True)
  env=dict(os.environ,MTDD_CONFIG=str(path),MTDD_ENV_FILE=str(root/'credentials.env'))
  (root/'credentials.env').write_text('MTDD_TEST_TOKEN='+token+'\n')
  snapshot=json.loads(subprocess.check_output([sys.executable,'-I','-c',helper,'snapshot'],env=env))
  dcs=json.loads(subprocess.check_output([sys.executable,'-I','-c',helper,'dcs-telemt'],env=env))['data']
  assert not snapshot['dcs']['middle_proxy_enabled'] and snapshot['dcs']==dcs
  assert not any(abs(dc['dc']) in range(1,6) for dc in dcs['dcs'])
 call('POST','/v1/users',{'name':'alice','secret':secret,'modes':['web']})
 result=call('GET','/v1/users/alice/links')['links']
 assert 'native' not in result and result['web'][0]['native'].startswith('tg://webproxy?')
 link=result['web'][0]['native']
 if base_path:assert 'server=web.example.org%2Fapp%2Fsync' in link
 else:assert 'server=web.example.org&secret=dd'+secret in link
 ctx=(b'tdesktop-web-proxy-bridge-v2\nweb.example.org\n'+base_path.encode()) if base_path else b'tdesktop-web-proxy-bridge-v1\nweb.example.org'
 cap=base64.urlsafe_b64encode(hmac.new(bytes.fromhex('dd'+secret),ctx,hashlib.sha256).digest()).decode().rstrip('=')
 req=urllib.request.Request(f'http://127.0.0.1:{web}{bridge_path}?bridge={cap}',headers={'Host':'web.example.org'})
 with urllib.request.urlopen(req,timeout=5) as r:
  bridge=r.read();assert r.status==200 and len(bridge)>500
 req=urllib.request.Request(f'http://127.0.0.1:{web}/',headers={'Host':'web.example.org'})
 with urllib.request.urlopen(req,timeout=5) as r:assert r.read()==b'mtproxyl test decoy'
 if 'native' in sys.argv:
  ctx_tls=ssl._create_unverified_context();ctx_tls.minimum_version=ssl.TLSVersion.TLSv1_3
  with socket.create_connection(('127.0.0.1',proxy),timeout=5) as raw:
   if 'proxy-protocol' in sys.argv:raw.sendall(b'PROXY TCP4 192.0.2.1 198.51.100.1 45000 443\r\n')
   with ctx_tls.wrap_socket(raw,server_hostname='web.example.org') as conn:
    conn.sendall(f'GET {bridge_path}?bridge={cap} HTTP/1.1\r\nHost: web.example.org\r\nConnection: close\r\n\r\n'.encode())
    answer=b''
    while True:
     part=conn.recv(65536)
     if not part:break
     answer+=part
    assert answer.startswith(b'HTTP/1.1 200') and len(answer)>500
 if 'compat' in sys.argv:
  for udp_port in udp:
   with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as sock:
    try:sock.bind(("127.0.0.1",udp_port))
    except OSError as err:assert err.errno==98
    else:raise AssertionError('UDP listener missing')
  ctx_tls.set_alpn_protocols(['h2','http/1.1'])
  with socket.create_connection(('127.0.0.1',proxy),timeout=5) as raw:
   with ctx_tls.wrap_socket(raw,server_hostname='web.example.org') as conn:
    assert conn.selected_alpn_protocol()=='h2'
  if ssl.OPENSSL_VERSION_INFO >= (3,5):
   result=subprocess.run(['openssl','s_client','-connect',f'127.0.0.1:{proxy}','-servername','example.org','-groups','X25519MLKEM768','-brief'],input=b'',capture_output=True,timeout=8)
   assert result.returncode==0 and b'X25519MLKEM768' in result.stderr,result.stderr
  ctx_tls=ssl.create_default_context(cafile=str(root/'own.pem'))
  ctx_tls.set_alpn_protocols(['http/1.1'])
  with socket.create_connection(('127.0.0.1',proxy),timeout=5) as raw:
   with ctx_tls.wrap_socket(raw,server_hostname='example.org') as conn:
    conn.sendall(b'GET / HTTP/1.1\r\nHost: example.org\r\nConnection: close\r\n\r\n')
    assert b'mtproxyl test decoy' in conn.makefile('rb').read()
  print('OK own_tls, HTTP/2 ALPN, two UDP listeners')
 if 'close-regression' in sys.argv:
  import re,struct
  bootstrap=re.search(rb'bootstrap:"([A-Za-z0-9_-]{43})"',bridge).group(1).decode()
  def frame(kind,stream=0,payload=b''):
   return struct.pack('!II',(kind<<24)|stream,len(payload))+payload
  def carrier(endpoint,auth,body,seq=None):
   headers={'Host':'web.example.org','Authorization':'Bearer '+auth,'Content-Type':'application/octet-stream'}
   if seq:headers['X-Up-Seq']=str(seq)
   req=urllib.request.Request(f'http://127.0.0.1:{web}/api/v1/'+endpoint,data=body,headers=headers,method='POST')
   return urllib.request.urlopen(req,timeout=5)
  with carrier('session',bootstrap,frame(0x10,payload=b'\x01')) as res:
   session=res.headers['X-Session-Token'];res.read()
  body=frame(1,1)+frame(2,1,b'\x00'*64)+frame(3,1)
  try:
   with carrier('up',session,body,1) as res:res.read()
  except Exception as e:print('Carrier response:',type(e).__name__)
  time.sleep(.5)
  code=p.poll()
  print('WEB-only OPEN + invalid DATA + CLOSE: engine returncode',code,flush=True)
  assert code is None, 'mtdd crashed while closing WEB stream: '+str(code)
  call('GET','/v1/status')
 print('OK real mtdd WEB bridge, decoy, WEB-only links and user modes'+(' and native TLS' if 'native' in sys.argv else ''))

finally:
 p.terminate()
 try:p.wait(timeout=10)
 except subprocess.TimeoutExpired:p.kill();p.wait()
 site.shutdown();log.close()
 import shutil;shutil.rmtree(root)
