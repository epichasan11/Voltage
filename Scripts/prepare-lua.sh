#!/usr/bin/env bash
# Build Lua 5.1.5 as a static framework for iOS, or as a host archive for tests.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-ios}"
LUA_VERSION="5.1.5"
LUA_URL="https://www.lua.org/ftp/lua-${LUA_VERSION}.tar.gz"
LUA_SHA256="2640fc56a795f29d28ef15e13c34a47e223960b0240e8cb0a82d9b0738695333"
CACHE_DIR="$ROOT/vendor-cache"
TARBALL="$CACHE_DIR/lua-${LUA_VERSION}.tar.gz"
SRC_ROOT="$ROOT/build/lua-src-${LUA_VERSION}"
SRC="$SRC_ROOT/lua-${LUA_VERSION}/src"

sha256_file() {
	python3 -c 'import hashlib,sys; h=hashlib.sha256(); f=open(sys.argv[1],"rb"); [h.update(b) for b in iter(lambda: f.read(1048576), b"")]; print(h.hexdigest())' "$1"
}

mkdir -p "$CACHE_DIR" "$SRC_ROOT"
if [[ ! -f "$TARBALL" ]]; then
	echo "Downloading Lua ${LUA_VERSION}..."
	curl -fsSL --retry 3 "$LUA_URL" -o "$TARBALL.part"
	mv "$TARBALL.part" "$TARBALL"
fi
ACTUAL="$(sha256_file "$TARBALL")"
if [[ "$ACTUAL" != "$LUA_SHA256" ]]; then
	echo "error: Lua tarball checksum mismatch (got $ACTUAL, expected $LUA_SHA256)" >&2
	exit 1
fi
if [[ ! -f "$SRC/lua.h" ]]; then
	tar -xzf "$TARBALL" -C "$SRC_ROOT"
fi

LIB_SOURCES="lapi.c lauxlib.c lbaselib.c lcode.c ldblib.c ldebug.c ldo.c ldump.c lfunc.c lgc.c linit.c liolib.c llex.c lmathlib.c lmem.c loadlib.c lobject.c lopcodes.c lparser.c lstate.c lstring.c lstrlib.c ltable.c ltablib.c ltm.c lundump.c lvm.c lzio.c loslib.c"
HEADERS="lua.h luaconf.h lualib.h lauxlib.h lua.hpp"

if [[ "$MODE" == "ios" ]]; then
	if [[ "$(uname -s)" != "Darwin" ]]; then
		echo "error: the iOS Lua framework must be built on macOS with Xcode" >&2
		exit 3
	fi
	command -v xcrun >/dev/null 2>&1 || { echo "error: xcrun not found (Xcode required)" >&2; exit 3; }
	SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
	CC="$(xcrun --sdk iphoneos --find clang)"
	MIN_IOS="${IPHONEOS_DEPLOYMENT_TARGET:-15.0}"
	OBJ="$ROOT/build/lua-ios"
	FW="$ROOT/Frameworks/Lua.framework"
	# iOS marks system(3) as unavailable, which breaks loslib.c (os.execute).
	# Disable os.execute in the iOS build; the host build keeps it.
	python3 - "$SRC/loslib.c" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
source = path.read_text()
old = "lua_pushinteger(L, system(luaL_optstring(L, 1, NULL)));"
new = "lua_pushinteger(L, -1);  /* os.execute disabled on iOS: system(3) is unavailable */"
if old in source:
	path.write_text(source.replace(old, new))
elif new not in source:
	raise SystemExit("loslib.c: unexpected os_execute implementation")
PY
	rm -rf "$OBJ" "$FW"
	mkdir -p "$OBJ" "$FW/Headers" "$FW/Modules"
	CFLAGS=(-arch arm64 -miphoneos-version-min="$MIN_IOS" -isysroot "$SDK" -O2 -DNDEBUG -DLUA_USE_POSIX -fno-common -ffile-prefix-map="$ROOT"=. -Wno-deprecated-declarations -Wno-shorten-64-to-32)
	for src in $LIB_SOURCES; do
		"$CC" "${CFLAGS[@]}" -c "$SRC/$src" -o "$OBJ/${src%.c}.o"
	done
	ZERO_AR_DATE=1 /usr/bin/ar rcs "$OBJ/liblua.a" "$OBJ"/*.o
	cp "$OBJ/liblua.a" "$FW/Lua"
	for h in $HEADERS; do
		cp "$SRC/$h" "$FW/Headers/$h"
	done
	cat > "$FW/Modules/module.modulemap" <<'EOF'
framework module Lua {
	umbrella header "lua.h"
	export *
	module * { export * }
}
EOF
	cat > "$FW/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>com.voltage.lua</string>
	<key>CFBundleName</key>
	<string>Lua</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>5.1.5</string>
	<key>CFBundleVersion</key>
	<string>5.1.5</string>
</dict>
</plist>
EOF
	echo "Built static framework: $FW (arm64, iOS >= $MIN_IOS)"
elif [[ "$MODE" == "host" ]]; then
	CC="${CC:-cc}"
	OBJ="$ROOT/build/lua-host"
	rm -rf "$OBJ"
	mkdir -p "$OBJ"
	for src in $LIB_SOURCES; do
		"$CC" -O2 -DNDEBUG -DLUA_USE_POSIX -fno-common -ffile-prefix-map="$ROOT"=. -c "$SRC/$src" -o "$OBJ/${src%.c}.o"
	done
	ZERO_AR_DATE=1 ar rcs "$OBJ/liblua.a" "$OBJ"/*.o
	echo "Built host archive: $OBJ/liblua.a"
else
	echo "usage: $0 [ios|host]" >&2
	exit 2
fi
