#!/usr/bin/env python3
"""Minimal MCP stdio client for the Roblox Studio MCP server.

Roblox Studio ships a local MCP server (``StudioMCP`` on macOS,
``%LOCALAPPDATA%\\Roblox\\mcp.bat`` on Windows). It exposes ``execute_luau``
with a ``datamodel_type`` of ``Edit``, ``Client`` or ``Server`` (also during a
running playtest). VoltageBridge uses it for real Client/Server execution.
"""
from __future__ import annotations

import json
import logging
import os
import queue
import shlex
import shutil
import subprocess
import sys
import threading
import time
from typing import Any, Dict, List, Optional, Tuple

LOGGER = logging.getLogger("voltage.mcp")

PROTOCOL_VERSION = "2025-06-18"


class StudioMcpError(RuntimeError):
    """Raised for MCP transport and protocol failures."""


def default_command() -> Optional[List[str]]:
    override = os.environ.get("VOLTAGE_STUDIO_MCP", "").strip()
    if override:
        parts = shlex.split(override, posix=(os.name != "nt"))
        return parts or None
    if sys.platform == "darwin":
        candidate = "/Applications/RobloxStudio.app/Contents/MacOS/StudioMCP"
        if os.path.isfile(candidate):
            return [candidate]
        return None
    if os.name == "nt":
        local = os.environ.get("LOCALAPPDATA", "")
        candidate = os.path.join(local, "Roblox", "mcp.bat")
        if os.path.isfile(candidate):
            return ["cmd.exe", "/c", candidate]
        return None
    return None


def _extract_text(result: Dict[str, Any]) -> Tuple[bool, str]:
    """Turn a tools/call result into (is_error, text)."""
    if not isinstance(result, dict):
        return True, "Ungueltige MCP-Antwort"
    is_error = bool(result.get("isError"))
    texts: List[str] = []
    for item in result.get("content") or []:
        if isinstance(item, dict) and item.get("type") == "text":
            texts.append(str(item.get("text", "")))
        elif isinstance(item, dict) and item.get("type") == "resource":
            resource = item.get("resource") or {}
            if isinstance(resource, dict) and "text" in resource:
                texts.append(str(resource.get("text", "")))
    if texts:
        return is_error, "\n".join(texts)
    structured = result.get("structuredContent")
    if structured is not None:
        try:
            return is_error, json.dumps(structured, ensure_ascii=False)
        except (TypeError, ValueError):
            return is_error, str(structured)
    return is_error, ""


