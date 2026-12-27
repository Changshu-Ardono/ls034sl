#!/usr/bin/env python3
"""Upload files to NodeMCU SPIFFS via UART0 Lua REPL (initial serial bootstrap)."""
import sys, os, time, serial

def send_cmd(ser, cmd, wait=0.15):
    ser.write((cmd + "\r\n").encode("utf-8"))
    ser.flush()
    time.sleep(wait)
    return ser.read(ser.in_waiting or 1).decode("utf-8", errors="replace")

def upload_file(ser, local_path, remote_name=None):
    remote_name = remote_name or os.path.basename(local_path)
    raw = open(local_path, "rb").read()
    print(f"Uploading {remote_name} ({len(raw)} bytes)...")
    send_cmd(ser, f'file.remove("{remote_name}")')
    send_cmd(ser, f'file.open("{remote_name}","w")')
    # Write in 64-byte escaped chunks so REPL line buffer never overflows
    for i in range(0, len(raw), 64):
        chunk = raw[i:i+64]
        esc = "".join(f"\\{b:03d}" for b in chunk)
        send_cmd(ser, f'file.write("{esc}")', wait=0.06)
    send_cmd(ser, "file.flush(); file.close()", wait=0.2)
    out = send_cmd(ser, f'print("SIZE:", file.list()["{remote_name}"])', wait=0.2)
    print(out.strip())

if __name__ == "__main__":
    if len(sys.argv) < 3:
        print(f"Usage: {sys.argv[0]} <port> <file1> [file2 ...]")
        sys.exit(1)
    port = sys.argv[1]
    ser = serial.Serial(port, 115200, timeout=0.2)
    time.sleep(0.2)
    ser.write(b"\r\n")
    time.sleep(0.2)
    print("REPL:", ser.read(ser.in_waiting or 1).decode("utf-8", errors="replace").strip())
    for path in sys.argv[2:]:
        upload_file(ser, path)
    ser.close()
