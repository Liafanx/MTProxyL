#!/usr/bin/env python3
# Настоящий nfqws2 в отдельной сети: TCP с TS/без TS и Docker-подобный DNAT.
import hashlib
import json
import os
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time

REPO = Path(__file__).resolve().parents[1]
A, B, C = '192.0.2.1', '192.0.2.2', '203.0.113.2'
PUBLIC, PRIVATE = 14443, 15443
DATA = b'c' * 1200 + b'u' * 18800
REPLY = b'OK:' + hashlib.sha256(DATA).hexdigest().encode()


def run(*args, **kwargs):
    try:
        return subprocess.check_output(args, stderr=subprocess.STDOUT, **kwargs).decode()
    except subprocess.CalledProcessError as error:
        raise RuntimeError(error.output.decode(errors='replace')[-6000:]) from error


def child(role):
    if role == 'server':
        s = socket.socket()
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        s.bind((sys.argv[3], int(sys.argv[4])))
        s.listen()
        print('ready', flush=True)
        for _ in range(2):
            conn, _ = s.accept()
            conn.settimeout(12)
            with conn:
                received = bytearray()
                while True:
                    chunk = conn.recv(65536)
                    if not chunk:
                        break
                    received.extend(chunk)
                assert received == DATA, 'Received altered upload'
                conn.sendall(REPLY)
        return
    s = socket.socket()
    s.settimeout(12)
    s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    s.connect((A, PUBLIC))
    s.sendall(DATA[:1200])
    time.sleep(.15)
    s.sendall(DATA[1200:])
    s.shutdown(socket.SHUT_WR)
    data = bytearray()
    while True:
        part = s.recv(65536)
        if not part:
            break
        data.extend(part)
    assert data == REPLY, 'Injected payload leaked to client'
    s.close()
    print('ok', flush=True)


if len(sys.argv) > 2 and sys.argv[1] == 'child':
    child(sys.argv[2])
    sys.exit()

