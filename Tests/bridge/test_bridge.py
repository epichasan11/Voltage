#!/usr/bin/env python3
"""Tests for the VoltageBridge server, syntax check, shim and MCP client."""
from __future__ import annotations

import json
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BRIDGE_DIR = ROOT / "bridge"
if str(BRIDGE_DIR) not in sys.path:
    sys.path.insert(0, str(BRIDGE_DIR))
if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import fake_studio_mcp  # noqa: E402
from voltage_bridge import (  # noqa: E402
    BridgeState,
    VoltageBridgeServer,
    detect_running_state,
    parse_wrapper_output,
    wrap_code,
)
from voltage_mcp import StudioMcpClient  # noqa: E402
from voltage_syntax import check_syntax  # noqa: E402


class SyntaxCheckTests(unittest.TestCase):
    def test_valid_luau(self):
        source = '''
-- comment with (unbalanced bracket
local Players = game:GetService("Players")
local function greet(name: string): string
    if name == "x" then
        return "hi " .. name
    elseif name == "y" then
        for i = 1, 3 do
            print(i, {1, 2, 3})
        end
    end
    return [[long
string with ( ]]
end
local t = { a = 1, b = function() return `hello {t.a}` end }
repeat
    task.wait()
until true
print(greet("Volt"))
'''
        self.assertIsNone(check_syntax(source))

    def test_unclosed_paren(self):
        issue = check_syntax("print((1 + 2)\n")
        self.assertIsNotNone(issue)
        self.assertIn("Nicht geschlossenes '('", issue.message)

    def test_unclosed_string(self):
        issue = check_syntax('print("hello)\n')
        self.assertIsNotNone(issue)
        self.assertIn("String", issue.message)

    def test_missing_end(self):
        issue = check_syntax("if true then\n  print('x')\n")
        self.assertIsNotNone(issue)
        self.assertIn("end", issue.message.lower())

    def test_unexpected_end(self):
        issue = check_syntax("print('x')\nend\n")
        self.assertIsNotNone(issue)

    def test_repeat_until(self):
        self.assertIsNone(check_syntax("repeat\n  x = x + 1\nuntil x > 3\n"))
        issue = check_syntax("repeat\n  x = 1\nend\n")
        self.assertIsNotNone(issue)

    def test_comments_and_long_strings_ignored(self):
        source = "--[[ function if do ( ]]\nlocal s = [==[ end end ) ]==]\nprint(s)\n"
        self.assertIsNone(check_syntax(source))


class ShimTests(unittest.TestCase):
    def test_shim_contains_marker_and_shims(self):
        shim = (BRIDGE_DIR / "shim.lua").read_text(encoding="utf-8")
        self.assertIn("-- __VOLTAGE_USER_CODE__", shim)
        for token in ("getgenv", "identifyexecutor", "HttpGet", "loadstring", "__voltage_instance"):
            self.assertIn(token, shim)
        wrapped = wrap_code(shim, 'print(game.PlaceId)')
        self.assertIn('print(game.PlaceId)', wrapped)
        self.assertNotIn("-- __VOLTAGE_USER_CODE__", wrapped)

    def test_parse_wrapper_output(self):
        text = "prefix\n__VOLTAGE_BEGIN__\nOUT\tPlaceId 123\nWARN\tcareful\nERROR\tboom\nstack\n__VOLTAGE_END__\ntail"
        found, lines = parse_wrapper_output(text)
        self.assertTrue(found)
        self.assertEqual(lines[0], ("out", "PlaceId 123"))
        self.assertEqual(lines[1], ("warn", "careful"))
        self.assertEqual(lines[2], ("error", "boom"))
        self.assertEqual(lines[3], ("error", "stack"))

    def test_detect_running_state(self):
        self.assertTrue(detect_running_state('{"isRunning": true}'))
        self.assertFalse(detect_running_state('{"is_running": false}'))
        self.assertTrue(detect_running_state('playState: "Running"'))
        self.assertIsNone(detect_running_state("keine Ahnung"))


