#!/usr/bin/env bash
# Re-sign the staged bundle.
#   With VOLTAGE_P12 + VOLTAGE_PROFILE: zsign signs with the Apple identity and
#   embeds the original entitlements (usable for AltStore / Sideloadly).
#   Without signing secrets: ldid -S with the original entitlements (ad-hoc,
#   usable for TrollStore; AltStore / Sideloadly can re-sign this IPA on install).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${1:-}"
OUT_DIR="${2:-}"
VERSION="${3:-1.0.0}"
BUILD="${4:-1}"

if [[ -z "$WORK" || -z "$OUT_DIR" ]]; then
	echo "usage: $0 <workdir-from-inject.sh> <outdir> [version] [build]" >&2
	exit 2
fi
if [[ ! -f "$WORK/inject.env" ]]; then
	echo "error: $WORK/inject.env not found (run Scripts/inject.sh first)" >&2
	exit 2
fi
if [[ ! "$VERSION" =~ ^[0-9A-Za-z._+-]+$ || ! "$BUILD" =~ ^[0-9]+$ ]]; then
	echo "error: invalid version or build number" >&2
	exit 2
fi

set -a
# shellcheck disable=SC1091
. "$WORK/inject.env"
set +a

mkdir -p "$OUT_DIR"
P12="${VOLTAGE_P12:-}"
PROFILE="${VOLTAGE_PROFILE:-}"
PASSWORD="${VOLTAGE_P12_PASSWORD:-}"

if [[ -n "$P12" || -n "$PROFILE" || -n "$PASSWORD" ]]; then
	if [[ -z "$P12" || -z "$PROFILE" ]]; then
		echo "error: incomplete signing secrets: VOLTAGE_P12 and VOLTAGE_PROFILE are both required (VOLTAGE_P12_PASSWORD is optional)" >&2
		exit 2
	fi
	[[ -f "$P12" ]] || { echo "error: P12 file not found: $P12" >&2; exit 2; }
	[[ -f "$PROFILE" ]] || { echo "error: provisioning profile not found: $PROFILE" >&2; exit 2; }
	command -v zsign >/dev/null 2>&1 || { echo "error: zsign is required for signed builds (install with Scripts/install-tools-macos.sh)" >&2; exit 3; }
	MODE="signed"
	OUT_IPA="$OUT_DIR/Voltage-${VERSION}-${BUILD}-${MODE}.ipa"
	ZSIGN_IPA="$WORK/zsign-output.ipa"
	echo "Signing with P12 identity and provisioning profile (original entitlements kept)..."
	if ! zsign -f -k "$P12" -p "$PASSWORD" -m "$PROFILE" -e "$ENTITLEMENTS" \
		-o "$ZSIGN_IPA" -z 6 "$APP_DIR" >"$WORK/zsign.log" 2>&1; then
		echo "error: zsign failed. Output:" >&2
		tail -n 60 "$WORK/zsign.log" >&2 || true
		exit 1
	fi
	rm -rf "$WORK/zsigned"
	mkdir -p "$WORK/zsigned"
	unzip -q "$ZSIGN_IPA" -d "$WORK/zsigned"
	ZSIGNED_APP="$(find "$WORK/zsigned/Payload" -maxdepth 1 -mindepth 1 -type d -name '*.app' | head -n 1)"
	if [[ -z "$ZSIGNED_APP" || ! -f "$ZSIGNED_APP/Info.plist" ]]; then
		echo "error: zsign output has no Payload/*.app/Info.plist" >&2
		exit 1
	fi
	if ! cmp -s "$ZSIGNED_APP/Info.plist" "$ORIGINAL_INFO_PLIST"; then
		echo "error: zsign modified Info.plist; refusing to ship" >&2
		exit 1
	fi
	python3 "$ROOT/Scripts/tools/package_ipa.py" "$WORK/zsigned" "$OUT_IPA" --level 6 >/dev/null
else
	command -v ldid >/dev/null 2>&1 || { echo "error: ldid is required for ad-hoc signing" >&2; exit 3; }
	MODE="adhoc"
	OUT_IPA="$OUT_DIR/Voltage-${VERSION}-${BUILD}-${MODE}.ipa"
	echo "Signing ad-hoc with ldid -S and original Roblox entitlements..."
	ldid -S "$APP_DIR/Frameworks/Voltage.dylib"
	ldid "-S$ENTITLEMENTS" "$APP_DIR/$EXEC_NAME"
	python3 "$ROOT/Scripts/tools/package_ipa.py" "$IPA_ROOT" "$OUT_IPA" --level 6 >/dev/null
fi

python3 "$ROOT/Scripts/tools/verify_ipa.py" "$OUT_IPA" \
	--bundle-id com.roblox.robloxmobile \
	--expect-dylib "@executable_path/Frameworks/Voltage.dylib" \
	--expect-info-sha256 "$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$ORIGINAL_INFO_PLIST")"

SHA="$(python3 -c 'import hashlib,sys; h=hashlib.sha256(); f=open(sys.argv[1],"rb"); [h.update(b) for b in iter(lambda: f.read(1048576), b"")]; print(h.hexdigest())' "$OUT_IPA")"
printf '%s  %s\n' "$SHA" "$(basename "$OUT_IPA")" > "$OUT_IPA.sha256"
printf '%s\n' "$OUT_IPA" > "$WORK/ipa-path.txt"
printf '%s\n' "$MODE" > "$WORK/sign-mode.txt"
echo "Signed IPA: $OUT_IPA ($MODE)"
echo "SHA256 $SHA"
