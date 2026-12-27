#!/usr/bin/env python3
"""Upload Lua files to LS034SL over LAN HTTP OTA (updates stock init.lua file.list MD5s)."""
import hashlib
import os
import sys
import urllib.parse
import urllib.request

MD5_SALT = b"Q456$RSN.?f2a)#fa4(=d&^)"

def salted_md5(data: bytes) -> str:
    h = hashlib.md5()
    h.update(MD5_SALT)
    h.update(data)
    return h.hexdigest()

def upload_bytes(ip, remote_name, data: bytes, token=None):
    url = f"http://{ip}/ota/upload?file={urllib.parse.quote(remote_name)}"
    req = urllib.request.Request(url, data=data, method="POST")
    req.add_header("Content-Type", "application/octet-stream")
    if token:
        req.add_header("X-Token", token)
    with urllib.request.urlopen(req, timeout=15) as resp:
        print(f"UPLOAD {remote_name} ({len(data)}B): {resp.read().decode()}")

def reboot(ip, token=None):
    req = urllib.request.Request(f"http://{ip}/ota/reboot", data=b"", method="POST")
    if token:
        req.add_header("X-Token", token)
    with urllib.request.urlopen(req, timeout=5) as resp:
        print(f"REBOOT: {resp.read().decode()}")

if __name__ == "__main__":
    if len(sys.argv) < 3:
        print(f"Usage: {sys.argv[0]} <device_ip> <file1> [file2 ...] [--token <tok>] [--reboot]")
        sys.exit(1)
    ip = sys.argv[1]
    args = sys.argv[2:]
    do_reboot = False
    token = None
    files = []
    i = 0
    while i < len(args):
        if args[i] == "--reboot":
            do_reboot = True
        elif args[i] == "--token" and i + 1 < len(args):
            token = args[i + 1]
            i += 1
        else:
            files.append(args[i])
        i += 1

    entries = []
    for path in files:
        name = os.path.basename(path)
        raw = open(path, "rb").read()
        upload_bytes(ip, name, raw, token)
        upload_bytes(ip, "u_" + name, raw, token)
        if name.endswith(".lua"):
            entries.append(f'{{name="{name}",pwd="{salted_md5(raw)}"}}')

    if entries:
        flist = ("{" + ",".join(entries) + "}").encode("utf-8")
        upload_bytes(ip, "file.list", flist, token)
        upload_bytes(ip, "u_file.list", flist, token)

    if do_reboot:
        reboot(ip, token)
