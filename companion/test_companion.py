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
        with mock.patch.object(companion, "run_in_shell") as run:
            for method, path in [("GET", "/companion/status"), ("POST", "/companion/model/start"), ("POST", "/companion/model/stop")]:
                self.assertEqual(self.request(method, path, password=None)[0], 401)
                self.assertEqual(self.request(method, path, password="wrong")[0], 401)
            run.assert_not_called()

    def test_reports_the_model(self):
        with mock.patch.object(companion, "projects", return_value=[]):
            for ready, state in [(True, "on"), (False, "off")]:
                with mock.patch.object(companion, "is_model_ready", return_value=ready):
                    self.assertEqual(self.request("GET", "/companion/status"), (200, {"model": state, "projects": [], "inbox": str(companion.INBOX), "maxUpload": companion.MAX_UPLOAD}))

    def test_starting_fails_when_the_model_does_not_come_up(self):
        with mock.patch.object(companion, "run_in_shell") as run, mock.patch.object(companion, "is_model_ready", return_value=False):
            self.assertEqual(self.request("POST", "/companion/model/start")[0], 500)
            run.assert_called_once_with(companion.START, 200)

    def test_one_switch_at_a_time(self):
        with companion.switching, mock.patch.object(companion, "is_model_ready", return_value=False):
            self.assertEqual(self.request("POST", "/companion/model/start"), (409, {"model": "starting"}))

    def test_lists_repositories_and_home(self):
        with tempfile.TemporaryDirectory() as folder:
            for name in ["one/.git", "group/two/.git", "notes"]:
                (Path(folder) / name).mkdir(parents=True)
            with mock.patch.object(companion, "PROJECTS", Path(folder)):
                names = [project["name"] for project in companion.projects()]
        self.assertEqual(sorted(names[:-1]), ["one", "two"])
        self.assertEqual(names[-1], "Inicio")

    def test_the_model_stays_on_while_a_window_uses_it(self):
        with mock.patch.object(companion, "run_in_shell") as run, mock.patch.object(companion, "is_model_in_use", return_value=True):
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


if __name__ == "__main__":
    unittest.main()
