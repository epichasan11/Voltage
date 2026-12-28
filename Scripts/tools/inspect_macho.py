#!/usr/bin/env python3
"""Inspect Mach-O files without external tools.

Voltage uses this in CI to verify three things before packaging:
  * the Roblox executable is arm64 and not FairPlay-encrypted,
  * Voltage.dylib is an arm64 dylib,
  * the injected LC_LOAD_DYLIB command is present after insert_dylib.

The parser only reads headers and load commands. It never executes input.
"""
from __future__ import annotations

import argparse
import json
import struct
import sys
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional

MH_MAGIC_64 = 0xFEEDFACF
MH_MAGIC = 0xFEEDFACE
FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF
CPU_TYPE_ARM64 = 0x0100000C
CPU_TYPE_X86_64 = 0x01000007
CPU_TYPE_ARM = 12

LC_LOAD_DYLIB = 0x0C
LC_ID_DYLIB = 0x0D
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_REEXPORT_DYLIB = 0x8000001F
LC_LAZY_LOAD_DYLIB = 0x20
LC_LOAD_UPWARD_DYLIB = 0x80000023
LC_ENCRYPTION_INFO_64 = 0x2C

DYLIB_COMMANDS = {
    LC_LOAD_DYLIB: "load",
    LC_LOAD_WEAK_DYLIB: "load_weak",
    LC_REEXPORT_DYLIB: "reexport",
    LC_LAZY_LOAD_DYLIB: "lazy_load",
    LC_LOAD_UPWARD_DYLIB: "load_upward",
    LC_ID_DYLIB: "id",
}

FILETYPES = {
    1: "object",
    2: "execute",
    3: "fvmlib",
    4: "core",
    5: "preload",
    6: "dylib",
    7: "dylinker",
    8: "bundle",
    9: "dylib_stub",
    10: "dsym",
    11: "kext_bundle",
}


class MachOError(ValueError):
    """Raised when bytes are not a supported Mach-O file."""


def arch_name(cputype: int, cpusubtype: int = 0) -> str:
    if cputype == CPU_TYPE_ARM64:
        return "arm64"
    if cputype == CPU_TYPE_X86_64:
        return "x86_64"
    if cputype == CPU_TYPE_ARM:
        return "armv7"
    return "cpu_0x%x" % cputype


def _cstring_at(data: bytes, start: int, limit: int) -> str:
    end = data.find(b"\x00", start, limit)
    if end < 0:
        end = limit
    return data[start:end].decode("utf-8", "replace")


def _inspect_thin(data: bytes) -> Dict[str, Any]:
    if len(data) < 28:
        raise MachOError("file is too small to be a Mach-O binary")
    magic_le = struct.unpack_from("<I", data, 0)[0]
    if magic_le != MH_MAGIC_64:
        if magic_le == MH_MAGIC:
            raise MachOError("32-bit Mach-O is not supported; Voltage requires arm64")
        raise MachOError("unsupported Mach-O magic 0x%08x" % magic_le)

    (magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds,
     flags, _reserved) = struct.unpack_from("<IIIIIIII", data, 0)
    if len(data) < 32 + sizeofcmds:
        raise MachOError("truncated load commands")

    load_dylibs: List[str] = []
    id_dylib: Optional[str] = None
    cryptid = 0
    cryptoff = 0
    cryptsize = 0
    has_encryption_info = False

    offset = 32
    limit = 32 + sizeofcmds
    for _ in range(ncmds):
        if offset + 8 > limit:
            raise MachOError("load command header runs past sizeofcmds")
        cmd, cmdsize = struct.unpack_from("<II", data, offset)
        if cmdsize < 8 or offset + cmdsize > limit:
            raise MachOError("invalid load command size %d at offset %d" % (cmdsize, offset))
        if cmd in DYLIB_COMMANDS and cmdsize >= 24:
            name_offset = struct.unpack_from("<I", data, offset + 8)[0]
            if 24 <= name_offset < cmdsize:
                name = _cstring_at(data, offset + name_offset, offset + cmdsize)
                kind = DYLIB_COMMANDS[cmd]
                if kind == "id":
                    id_dylib = name
                else:
                    load_dylibs.append(name)
        elif cmd == LC_ENCRYPTION_INFO_64 and cmdsize >= 20:
            cryptoff, cryptsize, cryptid = struct.unpack_from("<III", data, offset + 8)
            has_encryption_info = True
        offset += cmdsize

    return {
        "arch": arch_name(cputype, cpusubtype),
        "cputype": cputype,
        "cpusubtype": cpusubtype,
        "filetype": FILETYPES.get(filetype, "filetype_%d" % filetype),
        "filetype_code": filetype,
        "encrypted": cryptid != 0,
        "cryptid": cryptid,
        "cryptoff": cryptoff,
        "cryptsize": cryptsize,
        "has_encryption_info": has_encryption_info,
        "ncmds": ncmds,
        "sizeofcmds": sizeofcmds,
        "flags": flags,
        "id_dylib": id_dylib,
        "load_dylibs": load_dylibs,
    }