class StudioMcpClient:
    """Spawns the Studio MCP process and speaks JSON-RPC over stdio."""

    def __init__(self, command: Optional[List[str]] = None, request_timeout: float = 30.0) -> None:
        self.command = command if command is not None else default_command()
        self.request_timeout = request_timeout
        self._process: Optional[subprocess.Popen] = None
        self._next_id = 0
        self._pending: Dict[int, "queue.Queue[Dict[str, Any]]"] = {}
        self._pending_lock = threading.Lock()
        self._write_lock = threading.Lock()
        self._reader_thread: Optional[threading.Thread] = None
        self._stderr_thread: Optional[threading.Thread] = None
        self._stderr_tail: List[str] = []
        self._tools: Dict[str, Dict[str, Any]] = {}
        self._studio_id: Optional[str] = None
        self._lock = threading.RLock()
        self._initialized = False
        self.last_error: str = ""

    # -- availability -----------------------------------------------------
    def available(self) -> bool:
        if not self.command:
            return False
        executable = self.command[0]
        if os.path.sep in executable or (os.altsep and os.altsep in executable):
            return os.path.isfile(executable)
        return shutil.which(executable) is not None

    def is_running(self) -> bool:
        return self._process is not None and self._process.poll() is None and self._initialized

    def describe(self) -> Dict[str, Any]:
        return {
            "available": self.available(),
            "running": self.is_running(),
            "connected": self.is_running() and bool(self._tools),
            "command": " ".join(self.command) if self.command else None,
            "studio_id": self._studio_id,
            "tools": len(self._tools),
            "last_error": self.last_error or None,
        }

    # -- process handling -------------------------------------------------
    def _start_locked(self) -> None:
        if self.is_running():
            return
        if not self.available():
            self.last_error = (
                "Roblox Studio MCP nicht gefunden. Studio aktualisieren oder "
                "VOLTAGE_STUDIO_MCP auf die StudioMCP-Binary setzen."
            )
            raise StudioMcpError(self.last_error)
        self._stop_locked()
        LOGGER.info("Starting Studio MCP: %s", " ".join(self.command or []))
        try:
            creationflags = 0
            if os.name == "nt":
                creationflags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
            self._process = subprocess.Popen(
                self.command or [],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                encoding="utf-8",
                errors="replace",
                bufsize=1,
                creationflags=creationflags,
            )
        except OSError as exc:
            self.last_error = "Studio MCP konnte nicht gestartet werden: %s" % exc
            raise StudioMcpError(self.last_error) from exc
        self._pending.clear()
        self._stderr_tail = []
        self._initialized = False
        self._tools = {}
        self._reader_thread = threading.Thread(target=self._reader_loop, name="studio-mcp-reader", daemon=True)
        self._reader_thread.start()
        self._stderr_thread = threading.Thread(target=self._stderr_loop, name="studio-mcp-stderr", daemon=True)
        self._stderr_thread.start()
        try:
            self._initialize_locked()
        except Exception:
            self._stop_locked()
            raise

    def _stop_locked(self) -> None:
        process = self._process
        self._process = None
        self._initialized = False
        self._tools = {}
        if process is None:
            return
        try:
            if process.stdin:
                process.stdin.close()
        except OSError:
            pass
        try:
            process.terminate()
            process.wait(timeout=2.0)
        except Exception:
            try:
                process.kill()
            except Exception:
                pass
        for stream in (process.stdout, process.stderr):
            try:
                if stream:
                    stream.close()
            except OSError:
                pass
        for waiter in list(self._pending.values()):
            waiter.put({"__error__": "Studio MCP wurde beendet"})
        self._pending.clear()

    def close(self) -> None:
        with self._lock:
            self._stop_locked()

    def _stderr_loop(self) -> None:
        process = self._process
        if process is None or process.stderr is None:
            return
        try:
            for line in process.stderr:
                line = line.rstrip("\r\n")
                if line:
                    self._stderr_tail.append(line)
                    del self._stderr_tail[:-20]
                    LOGGER.debug("StudioMCP stderr: %s", line)
        except Exception:
            pass

    def _reader_loop(self) -> None:
        process = self._process
        if process is None or process.stdout is None:
            return
        try:
            for raw in process.stdout:
                raw = raw.strip()
                if not raw:
                    continue
                try:
                    message = json.loads(raw)
                except ValueError:
                    LOGGER.debug("StudioMCP non-JSON output: %s", raw[:200])
                    continue
                if not isinstance(message, dict):
                    continue
                if "id" in message and ("result" in message or "error" in message):
                    with self._pending_lock:
                        waiter = self._pending.pop(message.get("id"), None)
                    if waiter is not None:
                        waiter.put(message)
                else:
                    LOGGER.debug("StudioMCP notification: %s", str(message)[:200])
        except Exception as exc:
            LOGGER.debug("StudioMCP reader stopped: %s", exc)
        finally:
            with self._pending_lock:
                waiters = list(self._pending.values())
                self._pending.clear()
            for waiter in waiters:
                waiter.put({"__error__": "Studio MCP hat die Verbindung beendet"})

    def _send(self, payload: Dict[str, Any]) -> None:
        process = self._process
        if process is None or process.stdin is None or process.poll() is not None:
            raise StudioMcpError("Studio MCP laeuft nicht")
        line = json.dumps(payload, ensure_ascii=False)
        with self._write_lock:
            try:
                process.stdin.write(line + "\n")
                process.stdin.flush()
            except (OSError, ValueError) as exc:
                raise StudioMcpError("Studio MCP stdin nicht erreichbar: %s" % exc) from exc

    def _request(self, method: str, params: Optional[Dict[str, Any]] = None, timeout: Optional[float] = None) -> Dict[str, Any]:
        timeout = timeout if timeout is not None else self.request_timeout
        with self._pending_lock:
            self._next_id += 1
            request_id = self._next_id
            waiter: "queue.Queue[Dict[str, Any]]" = queue.Queue(maxsize=1)
            self._pending[request_id] = waiter
        self._send({"jsonrpc": "2.0", "id": request_id, "method": method, "params": params or {}})
        try:
            message = waiter.get(timeout=timeout)
        except queue.Empty:
            with self._pending_lock:
                self._pending.pop(request_id, None)
            raise StudioMcpError("Zeitueberschreitung bei Studio MCP (%s)" % method)
        if "__error__" in message:
            raise StudioMcpError(message["__error__"])
        if "error" in message:
            error = message["error"]
            raise StudioMcpError(str((error or {}).get("message", error)))
        result = message.get("result")
        if not isinstance(result, dict):
            raise StudioMcpError("Unerwartete Antwort auf %s" % method)
        return result

    def _notify(self, method: str, params: Optional[Dict[str, Any]] = None) -> None:
        self._send({"jsonrpc": "2.0", "method": method, "params": params or {}})

    def _initialize_locked(self) -> None:
        result = self._request(
            "initialize",
            {
                "protocolVersion": PROTOCOL_VERSION,
                "capabilities": {},
                "clientInfo": {"name": "VoltageBridge", "version": "1.0.0"},
            },
            timeout=15.0,
        )
        LOGGER.info("Studio MCP initialized: %s", (result.get("serverInfo") or {}).get("name", "?"))
        self._notify("notifications/initialized")
        self._initialized = True
        self.last_error = ""
        self._refresh_tools_locked()
        self._discover_studio_id_locked()

    def ensure_started(self) -> None:
        with self._lock:
            self._start_locked()

    # -- tools ------------------------------------------------------------
    def _refresh_tools_locked(self) -> None:
        tools: Dict[str, Dict[str, Any]] = {}
        cursor: Optional[str] = None
        for _ in range(10):
            params = {"cursor": cursor} if cursor else {}
            try:
                result = self._request("tools/list", params, timeout=10.0)
            except StudioMcpError:
                if cursor:
                    break
                raise
            for tool in result.get("tools") or []:
                if isinstance(tool, dict) and tool.get("name"):
                    tools[str(tool["name"])] = tool
            cursor = result.get("nextCursor")
            if not cursor:
                break
        self._tools = tools
        LOGGER.info("Studio MCP tools: %s", ", ".join(sorted(tools)[:12]))

    def tools(self) -> Dict[str, Dict[str, Any]]:
        return dict(self._tools)

    def _call_tool_raw(self, name: str, arguments: Dict[str, Any], timeout: float) -> Tuple[bool, str]:
        result = self._request("tools/call", {"name": name, "arguments": arguments}, timeout=timeout)
        return _extract_text(result)

    def call_tool(self, name: str, arguments: Optional[Dict[str, Any]] = None, timeout: Optional[float] = None,
                  retry: bool = True) -> Tuple[bool, str]:
        arguments = arguments or {}
        timeout = timeout if timeout is not None else self.request_timeout
        with self._lock:
            self._start_locked()
            if not self._tools:
                self._refresh_tools_locked()
            if arguments.get("__inject_studio_id__"):
                arguments = dict(arguments)
                arguments.pop("__inject_studio_id__")
                if self._studio_id and "studio_id" not in arguments:
                    arguments["studio_id"] = self._studio_id
            tool = self._tools.get(name)
            schema = (tool or {}).get("inputSchema") or {}
            properties = schema.get("properties") or {}
            if "studio_id" in properties and "studio_id" not in arguments and self._studio_id:
                arguments = dict(arguments)
                arguments["studio_id"] = self._studio_id
            try:
                return self._call_tool_raw(name, arguments, timeout)
            except StudioMcpError as exc:
                self.last_error = str(exc)
                if not retry:
                    raise
                LOGGER.warning("Studio MCP call %s failed (%s); restarting once", name, exc)
                self._stop_locked()
                self._start_locked()
                return self._call_tool_raw(name, arguments, timeout)

    def _discover_studio_id_locked(self) -> None:
        if "list_roblox_studios" not in self._tools:
            return
        try:
            is_error, text = self._call_tool_raw("list_roblox_studios", {}, 8.0)
        except StudioMcpError:
            return
        if is_error:
            return
        studio_id = self._parse_studio_id(text)
        if studio_id:
            self._studio_id = studio_id
            LOGGER.info("Studio MCP studio_id: %s", studio_id)

    @staticmethod
    def _parse_studio_id(text: str) -> Optional[str]:
        try:
            data = json.loads(text)
        except (TypeError, ValueError):
            data = None
        candidates: List[Any] = []
        if isinstance(data, dict):
            for key in ("studios", "instances", "items", "results"):
                if isinstance(data.get(key), list):
                    candidates = data[key]
                    break
            if not candidates and ("studio_id" in data or "id" in data):
                candidates = [data]
        elif isinstance(data, list):
            candidates = data
        for candidate in candidates:
            if isinstance(candidate, dict):
                for key in ("studio_id", "studioId", "id"):
                    value = candidate.get(key)
                    if isinstance(value, str) and value:
                        return value
        if isinstance(data, dict):
            for key in ("studio_id", "studioId"):
                value = data.get(key)
                if isinstance(value, str) and value:
                    return value
        return None

    # -- high level calls --------------------------------------------------
    def execute_luau(self, code: str, datamodel_type: str, timeout: float = 30.0) -> Tuple[bool, str]:
        tool = self._tools.get("execute_luau")
        schema = (tool or {}).get("inputSchema") or {}
        properties = schema.get("properties") or {}
        args: Dict[str, Any] = {}
        if properties:
            for key, spec in properties.items():
                lowered = key.lower()
                spec_type = str((spec or {}).get("type", "")).lower()
                if lowered in ("code", "luau", "source", "script"):
                    args[key] = code
                elif lowered in ("datamodel_type", "datamodeltype", "datamodel", "context", "target"):
                    value = datamodel_type
                    enum = (spec or {}).get("enum") or []
                    for option in enum:
                        if str(option).lower() == datamodel_type.lower():
                            value = option
                            break
                    args[key] = value
                elif lowered in ("studio_id", "studiold", "studio"):
                    if spec_type == "string" and self._studio_id:
                        args[key] = self._studio_id
                elif key in (schema.get("required") or []):
                    LOGGER.warning("execute_luau: unbekannter Pflichtparameter %s", key)
        else:
            args = {"code": code, "datamodel_type": datamodel_type}
            if self._studio_id:
                args["studio_id"] = self._studio_id
        return self.call_tool("execute_luau", args, timeout=timeout + 5.0, retry=False)

    def get_studio_state(self, timeout: float = 5.0) -> Tuple[bool, str]:
        return self.call_tool("get_studio_state", {"__inject_studio_id__": True}, timeout=timeout, retry=False)

    def get_console_output(self, timeout: float = 5.0) -> Tuple[bool, str]:
        return self.call_tool("get_console_output", {"__inject_studio_id__": True}, timeout=timeout, retry=False)

    def start_stop_play(self, timeout: float = 20.0) -> Tuple[bool, str]:
        args: Dict[str, Any] = {}
        tool = self._tools.get("start_stop_play") or {}
        properties = ((tool.get("inputSchema") or {}).get("properties") or {})
        for key in properties:
            lowered = key.lower()
            if lowered in ("action", "command", "mode", "operation"):
                args[key] = "start"
            elif lowered in ("studio_id", "studiold") and self._studio_id:
                args[key] = self._studio_id
        return self.call_tool("start_stop_play", args, timeout=timeout, retry=False)
