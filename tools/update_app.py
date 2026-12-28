"""Update only app.lua. Preserve both main.lua rescue copies and verify writes."""

import json
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from ota import reboot, salted_md5, upload_bytes


def update(ip, path):
    def run(code):
        with urllib.request.urlopen(
            f"http://{ip}/eval", code.encode(), timeout=8
        ) as resp:
            reply = json.load(resp)
        if not reply.get("ok"):
            raise RuntimeError(reply)
        return reply["r1"]

    def write(name, data):
        upload_bytes(ip, name, data)
        if run(f'return file.list()["{name}"]') != str(len(data)):
            raise RuntimeError(f"Short write: {name}")

    main = (Path(__file__).resolve().parents[1] / "lua/main.lua").read_bytes()
    app = Path(path).read_bytes()
    prefix = '{{name="main.lua",pwd="' + salted_md5(main) + '"},'
    if not run('return zpack.readfile("file.list",2)').startswith(prefix):
        raise RuntimeError("Unknown rescue version")
    manifest = (prefix + '{name="app.lua",pwd="' + salted_md5(app) + '"}}').encode()
    write("u_app.lua", app)
    run(
        'tmr.stop(3);tmr.stop(4);uart.on("data",0,nil,0);_G.APP_HANDLER=nil;collectgarbage()'
    )
    if run('local f,e=loadfile("u_app.lua");return f and "ok" or e') != "ok":
        reboot(ip)
        raise RuntimeError("Failed to compile staged app")
    write("u_file.list", manifest)
    write("app.lua", app)
    write("file.list", manifest)
    try:
        reboot(ip)
    except (TimeoutError, urllib.error.URLError, ConnectionError):
        # A reset can close the transport before the HTTP reply is delivered.
        pass
    for _ in range(15):
        time.sleep(2)
        try:
            with urllib.request.urlopen(f"http://{ip}/state", timeout=3) as resp:
                state = json.load(resp)["state"]
            if state.get("api") == 2 and state.get("confirmed"):
                print("STM8 confirmed", state["mac"], state["led_val"])
                return
        except (OSError, KeyError, ValueError):
            continue
    raise RuntimeError(
        "No verified STM8 response after reboot. Check /status and DHCP."
    )


if __name__ == "__main__":
    update(sys.argv[1], sys.argv[2])
