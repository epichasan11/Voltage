#!/usr/bin/env python3
"""Verify that an output IPA still is a valid, arm64, injected Roblox bundle."""
from __future__ import annotations

import argparse
import hashlib
import json
import plistlib
import sys
import zipfile
from pathlib import Path
from typing import Any, Dict, List, Optional

from inspect_macho import MachOError, inspect_bytes, validate

DEFAULT_DYLIB = "@executable_path/Frameworks/Voltage.dylib"


def _find_app_prefix(names: List[str]) -> str:
    apps = set()
    for name in names:
        parts = name.split("/")
        if len(parts) >= 3 and parts[0] == "Payload" and parts[1].endswith(".app"):
            apps.add(parts[1])
    if len(apps) != 1:
        raise ValueError(
            "IPA must contain exactly one Payload/*.app bundle, found: %s"
            % (", ".join(sorted(apps)) if apps else "none")
        )
    return "Payload/" + next(iter(apps))


def verify(
    ipa: Path,
    bundle_id: str = "com.roblox.robloxmobile",
    expect_dylib: str = DEFAULT_DYLIB,
    expect_info_sha256: Optional[str] = None,
) -> Dict[str, Any]:
    if not ipa.is_file():
        raise ValueError("IPA not found: %s" % ipa)
    with zipfile.ZipFile(ipa, "r") as zf:
        names = zf.namelist()
        app_prefix = _find_app_prefix(names)
        info_path = app_prefix + "/Info.plist"
        if info_path not in names:
            raise ValueError("missing %s" % info_path)
        info_bytes = zf.read(info_path)
        try:
            info = plistlib.loads(info_bytes)
        except Exception as exc:  # plistlib raises several exception types.
            raise ValueError("Info.plist is not a valid property list: %s" % exc)
        found_bundle = info.get("CFBundleIdentifier")
        if found_bundle != bundle_id:
            raise ValueError(
                "bundle identifier was changed: expected %s, found %s"
                % (bundle_id, found_bundle)
            )
        executable = info.get("CFBundleExecutable")
        if not isinstance(executable, str) or not executable:
            raise ValueError("Info.plist has no CFBundleExecutable")
        exec_path = "%s/%s" % (app_prefix, executable)
        if exec_path not in names:
            raise ValueError("executable %s is missing from the IPA" % exec_path)
        if expect_info_sha256:
            actual = hashlib.sha256(info_bytes).hexdigest()
            if actual != expect_info_sha256:
                raise ValueError(
                    "Info.plist changed (sha256 %s, expected %s)" % (actual, expect_info_sha256)
                )
        try:
            macho = inspect_bytes(zf.read(exec_path))
        except MachOError as exc:
            raise ValueError("executable is not a valid Mach-O: %s" % exc)
        problems = validate(
            macho,
            require_arm64=True,
            require_unencrypted=True,
            expect_filetype="execute",
            require_load_dylib=expect_dylib,
            forbid_substrings=("substrate", "ellekit", "/orion"),
        )
        if problems:
            raise ValueError("executable check failed: " + "; ".join(problems))

        dylib_path = app_prefix + "/Frameworks/Voltage.dylib"
        if dylib_path not in names:
            raise ValueError("missing injected dylib: %s" % dylib_path)
        try:
            dylib_info = inspect_bytes(zf.read(dylib_path))
        except MachOError as exc:
            raise ValueError("Voltage.dylib is not a valid Mach-O: %s" % exc)
        dylib_problems = validate(dylib_info, require_arm64=True, expect_filetype="dylib")
        if dylib_problems:
            raise ValueError("Voltage.dylib check failed: " + "; ".join(dylib_problems))
        info_sha = hashlib.sha256(info_bytes).hexdigest()
        return {
            "ipa": str(ipa),
            "size": ipa.stat().st_size,
            "bundle_id": found_bundle,
            "executable": executable,
            "app": app_prefix,
            "injected_dylib": expect_dylib,
            "info_plist_sha256": info_sha,
            "load_dylibs": macho["slices"][0]["load_dylibs"] if len(macho["slices"]) == 1 else [
                s["load_dylibs"] for s in macho["slices"]
            ],
        }


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("ipa")
    parser.add_argument("--bundle-id", default="com.roblox.robloxmobile")
    parser.add_argument("--expect-dylib", default=DEFAULT_DYLIB)
    parser.add_argument("--expect-info-sha256", default=None)
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)
    try:
        result = verify(
            Path(args.ipa), args.bundle_id, args.expect_dylib, args.expect_info_sha256
        )
    except (OSError, ValueError, zipfile.BadZipFile) as exc:
        print("error: %s: %s" % (args.ipa, exc), file=sys.stderr)
        return 1
    if args.json:
        print(json.dumps(result, indent=2, sort_keys=True))
    else:
        print(
            "OK: %s -> %s (arm64, %s, Info.plist unchanged)"
            % (result["app"], result["injected_dylib"], result["bundle_id"])
        )
    return 0


if __name__ == "__main__":
    sys.exit(main())
