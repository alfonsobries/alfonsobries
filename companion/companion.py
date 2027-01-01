#!/usr/bin/env python3
"""Lets the app use this Mac's local model, and the home VPN through vpn.py.

Keeps an OpenCode server running for the conversations and answers what
OpenCode can't: which models there are and which one is loaded, switching,
downloading and deleting them through the `ai` command, which folders there are
to work in, files going to and from the phone, and what a voice note says. Both
listen on localhost only; `install.sh` publishes them to the tailnet.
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

import voice
import vpn

PORT = int(os.environ.get("COMPANION_PORT", "48712"))
OPENCODE_PORT = int(os.environ.get("COMPANION_OPENCODE_PORT", "48713"))
VOICE_PORT = int(os.environ.get("COMPANION_VOICE_PORT", "48714"))
MODEL_HEALTH = os.environ.get("COMPANION_MODEL_HEALTH", "http://127.0.0.1:9931/health")
AI = os.environ.get("COMPANION_AI", "ai")
PROJECTS = Path(os.environ.get("COMPANION_PROJECTS", str(Path.home() / "Projects")))
# The phone's own folders, and where new ones are made.
WORKSPACE = Path(os.environ.get("COMPANION_WORKSPACE", str(PROJECTS / "ai")))
# Copies of old projects: never where a chat should start.
HIDDEN = {"Respaldo"}
PASSWORD_FILE = Path(os.environ.get("COMPANION_PASSWORD_FILE", str(Path.home() / ".config/alfonsobries-companion/password")))
PHONES_FILE = Path(os.environ.get("COMPANION_PHONES_FILE", str(PASSWORD_FILE.parent / "phones")))
INBOX = Path(os.environ.get("COMPANION_INBOX", str(Path.home() / "iPhone")))

VOICE_MODEL = Path(os.environ.get("COMPANION_VOICE_MODEL", str(PASSWORD_FILE.parent / "voice")))

MAX_PROJECTS = 15
MAX_UPLOAD = 512 * 1024 * 1024
VOICE_NOTES = "Notas de voz"

# Only the server the phone talks to gets this; OpenCode on the Mac is as usual.
INSTRUCTIONS = f"""# The person is on their phone

They can't see this Mac's screen or open its paths, so don't open or show anything
on it unless they ask. To hand them a file, write a
Markdown link to its absolute path, for example [report.pdf](/Users/me/report.pdf).
It shows as a card they can open and save. Link only files that exist, and only the
ones they asked for or that you made for them.

Files they send are saved in {INBOX}, and their message says where each one is.

