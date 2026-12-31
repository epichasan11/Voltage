#!/usr/bin/env python3
"""VoltageBridge: local HTTP bridge between Voltage (iOS), Roblox Studio and
the Studio MCP server.

Endpoints
---------
GET  /health
GET  /api/events?since=<seq>&wait=<seconds>
POST /api/execute                 {"code", "context", "name"?, "timeout_ms"?}
GET  /api/autoexec
PUT  /api/autoexec                {"scripts": [{"id", "name", "context", "code"}]}
GET  /plugin/poll?session=&place_id=&name=
POST /plugin/result               {"job_id", "ok", "output"?, "error"?, "duration_ms"?}
GET  /bootstrap/poll?target=server&place_id=&boot=&client_ready=&client_name=
POST /bootstrap/result
GET  /install/plugin | /install/bootstrap/server | /install/bootstrap/client | /install/shim

Only Python's standard library is used. Run it on the machine that runs
Roblox Studio:  python3 bridge/voltage_bridge.py
"""
from __future__ import annotations

import argparse
import collections
import json
import logging
import os
import re
import sys
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Deque, Dict, List, Optional, Tuple
from urllib.parse import parse_qs, urlparse

BRIDGE_DIR = Path(__file__).resolve().parent
BASE_DIR = BRIDGE_DIR.parent
if str(BRIDGE_DIR) not in sys.path:
    sys.path.insert(0, str(BRIDGE_DIR))

from voltage_mcp import StudioMcpClient, StudioMcpError  # noqa: E402
from voltage_syntax import check_syntax  # noqa: E402

VERSION = "1.1.0"
BEGIN_MARKER = "__VOLTAGE_BEGIN__"
END_MARKER = "__VOLTAGE_END__"
USER_CODE_MARKER = "-- __VOLTAGE_USER_CODE__"
MAX_CODE_BYTES = 512 * 1024
MAX_AUTOEXEC = 40
DEFAULT_TIMEOUT_MS = 30000
MAX_TIMEOUT_MS = 120000
PLUGIN_STALE_SECONDS = 3.0
BOOTSTRAP_STALE_SECONDS = 4.0
EVENTS_KEEP = 4000

LOGGER = logging.getLogger("voltage.bridge")


def _truncate(text: str, limit: int) -> str:
    if len(text) <= limit:
        return text
    return text[: max(0, limit - 1)] + "\u2026"


def load_shim(path: Path) -> str:
    try:
        shim = path.read_text(encoding="utf-8")
    except OSError as exc:
        raise RuntimeError("Shim nicht lesbar (%s): %s" % (path, exc)) from exc
    if USER_CODE_MARKER not in shim:
        raise RuntimeError("Shim enthaelt den Marker %r nicht" % USER_CODE_MARKER)
    return shim


def wrap_code(shim: str, code: str) -> str:
    return shim.replace(USER_CODE_MARKER, code, 1)


def parse_wrapper_output(text: str) -> Tuple[bool, List[Tuple[str, str]]]:
    """Parse the marked output block returned by the shim.

    Returns (found, [(level, text), ...]). Levels: out, warn, error, return.
    """
    if not text:
        return False, []
    start = text.find(BEGIN_MARKER)
    if start < 0:
        return False, []
    end = text.find(END_MARKER, start + len(BEGIN_MARKER))
    if end < 0:
        return False, []
    body = text[start + len(BEGIN_MARKER):end]
    prefixes = (("OUT", "out"), ("WARN", "warn"), ("ERROR", "error"), ("RETURN", "return"), ("INFO", "info"))
    lines: List[Tuple[str, str]] = []
    current = "out"
    for raw in body.splitlines():
        if not raw.strip():
            continue
        matched = False
        for token, level in prefixes:
            prefix = token + "\t"
            if raw.startswith(prefix):
                lines.append((level, raw[len(prefix):]))
                current = level
                matched = True
                break
        if not matched:
            lines.append((current, raw))
    return True, lines


