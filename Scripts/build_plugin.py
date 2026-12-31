#!/usr/bin/env python3
"""Build a local Roblox Studio plugin (.rbxmx) from plugins/VoltageBridge.server.lua."""
from __future__ import annotations

import argparse
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_SOURCE = ROOT / "plugins" / "VoltageBridge.server.lua"
DEFAULT_OUTPUT = ROOT / "build" / "VoltageBridge.rbxmx"

RBXMX_HEADER = (
    '<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" '
    'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
    'xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">\n'
)


def cdata(source: str) -> str:
    return "<![CDATA[" + source.replace("]]>", "]]]]><![CDATA[>") + "]]>"


def build_rbxmx(source: str, name: str = "VoltageBridge") -> str:
    """Return a .rbxmx document that loads as a local Studio plugin.

    The root item is a Script with the default (Legacy) RunContext; Studio
    runs Scripts in the local Plugins folder with plugin security.
    """
    if not source.strip():
        raise ValueError("plugin source is empty")
    safe_name = "".join(ch for ch in name if ch.isalnum() or ch in "_-.") or "VoltageBridge"
    return (
        RBXMX_HEADER
        + '\t<Item class="Script" referent="RBX0">\n'
        + "\t\t<Properties>\n"
        + '\t\t\t<string name="Name">' + safe_name + "</string>\n"
        + '\t\t\t<ProtectedString name="Source">' + cdata(source) + "</ProtectedString>\n"
        + "\t\t</Properties>\n"
        + "\t</Item>\n"
        + "</roblox>\n"
    )


def extract_source(rbxmx: str) -> str:
    root = ET.fromstring(rbxmx)
    item = root.find("Item")
    if item is None or item.get("class") != "Script":
        raise ValueError("rbxmx has no Script item")
    for prop in item.findall("./Properties/*"):
        if prop.get("name") == "Source":
            return prop.text or ""
    raise ValueError("rbxmx Script has no Source")


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", default=str(DEFAULT_SOURCE))
    parser.add_argument("--output", default=str(DEFAULT_OUTPUT))
    args = parser.parse_args(argv)
    source = Path(args.source).read_text(encoding="utf-8")
    document = build_rbxmx(source)
    # Round-trip check so a generated plugin is never silently corrupt.
    if extract_source(document) != source:
        print("error: rbxmx round-trip mismatch", file=sys.stderr)
        return 1
    output = Path(args.output)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(document, encoding="utf-8")
    print("Wrote %s (%d bytes)" % (output, len(document.encode("utf-8"))))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