class McpClientTests(unittest.TestCase):
    def setUp(self):
        self.client = StudioMcpClient(command=[sys.executable, str(Path(__file__).resolve().parent / "fake_studio_mcp.py")])
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.state = BridgeState(data_dir=Path(self.tmp.name), mcp=self.client)
        self.state.start()
        self.server = VoltageBridgeServer(("127.0.0.1", 0), self.state)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.state.stop()

    def url(self, path):
        return "http://127.0.0.1:%d%s" % (self.port, path)

    def request(self, method, path, body=None, expect_error=False):
        data = None if body is None else json.dumps(body).encode("utf-8")
        request = urllib.request.Request(self.url(path), data=data, method=method,
                                         headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=10) as response:
                return response.status, json.loads(response.read().decode("utf-8"))
        except urllib.error.HTTPError as error:
            payload = json.loads(error.read().decode("utf-8"))
            if expect_error:
                return error.code, payload
            raise

    def wait_for_event(self, predicate, timeout=8.0):
        deadline = time.time() + timeout
        since = 0
        while time.time() < deadline:
            payload = self.state.events_since(since, 0.0)
            for event in payload["events"]:
                if predicate(event):
                    return event
                since = max(since, event["seq"])
            payload = self.state.events_since(since, 0.25)
            for event in payload["events"]:
                if predicate(event):
                    return event
                since = max(since, event["seq"])
        self.fail("event not received in time")

    def test_health_and_mcp_discovery(self):
        status, payload = self.request("GET", "/health")
        self.assertEqual(status, 200)
        self.assertEqual(payload["name"], "VoltageBridge")
        # Starting the fake MCP happens lazily on the first execution.
        status, payload = self.request("POST", "/api/execute", {"code": "return 1 + 1", "context": "client", "name": "probe"})
        self.assertEqual(status, 202)
        event = self.wait_for_event(lambda e: e["kind"] == "finished" and e["job_id"] == payload["job_id"])
        self.assertTrue(event["success"])
        status, health = self.request("GET", "/health")
        self.assertTrue(health["mcp"]["available"])
        self.assertTrue(health["mcp"]["connected"])
        self.assertEqual(health["mcp"]["studio_id"], "fake-studio-1")

    def test_syntax_error_rejected_before_dispatch(self):
        status, payload = self.request("POST", "/api/execute", {"code": "if true then\nprint('x')\n", "context": "client"}, expect_error=True)
        self.assertEqual(status, 422)
        self.assertIn("error", payload)
        self.assertIn("line", payload["error"])
        self.assertGreater(payload["error"]["line"], 0)

    def test_plugin_flow(self):
        session = "test-plugin"
        status, poll = self.request("GET", "/plugin/poll?session=%s&place_id=123&name=TestPlace" % session)
        self.assertEqual(status, 200)
        self.assertIsNone(poll["job"])
        status, submission = self.request("POST", "/api/execute", {"code": 'print("hi from plugin")', "context": "plugin", "name": "PluginTest"})
        self.assertEqual(status, 202)
        job_id = submission["job_id"]
        deadline = time.time() + 5
        job = None
        while time.time() < deadline and job is None:
            status, poll = self.request("GET", "/plugin/poll?session=%s&place_id=123&name=TestPlace" % session)
            job = poll.get("job")
            if job is None:
                time.sleep(0.05)
        self.assertIsNotNone(job)
        self.assertEqual(job["id"], job_id)
        self.assertIn('print("hi from plugin")', job["code"])
        self.assertIn("__VOLTAGE_USER_CODE__", (BRIDGE_DIR / "shim.lua").read_text(encoding="utf-8"))
        status, result = self.request("POST", "/plugin/result", {
            "job_id": job_id, "ok": True,
            "output": "\n__VOLTAGE_BEGIN__\nOUT\thi from plugin\n__VOLTAGE_END__\n",
            "duration_ms": 12.5,
        })
        self.assertEqual(status, 200)
        finished = self.wait_for_event(lambda e: e["kind"] == "finished" and e["job_id"] == job_id)
        self.assertTrue(finished["success"])
        self.assertEqual(finished["context"], "plugin")
        outputs = [e["text"] for e in self.state.events_since(0, 0)["events"]
                   if e["kind"] == "output" and e["job_id"] == job_id]
        self.assertEqual(outputs, ["hi from plugin"])

    def test_plugin_error_output(self):
        session = "test-plugin-error"
        self.request("GET", "/plugin/poll?session=%s&place_id=123&name=TestPlace" % session)
        status, submission = self.request("POST", "/api/execute", {"code": "error('boom')", "context": "plugin", "name": "Boom"})
        self.assertEqual(status, 202)
        deadline = time.time() + 5
        job = None
        while time.time() < deadline and job is None:
            _, poll = self.request("GET", "/plugin/poll?session=%s&place_id=123&name=TestPlace" % session)
            job = poll.get("job")
            if job is None:
                time.sleep(0.05)
        self.assertIsNotNone(job)
        self.request("POST", "/plugin/result", {
            "job_id": job["id"], "ok": True,
            "output": "\n__VOLTAGE_BEGIN__\nOUT\tvorher\nERROR\tVoltageBridge: boom\n__VOLTAGE_END__\n",
        })
        finished = self.wait_for_event(lambda e: e["kind"] == "finished" and e["job_id"] == job["id"])
        self.assertFalse(finished["success"])
        self.assertIn("boom", finished["text"])

    def test_client_context_uses_mcp(self):
        status, submission = self.request("POST", "/api/execute", {"code": 'print(game.PlaceId, game:GetService("Players").LocalPlayer.Name)', "context": "client", "name": "ClientProbe"})
        self.assertEqual(status, 202)
        finished = self.wait_for_event(lambda e: e["kind"] == "finished" and e["job_id"] == submission["job_id"])
        self.assertTrue(finished["success"])
        self.assertEqual(finished["context"], "client")
        outputs = [e["text"] for e in self.state.events_since(0, 0)["events"]
                   if e["kind"] == "output" and e["job_id"] == submission["job_id"]]
        self.assertEqual(outputs, ["PlaceId 123", "LocalPlayer TestPlayer"])

    def test_autoexec_runs_on_bootstrap_client_ready(self):
        status, _ = self.request("PUT", "/api/autoexec", {"scripts": [
            {"id": "a1", "name": "AutoClient", "context": "client", "code": 'print("auto client")'},
            {"id": "a2", "name": "AutoServer", "context": "server", "code": 'print("auto server")'},
        ]})
        self.assertEqual(status, 200)
        status, poll = self.request("GET", "/bootstrap/poll?target=server&place_id=123&boot=boot-1&client_ready=0")
        self.assertEqual(status, 200)
        self.assertIsNone(poll["job"])
        status, poll = self.request("GET", "/bootstrap/poll?target=server&place_id=123&boot=boot-1&client_ready=1&client_name=Tester")
        self.assertEqual(status, 200)
        finished = {}
        deadline = time.time() + 8
        while time.time() < deadline and len(finished) < 2:
            for event in self.state.events_since(0, 0)["events"]:
                if event["kind"] == "finished" and event.get("autoexec"):
                    finished[event["context"]] = event
            time.sleep(0.05)
        self.assertIn("client", finished)
        self.assertIn("server", finished)
        self.assertTrue(finished["client"]["success"])
        self.assertTrue(finished["server"]["success"])

    def test_autoexec_validation(self):
        status, payload = self.request("PUT", "/api/autoexec", {"scripts": [
            {"id": "ok", "name": "Ok", "context": "server", "code": "print(1)"},
            {"id": "bad", "name": "Bad", "context": "plugin", "code": "print(2)"},
            {"id": "empty", "name": "Empty", "context": "client", "code": "   "},
        ]})
        self.assertEqual(status, 200)
        self.assertEqual([item["id"] for item in payload["scripts"]], ["ok"])

    def test_events_reset_for_unknown_since(self):
        payload = self.state.events_since(999999, 0)
        self.assertTrue(payload["reset"])
        self.assertEqual(payload["events"], [])


