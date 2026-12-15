#!/bin/bash
# Настоящий curl и локальный имитатор SOCKS5 + Globalping, без внешних запросов.
set -eo pipefail
cd "$(dirname "$0")/.."
INSTALL_DIR=$(mktemp -d)
pid=""
trap 'if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; fi; rm -rf "$INSTALL_DIR"' EXIT
for lib in utils settings availability expert_catalog settings_cli; do source "lib/$lib.sh" || true; done
check_root() { :; }
mtdd_mgr_active() { return 1; }
engine_is_mtdd() { return 1; }
save_settings() { printf '%s\n' "$AVAILABILITY_SOCKS" > "$INSTALL_DIR/saved"; }
_mktemp() { mktemp "$INSTALL_DIR/body.XXXXXXXX"; }
availability_timer_active() { return 1; }
_avail_next_run() { :; }
availability_target() { echo '192.0.2.1|443|example.org'; }
_AVAIL_COOLDOWN=0
_AVAIL_POLL=0
AVAILABILITY_API=http://api.example.org/v1
export NO_PROXY='*' no_proxy='*'

python3 -I - "$INSTALL_DIR" <<'PY' &
import json, socketserver, sys
from pathlib import Path
root = Path(sys.argv[1])

class Mock(socketserver.StreamRequestHandler):
    def handle(self):
        r, w = self.rfile, self.wfile
        self.request.settimeout(4)
        assert r.read(1) == b'\x05'
        assert 0 in r.read(r.read(1)[0])
        w.write(b'\x05\x00')
        assert r.read(4) == b'\x05\x01\x00\x03'
        assert r.read(r.read(1)[0]) == b'api.example.org'
        assert r.read(2) == b'\x00\x50'
        w.write(b'\x05\x00\x00\x01\x7f\x00\x00\x01\x00\x50')
        method, path, _ = r.readline().decode().split()
        headers = {}
        for line in iter(r.readline, b'\r\n'):
            key, val = line.decode().split(':', 1)
            headers[key.lower()] = val.strip()
        assert headers['authorization'] == 'Bearer ' + (root/'availability/token').read_text().strip()
        with (root/'requests').open('a') as log:
            print(method, path, file=log)
        if path == '/v1/limits':
            data = {'rateLimit': {'measurements': {'create': {'limit': 500, 'remaining': 480, 'reset': 100}}}}
        elif path == '/v1/measurements':
            req = json.loads(r.read(int(headers['content-length'])))
            assert req['target'] == '192.0.2.1' and req['measurementOptions']['request']['host'] == 'example.org'
            data = {'id': 'test', 'probesCount': 1}
        else:
            assert path == '/v1/measurements/test'
            if (root/'drop').exists():
                return
            data = {'status': 'finished', 'results': [{'result': {'status': 'finished', 'tls': {}}}]}
        buf = json.dumps(data).encode()
        w.write(b'HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: %d\r\n\r\n' % len(buf) + buf)

with socketserver.TCPServer(('127.0.0.1', 0), Mock) as server:
    (root/'port').write_text(str(server.server_address[1]))
    server.serve_forever()
PY
pid=$!
for _ in {1..100}; do [ -s "$INSTALL_DIR/port" ] && break; sleep .05; done
port=$(cat "$INSTALL_DIR/port")
[ "$(handle_availability_command socks)" = off ]
for bad in 0 65536 '127.0.0.1:0' '[::1]:65536' '192.0.2.1:1080' 'user@127.0.0.1:1080' '127.0.0.1:1080 -k' 'example.org:9050'; do
    if handle_availability_command socks "$bad" >/dev/null 2>&1; then echo "Принят $bad"; exit 1; fi
done
[ ! -e "$INSTALL_DIR/saved" ]
handle_availability_command socks '[::1]:1080' >/dev/null
[ "$(cat "$INSTALL_DIR/saved")" = '[::1]:1080' ]
handle_availability_command socks "$port" >/dev/null
[ "$(handle_availability_command socks)" = "127.0.0.1:$port" ]
availability_set_token "$(openssl rand -hex 12)"
availability_status_json | jq -e --arg address "127.0.0.1:$port" '.socks == $address and .target.host=="192.0.2.1"' >/dev/null
(availability_check --json) | jq -e '.level=="green" and .measurement_id=="test"' >/dev/null
[ "$(cat "$INSTALL_DIR/requests")" = $'GET /v1/limits\nPOST /v1/measurements\nGET /v1/measurements/test' ]
MTPROXYL_MODE=reanimator
(availability_check --quiet)
[ "$(wc -l < "$INSTALL_DIR/requests")" -eq 6 ]
touch "$INSTALL_DIR/drop"
if (availability_check --json) > "$INSTALL_DIR/error"; then exit 1; fi
jq -e '.error | contains("SOCKS5")' "$INSTALL_DIR/error" >/dev/null
kill "$pid"; wait "$pid" || true; pid=""
if (availability_check --json) > "$INSTALL_DIR/error"; then exit 1; fi
jq -e '.error | contains("SOCKS5")' "$INSTALL_DIR/error" >/dev/null
handle_availability_command socks off >/dev/null
[ -z "$AVAILABILITY_SOCKS" ]
curl() { printf '%s\n' "$@"; }
[ "$(_avail_api_curl --version)" = --version ]
echo 'OK availability_socks'
