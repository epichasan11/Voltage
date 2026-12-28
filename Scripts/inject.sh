#!/usr/bin/env bash
# Inject Voltage.dylib into an unencrypted arm64 Roblox IPA without changing its metadata.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOLS="$ROOT/Scripts/tools"
INPUT_IPA="${1:-}"
DYLIB="${2:-}"
WORK="${3:-}"
LOAD_PATH="@executable_path/Frameworks/Voltage.dylib"

if [[ -z "$INPUT_IPA" || -z "$DYLIB" || -z "$WORK" ]]; then
	echo "usage: $0 <input.ipa> <Voltage.dylib> <workdir>" >&2
	exit 2
fi
case "$WORK" in
	""|"/"|"$ROOT"|"$HOME") echo "error: refusing to use unsafe workdir '$WORK'" >&2; exit 2 ;;
esac
[[ -f "$INPUT_IPA" ]] || { echo "error: input IPA not found: $INPUT_IPA" >&2; exit 2; }
[[ -f "$DYLIB" ]] || { echo "error: dylib not found: $DYLIB" >&2; exit 2; }
for tool in unzip ldid insert_dylib python3; do
	command -v "$tool" >/dev/null 2>&1 || { echo "error: required tool '$tool' not found in PATH" >&2; exit 3; }
done

rm -rf "$WORK"
STAGE="$WORK/stage"
mkdir -p "$STAGE"
unzip -q "$INPUT_IPA" -d "$STAGE"

APP_DIR="$(find "$STAGE/Payload" -maxdepth 1 -mindepth 1 -type d -name '*.app' 2>/dev/null | head -n 1 || true)"
APP_COUNT="$(find "$STAGE/Payload" -maxdepth 1 -mindepth 1 -type d -name '*.app' 2>/dev/null | wc -l | tr -d ' ')"
if [[ "$APP_COUNT" != "1" || -z "$APP_DIR" ]]; then
	echo "error: input IPA must contain exactly one Payload/*.app bundle" >&2
	exit 2
fi

PARSED="$(python3 - "$APP_DIR/Info.plist" <<'PY'
import plistlib, sys
try:
    info = plistlib.load(open(sys.argv[1], "rb"))
except Exception as exc:
    print("ERROR %s" % exc)
    sys.exit(1)
bundle = info.get("CFBundleIdentifier", "")
exe = info.get("CFBundleExecutable", "")
if bundle != "com.roblox.robloxmobile":
    print("BUNDLE %s" % bundle)
    sys.exit(1)
if not exe:
    print("ERROR missing CFBundleExecutable")
    sys.exit(1)
print("EXE %s" % exe)
PY
)" || {
	echo "error: input IPA is not a Roblox IPA (bundle id must be com.roblox.robloxmobile)" >&2
	exit 2
}
EXEC_NAME="${PARSED#EXE }"
EXECUTABLE="$APP_DIR/$EXEC_NAME"
[[ -f "$EXECUTABLE" ]] || { echo "error: executable '$EXEC_NAME' missing in app bundle" >&2; exit 2; }

# Reject encrypted or already-patched input with a clear message before changing anything.
python3 "$TOOLS/inspect_macho.py" "$EXECUTABLE" --quiet \
	--expect-filetype execute --require-arm64 --require-unencrypted \
	--forbid-dylib-substring "Voltage.dylib"
python3 "$TOOLS/inspect_macho.py" "$DYLIB" --quiet \
	--expect-filetype dylib --require-arm64 \
	--forbid-dylib-substring substrate --forbid-dylib-substring ellekit --forbid-dylib-substring libhooker

# Keep the original metadata and entitlements as immutable references for verification.
ORIGINAL_INFO="$WORK/original-Info.plist"
ENTITLEMENTS="$WORK/entitlements.plist"
cp "$APP_DIR/Info.plist" "$ORIGINAL_INFO"
if ! ldid -e "$EXECUTABLE" > "$ENTITLEMENTS" 2>"$WORK/ldid-extract.err"; then
	echo "error: could not extract the original Roblox entitlements with ldid -e" >&2
	cat "$WORK/ldid-extract.err" >&2
	exit 1
fi
if [[ ! -s "$ENTITLEMENTS" ]] || ! python3 - "$ENTITLEMENTS" <<'PY'
import plistlib, sys
try:
    data = plistlib.load(open(sys.argv[1], "rb"))
except Exception:
    sys.exit(1)
sys.exit(0 if isinstance(data, dict) else 1)
PY
then
	echo "error: original Roblox entitlements are missing or unreadable; use an unencrypted, signed Roblox IPA" >&2
	exit 1
fi

# Stage the tweak and add the LC_LOAD_DYLIB command.
mkdir -p "$APP_DIR/Frameworks"
DYLIB_DEST="$APP_DIR/Frameworks/Voltage.dylib"
if [[ -e "$DYLIB_DEST" ]]; then
	echo "error: input IPA already contains Frameworks/Voltage.dylib; use an unpatched Roblox IPA" >&2
	exit 2
fi
cp "$DYLIB" "$DYLIB_DEST"
chmod 755 "$DYLIB_DEST"

insert_dylib --inplace --strip-codesig --all-yes "$LOAD_PATH" "$EXECUTABLE"

python3 "$TOOLS/inspect_macho.py" "$EXECUTABLE" --quiet \
	--expect-filetype execute --require-arm64 --require-unencrypted \
	--require-load-dylib "$LOAD_PATH"
if ! cmp -s "$APP_DIR/Info.plist" "$ORIGINAL_INFO"; then
	echo "error: Info.plist changed during injection" >&2
	exit 1
fi

python3 - "$WORK/inject.env" "$STAGE" "$APP_DIR" "$EXEC_NAME" "$EXECUTABLE" "$ENTITLEMENTS" "$ORIGINAL_INFO" <<'PY'
import shlex, sys
keys = ["IPA_ROOT", "APP_DIR", "EXEC_NAME", "EXECUTABLE", "ENTITLEMENTS", "ORIGINAL_INFO_PLIST"]
with open(sys.argv[1], "w") as f:
    for key, value in zip(keys, sys.argv[2:]):
        f.write("%s=%s\n" % (key, shlex.quote(value)))
PY

echo "Injected $LOAD_PATH into $EXEC_NAME"
echo "  staged app:  $APP_DIR"
echo "  entitlements: $ENTITLEMENTS"
