#!/usr/bin/env bash
# Install the pinned macOS build toolchain used by GitHub Actions.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CI_DIR="${VOLTAGE_CI_DIR:-$ROOT/.ci}"
THEOS="${THEOS:-$CI_DIR/theos}"
TOOLS="${VOLTAGE_TOOLS:-$CI_DIR/tools/bin}"
CACHE="$ROOT/vendor-cache"

THEOS_COMMIT="90af1a6c481f59c42fe2c8ea5a69dcc7a26d197a"
SDK_NAME="iPhoneOS16.5.sdk"
SDK_URL="https://github.com/theos/sdks/releases/download/master-146e41f/iPhoneOS16.5.sdk.tar.xz"
SDK_SHA256="5e0fd3f01266cce4ce012d4a99b38eb56578fca40d09edc81cd83dee958202fb"
INSERT_DYLIB_COMMIT="ce8b08ccc71bf3dd832b5b0c3296284dd2940f86"
INSERT_DYLIB_SHA256="bdd1b4342fbe5e8b79052dc1f979d7cb7fa5494d49fc62217e3b846601065f00"
ZSIGN_VERSION="v1.1.3"
ZSIGN_URL="https://github.com/zhlynn/zsign/releases/download/v1.1.3/zsign-macos-arm64.tar.gz"
ZSIGN_SHA256="2790ec58a55db5f4282843d0cdbb0b587d19b972331b5285aee2de67f4ab705e"

sha256_file() {
	python3 -c 'import hashlib,sys; h=hashlib.sha256(); f=open(sys.argv[1],"rb"); [h.update(b) for b in iter(lambda: f.read(1048576), b"")]; print(h.hexdigest())' "$1"
}

if [[ "$(uname -s)" != "Darwin" ]]; then
	echo "error: this setup script is for macOS CI runners" >&2
	exit 3
fi
if [[ "$(uname -m)" != "arm64" ]]; then
	echo "error: Voltage CI requires an arm64 macOS runner (got $(uname -m))" >&2
	exit 3
fi

mkdir -p "$CI_DIR" "$TOOLS" "$CACHE"

# Homebrew dependencies. Theos needs GNU make on macOS.
if ! command -v brew >/dev/null 2>&1; then
	echo "error: Homebrew is required" >&2
	exit 3
fi
brew install ldid xz make >/dev/null
if [[ -n "${GITHUB_PATH:-}" ]]; then
	echo "$TOOLS" >> "$GITHUB_PATH"
	echo "$(brew --prefix make)/libexec/gnubin" >> "$GITHUB_PATH"
fi
export PATH="$TOOLS:$(brew --prefix make)/libexec/gnubin:$PATH"

# Theos at a pinned commit, including submodules.
if [[ ! -f "$THEOS/makefiles/common.mk" ]]; then
	echo "Installing Theos @ $THEOS_COMMIT..."
	rm -rf "$THEOS"
	mkdir -p "$THEOS"
	git -C "$THEOS" init -q
	git -C "$THEOS" remote add origin https://github.com/theos/theos.git
	git -C "$THEOS" fetch -q --depth 1 origin "$THEOS_COMMIT"
	git -C "$THEOS" checkout -q FETCH_HEAD
	git -C "$THEOS" submodule update --init --recursive --depth 1 -q
fi

# Patched iOS SDK, pinned by name, URL and checksum.
if [[ ! -d "$THEOS/sdks/$SDK_NAME" ]]; then
	SDK_TGZ="$CACHE/$SDK_NAME.tar.xz"
	if [[ ! -f "$SDK_TGZ" ]]; then
		echo "Downloading $SDK_NAME..."
		curl -fsSL --retry 3 "$SDK_URL" -o "$SDK_TGZ.part"
		mv "$SDK_TGZ.part" "$SDK_TGZ"
	fi
	ACTUAL="$(sha256_file "$SDK_TGZ")"
	if [[ "$ACTUAL" != "$SDK_SHA256" ]]; then
		echo "error: $SDK_NAME checksum mismatch (got $ACTUAL)" >&2
		exit 1
	fi
	mkdir -p "$THEOS/sdks"
	tar -xJf "$SDK_TGZ" -C "$THEOS/sdks"
fi

# insert_dylib, compiled from a pinned single source file.
if [[ ! -x "$TOOLS/insert_dylib" ]]; then
	SRC="$CI_DIR/insert_dylib.c"
	curl -fsSL --retry 3 "https://raw.githubusercontent.com/Tyilo/insert_dylib/$INSERT_DYLIB_COMMIT/insert_dylib/main.c" -o "$SRC"
	ACTUAL="$(sha256_file "$SRC")"
	if [[ "$ACTUAL" != "$INSERT_DYLIB_SHA256" ]]; then
		echo "error: insert_dylib source checksum mismatch (got $ACTUAL)" >&2
		exit 1
	fi
	xcrun clang -O2 -include libkern/OSByteOrder.h -o "$TOOLS/insert_dylib" "$SRC"
	chmod 755 "$TOOLS/insert_dylib"
fi

# zsign, pinned release binary for arm64 macOS.
if [[ ! -x "$TOOLS/zsign" ]]; then
	ZSIGN_TGZ="$CACHE/zsign-$ZSIGN_VERSION.tar.gz"
	if [[ ! -f "$ZSIGN_TGZ" ]]; then
		curl -fsSL --retry 3 "$ZSIGN_URL" -o "$ZSIGN_TGZ.part"
		mv "$ZSIGN_TGZ.part" "$ZSIGN_TGZ"
	fi
	ACTUAL="$(sha256_file "$ZSIGN_TGZ")"
	if [[ "$ACTUAL" != "$ZSIGN_SHA256" ]]; then
		echo "error: zsign checksum mismatch (got $ACTUAL)" >&2
		exit 1
	fi
	tar -xzf "$ZSIGN_TGZ" -C "$TOOLS"
	chmod 755 "$TOOLS/zsign"
fi

if [[ -n "${GITHUB_ENV:-}" ]]; then
	echo "THEOS=$THEOS" >> "$GITHUB_ENV"
	echo "VOLTAGE_TOOLS=$TOOLS" >> "$GITHUB_ENV"
fi
echo "Toolchain ready: Theos=$THEOS, SDK=$SDK_NAME, tools=$TOOLS"
"$TOOLS/insert_dylib" 2>&1 | head -n 1 || true
"$TOOLS/zsign" --version 2>&1 | head -n 1 || true
ldid 2>&1 | head -n 1 || true
