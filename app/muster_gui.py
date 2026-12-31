#!/usr/bin/env python3
"""muster gui: a web page for Muster, served to this computer only (standard library only).

    muster gui [--port N] [--no-browser]          (Windows: py app\\muster_gui.py, with a gateway set up)

Safety: listens on 127.0.0.1; the link opened in the browser carries a code that works once and is swapped for a token
that every request must send; only the fixed actions below exist (no free-form commands)."""
import argparse
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.realpath(__file__))))
import muster_client as muster  # noqa: E402

PAGE = os.path.join(os.path.dirname(os.path.realpath(__file__)), "muster_gui.html")


def names_from(body):
    """The machines a request names; each must be in nodes.conf, so nothing else can reach the command line."""
    names = body.get("names")
    known = {n["name"] for n in muster.nodes()}
    if not isinstance(names, list) or not names or not all(isinstance(n, str) and n in known for n in names):
        raise muster.MusterError("unknown machine")
    return names


def job_from(body):
    return re.sub(r"[^A-Za-z0-9._ -]", "", str(body.get("job") or "gui"))[:40].strip(" -") or "gui"


def number(body, key, low, high, default=None):
    v = body.get(key)
    if v in (None, ""):
        return default
    try:
        v = int(v)
    except (TypeError, ValueError):
        raise muster.MusterError(f"{key} must be a whole number") from None
    if not low <= v <= high:
        raise muster.MusterError(f"{key} must be from {low} to {high}")
    return v


def ttl_from(body):
    return number(body, "hours", 1, 720, 24) * 3600


ACTIONS = {
    "status": lambda b: muster.status(),
    "profiles": lambda b: muster.profiles(),
    "doctor": lambda b: muster.doctor(),
    "wakes": lambda b: muster._call(["wakes", *names_from(b)])[0]["wakes"],
    "wake": lambda b: muster.wake(names_from(b)),
    "claim": lambda b: muster.claim(names_from(b), job_from(b), ttl_from(b)),
    "release": lambda b: muster.release(names_from(b), force=b.get("force") is True),
    "poweroff": lambda b: muster.poweroff(names_from(b)),
    "acquire": lambda b: muster.acquire(
        number(b, "n", 1, 64, 1), job_from(b), ttl_from(b), min_threads=number(b, "min_threads", 1, 4096),
        min_ram_gb=number(b, "min_ram_gb", 1, 100000), need_gpu=b.get("need_gpu") is True,
        no_self=b.get("with_self") is not True),
}


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, port):
        super().__init__(("127.0.0.1", port), Handler)
        self.code = secrets.token_urlsafe(24)    # in the link: works once
        self.token = secrets.token_urlsafe(32)   # given to the page that used the code
        self.host = f"127.0.0.1:{self.server_address[1]}"

    def url(self):
        return f"http://{self.host}/#{self.code}"


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, status, body, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; "
                         "connect-src 'self'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'")
        self.end_headers()
        self.wfile.write(data)

    def ours(self):   # another web site pointing its own name at 127.0.0.1 sends a different Host
        return self.headers.get("Host") == self.server.host

    def do_GET(self):
        if not self.ours() or self.path != "/":
            return self.send(404, {"error": "not found"})
        with open(PAGE, "rb") as f:
            self.send(200, f.read(), "text/html; charset=utf-8")

    def do_POST(self):
        if not self.ours() or self.headers.get("Content-Type") != "application/json":
            return self.send(403, {"error": "refused"})
        try:
            size = int(self.headers.get("Content-Length") or 0)
            body = json.loads(self.rfile.read(size) or b"{}") if 0 <= size <= 65536 else None
            if not isinstance(body, dict):
                raise ValueError
        except ValueError:
            return self.send(400, {"error": "bad request"})
        if self.path == "/session":
            code, self.server.code = self.server.code, None if body.get("code") == self.server.code else self.server.code
            if code and secrets.compare_digest(str(body.get("code")).encode(), code.encode()):
                return self.send(200, {"token": self.server.token})
            return self.send(403, {"error": "this link was already used: stop muster gui (Ctrl-C) and start it again"})
        if not secrets.compare_digest((self.headers.get("X-Muster-Token") or "").encode(), self.server.token.encode()):
            return self.send(403, {"error": "not signed in: stop muster gui (Ctrl-C) and start it again"})
        action = ACTIONS.get(self.path.removeprefix("/api/"))
        if not action:
            return self.send(404, {"error": "no such action"})
        try:
            self.send(200, {"result": action(body)})
        except muster.MusterError as ex:
            self.send(409, {"error": str(ex)})
        except Exception as ex:   # show it in the page rather than drop the connection
            self.send(500, {"error": f"{type(ex).__name__}: {ex}"})


def main(argv=None):
    p = argparse.ArgumentParser(prog="muster gui", description="A web page for Muster, for this computer only.")
    p.add_argument("--port", type=int, default=0, help="default: any free port")
    p.add_argument("--no-browser", action="store_true", help="only print the link")
    a = p.parse_args(argv)
    server = Server(a.port)
    print(f"muster gui: {server.url()}\nThe link works once. Ctrl-C stops the server.", flush=True)
    if not a.no_browser:
        firefox = shutil.which("firefox")
        if firefox:
            subprocess.Popen([firefox, server.url()], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        else:
            webbrowser.open(server.url())
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nstopped")
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
