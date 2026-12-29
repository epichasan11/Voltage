#!/usr/bin/env python3
"""Unit tests for the CI helper tools. Run: python3 -m unittest discover -s Tests/tools"""
from __future__ import annotations

import hashlib
import io
import json
import os
import plistlib
import shutil
import struct
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Scripts" / "tools"))

import inspect_macho  # noqa: E402
import package_ipa  # noqa: E402
import roblox_source  # noqa: E402
import verify_ipa  # noqa: E402

ARM64 = 0x0100000C
X86_64 = 0x01000007


def dylib_command(cmd: int, name: str) -> bytes:
    raw = name.encode() + b"\x00"
    cmdsize = 24 + len(raw)
    cmdsize = (cmdsize + 7) & ~7
    body = struct.pack("<IIIIII", cmd, cmdsize, 24, 0, 0x10000, 0x10000)
    return (body + raw).ljust(cmdsize, b"\x00")


def encryption_command(cryptid: int) -> bytes:
    return struct.pack("<IIIIII", 0x2C, 24, 0x4000, 0x1000, cryptid, 0)


def make_macho(filetype: int = 2, cputype: int = ARM64, cryptid: int = 0,
               dylibs=()) -> bytes:
    cmds = [dylib_command(0x0C, d) for d in dylibs]
    if filetype == 2:
        cmds.append(encryption_command(cryptid))
    blob = b"".join(cmds)
    header = struct.pack("<IIIIIIII", 0xFEEDFACF, cputype, 0, filetype, len(cmds), len(blob), 0, 0)
    return header + blob + b"\x00" * 4096


def make_fat(slices) -> bytes:
    n = len(slices)
    header = struct.pack(">II", 0xCAFEBABE, n)
    offset = 4096
    entries = b""
    payload = b""
    cursor = offset
    for data in slices:
        slice_cpu = struct.unpack_from("<I", data, 4)[0]
        entries += struct.pack(">IIIII", slice_cpu, 0, cursor, len(data), 12)
        pad = ((len(data) + 4095) // 4096) * 4096
        payload += data.ljust(pad, b"\x00")
        cursor += pad
    out = header + entries
    return out.ljust(offset, b"\x00") + payload


def info_plist(bundle="com.roblox.robloxmobile", executable="Roblox", version="2.751.1587") -> bytes:
    return plistlib.dumps({
        "CFBundleIdentifier": bundle,
        "CFBundleExecutable": executable,
        "CFBundleShortVersionString": version,
        "CFBundleVersion": version,
    })


def build_ipa(path: Path, exec_bytes: bytes | None = None, include_dylib: bool = False,
              bundle: str = "com.roblox.robloxmobile", extra_entries=None) -> None:
    if exec_bytes is None:
        exec_bytes = make_macho(dylibs=["@executable_path/Frameworks/Voltage.dylib"] if include_dylib else [])
    entries = {
        "Payload/Roblox.app/Info.plist": info_plist(bundle=bundle),
        "Payload/Roblox.app/Roblox": exec_bytes,
    }
    if include_dylib:
        entries["Payload/Roblox.app/Frameworks/Voltage.dylib"] = make_macho(filetype=6)
    if extra_entries:
        entries.update(extra_entries)
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as zf:
        for name, data in sorted(entries.items()):
            zi = zipfile.ZipInfo(name, (2024, 1, 1, 0, 0, 0))
            zi.external_attr = 0o100755 << 16
            zf.writestr(zi, data)


class InspectMachOTests(unittest.TestCase):
    def test_thin_arm64_execute_is_valid(self):
        data = make_macho(dylibs=["/usr/lib/libSystem.B.dylib", "/System/Library/Frameworks/UIKit.framework/UIKit"])
        info = inspect_macho.inspect_bytes(data)
        self.assertFalse(info["fat"])
        sl = info["slices"][0]
        self.assertEqual(sl["arch"], "arm64")
        self.assertEqual(sl["filetype"], "execute")
        self.assertFalse(sl["encrypted"])
        self.assertIn("/System/Library/Frameworks/UIKit.framework/UIKit", sl["load_dylibs"])
        self.assertEqual(inspect_macho.validate(info, require_arm64=True, expect_filetype="execute"), [])

    def test_encrypted_execute_is_rejected(self):
        data = make_macho(cryptid=1)
        info = inspect_macho.inspect_bytes(data)
        self.assertTrue(info["slices"][0]["encrypted"])
        problems = inspect_macho.validate(info, require_arm64=True, require_unencrypted=True)
        self.assertTrue(any("FairPlay" in p for p in problems))

    def test_wrong_arch_is_rejected(self):
        data = make_macho(cputype=X86_64)
        info = inspect_macho.inspect_bytes(data)
        self.assertEqual(info["slices"][0]["arch"], "x86_64")
        self.assertTrue(inspect_macho.validate(info, require_arm64=True))

    def test_missing_dylib_is_reported(self):
        info = inspect_macho.inspect_bytes(make_macho(dylibs=["/usr/lib/libSystem.B.dylib"]))
        problems = inspect_macho.validate(
            info, require_load_dylib="@executable_path/Frameworks/Voltage.dylib"
        )
        self.assertEqual(len(problems), 1)

    def test_forbidden_dependency(self):
        info = inspect_macho.inspect_bytes(make_macho(dylibs=["/usr/lib/libsubstrate.dylib"]))
        problems = inspect_macho.validate(info, forbid_substrings=("substrate",))
        self.assertEqual(len(problems), 1)

    def test_fat_binary_is_parsed(self):
        data = make_fat([make_macho(cputype=ARM64), make_macho(cputype=X86_64)])
        info = inspect_macho.inspect_bytes(data)
        self.assertTrue(info["fat"])
        self.assertEqual([s["arch"] for s in info["slices"]], ["arm64", "x86_64"])

    def test_garbage_is_rejected(self):
        with self.assertRaises(inspect_macho.MachOError):
            inspect_macho.inspect_bytes(b"not a mach-o file at all")


class PackageTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="voltage-test-"))

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def test_package_is_deterministic_and_roundtrips(self):
        root = self.tmp / "stage"
        (root / "Payload" / "Roblox.app" / "Frameworks").mkdir(parents=True)
        (root / "Payload" / "Roblox.app" / "Info.plist").write_bytes(info_plist())
        exe = root / "Payload" / "Roblox.app" / "Roblox"
        exe.write_bytes(make_macho(dylibs=["@executable_path/Frameworks/Voltage.dylib"]))
        exe.chmod(0o755)
        (root / "Payload" / "Roblox.app" / "Frameworks" / "Voltage.dylib").write_bytes(
            make_macho(filetype=6))
        a = self.tmp / "a.ipa"
        b = self.tmp / "b.ipa"
        package_ipa.package(root, a, epoch=1700000000)
        os.utime(exe, (1800000000, 1800000000))
        package_ipa.package(root, b, epoch=1700000000)
        self.assertEqual(a.read_bytes(), b.read_bytes())
        with zipfile.ZipFile(a) as zf:
            names = zf.namelist()
            self.assertEqual(names, sorted(names))
            mode = (zf.getinfo("Payload/Roblox.app/Roblox").external_attr >> 16) & 0o777
            self.assertEqual(mode, 0o755)

    def test_package_requires_payload(self):
        empty = self.tmp / "empty"
        empty.mkdir()
        with self.assertRaises(ValueError):
            package_ipa.package(empty, self.tmp / "x.ipa", epoch=1700000000)


class VerifyIpaTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="voltage-verify-"))

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def test_valid_injected_ipa_passes(self):
        ipa = self.tmp / "ok.ipa"
        build_ipa(ipa, include_dylib=True)
        result = verify_ipa.verify(ipa)
        self.assertEqual(result["bundle_id"], "com.roblox.robloxmobile")
        self.assertIn("@executable_path/Frameworks/Voltage.dylib", result["load_dylibs"])

    def test_uninjected_ipa_fails(self):
        ipa = self.tmp / "plain.ipa"
        build_ipa(ipa, include_dylib=False)
        with self.assertRaises(ValueError):
            verify_ipa.verify(ipa)

    def test_changed_bundle_id_fails(self):
        ipa = self.tmp / "wrong-id.ipa"
        build_ipa(ipa, include_dylib=True, bundle="com.example.voltage")
        with self.assertRaises(ValueError):
            verify_ipa.verify(ipa)

    def test_changed_info_plist_fails_hash_check(self):
        ipa = self.tmp / "ok.ipa"
        build_ipa(ipa, include_dylib=True)
        with self.assertRaises(ValueError):
            verify_ipa.verify(ipa, expect_info_sha256="0" * 64)

    def test_encrypted_input_fails(self):
        ipa = self.tmp / "enc.ipa"
        build_ipa(ipa, exec_bytes=make_macho(cryptid=1, dylibs=["@executable_path/Frameworks/Voltage.dylib"]),
                  include_dylib=True)
        with self.assertRaises(ValueError):
            verify_ipa.verify(ipa)

    def test_missing_dylib_file_fails(self):
        ipa = self.tmp / "nodll.ipa"
        with zipfile.ZipFile(ipa, "w") as zf:
            zf.writestr("Payload/Roblox.app/Info.plist", info_plist())
            zf.writestr("Payload/Roblox.app/Roblox",
                        make_macho(dylibs=["@executable_path/Frameworks/Voltage.dylib"]))
        with self.assertRaises(ValueError):
            verify_ipa.verify(ipa)


class RobloxSourceTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="voltage-roblox-"))

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def test_repository_lock_has_required_fields(self):
        lock = roblox_source.load_lock()
        self.assertRegex(lock["version"], r"^[0-9A-Za-z._+-]+$")
        self.assertTrue(lock["url"].startswith("https://"))
        self.assertRegex(lock["sha256"], r"^[0-9a-f]{64}$")
        self.assertEqual(lock.get("bundle_id"), "com.roblox.robloxmobile")

    def test_invalid_lock_is_rejected(self):
        path = self.tmp / "roblox-ipa.json"
        path.write_text(json.dumps({"version": "1.0", "url": "https://example.com/a.ipa", "sha256": "xyz"}))
        with self.assertRaises(ValueError):
            roblox_source.load_lock(path)


if __name__ == "__main__":
    unittest.main()
