#!/usr/bin/env bash
# Build Voltage.dylib with Theos on macOS. Requires THEOS and an iOS toolchain.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VOLTAGE_VERSION:-1.0.0}"
BUILD="${VOLTAGE_BUILD:-1}"
THEOS="${THEOS:-$HOME/theos}"
OUT="$ROOT/build"

if [[ "$(uname -s)" != "Darwin" ]]; then
	echo "error: Voltage.dylib must be built on macOS with Xcode and Theos" >&2
	exit 3
fi
if [[ ! -f "$THEOS/makefiles/common.mk" ]]; then
	echo "error: Theos not found at THEOS=$THEOS (run Scripts/install-tools-macos.sh first)" >&2
	exit 3
fi
if [[ ! "$VERSION" =~ ^[0-9A-Za-z._+-]+$ ]]; then
	echo "error: invalid version '$VERSION' (allowed: letters, digits, . _ + -)" >&2
	exit 2
fi
if [[ ! "$BUILD" =~ ^[0-9]+$ ]]; then
	echo "error: invalid build number '$BUILD' (must be numeric)" >&2
	exit 2
fi

export THEOS
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct 2>/dev/null || date +%s)}"
export ZERO_AR_DATE=1
export LC_ALL=C

bash "$ROOT/Scripts/prepare-lua.sh" ios
mkdir -p "$OUT"

echo "Building Voltage ${VERSION} (${BUILD}) with Theos..."
make -C "$ROOT/Tweak" clean >/dev/null 2>&1 || true
make -C "$ROOT/Tweak" -j"$(sysctl -n hw.ncpu)" \
	VOLTAGE_VERSION="$VERSION" VOLTAGE_BUILD="$BUILD" \
	FINALPACKAGE=1 DEBUG=0

DYLIB="$(find "$ROOT/Tweak/.theos/obj" -type f -name 'Voltage.dylib' | head -n 1)"
if [[ -z "$DYLIB" || ! -f "$DYLIB" ]]; then
	echo "error: Theos finished but no Voltage.dylib was produced under Tweak/.theos/obj" >&2
	exit 1
fi
cp "$DYLIB" "$OUT/Voltage.dylib"
chmod 755 "$OUT/Voltage.dylib"

# Fail early if the tweak accidentally depends on jailbreak runtimes.
python3 "$ROOT/Scripts/tools/inspect_macho.py" "$OUT/Voltage.dylib" \
	--expect-filetype dylib --require-arm64 \
	--forbid-dylib-substring substrate \
	--forbid-dylib-substring ellekit \
	--forbid-dylib-substring /orion \
	--forbid-dylib-substring libhooker
# The first otool -L line is the dylib's own install name (Theos uses the
# MobileSubstrate directory by convention), not a linked dependency.
if otool -L "$OUT/Voltage.dylib" | tail -n +2 | grep -Eiq 'substrate|ellekit|libhooker|/orion'; then
	echo "error: Voltage.dylib links a jailbreak-only hook runtime" >&2
	exit 1
fi
if nm -u "$OUT/Voltage.dylib" | grep -Eq '_(MSHook|MSFindSymbol|MSGetImageByName)'; then
	echo "error: Voltage.dylib has unresolved MobileSubstrate symbols" >&2
	exit 1
fi
if ! otool -l "$OUT/Voltage.dylib" | grep -q 'LC_BUILD_VERSION\|LC_VERSION_MIN_IPHONEOS'; then
	echo "error: Voltage.dylib has no iOS platform load command" >&2
	exit 1
fi

SHA="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$OUT/Voltage.dylib")"
COMMIT="${GITHUB_SHA:-$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)}"
cat > "$OUT/build-info.txt" <<EOF
name=Voltage
version=${VERSION}
build=${BUILD}
commit=${COMMIT}
source_date_epoch=${SOURCE_DATE_EPOCH}
dylib_sha256=${SHA}
EOF
echo "Built $OUT/Voltage.dylib"
echo "SHA256 $SHA"