What they say in a voice note reaches you already written by a speech model, so a
word may be wrong: read it for what they meant. Don't open the recording.
"""

# The exit codes of `ai`.
NOT_DOWNLOADED = 3
IN_USE = 4

switching = threading.Lock()
home = vpn.Home()
transcriber = voice.Transcriber(VOICE_MODEL, VOICE_PORT)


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


def run_ai(*arguments, timeout=30):
    return subprocess.run(
        [AI, *arguments], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=timeout, check=False
    )


def models():
    """What `ai models` says: every model, which one is on and which one is used by default."""
    try:
        listed = run_ai("models", "--json")
        return json.loads(listed.stdout) if listed.returncode == 0 else None
    except (OSError, subprocess.SubprocessError, ValueError):
        return None


def is_model_in_use():
    """An `ai code` window on the Mac."""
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
    """The workspace and its folders, then repositories one or two levels down; the last touched first."""
    WORKSPACE.mkdir(parents=True, exist_ok=True)
    own = sorted((path for path in WORKSPACE.iterdir() if path.is_dir() and not path.name.startswith(".")),
                 key=lambda path: path.stat().st_mtime, reverse=True)
    found = {
        path.parent
        for pattern in ("*/.git", "*/*/.git")
        for path in PROJECTS.glob(pattern)
        if not HIDDEN & set(path.relative_to(PROJECTS).parts) and WORKSPACE not in path.parents
    }

    def touched(folder):
        head = folder / ".git" / "HEAD"
        index = folder / ".git" / "index"
        return max((path.stat().st_mtime for path in (head, index) if path.exists()), default=0)

    recent = sorted(found, key=touched, reverse=True)[:MAX_PROJECTS]
    return (
        [{"path": str(WORKSPACE), "name": WORKSPACE.name, "kind": "workspace"}]
        + [{"path": str(folder), "name": folder.name, "kind": "workspace"} for folder in own]
        + [{"path": str(folder), "name": folder.name, "kind": "project"} for folder in recent]
        + [{"path": str(Path.home()), "name": "Inicio", "kind": "home"}]
    )


def make_folder(name):
    """A new folder in the workspace; one that exists is fine."""
    name = name.replace("\0", "").strip()
    if not name or name.startswith(".") or "/" in name or len(name) > 80:
        raise ValueError(name)
    folder = WORKSPACE / name
    folder.mkdir(parents=True, exist_ok=True)
    return {"path": str(folder), "name": folder.name, "kind": "workspace"}


def save_upload(name, source, length, folder=None):
    """Keeps every file: a repeated name gets a number."""
    folder = folder or INBOX
    name = Path(name.replace("\0", "")).name.lstrip(".") or "archivo"
    folder.mkdir(parents=True, exist_ok=True)
    number = 1
    while True:
        target = folder / (name if number == 1 else f"{Path(name).stem}-{number}{Path(name).suffix}")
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
                return self.reply(200, {
                    "model": model_state(),
                    "models": models(),
                    "projects": projects(),
                    "inbox": str(INBOX),
                    "maxUpload": MAX_UPLOAD,
                    "voice": transcriber.is_installed(),
                })
            if route == "/companion/file":
                return self.send_file(Path(self.argument("path")).expanduser())
            if route == "/companion/vpn":
                return self.reply(200, home.status())
            if route == "/companion/vpn/brief":
                return self.reply(200, home.brief())
            if route == "/companion/vpn/countries":
                try:
                    return self.reply(200, {"countries": home.countries()})
                except (OSError, ValueError):
                    return self.reply(502, {})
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

        def receive_voice(self, length):
            """Keeps the recording and says what it says. One without words isn't kept."""
            if length > MAX_UPLOAD:
                self.close_connection = True
                return self.reply(413, {})
            try:
                path = save_upload(self.argument("name"), self.rfile, length, INBOX / VOICE_NOTES)
            except OSError:
                self.close_connection = True
                return self.reply(500, {})
            text = ""
            try:
                text = transcriber.transcribe(path)
            except (voice.Failure, OSError, subprocess.SubprocessError) as error:
                print(f"voice: {error}", file=sys.stderr, flush=True)
                return self.reply(500, {})
            finally:
                if not text:
                    path.unlink(missing_ok=True)
            return self.reply(200, {"path": str(path) if text else None, "text": text})

        def do_POST(self):
            length = int(self.headers.get("Content-Length") or 0)
            if not self.is_allowed():
                # Nothing of what a stranger sends gets read.
                self.close_connection = True
                return self.reply(401, {})
            route = urlsplit(self.path).path
            if route == "/companion/files":
                return self.receive_file(length)
            if route == "/companion/voice":
                return self.receive_voice(length)
            self.rfile.read(length)
            name = self.argument("name")
            if route == "/companion/folders":
                try:
                    return self.reply(200, make_folder(name))
                except (ValueError, OSError):
                    return self.reply(422, {})
            if route == "/companion/model/start":
                return self.switch(["start", name] if name else ["start"], 260, wanted=True)
            if route == "/companion/model/use":
                return self.switch(["use", name], 260, wanted=None)
            if route == "/companion/model/stop":
                if is_model_in_use():
                    return self.reply(423, {"model": model_state()})
                return self.switch(["stop"], 45, wanted=False)
            if route == "/companion/models/pull":
                return self.answer(run_ai("pull", name, "--background"))
            if route == "/companion/models/remove":
                return self.answer(run_ai("rm", name, timeout=60))
            if route.startswith("/companion/vpn/"):
                return self.change_vpn(route.rsplit("/", 1)[1])
            return self.reply(404, {})

        def change_vpn(self, action):
            """Changes happen in the background; the phone follows them in the status."""
            country, mac, on = self.argument("country").upper(), self.argument("mac").upper(), self.argument("on") == "1"
            if (country and not vpn.valid_country(country)) or (action in ("device", "favorite", "name") and not vpn.valid_mac(mac)):
                return self.reply(422, {})
            if action == "favorite":
                home.set_favorite(mac, on)
                return self.reply(200, home.status())
            if action == "name":
                home.set_name(mac, self.argument("name"))
                return self.reply(200, home.status())
            started = {
                "on": lambda: home.turn_on(country or None),
                "off": home.turn_off,
                "everyone": lambda: home.set_everyone(on),
                "device": lambda: home.set_device(mac, on),
            }.get(action)
            if not started:
                return self.reply(404, {})
            return self.reply(202 if started() else 409, home.status())

        def answer(self, result):
            status = {0: 200, NOT_DOWNLOADED: 404, IN_USE: 423}.get(result.returncode, 500)
            return self.reply(status, {"models": models(), "message": result.stderr.strip()})

        def switch(self, arguments, timeout, wanted):
            if not switching.acquire(blocking=False):
                return self.reply(409, {"model": "starting"})
            try:
                result = run_ai(*arguments, timeout=timeout)
            except subprocess.TimeoutExpired:
                result = None
            finally:
                switching.release()
            if result is not None and result.returncode in (NOT_DOWNLOADED, IN_USE):
                return self.answer(result)
            done = result is not None and result.returncode == 0 and (wanted is None or is_model_ready() == wanted)
            return self.reply(200 if done else 500, {"model": model_state(), "models": models()})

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
    transcriber.stop()


if __name__ == "__main__":
    main()