def inspect_bytes(data: bytes) -> Dict[str, Any]:
    """Return a description of every Mach-O slice in *data*."""
    if len(data) < 4:
        raise MachOError("file is empty or too small")
    magic_be = struct.unpack_from(">I", data, 0)[0]
    if magic_be in (FAT_MAGIC, FAT_MAGIC_64):
        is_64 = magic_be == FAT_MAGIC_64
        if len(data) < 8:
            raise MachOError("truncated fat header")
        nfat = struct.unpack_from(">I", data, 4)[0]
        entry_size = 32 if is_64 else 20
        if nfat == 0 or nfat > 32:
            raise MachOError("implausible fat architecture count %d" % nfat)
        if len(data) < 8 + nfat * entry_size:
            raise MachOError("truncated fat architecture table")
        slices: List[Dict[str, Any]] = []
        for index in range(nfat):
            base = 8 + index * entry_size
            if is_64:
                cputype, cpusubtype, offset, size, _align, _res = struct.unpack_from(
                    ">IIQQII", data, base
                )
            else:
                cputype, cpusubtype, offset, size, _align = struct.unpack_from(
                    ">IIIII", data, base
                )
            if offset + size > len(data) or size < 28:
                raise MachOError("fat slice %d is outside the file" % index)
            sl = _inspect_thin(data[offset:offset + size])
            if sl["cputype"] != cputype:
                sl["arch"] = arch_name(cputype, cpusubtype)
            slices.append(sl)
        return {"fat": True, "slices": slices}

    return {"fat": False, "slices": [_inspect_thin(data)]}


def inspect_file(path: Path) -> Dict[str, Any]:
    data = path.read_bytes()
    result = inspect_bytes(data)
    result["path"] = str(path)
    result["size"] = len(data)
    return result


def format_summary(info: Dict[str, Any]) -> str:
    lines: List[str] = []
    label = info.get("path", "<memory>")
    lines.append("%s (%d bytes, %s)" % (label, info.get("size", 0), "fat" if info["fat"] else "thin"))
    for sl in info["slices"]:
        lock = "ENCRYPTED cryptid=%d" % sl["cryptid"] if sl["encrypted"] else "unencrypted"
        lines.append(
            "  %s %s %s, %s, %d load dylibs"
            % (sl["arch"], sl["filetype"], "fat-slice" if info["fat"] else "", lock, len(sl["load_dylibs"]))
        )
        if sl.get("id_dylib"):
            lines.append("    id: %s" % sl["id_dylib"])
        for dylib in sl["load_dylibs"]:
            lines.append("    -> %s" % dylib)
    return "\n".join(lines)


def validate(
    info: Dict[str, Any],
    *,
    require_arm64: bool = False,
    require_unencrypted: bool = False,
    expect_filetype: Optional[str] = None,
    require_load_dylib: Optional[str] = None,
    forbid_substrings: Iterable[str] = (),
) -> List[str]:
    """Return a list of human-readable problems; empty means valid."""
    problems: List[str] = []
    slices = info["slices"]
    arm64_slices = [s for s in slices if s["arch"] == "arm64"]
    if require_arm64 and not arm64_slices:
        problems.append(
            "no arm64 slice found (architectures: %s)" % ", ".join(s["arch"] for s in slices)
        )
    if expect_filetype and expect_filetype != "any":
        wrong = [s["filetype"] for s in slices if s["filetype"] != expect_filetype]
        if wrong:
            problems.append(
                "expected Mach-O filetype %s, found %s" % (expect_filetype, ", ".join(wrong))
            )
    for sl in slices:
        target_slices = [sl] if (require_arm64 and arm64_slices) else slices
        if sl not in target_slices:
            continue
        if require_unencrypted and sl["encrypted"]:
            problems.append(
                "%s slice is FairPlay-encrypted (LC_ENCRYPTION_INFO_64 cryptid=%d). "
                "Use a decrypted IPA." % (sl["arch"], sl["cryptid"])
            )
        if require_load_dylib:
            if require_load_dylib not in sl["load_dylibs"]:
                problems.append(
                    "%s slice does not load %s" % (sl["arch"], require_load_dylib)
                )
        for needle in forbid_substrings:
            for dylib in sl["load_dylibs"]:
                if needle.lower() in dylib.lower():
                    problems.append(
                        "%s slice loads forbidden dependency %s (matches %r)"
                        % (sl["arch"], dylib, needle)
                    )
    return problems


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("path", help="Mach-O file to inspect")
    parser.add_argument("--json", action="store_true", help="emit JSON")
    parser.add_argument("--quiet", action="store_true", help="print nothing on success")
    parser.add_argument("--require-arm64", action="store_true")
    parser.add_argument("--require-unencrypted", action="store_true")
    parser.add_argument(
        "--expect-filetype", choices=["any", "execute", "dylib", "bundle"], default="any"
    )
    parser.add_argument("--require-load-dylib", default=None)
    parser.add_argument(
        "--forbid-dylib-substring",
        action="append",
        default=[],
        help="fail if a load command contains this substring (case-insensitive)",
    )
    return parser


def main(argv: Optional[List[str]] = None) -> int:
    args = _build_parser().parse_args(argv)
    path = Path(args.path)
    if not path.is_file():
        print("error: Mach-O file not found: %s" % path, file=sys.stderr)
        return 1
    try:
        info = inspect_file(path)
    except (MachOError, OSError) as exc:
        print("error: %s: %s" % (path, exc), file=sys.stderr)
        return 1

    problems = validate(
        info,
        require_arm64=args.require_arm64,
        require_unencrypted=args.require_unencrypted,
        expect_filetype=args.expect_filetype,
        require_load_dylib=args.require_load_dylib,
        forbid_substrings=args.forbid_dylib_substring,
    )
    if args.json:
        print(json.dumps(info, indent=2, sort_keys=True))
    elif not args.quiet:
        print(format_summary(info))
    if problems:
        for problem in problems:
            print("error: %s: %s" % (path, problem), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
