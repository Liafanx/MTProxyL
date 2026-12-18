#!/usr/bin/env python3
# Реальные сокеты и HTTP-01/HTTPS на втором IP в отдельном сетевом пространстве.
import contextlib, http.server, json, os, pathlib, signal, socket, ssl, subprocess, sys, threading, time
root = pathlib.Path(sys.argv[1])
repo = pathlib.Path(__file__).resolve().parents[1]

def check_free(address, port, expected):
    p = subprocess.run(['bash','-c','source "$1/lib/utils.sh"; is_port_available "$2" "$3"',
                        'test',str(repo),str(port),address], capture_output=True)
    assert (p.returncode == 0) == expected, (address, port, p.stderr)

if '--netns' not in sys.argv:
    for address in ('127.0.0.1','0.0.0.0'):
        with socket.socket() as s:
            s.bind((address,0)); s.listen(); port = s.getsockname()[1]
            check_free('127.0.0.1', port, False)
            check_free('127.0.0.2', port, address != '0.0.0.0')
            check_free('', port, False)
    try:
        with socket.socket(socket.AF_INET6) as s:
            s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
            s.bind(('::',0)); s.listen()
            check_free('127.0.0.2',s.getsockname()[1],False)
    except OSError:
        pass
    if subprocess.run(['unshare','-n','true'],capture_output=True).returncode:
        print('SKIP listen_ip live: нет network namespace'); sys.exit(0)
    subprocess.run(['unshare','-n',sys.executable,__file__,str(root),'--netns'],check=True)
    sys.exit(0)

subprocess.run(['ip','link','set','lo','up'],check=True)
for address in ('203.0.113.11','203.0.113.12'):
    subprocess.run(['ip','addr','add',address+'/32','dev','lo'],check=True)