def detect_running_state(text: str) -> Optional[bool]:
    """Best-effort parse of the MCP get_studio_state text."""
    if not text:
        return None
    lowered = text.lower()
    match = re.search(r'"(isrunning|is_running|running|playing|playtestrunning)"\s*:\s*(true|false)', lowered)
    if match:
        return match.group(2) == "true"
    match = re.search(r'"(isplaying|isplayrunning|playrunning)"\s*:\s*(true|false)', lowered)
    if match:
        return match.group(2) == "true"
    match = re.search(r'\b(playstate|play_state|state)\b\s*[:=]\s*"?(running|playing|started|stopped|idle|edit|notrunning|not_running)', lowered)
    if match:
        return match.group(2) in ("running", "playing", "started")
    return None


class BridgeState:
    def __init__(
        self,
        base_dir: Path = BASE_DIR,
        data_dir: Optional[Path] = None,
        mcp: Optional[StudioMcpClient] = None,
        plugin_stale: float = PLUGIN_STALE_SECONDS,
        bootstrap_stale: float = BOOTSTRAP_STALE_SECONDS,
    ) -> None:
        self.base_dir = Path(base_dir)
        self.data_dir = Path(data_dir) if data_dir else Path(os.environ.get("VOLTAGE_BRIDGE_DATA", str(Path.home() / ".voltagebridge")))
        self.data_dir.mkdir(parents=True, exist_ok=True)
        self.mcp = mcp
        self.plugin_stale = plugin_stale
        self.bootstrap_stale = bootstrap_stale
        self.shim = load_shim(self.base_dir / "bridge" / "shim.lua")

        self.lock = threading.RLock()
        self.cond = threading.Condition(self.lock)
        self.jobs: Dict[str, Dict[str, Any]] = {}
        self.events: Deque[Dict[str, Any]] = collections.deque(maxlen=EVENTS_KEEP)
        self.seq = 0
        self.mcp_queue: "collections.deque[str]" = collections.deque()
        self.plugin_queue: "collections.deque[str]" = collections.deque()
        self.bootstrap_queue: "collections.deque[str]" = collections.deque()
        self.plugin_sessions: Dict[str, Dict[str, Any]] = {}
        self.bootstrap_last_seen = 0.0
        self.bootstrap_place = ""
        self.boot_id: Optional[str] = None
        self.boot_client_ready = False
        self.autoexec: List[Dict[str, str]] = []
        self.last_autoexec_trigger = 0.0
        self.autoexec_done_contexts: Dict[str, set] = {}
        self.last_mcp_running: Optional[bool] = None
        self.last_state_poll = 0.0
        self.last_activity = time.time()
        self._stop = threading.Event()
        self._threads: List[threading.Thread] = []
        self._load_autoexec()

    # -- events -----------------------------------------------------------
    def add_event(self, kind: str, text: str = "", level: str = "info", context: str = "bridge",
                  job_id: str = "", name: str = "", success: Optional[bool] = None,
                  duration_ms: Optional[float] = None, autoexec: bool = False) -> Dict[str, Any]:
        with self.cond:
            self.seq += 1
            event: Dict[str, Any] = {
                "seq": self.seq,
                "time": time.time(),
                "kind": kind,
                "text": text,
                "level": level,
                "context": context,
                "job_id": job_id,
                "name": name,
                "autoexec": bool(autoexec),
            }
            if success is not None:
                event["success"] = bool(success)
            if duration_ms is not None:
                event["duration_ms"] = round(float(duration_ms), 2)
            self.events.append(event)
            self.cond.notify_all()
            return event

    def events_since(self, since: int, wait: float) -> Dict[str, Any]:
        with self.cond:
            if since < 0 or since > self.seq:
                return {"events": [], "seq": self.seq, "reset": True}
            if since == self.seq and wait > 0:
                self.cond.wait(timeout=min(wait, 25.0))
            events = [event for event in self.events if event["seq"] > since]
            return {"events": events, "seq": self.seq, "reset": False}

    # -- autoexec persistence ---------------------------------------------
    @property
    def autoexec_path(self) -> Path:
        return self.data_dir / "autoexec.json"

    def _load_autoexec(self) -> None:
        try:
            raw = json.loads(self.autoexec_path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return
        scripts = raw.get("scripts") if isinstance(raw, dict) else raw
        if isinstance(scripts, list):
            self.autoexec = self._clean_autoexec(scripts)

    def _clean_autoexec(self, scripts: Any) -> List[Dict[str, str]]:
        cleaned: List[Dict[str, str]] = []
        seen = set()
        for item in scripts if isinstance(scripts, list) else []:
            if not isinstance(item, dict):
                continue
            context = str(item.get("context", "")).lower()
            code = item.get("code")
            if context not in ("server", "client") or not isinstance(code, str) or not code.strip():
                continue
            if len(code.encode("utf-8", "replace")) > MAX_CODE_BYTES:
                continue
            identity = str(item.get("id") or uuid.uuid4())
            while identity in seen:
                identity = str(uuid.uuid4())
            seen.add(identity)
            cleaned.append({
                "id": identity,
                "name": _truncate(str(item.get("name") or "Autoexec").strip() or "Autoexec", 80),
                "context": context,
                "code": code,
            })
            if len(cleaned) >= MAX_AUTOEXEC:
                break
        return cleaned

    def set_autoexec(self, scripts: Any) -> List[Dict[str, str]]:
        cleaned = self._clean_autoexec(scripts)
        with self.lock:
            self.autoexec = cleaned
            self.autoexec_done_contexts.clear()
        try:
            tmp = self.autoexec_path.with_suffix(".tmp")
            tmp.write_text(json.dumps({"scripts": cleaned}, ensure_ascii=False, indent=1), encoding="utf-8")
            os.replace(tmp, self.autoexec_path)
        except OSError as exc:
            LOGGER.warning("autoexec.json nicht schreibbar: %s", exc)
        return cleaned

    def get_autoexec(self) -> List[Dict[str, str]]:
        with self.lock:
            return [dict(item) for item in self.autoexec]

    # -- jobs -------------------------------------------------------------
    def _mark_started(self, job: Dict[str, Any], backend: str) -> None:
        job["status"] = "running"
        job["backend"] = backend
        job["started"] = time.time()
        self.last_activity = job["started"]
        self.add_event("started", "%s \u2192 %s" % (job["name"], job["context"]), level="info",
                       context=job["context"], job_id=job["id"], name=job["name"], autoexec=job["autoexec"])

    def _finish_error(self, job: Dict[str, Any], message: str, duration_ms: Optional[float] = None) -> None:
        self._complete_job(job["id"], False, "", message, duration_ms)

    def _complete_job(self, job_id: str, ok: bool, output: str, error: str,
                      duration_ms: Optional[float] = None, event_output_only: bool = False) -> None:
        with self.lock:
            job = self.jobs.get(job_id)
            if not job or job["status"] in ("done", "error"):
                return
            now = time.time()
            if duration_ms is None:
                started = job.get("started") or now
                duration_ms = max(0.0, (now - started) * 1000.0)
            found, lines = parse_wrapper_output(output or "")
            errors: List[str] = []
            if found:
                for level, text in lines:
                    self.add_event("output", text, level=level, context=job["context"], job_id=job["id"],
                                   name=job["name"], autoexec=job["autoexec"])
                    if level == "error":
                        errors.append(text)
            else:
                raw_text = (output or "").strip()
                if raw_text:
                    for line in raw_text.splitlines():
                        if not line.strip():
                            continue
                        self.add_event("output", line, level="out" if ok else "error", context=job["context"],
                                       job_id=job["id"], name=job["name"], autoexec=job["autoexec"])
                    if not ok:
                        errors.append(raw_text)
            if not ok:
                error_text = (error or "").strip()
                if error_text and error_text not in errors:
                    errors.append(error_text)
                if not errors:
                    errors.append("Ausfuehrung fehlgeschlagen")
            if error and not found and ok and error.strip():
                errors.append(error.strip())
            success = bool(ok) and not errors
            if success:
                message = "OK"
            else:
                message = _truncate(errors[0].splitlines()[0] if errors and errors[0] else "Fehler", 400)
                for index, extra in enumerate(errors[1:3], start=1):
                    self.add_event("output", extra, level="error", context=job["context"], job_id=job["id"],
                                   name=job["name"], autoexec=job["autoexec"])
            job["status"] = "done" if success else "error"
            job["finished"] = now
            job["success"] = success
            job["message"] = message
            self.add_event("finished", message, level="success" if success else "error",
                           context=job["context"], job_id=job["id"], name=job["name"], success=success,
                           duration_ms=duration_ms, autoexec=job["autoexec"])

    def submit_job(self, code: str, context: str, name: str = "Snippet", autoexec: bool = False,
                   timeout_ms: Optional[int] = None) -> Tuple[Optional[Dict[str, Any]], Optional[Dict[str, Any]]]:
        context = str(context or "").lower()
        if context not in ("plugin", "server", "client"):
            return None, {"message": "Unbekannter Kontext (plugin, server oder client)", "line": 0, "column": 0}
        if not isinstance(code, str) or not code.strip():
            return None, {"message": "Der Editor ist leer.", "line": 0, "column": 0}
        if len(code.encode("utf-8", "replace")) > MAX_CODE_BYTES:
            return None, {"message": "Code ist groesser als 512 KB.", "line": 0, "column": 0}
        issue = check_syntax(code)
        if issue:
            return None, issue.as_dict()
        try:
            timeout_value = int(timeout_ms) if timeout_ms is not None else DEFAULT_TIMEOUT_MS
        except (TypeError, ValueError):
            timeout_value = DEFAULT_TIMEOUT_MS
        timeout_value = max(1000, min(MAX_TIMEOUT_MS, timeout_value))
        job: Dict[str, Any] = {
            "id": uuid.uuid4().hex[:16],
            "name": _truncate((name or "Snippet").strip() or "Snippet", 80),
            "context": context,
            "code": code,
            "autoexec": bool(autoexec),
            "timeout": timeout_value / 1000.0,
            "created": time.time(),
            "started": None,
            "finished": None,
            "status": "queued",
            "backend": "",
            "message": "",
        }
        with self.lock:
            self.jobs[job["id"]] = job
            if len(self.jobs) > 500:
                for old_id in list(self.jobs.keys())[:-300]:
                    if self.jobs[old_id]["status"] in ("done", "error"):
                        self.jobs.pop(old_id, None)
        self._dispatch_job(job)
        return job, None

    def plugin_alive(self) -> bool:
        with self.lock:
            now = time.time()
            return any(now - session["last_seen"] <= self.plugin_stale for session in self.plugin_sessions.values())

    def bootstrap_alive(self) -> bool:
        with self.lock:
            return time.time() - self.bootstrap_last_seen <= self.bootstrap_stale

    def _dispatch_job(self, job: Dict[str, Any]) -> None:
        with self.lock:
            context = job["context"]
            if context == "plugin":
                if self.plugin_alive():
                    job["status"] = "queued"
                    job["backend"] = "plugin"
                    self.plugin_queue.append(job["id"])
                    return
                if self.mcp is not None and self.mcp.available():
                    self.mcp_queue.append(job["id"])
                    return
                self._finish_error(job, "Kein Studio-Plugin verbunden (VoltageBridge-Plugin installieren und aktivieren) und kein Studio-MCP gefunden.")
                return
            if self.mcp is not None and self.mcp.available():
                self.mcp_queue.append(job["id"])
                return
            if context == "server" and self.bootstrap_alive():
                job["backend"] = "bootstrap"
                self.bootstrap_queue.append(job["id"])
                return
            if context == "client":
                self._finish_error(job, "Client-Kontext braucht den Studio-MCP-Server. Roblox Studio aktualisieren, Studio MCP aktivieren und Play starten.")
            else:
                self._finish_error(job, "Weder Studio-MCP noch Server-Bootstrap erreichbar. Bootstrap installieren, Play starten oder Studio aktualisieren.")

    # -- plugin / bootstrap ------------------------------------------------
    def plugin_poll(self, session: str, place_id: str, name: str) -> Dict[str, Any]:
        with self.lock:
            previous = self.plugin_sessions.get(session)
            self.plugin_sessions[session] = {
                "session": session, "place_id": place_id, "name": name, "last_seen": time.time(),
            }
            if previous is None or time.time() - previous.get("last_seen", 0) > self.plugin_stale:
                self.add_event("system", "Studio-Plugin verbunden%s" % ((" (Place %s)" % place_id) if place_id else ""),
                               level="info", context="bridge")
            job = None
            while self.plugin_queue:
                job_id = self.plugin_queue.popleft()
                candidate = self.jobs.get(job_id)
                if not candidate or candidate["status"] != "queued":
                    continue
                self._mark_started(candidate, "plugin")
                job = {"id": candidate["id"], "name": candidate["name"], "code": wrap_code(self.shim, candidate["code"])}
                break
            return {"job": job, "interval_ms": 100}

    def bootstrap_poll(self, place_id: str, boot: str, client_ready: bool, client_name: str) -> Dict[str, Any]:
        trigger_contexts: Optional[Tuple[str, ...]] = None
        with self.lock:
            was_alive = self.bootstrap_alive()
            self.bootstrap_last_seen = time.time()
            self.bootstrap_place = place_id
            if not was_alive:
                self.add_event("system", "Server-Bootstrap verbunden (Place %s)" % (place_id or "?"), level="info", context="bridge")
            new_boot = False
            if boot and boot != self.boot_id:
                self.boot_id = boot
                self.boot_client_ready = False
                self.autoexec_done_contexts.pop(boot, None)
                new_boot = True
                self.add_event("system", "Play-Sitzung erkannt (Server-Bootstrap).", level="info", context="bridge")
            if client_ready and not self.boot_client_ready:
                self.boot_client_ready = True
                if client_name:
                    self.add_event("system", "Client bereit: %s" % client_name, level="info", context="client")
                trigger_contexts = ("server", "client")
            job = None
            while self.bootstrap_queue:
                job_id = self.bootstrap_queue.popleft()
                candidate = self.jobs.get(job_id)
                if not candidate or candidate["status"] != "queued":
                    continue
                self._mark_started(candidate, "bootstrap")
                job = {"id": candidate["id"], "name": candidate["name"], "code": wrap_code(self.shim, candidate["code"])}
                break
        if trigger_contexts:
            self.trigger_autoexec("client_ready", contexts=trigger_contexts, play_id=None if new_boot else self.boot_id)
        return {"job": job, "interval_ms": 100}

    # -- autoexec ----------------------------------------------------------
    def trigger_autoexec(self, reason: str, contexts: Tuple[str, ...] = ("server", "client"),
                         play_id: Optional[str] = None) -> None:
        with self.lock:
            scripts = list(self.autoexec)
            if not scripts:
                return
            now = time.time()
            if now - self.last_autoexec_trigger < 1.5:
                return
            self.last_autoexec_trigger = now
            self.last_activity = now
            self.add_event("system", "Autoexec startet (%s)." % reason, level="info", context="bridge")
            for index, script in enumerate(scripts):
                if script["context"] not in contexts:
                    continue
                self.submit_job_for_autoexec(script, index)

    def submit_job_for_autoexec(self, script: Dict[str, str], index: int) -> None:
        # Called with self.lock held; submit_job takes the same reentrant lock.
        job, issue = self.submit_job(script["code"], script["context"], script["name"], autoexec=True, timeout_ms=60000)
        if issue and not job:
            self.add_event("system", "Autoexec \u00fcbersprungen: %s (Zeile %s): %s" % (
                script["name"], issue.get("line", 0), issue.get("message", "Syntaxfehler")),
                level="error", context=script["context"])

    # -- worker threads ----------------------------------------------------
    def start(self) -> None:
        self._stop.clear()
        for target, name in ((self._mcp_worker_loop, "voltage-mcp-worker"), (self._monitor_loop, "voltage-monitor")):
            thread = threading.Thread(target=target, name=name, daemon=True)
            thread.start()
            self._threads.append(thread)

    def stop(self) -> None:
        self._stop.set()
        with self.cond:
            self.cond.notify_all()
        if self.mcp is not None:
            self.mcp.close()
        for thread in self._threads:
            thread.join(timeout=2.0)
        self._threads.clear()

    def _mcp_worker_loop(self) -> None:
        while not self._stop.is_set():
            try:
                job_id = self.mcp_queue.popleft()
            except IndexError:
                time.sleep(0.03)
                continue
            self._run_mcp_job(job_id)

    def _run_mcp_job(self, job_id: str, attempt: int = 1) -> None:
        with self.lock:
            job = self.jobs.get(job_id)
            if not job or job["status"] != "queued":
                return
            self._mark_started(job, "mcp")
            code = job["code"]
            context = job["context"]
            timeout = job["timeout"]
            autoexec = job["autoexec"]
            name = job["name"]
        if self.mcp is None:
            self._finish_error(job, "Studio MCP ist nicht konfiguriert.")
            return
        datamodel = {"client": "Client", "server": "Server", "plugin": "Edit"}[context]
        try:
            wrapped = wrap_code(self.shim, code)
            is_error, text = self.mcp.execute_luau(wrapped, datamodel, timeout=timeout)
        except StudioMcpError as exc:
            if context == "server" and self.bootstrap_alive() and not autoexec:
                with self.lock:
                    job["status"] = "queued"
                    job["backend"] = "bootstrap"
                    self.bootstrap_queue.append(job_id)
                return
            if autoexec and attempt < 2 and context == "client":
                time.sleep(1.5)
                with self.lock:
                    job["status"] = "queued"
                self._run_mcp_job(job_id, attempt + 1)
                return
            self._finish_error(job, "Studio MCP: %s" % exc)
            return
        found, _ = parse_wrapper_output(text)
        if is_error and not found:
            if autoexec and attempt < 2 and context == "client":
                time.sleep(1.5)
                with self.lock:
                    job["status"] = "queued"
                self._run_mcp_job(job_id, attempt + 1)
                return
            self._complete_job(job_id, False, "", text or "Studio MCP meldet einen Fehler")
            return
        self._complete_job(job_id, not is_error, text, "" if not is_error else text)

    def _monitor_loop(self) -> None:
        while not self._stop.is_set():
            try:
                self._housekeeping()
            except Exception as exc:  # keep the monitor alive
                LOGGER.exception("housekeeping error: %s", exc)
            self._stop.wait(0.5)

    def _housekeeping(self) -> None:
        now = time.time()
        with self.lock:
            # Detect disconnected plugin sessions (informational).
            for session, info in list(self.plugin_sessions.items()):
                if now - info["last_seen"] > self.plugin_stale:
                    self.plugin_sessions.pop(session, None)
                    self.add_event("system", "Studio-Plugin getrennt.", level="warn", context="bridge")
            if self.bootstrap_last_seen and now - self.bootstrap_last_seen > self.bootstrap_stale:
                self.bootstrap_last_seen = 0.0
                self.boot_id = None
                self.boot_client_ready = False
                self.add_event("system", "Server-Bootstrap getrennt.", level="warn", context="bridge")
            # Job timeouts.
            for job in list(self.jobs.values()):
                if job["status"] == "running" and job.get("started") and now - job["started"] > job["timeout"]:
                    self._complete_job(job["id"], False, "",
                                       "Timeout nach %.1f s (%s)." % (job["timeout"], job["backend"] or job["context"]))
            want_watch = bool(self.autoexec)
        if not want_watch or self.mcp is None or not self.mcp.available():
            return
        if not self.mcp.is_running():
            try:
                self.mcp.ensure_started()
            except StudioMcpError as exc:
                LOGGER.debug("MCP start for play watcher failed: %s", exc)
                return
        if now - self.last_state_poll < 2.0:
            return
        self.last_state_poll = now
        try:
            is_error, text = self.mcp.get_studio_state(timeout=2.5)
        except StudioMcpError:
            return
        if is_error:
            return
        running = detect_running_state(text)
        if running is None:
            return
        with self.lock:
            previous = self.last_mcp_running
            self.last_mcp_running = running
            should_trigger = running and previous is False
        if should_trigger:
            self.trigger_autoexec("Studio-Play-Start", contexts=("server", "client"))

    # -- misc --------------------------------------------------------------
    def health(self) -> Dict[str, Any]:
        with self.lock:
            now = time.time()
            mcp_info = self.mcp.describe() if self.mcp is not None else {"available": False, "connected": False}
            if self.mcp is not None and self.mcp.is_running() and not mcp_info.get("connected"):
                mcp_info["connected"] = True
            plugin_sessions = [
                {"session": s["session"], "place_id": s["place_id"], "name": s["name"],
                 "age_ms": int((now - s["last_seen"]) * 1000)}
                for s in self.plugin_sessions.values() if now - s["last_seen"] <= self.plugin_stale
            ]
            return {
                "ok": True,
                "name": "VoltageBridge",
                "version": VERSION,
                "seq": self.seq,
                "time": now,
                "mcp": mcp_info,
                "plugin": {"connected": bool(plugin_sessions), "sessions": plugin_sessions},
                "bootstrap": {
                    "connected": self.bootstrap_alive(),
                    "place_id": self.bootstrap_place,
                    "boot_id": self.boot_id,
                    "client_ready": self.boot_client_ready,
                },
                "autoexec": {"count": len(self.autoexec)},
                "queues": {
                    "mcp": len(self.mcp_queue),
                    "plugin": len(self.plugin_queue),
                    "bootstrap": len(self.bootstrap_queue),
                },
            }

    def read_install_file(self, name: str) -> Optional[str]:
        files = {
            "plugin": self.base_dir / "plugins" / "VoltageBridge.server.lua",
            "bootstrap/server": self.base_dir / "bootstrap" / "VoltageBridgeServer.server.lua",
            "bootstrap/client": self.base_dir / "bootstrap" / "VoltageBridgeClient.client.lua",
            "shim": self.base_dir / "bridge" / "shim.lua",
        }
        path = files.get(name)
        if path is None:
            return None
        try:
            return path.read_text(encoding="utf-8")
        except OSError:
            return None


class VoltageBridgeServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, address: Tuple[str, int], state: BridgeState) -> None:
        self.state = state
        super().__init__(address, VoltageBridgeHandler)


