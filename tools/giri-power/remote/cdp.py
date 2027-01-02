#!/run/current-system/sw/bin/python3
# Minimal Chrome DevTools Protocol websocket client (stdlib only).
import socket, base64, os, struct, json, sys, urllib.request, re, time

def ws_connect(url):
    m = re.match(r'ws://([^:/]+):(\d+)(/.*)', url)
    host, port, path = m.group(1), int(m.group(2)), m.group(3)
    s = socket.create_connection((host, port), timeout=10)
    key = base64.b64encode(os.urandom(16)).decode()
    req = f"GET {path} HTTP/1.1\r\nHost: {host}:{port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
    s.sendall(req.encode())
    resp = b''
    while b'\r\n\r\n' not in resp:
        c = s.recv(4096)
        if not c: break
        resp += c
    return s

def ws_send(s, obj):
    data = json.dumps(obj).encode(); mask = os.urandom(4)
    hdr = bytearray([0x81]); n = len(data)
    if n < 126: hdr.append(0x80 | n)
    elif n < 65536: hdr.append(0x80 | 126); hdr += struct.pack('>H', n)
    else: hdr.append(0x80 | 127); hdr += struct.pack('>Q', n)
    hdr += mask
    s.sendall(bytes(hdr) + bytes(b ^ mask[i % 4] for i, b in enumerate(data)))

def ws_recv(s):
    h = s.recv(2)
    if len(h) < 2: return None
    b1, b2 = h[0], h[1]; n = b2 & 0x7f
    if n == 126: n = struct.unpack('>H', s.recv(2))[0]
    elif n == 127: n = struct.unpack('>Q', s.recv(8))[0]
    if b2 & 0x80: s.recv(4)
    data = b''
    while len(data) < n:
        c = s.recv(n - len(data))
        if not c: break
        data += c
    return data

def main():
    expr = sys.argv[1]
    targets = json.load(urllib.request.urlopen('http://127.0.0.1:9222/json/list', timeout=5))
    page = next((t for t in targets if t.get('type') == 'page' and t.get('url','').startswith('http')), None)
    if not page:
        page = next((t for t in targets if t.get('type') == 'page'), None)
    if not page:
        print('{"error":"no page target"}'); sys.exit(1)
    s = ws_connect(page['webSocketDebuggerUrl'])
    ws_send(s, {"id": 1, "method": "Runtime.evaluate", "params": {"expression": expr, "returnByValue": True, "awaitPromise": True}})
    for _ in range(50):
        raw = ws_recv(s)
        if not raw: continue
        try: obj = json.loads(raw.decode(errors='replace'))
        except Exception: continue
        if obj.get('id') == 1:
            print(json.dumps(obj.get('result', obj)))
            return
    print('{"error":"timeout"}'); sys.exit(1)

main()
