import base64
import http.client
import json
import tempfile
import threading
import unittest
from http.server import ThreadingHTTPServer
from pathlib import Path
from unittest import mock
from urllib.parse import quote

import companion

PASSWORD = "p" * 40


class CompanionTest(unittest.TestCase):
    def setUp(self):
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), companion.make_handler(PASSWORD))
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def request(self, method, path, password=PASSWORD):
        connection = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=5)
        self.addCleanup(connection.close)
        token = base64.b64encode(f"opencode:{password}".encode()).decode()
        connection.request(method, path, headers={"Authorization": f"Basic {token}"} if password else {})
        response = connection.getresponse()
        return response.status, json.loads(response.read())

    def test_nothing_answers_without_the_password(self):
        with mock.patch.object(companion, "run_ai") as run, mock.patch.object(companion, "make_folder") as make:
            routes = [("GET", "/companion/status"), ("POST", "/companion/model/start"), ("POST", "/companion/model/stop"),
                      ("POST", "/companion/model/use?name=a"), ("POST", "/companion/models/pull?name=a"),
                      ("POST", "/companion/models/remove?name=a"), ("POST", "/companion/folders?name=a"), ("POST", "/companion/voice?name=a.m4a")]
            for method, path in routes:
                self.assertEqual(self.request(method, path, password=None)[0], 401)
                self.assertEqual(self.request(method, path, password="wrong")[0], 401)
            run.assert_not_called()
            make.assert_not_called()

    def test_the_vpn_needs_the_password_and_valid_input(self):
        with mock.patch.object(companion, "home") as home:
            home.status.return_value = {"on": False}
            home.turn_on.return_value = True
            for method, path in [("GET", "/companion/vpn"), ("GET", "/companion/vpn/countries"), ("POST", "/companion/vpn/on?country=CA"),
                                 ("POST", "/companion/vpn/off"), ("POST", "/companion/vpn/device?mac=AA-BB-CC-00-00-01&on=1")]:
                self.assertEqual(self.request(method, path, password=None)[0], 401)
            home.turn_on.assert_not_called()
            self.assertEqual(self.request("POST", "/companion/vpn/on?country=Canada")[0], 422)
            self.assertEqual(self.request("POST", "/companion/vpn/device?mac=nope&on=1")[0], 422)
            self.assertEqual(self.request("POST", "/companion/vpn/on?country=ca"), (202, {"on": False}))
            home.turn_on.assert_called_once_with("CA")
            home.set_device.return_value = False
            self.assertEqual(self.request("POST", "/companion/vpn/device?mac=aa-bb-cc-00-00-01&on=0")[0], 409)
            home.set_device.assert_called_once_with("AA-BB-CC-00-00-01", False)
            self.assertEqual(self.request("POST", "/companion/vpn/name?mac=nope&name=Tele")[0], 422)
            self.assertEqual(self.request("POST", "/companion/vpn/name?mac=aa-bb-cc-00-00-01&name=Tele%20sala")[0], 200)
            home.set_name.assert_called_once_with("AA-BB-CC-00-00-01", "Tele sala")

    def test_reports_the_model(self):
        listed = {"default": "a", "running": None, "models": []}
        with mock.patch.object(companion, "projects", return_value=[]), mock.patch.object(companion, "models", return_value=listed), \
                mock.patch.object(companion.transcriber, "is_installed", return_value=True):
            for ready, state in [(True, "on"), (False, "off")]:
                with mock.patch.object(companion, "is_model_ready", return_value=ready):
                    self.assertEqual(self.request("GET", "/companion/status"), (200, {"model": state, "models": listed, "projects": [], "inbox": str(companion.INBOX), "maxUpload": companion.MAX_UPLOAD, "voice": True}))

    def test_starting_fails_when_the_model_does_not_come_up(self):
        with mock.patch.object(companion, "run_ai", return_value=mock.Mock(returncode=0)) as run, \
                mock.patch.object(companion, "is_model_ready", return_value=False), mock.patch.object(companion, "models", return_value=None):
            self.assertEqual(self.request("POST", "/companion/model/start?name=glimmer")[0], 500)
            run.assert_called_once_with("start", "glimmer", timeout=260)

    def test_says_why_a_model_did_not_switch(self):
        with mock.patch.object(companion, "models", return_value=None):
            for code, status in [(companion.NOT_DOWNLOADED, 404), (companion.IN_USE, 423), (1, 500)]:
                with mock.patch.object(companion, "run_ai", return_value=mock.Mock(returncode=code, stderr="Por qué\n")):
                    self.assertEqual(self.request("POST", "/companion/model/use?name=qwen4")[0], status)
                    self.assertEqual(self.request("POST", "/companion/models/remove?name=qwen4")[0], 200 if code == 0 else status)

    def test_downloads_in_the_background(self):
        with mock.patch.object(companion, "run_ai", return_value=mock.Mock(returncode=0, stderr="")) as run, mock.patch.object(companion, "models", return_value=None):
            self.assertEqual(self.request("POST", "/companion/models/pull?name=glimmer")[0], 200)
            run.assert_called_once_with("pull", "glimmer", "--background")

    def test_one_switch_at_a_time(self):
        with companion.switching, mock.patch.object(companion, "is_model_ready", return_value=False):
            self.assertEqual(self.request("POST", "/companion/model/start"), (409, {"model": "starting"}))

    def test_lists_the_workspace_first_then_repositories_and_home(self):
        with tempfile.TemporaryDirectory() as folder:
            for name in ["one/.git", "group/two/.git", "notes", "Respaldo/old/.git", "ai/recetas", "ai/repo/.git"]:
                (Path(folder) / name).mkdir(parents=True)
            with mock.patch.object(companion, "PROJECTS", Path(folder)), mock.patch.object(companion, "WORKSPACE", Path(folder) / "ai"):
                listed = [(project["name"], project["kind"]) for project in companion.projects()]
        self.assertEqual(listed[0], ("ai", "workspace"))
        self.assertEqual(sorted(listed[1:3]), [("recetas", "workspace"), ("repo", "workspace")])
        self.assertEqual(sorted(listed[3:-1]), [("one", "project"), ("two", "project")])
        self.assertEqual(listed[-1], ("Inicio", "home"))

    def test_makes_folders_only_inside_the_workspace(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(companion, "WORKSPACE", Path(folder) / "ai"):
            status, made = self.request("POST", "/companion/folders?name=" + quote("Recetas ñ"))
            self.assertEqual((status, made["name"], made["kind"]), (200, "Recetas ñ", "workspace"))
            self.assertTrue(Path(made["path"]).is_dir())
            self.assertEqual(self.request("POST", "/companion/folders?name=" + quote("Recetas ñ"))[0], 200)
            for name in ["../fuera", "a/b", ".oculta", "", "  "]:
                self.assertEqual(self.request("POST", "/companion/folders?name=" + quote(name, safe=""))[0], 422)
            self.assertEqual(sorted(path.name for path in companion.WORKSPACE.iterdir()), ["Recetas ñ"])

    def test_the_model_stays_on_while_a_window_uses_it(self):
        with mock.patch.object(companion, "run_ai") as run, mock.patch.object(companion, "is_model_in_use", return_value=True):
            self.assertEqual(self.request("POST", "/companion/model/stop")[0], 423)
            run.assert_not_called()

    def test_only_a_known_phone_gets_the_password(self):
        peers = {"a": {"ID": "phone", "TailscaleIPs": ["100.64.0.1"]}, "b": {"ID": "server", "TailscaleIPs": ["100.64.0.2"]}}
        status = mock.Mock(stdout=json.dumps({"Peer": peers}).encode())
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(companion, "PHONES_FILE", Path(folder) / "phones"):
            with mock.patch.object(companion, "computer_name", return_value="Mac"), mock.patch.object(companion.subprocess, "run", return_value=status):
                self.assertEqual(self.pair("100.64.0.1")[0], 403)
                companion.PHONES_FILE.write_text("phone\n")
                self.assertEqual(self.pair("100.64.0.1"), (200, {"name": "Mac", "password": PASSWORD}))
                for address in ["100.64.0.2", "100.64.0.1, 100.64.0.2", "", None]:
                    self.assertEqual(self.pair(address)[0], 403)

    def pair(self, address):
        connection = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=5)
        self.addCleanup(connection.close)
        connection.request("GET", "/companion/pair", headers={"X-Forwarded-For": address} if address is not None else {})
        response = connection.getresponse()
        return response.status, json.loads(response.read())

    def raw(self, method, path, body=None, password=PASSWORD):
        connection = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=5)
        self.addCleanup(connection.close)
        token = base64.b64encode(f"opencode:{password}".encode()).decode()
        connection.request(method, path, body=body, headers={"Authorization": f"Basic {token}"})
        response = connection.getresponse()
        return response.status, response.read()

    def test_files_go_both_ways_and_never_replace_one(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(companion, "INBOX", Path(folder) / "iPhone"):
            content = bytes(range(256)) * 9000
            paths = [json.loads(self.raw("POST", "/companion/files?name=nota%20%C3%B1.pdf", content)[1])["path"] for _ in range(2)]
            self.assertEqual([Path(path).name for path in paths], ["nota ñ.pdf", "nota ñ-2.pdf"])
            self.assertEqual(self.raw("GET", f"/companion/file?path={quote(paths[1])}"), (200, content))

    def test_an_upload_stays_in_its_folder(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(companion, "INBOX", Path(folder) / "iPhone"):
            for name in ["../../fuera.txt", "/etc/fuera.txt", "..", ".fuera.txt", ""]:
                path = Path(json.loads(self.raw("POST", f"/companion/files?name={quote(name, safe='')}", b"x")[1])["path"])
                self.assertEqual(path.parent, companion.INBOX)
                self.assertFalse(path.name.startswith("."))

    def test_files_need_the_password_and_have_to_exist(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(companion, "INBOX", Path(folder) / "iPhone"):
            self.assertEqual(self.raw("POST", "/companion/files?name=a.txt", b"x", password="wrong")[0], 401)
            self.assertFalse(companion.INBOX.exists())
            self.assertEqual(self.raw("GET", "/companion/file?path=/etc/hosts", password="wrong")[0], 401)
            for path in [folder, f"{folder}/nada.txt", "relativo.txt", ""]:
                self.assertEqual(self.raw("GET", f"/companion/file?path={quote(path)}")[0], 404)


    def test_a_voice_note_is_kept_with_what_it_says(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(companion, "INBOX", Path(folder) / "iPhone"), \
                mock.patch.object(companion, "transcriber") as transcriber:
            transcriber.transcribe.return_value = "Prende la luz"
            status, body = self.raw("POST", "/companion/voice?name=nota.m4a", b"audio")
            note = json.loads(body)
            self.assertEqual((status, note["text"]), (200, "Prende la luz"))
            self.assertEqual(Path(note["path"]), companion.INBOX / "Notas de voz" / "nota.m4a")
            self.assertEqual(Path(note["path"]).read_bytes(), b"audio")

    def test_a_note_without_words_or_that_failed_leaves_nothing(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(companion, "INBOX", Path(folder) / "iPhone"), \
                mock.patch.object(companion, "transcriber") as transcriber:
            transcriber.transcribe.return_value = ""
            status, body = self.raw("POST", "/companion/voice?name=nota.m4a", b"audio")
            self.assertEqual((status, json.loads(body)), (200, {"path": None, "text": ""}))
            transcriber.transcribe.side_effect = companion.voice.Failure("off")
            with mock.patch("sys.stderr"):
                self.assertEqual(self.raw("POST", "/companion/voice?name=nota.m4a", b"audio")[0], 500)
            self.assertEqual(list((companion.INBOX / "Notas de voz").iterdir()), [])


if __name__ == "__main__":
    unittest.main()