class VoltageBridgeHandler(BaseHTTPRequestHandler):
    server_version = "VoltageBridge/" + VERSION
    protocol_version = "HTTP/1.1"

    # -- helpers -----------------------------------------------------------
    @property
    def state(self) -> BridgeState:
        return self.server.state  # type: ignore[attr-defined]

    def log_message(self, fmt: str, *args: Any) -> None:
        LOGGER.debug("%s - %s", self.address_string(), fmt % args)

    def _send_bytes(self, status: int, body: bytes, content_type: str) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, PUT, OPTIONS")
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass
        self.close_connection = True

    def _send_json(self, status: int, payload: Any) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self._send_bytes(status, body, "application/json; charset=utf-8")

    def _send_text(self, status: int, text: str) -> None:
        self._send_bytes(status, text.encode("utf-8"), "text/plain; charset=utf-8")

    def _read_json(self) -> Tuple[Optional[Dict[str, Any]], Optional[str]]:
        try:
            length = int(self.headers.get("Content-Length", "0") or "0")
        except ValueError:
            return None, "Ungueltiger Content-Length"
        if length < 0 or length > 2 * 1024 * 1024:
            return None, "Anfrage ist zu gross"
        if length == 0:
            return {}, None
        try:
            data = json.loads(self.rfile.read(length).decode("utf-8", "replace"))
        except ValueError as exc:
            return None, "Ungueltiges JSON: %s" % exc
        if not isinstance(data, dict):
            return None, "JSON-Objekt erwartet"
        return data, None

    def _query(self) -> Dict[str, str]:
        parsed = urlparse(self.path)
        parsed_query = parse_qs(parsed.query, keep_blank_values=True)
        return {key: values[-1] if values else "" for key, values in parsed_query.items()}

    def _path(self) -> str:
        return urlparse(self.path).path.rstrip("/") or "/"

    # -- methods -----------------------------------------------------------
    def do_OPTIONS(self) -> None:  # noqa: N802
        self._send_bytes(204, b"", "text/plain")

    def do_GET(self) -> None:  # noqa: N802
        path = self._path()
        query = self._query()
        try:
            if path in ("/", "/health"):
                self._send_json(200, self.state.health() | {"endpoints": [
                    "/api/events", "/api/execute", "/api/autoexec", "/plugin/poll",
                    "/bootstrap/poll", "/install/plugin", "/health"]})
            elif path == "/api/events":
                since = int(query.get("since", "0") or "0")
                wait = float(query.get("wait", "0") or "0")
                self._send_json(200, self.state.events_since(since, max(0.0, wait)))
            elif path == "/api/autoexec":
                self._send_json(200, {"scripts": self.state.get_autoexec()})
            elif path == "/plugin/poll":
                result = self.state.plugin_poll(query.get("session", ""), query.get("place_id", ""), query.get("name", ""))
                self._send_json(200, result)
            elif path == "/bootstrap/poll":
                ready = query.get("client_ready", "0") in ("1", "true", "yes")
                result = self.state.bootstrap_poll(
                    query.get("place_id", ""), query.get("boot", ""), ready,
                    query.get("client_name", ""),
                )
                self._send_json(200, result)
            elif path.startswith("/install/"):
                name = path[len("/install/"):]
                text = self.state.read_install_file(name)
                if text is None:
                    self._send_json(404, {"error": "Unbekannte Datei"})
                else:
                    self._send_text(200, text)
            else:
                self._send_json(404, {"error": "Nicht gefunden"})
        except (ValueError, TypeError) as exc:
            self._send_json(400, {"error": "Ungueltige Parameter: %s" % exc})
        except Exception as exc:
            LOGGER.exception("GET %s failed", path)
            self._send_json(500, {"error": "Interner Fehler: %s" % exc})

    def do_POST(self) -> None:  # noqa: N802
        path = self._path()
        data, error = self._read_json()
        if error or data is None:
            self._send_json(400, {"error": error or "Ungueltiger Body"})
            return
        try:
            if path == "/api/execute":
                job, issue = self.state.submit_job(
                    str(data.get("code", "")), str(data.get("context", "client")),
                    str(data.get("name", "Snippet")), autoexec=False,
                    timeout_ms=data.get("timeout_ms"),
                )
                if issue or job is None:
                    self._send_json(422, {"error": issue or {"message": "Ungueltiger Job"}})
                    return
                self._send_json(202, {"job_id": job["id"], "status": "queued", "context": job["context"]})
            elif path in ("/plugin/result", "/bootstrap/result"):
                job_id = str(data.get("job_id", ""))
                if not job_id:
                    self._send_json(400, {"error": "job_id fehlt"})
                    return
                self.state._complete_job(
                    job_id, bool(data.get("ok", False)), str(data.get("output", "") or ""),
                    str(data.get("error", "") or ""), data.get("duration_ms"),
                )
                self._send_json(200, {"ok": True})
            else:
                self._send_json(404, {"error": "Nicht gefunden"})
        except Exception as exc:
            LOGGER.exception("POST %s failed", path)
            self._send_json(500, {"error": "Interner Fehler: %s" % exc})

    def do_PUT(self) -> None:  # noqa: N802
        path = self._path()
        data, error = self._read_json()
        if error or data is None:
            self._send_json(400, {"error": error or "Ungueltiger Body"})
            return
        try:
            if path == "/api/autoexec":
                scripts = self.state.set_autoexec(data.get("scripts", []))
                self._send_json(200, {"scripts": scripts})
            else:
                self._send_json(404, {"error": "Nicht gefunden"})
        except Exception as exc:
            LOGGER.exception("PUT %s failed", path)
            self._send_json(500, {"error": "Interner Fehler: %s" % exc})


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="VoltageBridge local server")
    parser.add_argument("--host", default=os.environ.get("VOLTAGE_BRIDGE_HOST", "0.0.0.0"),
                        help="Bind address (default 0.0.0.0 so the iPhone can reach it over LAN)")
    parser.add_argument("--port", type=int, default=int(os.environ.get("VOLTAGE_BRIDGE_PORT", "8787")))
    parser.add_argument("--data-dir", default=os.environ.get("VOLTAGE_BRIDGE_DATA", str(Path.home() / ".voltagebridge")))
    parser.add_argument("--studio-mcp", default=None, help="Path/command for the Studio MCP server binary")
    parser.add_argument("--no-mcp", action="store_true", help="Disable the Studio MCP backend (plugin only)")
    parser.add_argument("--verbose", action="store_true")
    return parser


