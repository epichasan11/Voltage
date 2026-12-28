#!/usr/bin/env bash
# Compile and run the portable Lua host tests on the current machine.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CC="${CC:-cc}"
bash "$ROOT/Scripts/prepare-lua.sh" host >/dev/null
LUA_SRC="$ROOT/build/lua-src-5.1.5/lua-5.1.5/src"
OUT="$ROOT/build/host-tests"
mkdir -p "$OUT"
"$CC" -std=gnu99 -O1 -g -Wall -Wextra -Werror \
	-I"$LUA_SRC" -I"$ROOT/Tweak/Engine" \
	"$ROOT/Tweak/Engine/VLTLuaHost.c" "$ROOT/Tests/host/test_lua_host.c" \
	"$ROOT/build/lua-host/liblua.a" -lm -o "$OUT/test_lua_host"
"$OUT/test_lua_host"
