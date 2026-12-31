#!/usr/bin/env python3
"""Tests muster gui's server with a stand-in for muster_client's calls: python3 test/gui-test.py"""
import http.client
import json
import os
import sys
import threading
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "app"))
import muster_gui as gui  # noqa: E402

calls = []
gui.muster.nodes = lambda: [{"name": "a"}]
gui.muster.status = lambda: [{"name": "a", "state": "idle"}]
gui.muster.claim = lambda names, job, ttl: calls.append((names, job, ttl)) or names


class Gui(unittest.TestCase):
    def setUp(self):
        calls.clear()
        self.server = gui.Server(0)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def post(self, path, body, token=None, host=None, kind="application/json"):
        c = http.client.HTTPConnection("127.0.0.1", self.server.server_address[1], timeout=5)
        headers = {"Content-Type": kind, "Host": host or self.server.host}
        if token:
            headers["X-Muster-Token"] = token
        c.request("POST", path, json.dumps(body), headers)
        r = c.getresponse()
        answer = r.status, json.loads(r.read())
        c.close()
        return answer

    def test_local_only(self):
        self.assertEqual(self.server.server_address[0], "127.0.0.1")

    def test_code_works_once(self):
        code = self.server.code
        self.assertEqual(self.post("/session", {"code": "wrong"})[0], 403)
        self.assertEqual(self.post("/session", {"code": code}), (200, {"token": self.server.token}))
        self.assertEqual(self.post("/session", {"code": code})[0], 403)
        self.assertEqual(self.post("/session", {"code": None})[0], 403)

    def test_refusals(self):
        t = self.server.token
        self.assertEqual(self.post("/api/status", {})[0], 403)
        self.assertEqual(self.post("/api/status", {}, "nope")[0], 403)
        self.assertEqual(self.post("/api/status", {}, t, host="evil.example")[0], 403)
        self.assertEqual(self.post("/api/status", {}, t, kind="text/plain")[0], 403)
        self.assertEqual(self.post("/api/run", {}, t)[0], 404)
        self.assertEqual(self.post("/api/claim", {"names": ["-f"]}, t)[0], 409)
        self.assertEqual(self.post("/api/claim", {"names": ["a"], "hours": "x"}, t)[0], 409)
        self.assertEqual(calls, [])

    def test_actions(self):
        t = self.server.token
        self.assertEqual(self.post("/api/status", {}, t)[1]["result"][0]["state"], "idle")
        self.assertEqual(self.post("/api/claim", {"names": ["a"], "job": "-j x;y", "hours": 2}, t)[0], 200)
        self.assertEqual(calls, [(["a"], "j xy", 7200)])


if __name__ == "__main__":
    unittest.main()