class ServerFlagTests(unittest.TestCase):
    def test_no_mcp_client_error_is_reported(self):
        with tempfile.TemporaryDirectory() as tmp:
            state = BridgeState(data_dir=Path(tmp), mcp=None, plugin_stale=0.2, bootstrap_stale=0.2)
            state.start()
            try:
                server = VoltageBridgeServer(("127.0.0.1", 0), state)
                port = server.server_address[1]
                thread = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
                thread.start()
                try:
                    request = urllib.request.Request("http://127.0.0.1:%d/api/execute" % port,
                                                     data=json.dumps({"code": "print(1)", "context": "client"}).encode(),
                                                     method="POST", headers={"Content-Type": "application/json"})
                    with urllib.request.urlopen(request, timeout=5) as response:
                        job_id = json.loads(response.read().decode())["job_id"]
                    deadline = time.time() + 3
                    finished = None
                    while time.time() < deadline and finished is None:
                        payload = state.events_since(0, 0.1)
                        for event in payload["events"]:
                            if event["kind"] == "finished" and event["job_id"] == job_id:
                                finished = event
                    self.assertIsNotNone(finished)
                    self.assertFalse(finished["success"])
                    self.assertIn("MCP", finished["text"])
                finally:
                    server.shutdown()
                    server.server_close()
            finally:
                state.stop()


if __name__ == "__main__":
    unittest.main()
