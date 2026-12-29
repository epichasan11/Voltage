#!/usr/bin/env bash
# Resolve the Roblox IPA build input. Never prints a URL (it may contain a token).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/build/roblox.ipa}"
URL="${ROBLOX_IPA_URL:-}"
LOCAL="${ROBLOX_IPA_LOCAL:-$ROOT/IPA/roblox.ipa}"
EXPECTED_VERSION="${ROBLOX_IPA_EXPECTED_VERSION:-}"
EXPECTED_SHA256="${ROBLOX_IPA_SHA256:-}"

mkdir -p "$(dirname "$OUT")"
rm -f "$OUT.part"

if [[ -n "$EXPECTED_SHA256" ]] && { [[ ${#EXPECTED_SHA256} -ne 64 ]] || [[ "$EXPECTED_SHA256" =~ [^0-9a-f] ]]; }; then
	echo "error: ROBLOX_IPA_SHA256 must be 64 lowercase hex characters" >&2
	exit 2
fi

if [[ -n "$URL" ]]; then
	case "$URL" in
		file://*)
			SRC="${URL#file://}"
			[[ -f "$SRC" ]] || { echo "error: ROBLOX_IPA_URL points to a missing file" >&2; exit 2; }
			cp "$SRC" "$OUT"
			;;
		http://*|https://*)
			echo "Downloading Roblox IPA input..."
			if ! curl -fL --retry 3 --retry-delay 3 --connect-timeout 30 --max-time 1200 \
				-A "Voltage-CI/1.0" --silent --show-error -o "$OUT.part" "$URL"; then
				rm -f "$OUT.part"
				echo "error: could not download the Roblox IPA. Use a direct HTTP(S) link to an unencrypted arm64 IPA." >&2
				exit 2
			fi
			mv "$OUT.part" "$OUT"
			;;
		*)
			if [[ -f "$URL" ]]; then
				cp "$URL" "$OUT"
			else
				echo "error: ROBLOX_IPA_URL must be an http(s) URL, file:// URL, or local path" >&2
				exit 2
			fi
			;;
	esac
elif [[ -f "$LOCAL" ]]; then
	echo "Using local Roblox IPA input: IPA/roblox.ipa"
	cp "$LOCAL" "$OUT"
else
	cat >&2 <<'EOF'
error: no Roblox IPA build input found.

Voltage does not ship Roblox. The default Roblox IPA is pinned in
roblox-ipa.json (version, URL, SHA-256). Provide an unencrypted arm64 Roblox IPA:
  * workflow_dispatch: leave roblox_ipa_url empty to use roblox-ipa.json, or set
    roblox_ipa_url (and roblox_ipa_sha256) for a one-off build, or
  * local build: set ROBLOX_IPA_URL, or place the file at IPA/roblox.ipa (gitignored).

The App Store IPA is FairPlay-encrypted and cannot be used. Decrypt it on a
device you own, or use an IPA that you are legally allowed to modify.
EOF
	exit 2
fi

if [[ ! -f "$OUT" ]]; then
	echo "error: IPA input missing after download" >&2
	exit 2
fi
SIZE="$(python3 -c 'import os,sys; print(os.path.getsize(sys.argv[1]))' "$OUT")"
if [[ "$SIZE" -lt 1048576 ]]; then
	echo "error: downloaded file is only ${SIZE} bytes and cannot be a Roblox IPA" >&2
	exit 2
fi

if [[ -n "$EXPECTED_SHA256" ]]; then
	ACTUAL="$(python3 -c 'import hashlib,sys; h=hashlib.sha256(); f=open(sys.argv[1],"rb"); [h.update(b) for b in iter(lambda: f.read(1048576), b"")]; print(h.hexdigest())' "$OUT")"
	if [[ "$ACTUAL" != "$EXPECTED_SHA256" ]]; then
		echo "error: Roblox IPA SHA-256 mismatch (got $ACTUAL, expected $EXPECTED_SHA256)" >&2
		exit 2
	fi
fi

INFO_VERSION="$(python3 - "$OUT" "$EXPECTED_VERSION" <<'PY'
import plistlib, re, sys, zipfile
path, expected = sys.argv[1], sys.argv[2]
try:
    with zipfile.ZipFile(path) as zf:
        names = set(zf.namelist())
        apps = sorted({n.split("/")[1] for n in names if n.startswith("Payload/") and len(n.split("/")) >= 3 and n.split("/")[1].endswith(".app")})
        if len(apps) != 1:
            raise ValueError("expected exactly one Payload/*.app bundle, found %s" % (apps or "none"))
        info_name = "Payload/%s/Info.plist" % apps[0]
        if info_name not in names:
            raise ValueError("missing %s" % info_name)
        info = plistlib.loads(zf.read(info_name))
        if info.get("CFBundleIdentifier") != "com.roblox.robloxmobile":
            raise ValueError("unexpected bundle identifier: %r (need com.roblox.robloxmobile)" % info.get("CFBundleIdentifier"))
        if not info.get("CFBundleExecutable"):
            raise ValueError("Info.plist has no CFBundleExecutable")
        version = str(info.get("CFBundleShortVersionString") or "")
        if not re.fullmatch(r"[0-9A-Za-z._+-]+", version):
            raise ValueError("Info.plist has an invalid or missing Roblox version: %r" % version)
        if expected and version != expected:
            raise ValueError("Roblox version mismatch: IPA is %s, roblox-ipa.json pins %s" % (version, expected))
except (zipfile.BadZipFile, KeyError, ValueError, OSError) as exc:
    print("error: Roblox IPA input is not usable: %s" % exc, file=sys.stderr)
    sys.exit(2)
print(version)
PY
)" || exit 2

echo "IPA input validated: Roblox ${INFO_VERSION} (com.roblox.robloxmobile)"

SHA="$(python3 -c 'import hashlib,sys; h=hashlib.sha256(); f=open(sys.argv[1],"rb"); [h.update(b) for b in iter(lambda: f.read(1048576), b"")]; print(h.hexdigest())' "$OUT")"
cat > "$(dirname "$OUT")/roblox-source.env" <<EOF
ROBLOX_BASE_VERSION=${INFO_VERSION}
ROBLOX_BASE_SHA256=${SHA}
EOF
echo "IPA input: $OUT"
echo "SHA256 $SHA"
