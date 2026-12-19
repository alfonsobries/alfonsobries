"""Puts the house, or some of its devices, behind NordVPN through a TP-Link Deco router.

The Deco app reaches the router over SSH on port 20001, through a tunnel to a
daemon on the router (TMP): small JSON documents in a binary frame, one opcode
each. This does the same with the system's `ssh -W`, so it needs no packages.

The router runs one VPN profile at a time, so every device that uses it goes
out through the same country. Profiles this module makes are named
"NordVPN <country code>"; it reuses them and makes room for new ones.
"""

import base64
import hashlib
import json
import os
import re
import select
import struct
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
import zlib
from pathlib import Path

CONFIG = Path(os.environ.get("COMPANION_CONFIG", str(Path.home() / ".config/alfonsobries-companion")))
SETTINGS_FILE = CONFIG / "vpn.json"
VENDORS_FILE = CONFIG / "manuf"
KNOWN_HOSTS = CONFIG / "deco_known_hosts"
ASKPASS = CONFIG / "deco_askpass"
DECO_KEYCHAIN = os.environ.get("COMPANION_DECO_KEYCHAIN", "alfonsobries-deco")
NORD_KEYCHAIN = os.environ.get("COMPANION_NORD_KEYCHAIN", "alfonsobries-nordvpn")
NORD_API = "https://api.nordvpn.com/v1"
NORD_CONFIG = "https://downloads.nordcdn.com/configs/files/ovpn_udp/servers/{}.udp.ovpn"
# Who made each network card, by the start of its address.
VENDORS_URL = "https://www.wireshark.org/download/automated/data/manuf"

PREFIX = "NordVPN "
# Switching countries takes the router about a minute.
CONNECT_WAIT = 100
STATUS_TTL = 5
UNITS_TTL = 30 * 60
# The router locks its SSH after a few wrong passwords.
LOCKOUT_PAUSE = 15 * 60

READ_CONFIG, WRITE_CONFIG, LOAD_PROFILES, ADD_PROFILE, REMOVE_PROFILES, CLIENTS, UNITS = 0x4370, 0x4371, 0x4372, 0x4373, 0x4374, 0x4012, 0x400F
NAME_LENGTH = 40
LEGAL = re.compile(r"[ ,]+(co\.?,? ?ltd\.?|inc\.?|corp(oration)?\.?|llc|gmbh|ltd\.?|limited|s\.?a\.?|b\.?v\.?|ag|technologies|technology|electronics|international)+[ .,]*$", re.I)
# Names the Deco app offers for its units.
PLACES = {"study": "Estudio", "kitchen": "Cocina", "living_room": "Sala", "bedroom": "Recámara", "master_bedroom": "Recámara principal",
          "kids_room": "Cuarto de los niños", "office": "Oficina", "dining_room": "Comedor", "hallway": "Pasillo", "basement": "Sótano",
          "garage": "Cochera", "attic": "Ático", "bathroom": "Baño", "family_room": "Estancia", "guest_room": "Cuarto de visitas", "lobby": "Entrada"}
MAC = re.compile(r"^([0-9A-F]{2}-){5}[0-9A-F]{2}$")
OURS = re.compile(r"^NordVPN ([A-Z]{2})$")
COUNTRY = re.compile(r"^[A-Z]{2}$")


class RouterError(Exception):
    """The router can't be reached, or refused what was asked."""


class WrongPassword(RouterError):
    pass


class MissingSetup(RouterError):
    pass


def keychain(service):
    """The account and password of a keychain item, or None."""
    found = subprocess.run(["/usr/bin/security", "find-generic-password", "-s", service], capture_output=True, text=True, check=False)
    secret = subprocess.run(["/usr/bin/security", "find-generic-password", "-s", service, "-w"], capture_output=True, text=True, check=False)
    account = re.search(r'"acct"<blob>="([^"]*)"', found.stdout)
    if found.returncode != 0 or secret.returncode != 0 or not account:
        return None
    return account.group(1), secret.stdout.rstrip("\n")


def save_keychain(service, account, password):
    """Through stdin, so the password never shows in the process list."""
    def quote(value):
        return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'

    command = f"add-generic-password -U -s {quote(service)} -a {quote(account)} -w {quote(password)}\n"
    subprocess.run(["/usr/bin/security", "-i"], input=command, capture_output=True, text=True, check=False)


