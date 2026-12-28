#!/usr/bin/env python3
"""Pack a staged bundle directory into a byte-deterministic IPA.

Every entry is sorted by path and receives the same timestamp derived from
SOURCE_DATE_EPOCH. File permissions are preserved. No host-specific metadata
(extended attributes, UID/GID, creation time) is written.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import stat
import sys
import time
import zipfile
from pathlib import Path
from typing import List, Optional, Tuple


def _timestamp(epoch: int) -> Tuple[int, int, int, int, int, int]:
    # The DOS format cannot represent years before 1980 or after 2107.
    epoch = max(315532800, min(epoch, 4354819198))
    tm = time.gmtime(epoch)
    return (tm.tm_year, tm.tm_mon, tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_sec)


def collect_entries(root: Path) -> List[Tuple[str, Path]]:
    entries: List[Tuple[str, Path]] = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        filenames.sort()
        for name in filenames:
            full = Path(dirpath) / name
            rel = full.relative_to(root).as_posix()
            entries.append((rel, full))
    entries.sort(key=lambda item: item[0])
    return entries


def package(root: Path, output: Path, epoch: Optional[int] = None,
            level: int = 6) -> str:
    if not root.is_dir():
        raise ValueError("staging root does not exist: %s" % root)
    if not (root / "Payload").is_dir():
        raise ValueError("staging root has no Payload/ directory: %s" % root)
    if not any(p.is_dir() and p.name.endswith(".app") for p in (root / "Payload").iterdir()):
        raise ValueError("Payload/ contains no .app bundle")
    if epoch is None:
        epoch = int(os.environ.get("SOURCE_DATE_EPOCH", str(int(time.time()))))
    date_time = _timestamp(epoch)
    output.parent.mkdir(parents=True, exist_ok=True)
    tmp = output.with_name(output.name + ".tmp")
    if tmp.exists():
        tmp.unlink()

    entries = collect_entries(root)
    with zipfile.ZipFile(tmp, "w", compression=zipfile.ZIP_DEFLATED,
                         compresslevel=level, allowZip64=True) as zf:
        for rel, full in entries:
            st = full.lstat()
            info = zipfile.ZipInfo(rel, date_time=date_time)
            info.create_system = 3  # Unix, so external_attr carries the mode.
            info.compress_type = zipfile.ZIP_DEFLATED
            info.flag_bits = 0
            if stat.S_ISLNK(st.st_mode):
                target = os.readlink(full).encode("utf-8")
                info.external_attr = (stat.S_IFLNK | 0o777) << 16
                zf.writestr(info, target)
            else:
                mode = stat.S_IMODE(st.st_mode) & 0o777
                info.external_attr = (stat.S_IFREG | mode) << 16
                with open(full, "rb") as handle:
                    zf.writestr(info, handle.read())
    os.replace(tmp, output)
    digest = hashlib.sha256(output.read_bytes()).hexdigest()
    return digest


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("root", help="staging directory that contains Payload/")
    parser.add_argument("output", help="output .ipa path")
    parser.add_argument("--epoch", type=int, default=None)
    parser.add_argument("--level", type=int, default=6, choices=range(0, 10))
    args = parser.parse_args(argv)
    try:
        digest = package(Path(args.root), Path(args.output), args.epoch, args.level)
    except (OSError, ValueError, zipfile.BadZipFile) as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 1
    print("SHA256 %s  %s" % (digest, args.output))
    return 0


if __name__ == "__main__":
    sys.exit(main())
