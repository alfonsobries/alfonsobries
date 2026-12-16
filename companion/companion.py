#!/usr/bin/env python3
"""Lets the app use this Mac's local model.

Keeps an OpenCode server running for the conversations and answers what
OpenCode can't: whether the model is loaded, loading and unloading it, and
which folders there are to work in. Both listen on localhost only; `install.sh`
publishes them to the tailnet.
"""

import base64
import hmac
import json
import os
import signal
import subprocess
import sys
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

PORT = int(os.environ.get("COMPANION_PORT", "48712"))
OPENCODE_PORT = int(os.environ.get("COMPANION_OPENCODE_PORT", "48713"))
MODEL_HEALTH = os.environ.get("COMPANION_MODEL_HEALTH", "http://127.0.0.1:9931/health")
START = os.environ.get("COMPANION_MODEL_START", "ia start")
STOP = os.environ.get("COMPANION_MODEL_STOP", "ia stop")
PROJECTS = Path(os.environ.get("COMPANION_PROJECTS", str(Path.home() / "Projects")))
PASSWORD_FILE = Path(os.environ.get("COMPANION_PASSWORD_FILE", str(Path.home() / ".config/alfonsobries-companion/password")))

MAX_PROJECTS = 40

switching = threading.Lock()


def is_model_ready():
    try:
        with urllib.request.urlopen(MODEL_HEALTH, timeout=2) as response:
            return response.status == 200
    except OSError:
        return False


def model_state():
    if is_model_ready():
        return "on"
    return "starting" if switching.locked() else "off"


def run_in_shell(command, timeout):
    """The commands are functions of the person's interactive shell."""
    return subprocess.run(
        ["/bin/zsh", "-ic", command],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=timeout,
        check=False,
    ).returncode


def projects():
    """Repositories one or two levels down, the last touched first."""
    found = [path.parent for pattern in ("*/.git", "*/*/.git") for path in PROJECTS.glob(pattern)]

    def touched(folder):
        head = folder / ".git" / "HEAD"
        index = folder / ".git" / "index"
        return max((path.stat().st_mtime for path in (head, index) if path.exists()), default=0)

    recent = sorted(set(found), key=touched, reverse=True)[:MAX_PROJECTS]
    home = Path.home()
    return [{"path": str(folder), "name": folder.name} for folder in recent] + [{"path": str(home), "name": "Inicio"}]


def make_handler(password):
    expected = "Basic " + base64.b64encode(f"opencode:{password}".encode()).decode()

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *_):
            pass

        def reply(self, status, body):
            data = json.dumps(body).encode()
            self.send_response(status)
            if status == 401:
                self.send_header("WWW-Authenticate", "Basic")
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def is_allowed(self):
            given = self.headers.get("Authorization", "")
            return hmac.compare_digest(given.encode(), expected.encode())

        def do_GET(self):
            if not self.is_allowed():
                return self.reply(401, {})
            if self.path == "/companion/status":
                return self.reply(200, {"model": model_state(), "projects": projects()})
            return self.reply(404, {})

        def do_POST(self):
            self.rfile.read(int(self.headers.get("Content-Length") or 0))
            if not self.is_allowed():
                return self.reply(401, {})
            if self.path == "/companion/model/start":
                return self.switch(START, 200, wanted=True)
            if self.path == "/companion/model/stop":
                return self.switch(STOP, 45, wanted=False)
            return self.reply(404, {})

        def switch(self, command, timeout, wanted):
            if not switching.acquire(blocking=False):
                return self.reply(409, {"model": "starting"})
            try:
                run_in_shell(command, timeout)
            except subprocess.TimeoutExpired:
                pass
            finally:
                switching.release()
            done = is_model_ready() == wanted
            return self.reply(200 if done else 500, {"model": model_state()})

    return Handler


def keep_opencode_running(password, stopping):
    environment = {**os.environ, "OPENCODE_SERVER_PASSWORD": password}
    wait = 1
    while not stopping.is_set():
        began = time.monotonic()
        process = subprocess.Popen(
            ["opencode", "serve", "--hostname", "127.0.0.1", "--port", str(OPENCODE_PORT)],
            env=environment,
            cwd=str(Path.home()),
            stdin=subprocess.DEVNULL,
        )
        while process.poll() is None and not stopping.wait(0.5):
            pass
        if process.poll() is None:
            process.terminate()
            process.wait(timeout=10)
            return
        wait = 1 if time.monotonic() - began > 60 else min(60, wait * 2)
        print(f"opencode exited with {process.returncode}, again in {wait}s", file=sys.stderr, flush=True)
        stopping.wait(wait)


def main():
    password = PASSWORD_FILE.read_text().strip()
    if len(password) < 32:
        sys.exit("The password is missing or too short. Run install.sh again.")

    server = ThreadingHTTPServer(("127.0.0.1", PORT), make_handler(password))
    stopping = threading.Event()

    def stop(*_):
        stopping.set()
        threading.Thread(target=server.shutdown).start()

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    keeper = threading.Thread(target=keep_opencode_running, args=(password, stopping))
    keeper.start()
    server.serve_forever()
    stopping.set()
    keeper.join()


if __name__ == "__main__":
    main()