class Site(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body=b'neighbor' if self.server.server_port in (80,443) else b'test decoy'
        self.send_response(200);self.send_header('Content-Length',str(len(body)));self.end_headers();self.wfile.write(body)
    def log_message(self,*args):pass
servers=[]
for addr,port in [('203.0.113.11',80),('203.0.113.11',443),('127.0.0.1',15081)]:
    server=http.server.ThreadingHTTPServer((addr,port),Site)
    threading.Thread(target=server.serve_forever,daemon=True).start();servers.append(server)
check_free('203.0.113.12',443,True);check_free('203.0.113.11',443,False)
# Тот же webroot backend, который использует managed HAProxy.
static=http.server.ThreadingHTTPServer(('127.0.0.1',15481),
    lambda *args,**kwargs: http.server.SimpleHTTPRequestHandler(*args,directory=str(root/'site'),**kwargs))
threading.Thread(target=static.serve_forever,daemon=True).start();servers.append(static)


def request(address, port, tls=False, path='/'):
    with socket.create_connection((address,port),timeout=4) as raw:
        conn=ssl._create_unverified_context().wrap_socket(raw,server_hostname='web.example.org') if tls else raw
        with conn:
            conn.sendall(f'GET {path} HTTP/1.1\r\nHost: web.example.org\r\nConnection: close\r\n\r\n'.encode())
            result=b''
            while True:
                data=conn.recv(65536)
                if not data:break
                result+=data
            return result

def wait_port(p,address,port,log):
    for _ in range(60):
        if p.poll() is not None:raise AssertionError(log.read_text())
        try:
            with socket.create_connection((address,port),timeout=.2):return
        except OSError:time.sleep(.1)
    raise AssertionError('Нет listener '+address+':'+str(port)+'\n'+log.read_text())

@contextlib.contextmanager
def process(args, log, **kwargs):
    with log.open('w') as out:
        p=subprocess.Popen(args,stdout=out,stderr=out,start_new_session=True,**kwargs)
        try:yield p
        finally:
            if p.poll() is None:
                os.killpg(p.pid,signal.SIGTERM)
                try:p.wait(timeout=6)
                except subprocess.TimeoutExpired:os.killpg(p.pid,signal.SIGKILL);p.wait()

binaries={'nginx':pathlib.Path('/opt/mtproxyl-nginx/sbin/nginx'),
          'caddy':pathlib.Path('/opt/mtproxyl-caddy/bin/caddy'),
          'haproxy':pathlib.Path('/opt/mtproxyl-haproxy/sbin/haproxy')}
engines={'mtdd':pathlib.Path(os.environ.get('MTPROXYL_TEST_MTDD_BIN','/opt/mtproxyl/mtdd/logpoold')),
         'telemt':pathlib.Path(os.environ.get('MTPROXYL_TEST_TELEMT_BIN','/opt/mtproxyl/engine/datapulsed'))}
# Временный ACME-фронтенд также не занимает порт соседа.
for front, binary in binaries.items():
    if not binary.is_file():continue
    config=root/('acme-'+front+'.conf')
    if front=='nginx':args=[str(binary),'-p',str(root/'nginx')+'/', '-c',str(config),'-g','daemon off;']
    elif front=='caddy':args=[str(binary),'run','--config',str(config),'--adapter','caddyfile']
    else:args=[str(binary),'-db','-f',str(config)]
    log=root/('acme-'+front+'.log')
    with process(args,log,env=dict(os.environ,XDG_DATA_HOME=str(root),XDG_CONFIG_HOME=str(root))) as f:
        wait_port(f,'203.0.113.12',80,log)
        assert b'challenge-body' in request('203.0.113.12',80,path='/.well-known/acme-challenge/probe')
        assert b'neighbor' in request('203.0.113.11',80)
        print('OK live temporary HTTP-01 / '+front,flush=True)
# Отказ на занятом адресе не останавливает чужую службу.
for address,mode,expected in [('203.0.113.12','letsencrypt',0),('203.0.113.11','letsencrypt',1),('203.0.113.11','selfsigned',0)]:
    script='source "$1/lib/utils.sh"; source "$1/lib/selfmask.sh"; source "$1/lib/front.sh"; PROXY_BIND_IP="$2"; SELFMASK_CERT_MODE="$3"; _selfmask_stop_own_nginx() { :; }; systemctl() { echo forbidden-foreign-stop; return 1; }; _selfmask_free_ports'
    result=subprocess.run(['bash','-c',script,'test',str(repo),address,mode],capture_output=True,text=True)
    assert result.returncode==expected and 'forbidden-foreign-stop' not in result.stdout, result
# Проверяем сгенерированный NFT-скрипт настоящим ядром, затем снимаем лимит.
if pathlib.Path('/usr/sbin/nft').exists():
    result=subprocess.run(['bash',str(root/'limiter.sh')],capture_output=True,text=True)
    assert result.returncode==0, result.stderr
    rules=subprocess.check_output(['nft','list','table','inet','mtproxyl_limit'],text=True)
    assert 'ip daddr 203.0.113.12' in rules
    subprocess.run(['nft','delete','table','inet','mtproxyl_limit'],check=True)
for engine,binary in engines.items():
    if not binary.is_file():print('SKIP binary '+engine);continue
    for mode in ('mtproto','shared','split','web','split-pp','web-split'):
        folder=root/(engine+'-'+mode)
        cfg=folder/('engine.json' if engine=='mtdd' else 'engine.toml')
        env=dict(os.environ,MTDD_API_TOKEN='test-token-'+os.urandom(24).hex())
        if engine=='mtdd':
            c=json.loads(cfg.read_text());c['workers']=1;c['global_buffer_bytes']=67108864
            cfg.write_text(json.dumps(c))
            subprocess.run([str(binary),'--config',str(cfg),'--check-config'],env=env,check=True,stdout=subprocess.DEVNULL)
            args=[str(binary),'--config',str(cfg)]
        else:
            # Локальные upstream-данные: тест listener'ов не зависит от Telegram/DNS.
            args=[str(binary),str(cfg)]
        log=folder/'engine.log'
        with process(args,log,env=env,cwd=folder) as p:
            wait_port(p,'127.0.0.1',29091,log)
            if mode in ('mtproto','split','split-pp'):
                port=443 if mode=='mtproto' else 8443
                wait_port(p,'203.0.113.12',port,log)
            if mode=='mtproto':
                assert b'neighbor' in request('203.0.113.11',443)
                print('OK live '+engine+'-mtproto');continue
            for front,front_bin in binaries.items():
                if not front_bin.is_file():print('SKIP binary '+front);continue
                log_front=folder/(front+'.log')
                if front=='nginx':args_front=[str(front_bin),'-p',str(root/'nginx')+'/', '-c',str(folder/'nginx.conf'),'-g','daemon off;']
                elif front=='caddy':args_front=[str(front_bin),'run','--config',str(folder/'Caddyfile'),'--adapter','caddyfile']
                else:args_front=[str(front_bin),'-db','-f',str(folder/'haproxy.cfg')]
                with process(args_front,log_front,env=dict(env,XDG_DATA_HOME=str(root),XDG_CONFIG_HOME=str(root))) as f:
                    wait_port(f,'203.0.113.12',443,log_front)
                    answer=request('203.0.113.12',443,tls=True)
                    assert answer.split(b' ',2)[:2] in ([b'HTTP/1.1',b'200'],[b'HTTP/1.0',b'200']), (engine,mode,front,answer,log.read_text())
                    answer=request('203.0.113.12',80,path='/.well-known/acme-challenge/probe')
                    assert b'challenge-body' in answer, (engine,mode,front,answer)
                    assert b'neighbor' in request('203.0.113.11',80)
                    assert b'neighbor' in request('203.0.113.11',443)
                    assert p.poll() is None and f.poll() is None
                    print('OK live '+engine+'-'+mode+' / '+front+' / HTTPS + HTTP-01',flush=True)
for server in servers:server.shutdown();server.server_close()