binary = str(Path(sys.argv[1]).resolve())
lua_dir = str(Path(binary).parent.parent / 'lua')
for bridge in (False, True):
    processes = []
    try:
        run('ip', 'link', 'set', 'lo', 'up')
        run('sysctl', '-qw', 'net.netfilter.nf_conntrack_acct=1')
        client_ns = subprocess.Popen(['unshare', '-n', 'sleep', '120'])
        processes.append(client_ns)
        time.sleep(.1)

        def client(*args, **kwargs):
            return run('nsenter', '-t', str(client_ns.pid), '-n', *args, **kwargs)

        run('ip', 'link', 'add', 'wan', 'type', 'veth', 'peer', 'name', 'client')
        run('ip', 'link', 'set', 'client', 'netns', str(client_ns.pid))
        run('ip', 'addr', 'add', A + '/24', 'dev', 'wan')
        run('ip', 'link', 'set', 'wan', 'up')
        client('ip', 'link', 'set', 'lo', 'up')
        client('ip', 'addr', 'add', B + '/24', 'dev', 'client')
        client('ip', 'link', 'set', 'client', 'up')
        server_prefix = []
        if bridge:
            container_ns = subprocess.Popen(['unshare', '-n', 'sleep', '120'])
            processes.append(container_ns)
            time.sleep(.1)
            server_prefix = ['nsenter', '-t', str(container_ns.pid), '-n']
            run('ip', 'link', 'add', 'brtest', 'type', 'veth', 'peer', 'name', 'container')
            run('ip', 'link', 'set', 'container', 'netns', str(container_ns.pid))
            run('ip', 'addr', 'add', '203.0.113.1/24', 'dev', 'brtest')
            run('ip', 'link', 'set', 'brtest', 'up')
            run(*server_prefix, 'ip', 'addr', 'add', C + '/24', 'dev', 'container')
            run(*server_prefix, 'ip', 'link', 'set', 'container', 'up')
            run(*server_prefix, 'ip', 'route', 'add', 'default', 'via', '203.0.113.1')
            run('sysctl', '-qw', 'net.ipv4.ip_forward=1')
            run('nft', '-f', '-', input=(f'table ip nat {{\nchain pre {{ type nat hook prerouting priority dstnat;\n'
                f'ip daddr {A} tcp dport {PUBLIC} dnat to {C}:{PRIVATE}\n}}\n}}\n').encode())
        with tempfile.TemporaryDirectory(prefix='mtproxyl-v4-live-') as work:
            os.chmod(work, 0o755)
            env = dict(os.environ, V4_WORK=work, V4_REPO=str(REPO), V4_BINARY=binary,
                V4_LIBS=lua_dir, V4_HOOK='forward' if bridge else 'host', V4_IP=A,
                V4_PORT=str(PRIVATE if bridge else PUBLIC))
            run('bash', '-e', '-c', '''
INSTALL_DIR="$V4_WORK"
source "$V4_REPO/lib/nft.sh"
log_success() { :; }; log_info() { :; }; log_warn() { :; }
ZAPRET2_PROFILE=v4; ZAPRET2_V4_IOS=exclude; ZAPRET2_HOOK="$V4_HOOK"
ZAPRET2_LUA="$V4_WORK/mtproto.lua"; ZAPRET2_LUA_DIR="$V4_LIBS"
ZAPRET2_CONF="$V4_WORK/mtproto.conf"; ZAPRET2_BIN="$V4_BINARY"
PROXY_PORT="$V4_PORT"; PROXY_BIND_IP="$V4_IP"
ZAPRET2_START_SCRIPT="$V4_WORK/start.sh"
DETECTED_CONTAINER=example-proxy; DETECT_BRIDGE_STRATEGY=precise
docker() {
    case "$*" in *NetworkSettings.Ports*) echo '15443/tcp 14443' ;; *) echo '203.0.113.2' ;; esac
}
zapret2_ip_match() { printf 'ip %s %s ' "$1" "$V4_IP"; }
zapret2_write_lua
zapret2_write_instance_conf 0 "$PROXY_PORT"
sed -i "s|--lua-init=@$V4_LIBS/mtproto.lua|--lua-init=@$V4_WORK/mtproto.lua|" "$ZAPRET2_CONF"
zapret2_write_nft_script "$ZAPRET2_START_SCRIPT"
printf '%s\n' '#!/bin/sh' 'case "$*" in *NetworkSettings.Ports*) echo "15443/tcp 14443" ;; *) echo "203.0.113.2" ;; esac' > "$V4_WORK/docker"
chmod 755 "$V4_WORK/docker"
''', env=env)
            env['PATH'] = work + os.pathsep + env['PATH']
            Path(work + '/check.conf').write_text('--dry-run\n' + Path(work + '/mtproto.conf').read_text())
            run(binary, '@' + work + '/check.conf')
            server = subprocess.Popen(server_prefix + [sys.executable, __file__, 'child', 'server',
                C if bridge else A, str(PRIVATE if bridge else PUBLIC)],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            processes.append(server)
            assert server.stdout.readline().strip() == 'ready'
            with open(work + '/nfq.log', 'w') as log:
                worker = subprocess.Popen(['bash', work + '/start.sh'], env=env, stdout=log, stderr=log)
                processes.append(worker)
                for _ in range(60):
                    time.sleep(.05)
                    assert worker.poll() is None, Path(work + '/nfq.log').read_text()[-4000:]
                    if ' 200 ' in (' ' + Path('/proc/net/netfilter/nfnetlink_queue').read_text()):
                        break
                else:
                    raise AssertionError('nfqws2 queue not ready')
                for ts in (1, 0):
                    client('sysctl', '-qw', f'net.ipv4.tcp_timestamps={ts}')
                    client('python3', __file__, 'child', 'client')
                    assert worker.poll() is None
                server.wait(timeout=5)
                assert server.returncode == 0, server.stderr.read()
                rules = json.loads(run('nft', '-j', 'list', 'table', 'ip', 'MTProtoL'))['nftables']
                notrack = [x['rule'] for x in rules if 'rule' in x and any('notrack' in e for e in x['rule']['expr'])]
                assert sum(next(e['counter']['packets'] for e in r['expr'] if 'counter' in e) for r in notrack) > 70
                assert 'attempt to' not in Path(work + '/nfq.log').read_text()
                print('OK live v4', 'Docker DNAT' if bridge else 'host', 'TS/no-TS upload and reply')
    finally:
        for p in reversed(processes):
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    p.kill()
                    p.wait(timeout=3)
        for table in ('MTProtoL', 'nat'):
            subprocess.run(['nft', 'delete', 'table', 'ip', table], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for link in ('wan', 'brtest'):
            subprocess.run(['ip', 'link', 'del', link], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