def router_address():
    """The default gateway, which is the main Deco."""
    if os.environ.get("COMPANION_DECO_HOST"):
        return os.environ["COMPANION_DECO_HOST"]
    route = subprocess.run(["/sbin/route", "-n", "get", "default"], capture_output=True, text=True, check=False)
    found = re.search(r"gateway: (\S+)", route.stdout)
    if not found:
        raise RouterError("No default gateway")
    return found.group(1)


def b64(text):
    return base64.b64encode(text.encode()).decode()


def unb64(text):
    try:
        return base64.b64decode(text or "").decode()
    except ValueError:
        return text or ""


class Router:
    """One TMP session over `ssh -W`. Every read has a deadline."""

    def __init__(self, host, email, password, timeout=30):
        self.host, self.email, self.password, self.timeout = host, email, password, timeout
        self.sequence, self.transaction = 1, 0
        self.process = None

    def __enter__(self):
        CONFIG.mkdir(parents=True, exist_ok=True)
        if not ASKPASS.exists():
            ASKPASS.write_text('#!/bin/sh\nprintf "%s\\n" "$DECO_PASSWORD"\n')
            ASKPASS.chmod(0o700)
        environment = {**os.environ, "SSH_ASKPASS": str(ASKPASS), "SSH_ASKPASS_REQUIRE": "force", "DISPLAY": "none", "DECO_PASSWORD": self.password}
        user = hashlib.sha1(self.email.encode()).hexdigest()
        self.process = subprocess.Popen(
            ["/usr/bin/ssh", "-F", "/dev/null", "-p", "20001", "-W", "127.0.0.1:20002",
             # Only the password, once: anything else counts as a wrong attempt.
             "-o", "PubkeyAuthentication=no", "-o", "PreferredAuthentications=password", "-o", "NumberOfPasswordPrompts=1",
             "-o", "IdentityAgent=none", "-o", f"UserKnownHostsFile={KNOWN_HOSTS}", "-o", "StrictHostKeyChecking=accept-new",
             "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=10", "-o", "LogLevel=ERROR", f"{user}@{self.host}"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=environment, bufsize=0,
        )
        try:
            self.call(1)
        except Exception:
            self.__exit__()
            raise
        return self

    def __exit__(self, *_):
        if self.process and self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(5)
            except subprocess.TimeoutExpired:
                self.process.kill()

    def _closed(self):
        try:
            self.process.wait(2)
        except subprocess.TimeoutExpired:
            pass
        reason = (self.process.stderr.read() or b"").decode(errors="replace")
        if "Permission denied" in reason:
            raise WrongPassword(reason.strip())
        raise RouterError(reason.strip() or "The router closed the connection")

    def _read(self, size):
        data = b""
        deadline = time.monotonic() + self.timeout
        output = self.process.stdout.fileno()
        while len(data) < size:
            left = deadline - time.monotonic()
            if left <= 0 or not select.select([output], [], [], left)[0]:
                raise RouterError("The router stopped answering")
            chunk = os.read(output, size - len(data))
            if not chunk:
                self._closed()
            data += chunk
        return data

    def _write(self, data):
        try:
            self.process.stdin.write(data)
        except BrokenPipeError:
            self._closed()

    def _send(self, opcode, kind, body, transaction, offset=0):
        business = struct.pack(">BBHBBHIII", 1, 2, opcode, kind, 0, transaction, zlib.crc32(body) if body else 0, len(body), offset) + body
        head = struct.pack(">BBBBHBBI", 1, 1, 5, 0, len(business), 0, 0, self.sequence)
        self.sequence += 1
        self._write(head + struct.pack(">I", zlib.crc32(head + struct.pack(">I", 0x5A6B7C8D) + business)) + business)

    def _packet(self):
        while True:
            head = self._read(4)
            if head[2] == 4:  # keep-alive, answered in kind
                self._write(bytes([1, 1, 4, 0]))
            elif head[2] == 5:
                rest = self._read(12)
                return self._read(struct.unpack(">H", (head + rest)[4:6])[0])
            elif head[2] != 2:
                raise RouterError(f"Unexpected packet {head[2]}")

    def call(self, opcode, params=None):
        """A read, or a write when there are params. Long answers come in parts."""
        transaction = self.transaction
        self.transaction = (self.transaction + 1) & 0xFFFF
        body = b""
        if opcode != 1:
            document = {"config_version": int(time.time() * 1000)}
            if params is not None:
                document["params"] = params
            body = json.dumps(document, separators=(",", ":")).encode()
        self._send(opcode, 2, body, transaction)
        data = b""
        while True:
            packet = self._packet()
            _, _, answered, _, error, number, _, total, _ = struct.unpack_from(">BBHBBHIII", packet)
            # Notices about clients come on their own; they aren't the answer.
            if number != transaction or answered != opcode:
                continue
            if error:
                raise RouterError(f"Error {error} on {opcode:#06x}")
            data += packet[20:]
            if total == 0 or len(data) >= total:
                break
            self._send(opcode, 4, b"", transaction, len(data))
        if opcode == 1 or not data:
            return data
        document = json.loads(data)
        if document.get("error_code") not in (None, 0):
            raise RouterError(f"Error {document.get('error_code')} on {opcode:#06x}")
        return document.get("result", document)


class NordVPN:
    """Countries and the best server in each, from NordVPN's public API."""

    def __init__(self, fetch=None):
        self.fetch = fetch or self._fetch
        self._countries = None
        self._fetched = 0

    @staticmethod
    def _fetch(url):
        with urllib.request.urlopen(url, timeout=30) as response:
            return response.read()

    def countries(self):
        if self._countries is None or time.time() - self._fetched > 24 * 3600:
            listed = json.loads(self.fetch(f"{NORD_API}/servers/countries"))
            self._countries = sorted(({"code": item["code"], "name": item["name"], "id": item["id"]} for item in listed), key=lambda item: item["name"])
            self._fetched = time.time()
        return self._countries

    def best_server(self, code):
        """The recommended server for a country, and its OpenVPN file."""
        country = next((item for item in self.countries() if item["code"] == code), None)
        if not country:
            raise ValueError(code)
        query = urllib.parse.urlencode({"filters[country_id]": country["id"], "filters[servers_technologies][identifier]": "openvpn_udp", "limit": 1})
        servers = json.loads(self.fetch(f"{NORD_API}/servers/recommendations?{query}"))
        if not servers:
            raise RouterError(f"NordVPN has no server in {code}")
        host = servers[0]["hostname"]
        return host, self.fetch(NORD_CONFIG.format(host))


class Vendors:
    """Who made a device, from Wireshark's list of address prefixes.

    The list is fetched in the background and kept for a month; until it
    arrives, devices just show no maker."""

    def __init__(self, fetch=None, path=None):
        self.fetch = fetch or NordVPN._fetch
        self.path = path or VENDORS_FILE
        self.table = None
        self.loading = threading.Lock()

    def lookup(self, mac):
        if self.table is None:
            self._load()
        digits = mac.replace("-", "").upper()
        for size in (9, 7, 6):
            found = (self.table or {}).get(digits[:size])
            if found:
                return found
        return None

    def _load(self):
        try:
            fresh = time.time() - self.path.stat().st_mtime < 30 * 24 * 3600
            self.table = self._parse(self.path.read_text(errors="replace"))
        except OSError:
            fresh = False
        if not fresh and self.loading.acquire(blocking=False):
            threading.Thread(target=self._download, daemon=True).start()

    def _download(self):
        try:
            text = self.fetch(VENDORS_URL).decode("utf-8", "replace")
            table = self._parse(text)
            if table:
                CONFIG.mkdir(parents=True, exist_ok=True)
                self.path.write_text(text)
                self.table = table
        except (OSError, ValueError) as error:
            print(f"Vendor list failed: {error!r}", file=sys.stderr, flush=True)
        finally:
            self.loading.release()

    @staticmethod
    def _parse(text):
        """Lines like "24:0A:C4<tab>Espressif<tab>Espressif Inc." or a /28 or /36 range."""
        table = {}
        for line in text.splitlines():
            parts = line.split("\t")
            if len(parts) < 2 or line.startswith("#"):
                continue
            prefix, _, bits = parts[0].strip().partition("/")
            digits = prefix.replace(":", "").replace("-", "").upper()
            size = int(bits) // 4 if bits.isdigit() else 6
            name = LEGAL.sub("", (parts[2] if len(parts) > 2 and parts[2].strip() else parts[1]).strip()).strip(" ,.")
            if name and len(digits) >= size:
                table[digits[:size]] = name
        return table


def private_address(mac):
    """Phones and laptops make up an address per network; it says nothing of the maker."""
    return mac[1:2].upper() in "26AE"


def place(unit):
    if unit.get("nickname") == "custom":
        return unb64(unit.get("custom_nickname")) or None
    nickname = unit.get("nickname") or ""
    return PLACES.get(nickname, nickname.replace("_", " ").capitalize() or None)


def connection(client):
    if client.get("wire_type") == "wired":
        return "cable"
    bands = (client.get("linked_device_info") or {}).get("connection_type") or []
    return {"band2_4": "2.4 GHz", "band5": "5 GHz", "band5_1": "5 GHz", "band5_2": "5 GHz", "band6": "6 GHz"}.get(bands[0] if bands else "", "wifi")


def signal(client):
    levels = ((client.get("linked_device_info") or {}).get("signal_level") or {}).values()
    best = max((level for level in levels if isinstance(level, int)), default=0)
    return best or None


class Home:
    """What the phone asks for. One change at a time, done in the background."""

    def __init__(self, router=None, nord=None, vendors=None):
        self.open_router = router or self._open_router
        self.nord = nord or NordVPN()
        self.vendors = vendors or Vendors()
        # One session with the router at a time.
        self.lock = threading.Lock()
        self.starting = threading.Lock()
        self.changing = None
        # Whether the router answers: ok, setup, password or unreachable.
        self.reach = "unknown"
        # Why the last change didn't happen.
        self.problem = None
        self.paused_until = 0
        self.tunnel_on = False
        self.units, self.units_at = None, 0
        self.cached = None
        self.cached_at = 0

    def _open_router(self):
        found = keychain(DECO_KEYCHAIN)
        if not found:
            raise MissingSetup("No Deco credentials in the keychain")
        return Router(router_address(), *found)

    def _session(self):
        if time.time() < self.paused_until:
            raise WrongPassword("Paused after a wrong password")
        return self.open_router()

    def _failed(self, error):
        if isinstance(error, WrongPassword):
            self.reach = "password"
            # Only a refusal from the router starts a pause; asking during one doesn't stretch it.
            if time.time() >= self.paused_until:
                self.paused_until = time.time() + LOCKOUT_PAUSE
        elif isinstance(error, MissingSetup):
            self.reach = "setup"
        else:
            self.reach = "unreachable"

    # Reading

    def settings(self):
        """Favorites and the names given in the app; the router's own names stay as they are."""
        try:
            saved = json.loads(SETTINGS_FILE.read_text())
        except (OSError, ValueError):
            saved = {}
        return {"favorites": set(saved.get("favorites", [])), "names": dict(saved.get("names", {}))}

    def _save(self, settings):
        CONFIG.mkdir(parents=True, exist_ok=True)
        SETTINGS_FILE.write_text(json.dumps({"favorites": sorted(settings["favorites"]), "names": settings["names"]}, ensure_ascii=False))

    def _units(self, router):
        """The Decos rarely change, and asking for them takes the router seconds."""
        if self.units is None or time.time() - self.units_at > UNITS_TTL:
            try:
                listed = router.call(UNITS).get("device_list") or []
            except RouterError:
                return self.units or {}
            self.units, self.units_at = {unit.get("device_id"): place(unit) for unit in listed}, time.time()
        return self.units

    @staticmethod
    def _summary(config):
        setting = config.get("server_setting") or {}
        name = unb64(setting.get("name"))
        enabled = bool(config.get("enable"))
        return {
            "on": enabled,
            "state": "off" if not enabled else ("connected" if setting.get("status") == "connected" else "connecting"),
            "country": country_of(name),
            "profile": name or None,
            "everyone": (config.get("client_access") or {}).get("type") == "all",
        }

    def brief(self):
        """On, state, country and mode without the devices: the router lists them slowly."""
        if not (self.changing or (self.cached and time.time() - self.cached_at < STATUS_TTL)):
            with self.lock:
                try:
                    with self._session() as router:
                        summary = self._summary(router.call(READ_CONFIG))
                    self.cached = {**(self.cached or {"devices": []}), **summary}
                    self.reach = "ok"
                except RouterError as error:
                    self._failed(error)
        return {key: value for key, value in self._report().items() if key != "devices"}

    def _read(self, router):
        config = router.call(READ_CONFIG)
        clients = router.call(CLIENTS)
        clients = clients.get("client_list", []) if isinstance(clients, dict) else clients or []
        access = config.get("client_access") or {}
        chosen = set(access.get("client_list") or [])
        settings = self.settings()
        favorites, names = settings["favorites"], settings["names"]
        units = self._units(router)
        devices = [
            self._device(client, client["mac"] in chosen, client["mac"] in favorites, names.get(client["mac"]), units)
            for client in clients
            if client.get("mac") and (client.get("online") or client["mac"] in chosen or client["mac"] in favorites)
        ]
        devices.sort(key=lambda device: (not device["favorite"], not device["online"], device["name"].lower()))
        return {**self._summary(config), "devices": devices}

    def _device(self, client, vpn, favorite, given, units):
        mac = client["mac"]
        original = unb64(client.get("name")) or mac
        unit = (client.get("linked_device_info") or {}).get("device_id")
        return {
            "mac": mac, "name": given or original, "router_name": original, "kind": client.get("client_type") or "other",
            "online": bool(client.get("online")), "vpn": vpn, "favorite": favorite,
            "ip": client.get("ip") or None, "connection": connection(client), "signal": signal(client) if client.get("wire_type") != "wired" else None,
            "place": units.get(unit), "private": private_address(mac), "maker": None if private_address(mac) else self.vendors.lookup(mac),
        }

    def status(self):
        """The last one read, if it is recent or a change is underway."""
        if self.changing or (self.cached and time.time() - self.cached_at < STATUS_TTL):
            return self._report()
        with self.lock:
            try:
                with self._session() as router:
                    self._remember(self._read(router))
            except RouterError as error:
                self._failed(error)
        return self._report()

    def _remember(self, status):
        self.cached, self.cached_at = status, time.time()
        self.reach = "ok"

    def _report(self):
        empty = {"on": False, "state": "unknown", "country": None, "profile": None, "everyone": False, "devices": []}
        return {**(self.cached or empty), "reach": self.reach, "changing": self.changing, "problem": self.problem}

    def countries(self):
        return [{"code": item["code"], "name": item["name"]} for item in self.nord.countries()]

    # Changing

    def start(self, kind, work):
        """Runs a change in the background; False while another one is running."""
        with self.starting:
            if self.changing:
                return False
            self.changing = kind
            self.problem = None

        def run():
            try:
                with self.lock:
                    work()
            except (RouterError, OSError, ValueError, KeyError) as error:
                print(f"VPN {kind} failed: {error!r}", file=sys.stderr, flush=True)
                if isinstance(error, RouterError):
                    self._failed(error)
                self.problem = "failed"
            finally:
                self.changing = None

        threading.Thread(target=run, daemon=True).start()
        return True

    def turn_on(self, country=None):
        return self.start("country" if country else "on", lambda: self._turn_on(country))

    def turn_off(self):
        return self.start("off", lambda: self._write({"enable": False}))

    def set_everyone(self, everyone):
        return self.start("devices", lambda: self._write({"client_access": {"type": "all" if everyone else "list"}}))

    def set_device(self, mac, on):
        key = "add_client_list" if on else "remove_client_list"
        return self.start("devices", lambda: self._write_access(key, mac))

    def set_favorite(self, mac, on):
        settings = self.settings()
        (settings["favorites"].add if on else settings["favorites"].discard)(mac)
        self._save(settings)
        self._touch(mac, favorite=on)

    def set_name(self, mac, name):
        """An empty name goes back to the router's."""
        name = " ".join(name.split())[:NAME_LENGTH]
        settings = self.settings()
        if name:
            settings["names"][mac] = name
        else:
            settings["names"].pop(mac, None)
        self._save(settings)
        for device in (self.cached or {}).get("devices", []):
            if device["mac"] == mac:
                device["name"] = name or device["router_name"]

    def _touch(self, mac, **changes):
        for device in (self.cached or {}).get("devices", []):
            if device["mac"] == mac:
                device.update(changes)

    def _write(self, params):
        with self._session() as router:
            router.call(WRITE_CONFIG, params)
            self._remember(self._read(router))

    def _write_access(self, key, mac):
        with self._session() as router:
            # Without the current mode the router would switch to the list.
            mode = (router.call(READ_CONFIG).get("client_access") or {}).get("type") or "list"
            router.call(WRITE_CONFIG, {"client_access": {"type": mode, key: [mac]}})
            self._remember(self._read(router))

    def _turn_on(self, country):
        """A busy router can drop the session; once is tried again. Once the
        tunnel is on, a failure turns it off: a dead tunnel would leave the
        house without internet, and the phone without a way to reach the Mac."""
        self.tunnel_on = False
        for attempt in (1, 2):
            try:
                return self._switch(country)
            except (WrongPassword, MissingSetup):
                raise
            except RouterError as error:
                print(f"VPN switch attempt {attempt} failed: {error!r}", file=sys.stderr, flush=True)
                if self.tunnel_on:
                    self._turn_off_safely()
                    raise
                if attempt == 2:
                    raise

    def _turn_off_safely(self):
        try:
            with self._session() as router:
                router.call(WRITE_CONFIG, {"enable": False})
                self._remember(self._read(router))
        except RouterError as error:
            print(f"VPN could not be turned off: {error!r}", file=sys.stderr, flush=True)

    def _switch(self, country):
        with self._session() as router:
            self._remember(self._read(router))
            profiles = router.call(LOAD_PROFILES)
            listed = profiles.get("server_list") or []
            active = (router.call(READ_CONFIG).get("server_setting") or {}).get("id")
            if not country:
                # Turning on without a country keeps the last one; one of ours gets a fresh server if it fails.
                current = next((profile for profile in listed if profile["id"] == active), None)
                country = country_of(unb64((current or {}).get("name")))
            if country:
                mine = next((profile for profile in listed if unb64(profile.get("name")) == PREFIX + country), None)
                chosen = mine["id"] if mine else self._add_profile(router, profiles, country, keep=active)
            else:
                mine, chosen = True, active
            if not chosen:
                raise ValueError("No country chosen")
            self.tunnel_on = True
            router.call(WRITE_CONFIG, {"enable": True, "server_setting": {"id": chosen}})
            if self._wait(router):
                return
            if country and mine:
                # NordVPN retires servers; a fresh one usually fixes it.
                router.call(REMOVE_PROFILES, {"vpn_server_list": [chosen]})
                chosen = self._add_profile(router, router.call(LOAD_PROFILES), country, keep=None)
                router.call(WRITE_CONFIG, {"enable": True, "server_setting": {"id": chosen}})
                if self._wait(router):
                    return
            # A tunnel that never comes up leaves the house without internet.
            router.call(WRITE_CONFIG, {"enable": False})
            self._remember(self._read(router))
            self.problem = "no-connection"

    def _wait(self, router):
        deadline = time.time() + CONNECT_WAIT
        while time.time() < deadline:
            time.sleep(5)
            status = self._read(router)
            self._remember(status)
            if status["state"] == "connected":
                return True
        return False

    def _add_profile(self, router, profiles, country, keep):
        listed = list(profiles.get("server_list") or [])
        username, password = self._nord_credentials(listed)
        host, file = self.nord.best_server(country)
        room = int(profiles.get("max_count") or 6)
        # Ours go first; the router's own only when there is no other room.
        spare = sorted((profile for profile in listed if profile["id"] != keep), key=lambda profile: not country_of(unb64(profile.get("name"))))
        while len(listed) >= room and spare:
            gone = spare.pop(0)
            router.call(REMOVE_PROFILES, {"vpn_server_list": [gone["id"]]})
            listed.remove(gone)
        added = router.call(ADD_PROFILE, {
            "type": "openvpn", "name": b64(PREFIX + country), "username": b64(username), "password": b64(password),
            "cert": base64.b64encode(file).decode(), "md5": hashlib.md5(file).hexdigest(), "filename": b64(f"{host}.udp.ovpn"),
        })
        return added["id"]

    def _nord_credentials(self, profiles):
        """NordVPN's service credentials, kept in the keychain the first time a profile has them."""
        found = keychain(NORD_KEYCHAIN)
        if found:
            return found
        for profile in profiles:
            if profile.get("type") == "openvpn" and profile.get("username") and profile.get("password"):
                username, password = unb64(profile["username"]), unb64(profile["password"])
                save_keychain(NORD_KEYCHAIN, username, password)
                return username, password
        raise RouterError("No NordVPN credentials")


def country_of(name):
    """The country of a profile this module made; None for any other."""
    found = OURS.match(name or "")
    return found.group(1) if found else None


def valid_mac(value):
    return bool(MAC.match(value or ""))


def valid_country(value):
    return bool(COUNTRY.match(value or ""))
