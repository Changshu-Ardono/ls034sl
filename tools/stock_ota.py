#!/usr/bin/env python3
"""Zero-disassembly LAN OTA flasher for stock LifeSmart LS034SL (TCP:12346)."""
import hashlib
import http.server
import os
import socket
import struct
import sys
import threading
import time

MD5_SALT = b"Q456$RSN.?f2a)#fa4(=d&^)"

def enc_varint(n):
    v = n << 1
    out = bytearray()
    while True:
        b = v & 0x7F
        v >>= 7
        if v:
            out.append(b | 0x80)
        else:
            out.append(b)
            break
    return bytes(out)

def enc_str(s):
    b = s.encode("utf-8")
    return b"\x11" + bytes([len(b)]) + b

def enc_int(n):
    return b"\x04" + enc_varint(n)

def enc_map(d, root=False):
    out = bytearray()
    if root:
        out.append(len(d))
    else:
        out.extend(b"\x12" + bytes([len(d)]))
    for k, v in d.items():
        out.extend(enc_str(k))
        if isinstance(v, str):
            out.extend(enc_str(v))
        elif isinstance(v, int):
            out.extend(enc_int(v))
        elif isinstance(v, dict):
            out.extend(enc_map(v, root=False))
    return bytes(out)

def pack_bl(appty, obj_dict):
    body = enc_map(obj_dict, root=True)
    return b"BL\x00\x00" + struct.pack(">HI", appty, len(body)) + body

def salted_md5(data: bytes) -> str:
    h = hashlib.md5()
    h.update(MD5_SALT)
    h.update(data)
    return h.hexdigest()

def build_payloads(files):
    served = {}
    entries = []
    for path in files:
        name = os.path.basename(path)
        raw = open(path, "rb").read()
        served["/" + name] = raw
        entries.append(f'{{name="{name}",pwd="{salted_md5(raw)}"}}')
    flist = "{" + ",".join(entries) + "}"
    served["/file.list"] = flist.encode("utf-8")
    print("Generated file.list:", flist)
    return served

def main():
    if len(sys.argv) < 4:
        print(f"Usage: {sys.argv[0]} <device_ip> <local_ip> <port> <file1> [file2 ...]")
        sys.exit(1)
    dev_ip = sys.argv[1]
    local_ip = sys.argv[2]
    port = int(sys.argv[3])
    files = sys.argv[4:]

    served = build_payloads(files)
    done_event = threading.Event()
    expected = set(served.keys())
    fetched = set()

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            print(f"[HTTP] GET {self.path} from {self.client_address[0]}")
            if self.path in served:
                body = served[self.path]
                self.send_response(200)
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(body)
                fetched.add(self.path)
                if fetched >= expected:
                    done_event.set()
            else:
                self.send_error(404)
        def log_message(self, fmt, *args):
            pass

    httpd = http.server.HTTPServer(("0.0.0.0", port), Handler)
    t = threading.Thread(target=httpd.serve_forever, daemon=True)
    t.start()
    print(f"HTTP OTA server listening on {local_ip}:{port}")

    s = socket.socket()
    s.settimeout(5.0)
    s.connect((dev_ip, 12346))
    reg = s.recv(1024)
    print(f"Connected to {dev_ip}:12346 (got {len(reg)}B registDev)")

    req = pack_bl(3, {
        "id": 10,
        "obj": "upgrade",
        "args": {
            "host": local_ip,
            "port": port,
            "path": "/",
            "file": "file.list",
        },
    })
    s.sendall(req)
    resp = s.recv(1024)
    print(f"Upgrade command response ({len(resp)}B): {resp!r}")
    s.close()

    print("Waiting for device to fetch all files (up to 40s)...")
    if done_event.wait(40):
        print("All files fetched! Waiting 3s for device to flush and reboot...")
        time.sleep(3)
    else:
        print(f"Timeout! Fetched so far: {sorted(fetched)}")
    httpd.shutdown()

if __name__ == "__main__":
    main()
