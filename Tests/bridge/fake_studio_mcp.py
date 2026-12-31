#!/usr/bin/env python3
"""Tiny fake Studio MCP stdio server used by the bridge tests.

It implements initialize, tools/list, execute_luau, get_studio_state and
list_roblox_studios. execute_luau extracts the code after the request line and
returns either a marked VoltageBridge output block or an MCP error.
"""
from __future__ import annotations

import json
import sys

TOOLS = [
    {
        "name": "execute_luau",
        "description": "fake execute_luau",
        "inputSchema": {
            "type": "object",
            "properties": {
                "code": {"type": "string"},
                "datamodel_type": {"type": "string", "enum": ["Edit", "Client", "Server"]},
                "studio_id": {"type": "string"},
            },
            "required": ["code", "datamodel_type"],
        },
    },
    {
        "name": "list_roblox_studios",
        "description": "fake studio list",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "get_studio_state",
        "description": "fake state",
        "inputSchema": {"type": "object", "properties": {"studio_id": {"type": "string"}}},
    },
    {
        "name": "get_console_output",
        "description": "fake console",
        "inputSchema": {"type": "object", "properties": {"studio_id": {"type": "string"}}},
    },
]


def send(message):
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()


def handle(message):
    method = message.get("method")
    request_id = message.get("id")
    params = message.get("params") or {}
    if method == "initialize":
        send({"jsonrpc": "2.0", "id": request_id, "result": {
            "protocolVersion": params.get("protocolVersion", "2025-06-18"),
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "FakeStudioMCP", "version": "0.1"},
        }})
    elif method == "notifications/initialized":
        return
    elif method == "tools/list":
        send({"jsonrpc": "2.0", "id": request_id, "result": {"tools": TOOLS}})
    elif method == "tools/call":
        name = params.get("name")
        arguments = params.get("arguments") or {}
        if name == "list_roblox_studios":
            text = json.dumps({"studios": [{"studio_id": "fake-studio-1", "place_id": 123}]})
            send({"jsonrpc": "2.0", "id": request_id, "result": {"content": [{"type": "text", "text": text}]}})
        elif name == "execute_luau":
            datamodel = arguments.get("datamodel_type", "?")
            code = arguments.get("code", "")
            if "__VOLTAGE_USER_CODE__\nend" not in code and "return 1 + 1" not in code:
                if "error_marker" in code:
                    send({"jsonrpc": "2.0", "id": request_id, "result": {
                        "isError": True,
                        "content": [{"type": "text", "text": "Fake: Syntaxfehler in Zeile 1"}],
                    }})
                    return
            if datamodel == "Client":
                body = "OUT\tPlaceId 123\nOUT\tLocalPlayer TestPlayer"
            elif datamodel == "Server":
                body = "OUT\tServer PlaceId 123"
            else:
                body = "OUT\tEdit context"
            if "task.wait" in code and "yield" in code:
                body = "ERROR\tFake yield error"
            text = "\n__VOLTAGE_BEGIN__\n" + body + "\n__VOLTAGE_END__\n"
            send({"jsonrpc": "2.0", "id": request_id, "result": {"content": [{"type": "text", "text": text}]}})
        elif name == "get_studio_state":
            send({"jsonrpc": "2.0", "id": request_id, "result": {
                "content": [{"type": "text", "text": json.dumps({"isRunning": False, "studio_id": "fake-studio-1"})}],
            }})
        elif name == "get_console_output":
            send({"jsonrpc": "2.0", "id": request_id, "result": {
                "content": [{"type": "text", "text": "fake console"}],
            }})
        else:
            send({"jsonrpc": "2.0", "id": request_id, "result": {
                "isError": True, "content": [{"type": "text", "text": "unknown tool " + str(name)}],
            }})
    elif request_id is not None:
        send({"jsonrpc": "2.0", "id": request_id, "error": {"code": -32601, "message": "Method not found"}})


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            message = json.loads(line)
        except ValueError:
            continue
        handle(message)


if __name__ == "__main__":
    main()