def main(argv: Optional[List[str]] = None) -> int:
    args = build_arg_parser().parse_args(argv)
    logging.basicConfig(level=logging.DEBUG if args.verbose else logging.INFO,
                        format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    mcp: Optional[StudioMcpClient] = None
    if not args.no_mcp:
        command = None
        if args.studio_mcp:
            command = [args.studio_mcp]
        mcp = StudioMcpClient(command=command)
    state = BridgeState(data_dir=Path(args.data_dir), mcp=mcp)
    state.start()
    try:
        server = VoltageBridgeServer((args.host, args.port), state)
    except OSError as exc:
        LOGGER.error("Konnte nicht auf %s:%s binden: %s", args.host, args.port, exc)
        state.stop()
        return 1
    LOGGER.info("VoltageBridge %s laeuft auf http://%s:%d", VERSION, args.host, args.port)
    LOGGER.info("Studio MCP: %s", "deaktiviert" if mcp is None else ("gefunden" if mcp.available() else "nicht gefunden (nur Plugin-Kontext)"))
    LOGGER.info("Datenverzeichnis: %s", state.data_dir)
    try:
        server.serve_forever(poll_interval=0.2)
    except KeyboardInterrupt:
        LOGGER.info("Beende VoltageBridge...")
    finally:
        server.server_close()
        state.stop()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
