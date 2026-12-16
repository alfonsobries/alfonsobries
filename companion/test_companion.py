import base64
import http.client
import json
import tempfile
import threading
import unittest
from http.server import ThreadingHTTPServer
from pathlib import Path
from unittest import mock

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
                    self.assertEqual(self.request("GET", "/companion/status"), (200, {"model": state, "projects": []}))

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


if __name__ == "__main__":
    unittest.main()
