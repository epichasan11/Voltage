#!/usr/bin/env python3
"""Read and validate the pinned Roblox IPA source from roblox-ipa.json."""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional

DEFAULT_LOCK = Path(__file__).resolve().parents[2] / "roblox-ipa.json"
REQUIRED_FIELDS = ("version", "url", "sha256")
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
BUNDLE_ID = "com.roblox.robloxmobile"


def load_lock(path: Path = DEFAULT_LOCK) -> Dict[str, str]:
    try:
        data: Any = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise ValueError("cannot read %s: %s" % (path, exc))
    if not isinstance(data, dict):
        raise ValueError("%s must contain a JSON object" % path)
    result: Dict[str, str] = {}
    for key in REQUIRED_FIELDS:
        value = data.get(key)
        if not isinstance(value, str) or not value.strip():
            raise ValueError("%s: missing or invalid field %r" % (path, key))
        result[key] = value.strip()
    if not re.fullmatch(r"[0-9A-Za-z._+-]+", result["version"]):
        raise ValueError("%s: invalid Roblox version %r" % (path, result["version"]))
    if not result["url"].startswith(("https://", "http://")):
        raise ValueError("%s: url must be an http(s) URL" % path)
    if not SHA256_RE.match(result["sha256"]):
        raise ValueError("%s: sha256 must be 64 lowercase hex characters" % path)
    for key in ("bundle_id", "source"):
        value = data.get(key)
        if value is not None:
            if not isinstance(value, str) or not value.strip():
                raise ValueError("%s: invalid field %r" % (path, key))
            result[key] = value.strip()
    if "bundle_id" in result and result["bundle_id"] != BUNDLE_ID:
        raise ValueError("%s: bundle_id must be %s" % (path, BUNDLE_ID))
    return result


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--file", default=str(DEFAULT_LOCK))
    parser.add_argument(
        "--field",
        choices=("bundle_id", "sha256", "source", "url", "version"),
        help="print one field instead of the whole validated JSON document",
    )
    args = parser.parse_args(argv)
    try:
        data = load_lock(Path(args.file))
    except ValueError as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 1
    if args.field:
        if args.field not in data:
            print("error: %s has no field %s" % (args.file, args.field), file=sys.stderr)
            return 1
        print(data[args.field])
    else:
        print(json.dumps(data, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
