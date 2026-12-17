#!/usr/bin/env python3
"""Lets the app use this Mac's local model.

Keeps an OpenCode server running for the conversations and answers what
OpenCode can't: whether the model is loaded, loading and unloading it, which
folders there are to work in, and files going to and from the phone. Both listen
on localhost only; `install.sh` publishes them to the tailnet.
"""

import base64
import hmac
import json
import mimetypes
import os
import shutil
import signal
import subprocess
import sys
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, urlsplit

PORT = int(os.environ.get("COMPANION_PORT", "48712"))
OPENCODE_PORT = int(os.environ.get("COMPANION_OPENCODE_PORT", "48713"))
MODEL_HEALTH = os.environ.get("COMPANION_MODEL_HEALTH", "http://127.0.0.1:9931/health")
START = os.environ.get("COMPANION_MODEL_START", "ia start")
STOP = os.environ.get("COMPANION_MODEL_STOP", "ia stop")
PROJECTS = Path(os.environ.get("COMPANION_PROJECTS", str(Path.home() / "Projects")))
PASSWORD_FILE = Path(os.environ.get("COMPANION_PASSWORD_FILE", str(Path.home() / ".config/alfonsobries-companion/password")))
PHONES_FILE = Path(os.environ.get("COMPANION_PHONES_FILE", str(PASSWORD_FILE.parent / "phones")))
INBOX = Path(os.environ.get("COMPANION_INBOX", str(Path.home() / "iPhone")))

MAX_PROJECTS = 40
MAX_UPLOAD = 512 * 1024 * 1024

# Only the server the phone talks to gets this; OpenCode on the Mac is as usual.
INSTRUCTIONS = f"""# The person is on their phone

They can't see this Mac's screen or open its paths, so don't open or show anything
on it unless they ask. To hand them a file, write a
Markdown link to its absolute path, for example [report.pdf](/Users/me/report.pdf).
It shows as a card they can open and save. Link only files that exist, and only the
ones they asked for or that you made for them.

Files they send are saved in {INBOX}, and their message says where each one is.
"""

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


def is_model_in_use():
    """An `ia code` window on the Mac."""
    return subprocess.run(
        ["/usr/bin/pgrep", "-f", "^([^ ]*/)?opencode --standalone"], stdout=subprocess.DEVNULL, check=False
    ).returncode == 0


def is_paired_phone(address):
    """Whether a tailnet address belongs to a phone that `install.sh` noted down.

    `tailscale serve` is what says the address, and Tailscale which device has it.
    """
    if not address or not PHONES_FILE.exists():
        return False
    phones = PHONES_FILE.read_text().split()
    try:
        status = subprocess.run(["tailscale", "status", "--json"], capture_output=True, timeout=10, check=True)
        peers = json.loads(status.stdout).get("Peer") or {}
    except (OSError, subprocess.SubprocessError, ValueError):
        return False
    return any(peer["ID"] in phones and address in (peer.get("TailscaleIPs") or []) for peer in peers.values())


def computer_name():
    name = subprocess.run(["/usr/sbin/scutil", "--get", "ComputerName"], capture_output=True, text=True, check=False)
    return name.stdout.strip() or "Mi Mac"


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


def save_upload(name, source, length):
    """Keeps every file: a repeated name gets a number."""
    name = Path(name.replace("\0", "")).name.lstrip(".") or "archivo"
    INBOX.mkdir(parents=True, exist_ok=True)
    number = 1
    while True:
        target = INBOX / (name if number == 1 else f"{Path(name).stem}-{number}{Path(name).suffix}")
        try:
            output = open(target, "xb")
            break
        except FileExistsError:
            number += 1
    try:
        with output:
            while length > 0:
                chunk = source.read(min(length, 1 << 20))
                if not chunk:
                    raise ConnectionError("The upload was cut short")
                output.write(chunk)
                length -= len(chunk)
    except OSError:
        target.unlink(missing_ok=True)
        raise
    return target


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

        def argument(self, name):
            return parse_qs(urlsplit(self.path).query).get(name, [""])[0]

        def do_GET(self):
            route = urlsplit(self.path).path
            if route == "/companion/pair":
                if not is_paired_phone(self.headers.get("X-Forwarded-For", "")):
                    return self.reply(403, {})
                return self.reply(200, {"name": computer_name(), "password": password})
            if not self.is_allowed():
                return self.reply(401, {})
            if route == "/companion/status":
                return self.reply(200, {"model": model_state(), "projects": projects(), "inbox": str(INBOX), "maxUpload": MAX_UPLOAD})
            if route == "/companion/file":
                return self.send_file(Path(self.argument("path")).expanduser())
            return self.reply(404, {})

        def send_file(self, path):
            if not path.is_absolute() or not path.is_file():
                return self.reply(404, {})
            try:
                source = open(path, "rb")
            except OSError:
                return self.reply(403, {})
            with source:
                self.send_response(200)
                self.send_header("Content-Type", mimetypes.guess_type(path.name)[0] or "application/octet-stream")
                self.send_header("Content-Length", str(os.fstat(source.fileno()).st_size))
                self.send_header("Content-Disposition", f"attachment; filename*=UTF-8''{quote(path.name)}")
                self.end_headers()
                shutil.copyfileobj(source, self.wfile, 1 << 20)

        def receive_file(self, length):
            if length > MAX_UPLOAD:
                self.close_connection = True
                return self.reply(413, {})
            try:
                return self.reply(200, {"path": str(save_upload(self.argument("name"), self.rfile, length))})
            except OSError:
                self.close_connection = True
                return self.reply(500, {})

        def do_POST(self):
            length = int(self.headers.get("Content-Length") or 0)
            if not self.is_allowed():
                # Nothing of what a stranger sends gets read.
                self.close_connection = True
                return self.reply(401, {})
            if urlsplit(self.path).path == "/companion/files":
                return self.receive_file(length)
            self.rfile.read(length)
            if self.path == "/companion/model/start":
                return self.switch(START, 200, wanted=True)
            if self.path == "/companion/model/stop":
                if is_model_in_use():
                    return self.reply(423, {"model": model_state()})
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
    instructions = PASSWORD_FILE.parent / "phone.md"
    instructions.write_text(INSTRUCTIONS)
    environment = {
        **os.environ,
        "OPENCODE_SERVER_PASSWORD": password,
        "OPENCODE_CONFIG_CONTENT": json.dumps({"instructions": [str(instructions)]}),
    }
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
