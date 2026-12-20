import base64
import hashlib
import json
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

import vpn

TV = "A0-BB-CC-00-00-01"
PHONE = "AA-BB-CC-00-00-02"
OLD = "AA-BB-CC-00-00-03"
FILE = b"client\nremote 192.0.2.10 1194\n"


def b64(text):
    return base64.b64encode(text.encode()).decode()


class FakeRouter:
    """The router's VPN state, changed the way the Deco changes it."""

    def __init__(self):
        self.config = {"enable": False, "client_access": {"type": "list", "client_list": [PHONE]},
                       "server_setting": {"id": "0", "name": b64("Old"), "status": "disconnected", "type": "openvpn"}}
        self.profiles = [{"id": "0", "name": b64("Old"), "type": "openvpn", "username": b64("nord-user"), "password": b64("nord-pass")}]
        self.clients = [
            {"mac": TV, "name": b64("Sala TV"), "client_type": "entertainment", "online": True, "ip": "192.0.2.20", "wire_type": "wireless",
             "linked_device_info": {"device_id": "UNIT-2", "connection_type": ["band5"], "signal_level": {"band5": 3, "band2_4": 0}}},
            {"mac": PHONE, "name": b64("Phone"), "client_type": "phone", "online": False},
            {"mac": OLD, "name": b64("Gone"), "client_type": "pc", "online": False},
        ]
        self.connects = True
        # (opcode, enabled) pairs that lose the session once each.
        self.drops = []
        self.calls = []
        self.sessions = 0

    def __call__(self):
        self.sessions += 1
        return self

    def __enter__(self):
        return self

    def __exit__(self, *_):
        pass

    def call(self, opcode, params=None):
        self.calls.append((opcode, params))
        if self.drops and (opcode, self.config["enable"]) == self.drops[0]:
            self.drops.pop(0)
            raise vpn.RouterError("The router stopped answering")
        if opcode == vpn.READ_CONFIG:
            return json.loads(json.dumps(self.config))
        if opcode == vpn.UNITS:
            return {"device_list": [{"device_id": "UNIT-1", "nickname": "study"}, {"device_id": "UNIT-2", "nickname": "custom", "custom_nickname": b64("Recámara niños")}]}
        if opcode == vpn.CLIENTS:
            return {"client_list": self.clients}
        if opcode == vpn.LOAD_PROFILES:
            return {"max_count": 3, "server_list": json.loads(json.dumps(self.profiles))}
        if opcode == vpn.ADD_PROFILE:
            new = {"id": str(max(int(p["id"]) for p in self.profiles) + 1 if self.profiles else 0), **params}
            self.profiles.append(new)
            return {"id": new["id"]}
        if opcode == vpn.REMOVE_PROFILES:
            self.profiles = [p for p in self.profiles if p["id"] not in params["vpn_server_list"]]
            return {}
        if opcode == vpn.WRITE_CONFIG:
            access = params.get("client_access")
            if access:
                listed = self.config["client_access"]["client_list"]
                listed += [mac for mac in access.get("add_client_list", []) if mac not in listed]
                self.config["client_access"]["client_list"] = [mac for mac in listed if mac not in access.get("remove_client_list", [])]
                self.config["client_access"]["type"] = access["type"]
            if "server_setting" in params:
                chosen = next(p for p in self.profiles if p["id"] == params["server_setting"]["id"])
                self.config["server_setting"] = {"id": chosen["id"], "name": chosen["name"], "type": "openvpn", "status": "disconnected"}
            if "enable" in params:
                self.config["enable"] = params["enable"]
            if self.config["enable"]:
                self.config["server_setting"]["status"] = "connected" if self.connects else "connecting"
            return {}
        raise AssertionError(hex(opcode))

    def writes(self):
        return [params for opcode, params in self.calls if opcode == vpn.WRITE_CONFIG]


class FakeVendors:
    def lookup(self, mac):
        return "Samsung Electronics" if mac == TV else None


class FakeNord:
    def __init__(self):
        self.asked = []

    def countries(self):
        return [{"code": "CA", "name": "Canada", "id": 38}, {"code": "US", "name": "United States", "id": 228}]

    def best_server(self, code):
        self.asked.append(code)
        return f"{code.lower()}100.example", FILE


class HomeTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        for name, value in [("CONFIG", Path(folder.name)), ("SETTINGS_FILE", Path(folder.name) / "vpn.json"), ("CONNECT_WAIT", 0.05)]:
            patcher = mock.patch.object(vpn, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        for name, value in [("sleep", lambda _: None)]:
            patcher = mock.patch.object(vpn.time, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        self.keychain = {}
        patcher = mock.patch.object(vpn, "keychain", side_effect=lambda service: self.keychain.get(service))
        patcher.start()
        self.addCleanup(patcher.stop)
        patcher = mock.patch.object(vpn, "save_keychain", side_effect=lambda service, account, password: self.keychain.__setitem__(service, (account, password)))
        patcher.start()
        self.addCleanup(patcher.stop)
        self.router = FakeRouter()
        self.nord = FakeNord()
        self.home = vpn.Home(router=self.router, nord=self.nord, vendors=FakeVendors())

    def finish(self):
        deadline = time.monotonic() + 5
        while self.home.changing and time.monotonic() < deadline:
            time.sleep(0.01)
        self.assertIsNone(self.home.changing)

    def test_tells_what_each_device_is(self):
        tv = next(d for d in self.home.status()["devices"] if d["mac"] == TV)
        self.assertEqual({k: tv[k] for k in ("ip", "connection", "signal", "place", "maker", "private")},
                         {"ip": "192.0.2.20", "connection": "5 GHz", "signal": 3, "place": "Recámara niños", "maker": "Samsung Electronics", "private": False})

    def test_a_given_name_replaces_the_routers_until_cleared(self):
        self.home.set_name(TV, "  Tele   de la sala ")
        self.home.cached = None
        tv = next(d for d in self.home.status()["devices"] if d["mac"] == TV)
        self.assertEqual((tv["name"], tv["router_name"]), ("Tele de la sala", "Sala TV"))
        self.home.set_name(TV, "")
        self.home.cached = None
        self.assertEqual(next(d for d in self.home.status()["devices"] if d["mac"] == TV)["name"], "Sala TV")

    def test_lists_online_chosen_and_favorite_devices(self):
        self.home.set_favorite(OLD, True)
        status = self.home.status()
        self.assertEqual([(d["name"], d["online"], d["vpn"], d["favorite"]) for d in status["devices"]],
                         [("Gone", False, False, True), ("Sala TV", True, False, False), ("Phone", False, True, False)])
        self.assertEqual((status["on"], status["state"], status["everyone"], status["reach"]), (False, "off", False, "ok"))

    def test_a_new_country_gets_a_profile_from_nordvpn(self):
        self.assertTrue(self.home.turn_on("CA"))
        self.finish()
        added = self.router.profiles[-1]
        self.assertEqual(base64.b64decode(added["name"]).decode(), "NordVPN CA")
        self.assertEqual(base64.b64decode(added["cert"]), FILE)
        self.assertEqual(added["md5"], hashlib.md5(FILE).hexdigest())
        self.assertEqual(base64.b64decode(added["username"]).decode(), "nord-user")
        self.assertEqual(self.keychain[vpn.NORD_KEYCHAIN], ("nord-user", "nord-pass"))
        status = self.home.status()
        self.assertEqual((status["on"], status["state"], status["country"], status["problem"]), (True, "connected", "CA", None))

    def test_a_country_already_there_is_reused(self):
        self.home.turn_on("CA")
        self.finish()
        self.home.turn_on("US")
        self.finish()
        self.home.turn_on("CA")
        self.finish()
        self.assertEqual(self.nord.asked, ["CA", "US"])
        self.assertEqual(self.home.status()["country"], "CA")

    def test_room_is_made_from_its_own_profiles_first(self):
        self.router.profiles.append({"id": "1", "name": b64("NordVPN JP"), "type": "openvpn"})
        self.router.profiles.append({"id": "2", "name": b64("NordVPN MX"), "type": "openvpn"})
        self.router.config["server_setting"]["id"] = "2"
        self.home.turn_on("CA")
        self.finish()
        names = [base64.b64decode(p["name"]).decode() for p in self.router.profiles]
        self.assertEqual(names, ["Old", "NordVPN MX", "NordVPN CA"])

    def test_a_tunnel_that_never_connects_is_turned_off(self):
        self.router.connects = False
        self.home.turn_on("CA")
        self.finish()
        self.home.turn_on("CA")
        self.finish()
        self.assertFalse(self.router.config["enable"])
        self.assertEqual(self.home.status()["problem"], "no-connection")
        # A reused profile gets one fresh server before giving up.
        self.assertEqual(self.nord.asked, ["CA", "CA"])

    def test_a_device_change_keeps_the_mode(self):
        self.router.config["client_access"]["type"] = "all"
        self.home.set_device(TV, True)
        self.finish()
        self.assertEqual(self.router.writes()[-1], {"client_access": {"type": "all", "add_client_list": [TV]}})
        self.home.set_device(PHONE, False)
        self.finish()
        self.assertEqual(self.router.config["client_access"]["client_list"], [TV])

    def test_the_whole_house_and_off(self):
        self.home.set_everyone(True)
        self.finish()
        self.assertTrue(self.home.status()["everyone"])
        self.home.turn_off()
        self.finish()
        self.assertEqual(self.router.writes()[-1], {"enable": False})

    def test_one_change_at_a_time(self):
        self.home.changing = "country"
        self.assertFalse(self.home.turn_off())

    def test_a_wrong_password_is_not_tried_again(self):
        attempts = []

        def refuse():
            attempts.append(1)
            raise vpn.WrongPassword("Permission denied")

        home = vpn.Home(router=refuse, nord=self.nord)
        self.assertEqual(home.status()["reach"], "password")
        self.assertEqual(home.status()["reach"], "password")
        self.assertEqual(len(attempts), 1)

    def test_a_session_lost_with_the_tunnel_on_turns_it_off(self):
        self.router.drops = [(vpn.CLIENTS, True)]
        self.home.turn_on("CA")
        self.finish()
        self.assertFalse(self.router.config["enable"])
        self.assertEqual(self.home.status()["problem"], "failed")

    def test_a_session_lost_before_the_tunnel_is_tried_again(self):
        self.router.drops = [(vpn.LOAD_PROFILES, False)]
        self.home.turn_on("CA")
        self.finish()
        status = self.home.status()
        self.assertEqual((status["state"], status["problem"]), ("connected", None))

    def test_the_pause_after_a_wrong_password_ends(self):
        attempts = []

        def refuse():
            attempts.append(1)
            raise vpn.WrongPassword("Permission denied")

        home = vpn.Home(router=refuse, nord=self.nord)
        now = 1000.0
        with mock.patch.object(vpn.time, "time", side_effect=lambda: now):
            home.status()
            for minute in range(14):
                now += 60
                home.status()
            self.assertEqual(len(attempts), 1)
            now += 120
            home.status()
            self.assertEqual(len(attempts), 2)

    def test_only_its_exact_names_count_as_its_own(self):
        self.router.profiles.append({"id": "1", "name": b64("NordVPN CA ca2244"), "type": "openvpn"})
        self.router.profiles.append({"id": "2", "name": b64("NordVPN MX"), "type": "openvpn"})
        self.router.config["server_setting"]["name"] = b64("NordVPN CA ca2244")
        self.assertIsNone(self.home.status()["country"])
        self.home.turn_on("US")
        self.finish()
        names = [base64.b64decode(p["name"]).decode() for p in self.router.profiles]
        self.assertEqual(names, ["Old", "NordVPN CA ca2244", "NordVPN US"])

    def test_the_brief_status_skips_the_devices(self):
        self.router.config["enable"] = True
        self.router.config["server_setting"]["status"] = "connected"
        brief = self.home.brief()
        self.assertEqual((brief["on"], brief["state"], brief["reach"]), (True, "connected", "ok"))
        self.assertNotIn("devices", brief)
        self.assertNotIn(vpn.CLIENTS, [opcode for opcode, _ in self.router.calls])

    def test_turning_on_without_a_country_keeps_ours_and_renews_it_if_it_fails(self):
        self.home.turn_on("CA")
        self.finish()
        self.home.turn_off()
        self.finish()
        self.router.connects = False
        self.home.turn_on(None)
        self.finish()
        self.assertEqual(self.nord.asked, ["CA", "CA"])

    def test_without_an_account_it_asks_for_setup(self):
        home = vpn.Home(nord=self.nord)
        self.assertEqual(home.status()["reach"], "setup")


class RouterTest(unittest.TestCase):
    def test_frames_match_the_router(self):
        router = vpn.Router("192.0.2.1", "a@example.com", "x")
        sent = []
        router._write = sent.append
        router._send(0x4370, 2, b'{"a":1}', 7)
        packet = sent[0]
        self.assertEqual(packet[:4], bytes([1, 1, 5, 0]))
        self.assertEqual(int.from_bytes(packet[4:6], "big"), 20 + 7)
        self.assertEqual(int.from_bytes(packet[18:20], "big"), 0x4370)
        self.assertEqual(int.from_bytes(packet[22:24], "big"), 7)


if __name__ == "__main__":
    unittest.main()


class VendorsTest(unittest.TestCase):
    def test_reads_every_prefix_size_and_spots_private_addresses(self):
        table = vpn.Vendors._parse("# comment\n24:0A:C4\tEspressif\tEspressif Inc.\n70:B3:D5:12:30:00/36\tSmall\tSmall Maker\nFC:FB:FB\tCisco\n")
        vendors = vpn.Vendors(fetch=lambda url: b"", path=Path("/nonexistent"))
        vendors.table = table
        self.assertEqual(vendors.lookup("24-0A-C4-11-22-33"), "Espressif")
        self.assertEqual(vendors.lookup("70-B3-D5-12-3F-00"), "Small Maker")
        self.assertEqual(vendors.lookup("FC-FB-FB-00-00-01"), "Cisco")
        self.assertIsNone(vendors.lookup("00-11-22-33-44-55"))
        self.assertTrue(vpn.private_address("D2-A6-AF-88-6B-83"))
        self.assertFalse(vpn.private_address("BC-89-C1-DF-D4-CE"))
