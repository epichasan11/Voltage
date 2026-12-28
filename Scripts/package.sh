#!/usr/bin/env bash
# Deterministically package a staging directory (must contain Payload/*.app).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${1:-}"
OUT="${2:-}"
if [[ -z "$SRC" || -z "$OUT" ]]; then
	echo "usage: $0 <staging-dir-containing-Payload> <out.ipa>" >&2
	exit 2
fi
if [[ ! -d "$SRC/Payload" ]]; then
	echo "error: $SRC has no Payload/ directory" >&2
	exit 2
fi
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct 2>/dev/null || date +%s)}"
python3 "$ROOT/Scripts/tools/package_ipa.py" "$SRC" "$OUT" --level 6
