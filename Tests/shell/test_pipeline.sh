#!/usr/bin/env bash
# End-to-end test of fetch -> inject -> sign -> package using synthetic Mach-O stubs.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/voltage-pipeline.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
STUB="$TMP/bin"
mkdir -p "$STUB"
export PYTHONPATH="$ROOT/Tests/tools:$ROOT/Scripts/tools"

fail() { echo "FAIL: $*" >&2; exit 1; }

python3 - "$TMP" <<'PY'
import os, sys
from pathlib import Path
import test_tools as t
tmp = Path(sys.argv[1])
# fetch-ipa.sh enforces a realistic minimum size; make the fixture large enough.
t.build_ipa(tmp / "roblox.ipa", include_dylib=False, extra_entries={"Payload/Roblox.app/blob.bin": os.urandom(1250000)})
t.build_ipa(tmp / "encrypted.ipa", exec_bytes=t.make_macho(cryptid=1))
t.build_ipa(tmp / "wrong-id.ipa", bundle="com.example.other")
t.build_ipa(tmp / "patched.ipa", include_dylib=True)
(tmp / "Voltage.dylib").write_bytes(t.make_macho(filetype=6))
PY

# --- stubs -----------------------------------------------------------------
cat > "$STUB/insert_dylib" <<'PY'
#!/usr/bin/env python3
import os, shutil, sys
from pathlib import Path
import test_tools as t
args = [a for a in sys.argv[1:] if not a.startswith("--")]
dylib, binary = args[0], args[1]
if not os.path.isfile(binary):
    sys.exit(1)
Path(binary).write_bytes(t.make_macho(dylibs=[dylib]))
print("Added LC_LOAD_DYLIB to %s" % binary)
PY

cat > "$STUB/ldid" <<'PY'
#!/usr/bin/env python3
import os, sys
from pathlib import Path
log = Path(os.environ["LDID_LOG"])
log.parent.mkdir(parents=True, exist_ok=True)
with log.open("a") as f:
    f.write(" ".join(sys.argv[1:]) + "\n")
if sys.argv[1] == "-e":
    print('<?xml version="1.0" encoding="UTF-8"?>')
    print('<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">')
    print('<plist version="1.0"><dict><key>application-identifier</key><string>TEAM.com.roblox.robloxmobile</string><key>get-task-allow</key><true/></dict></plist>')
sys.exit(0)
PY
chmod +x "$STUB/insert_dylib" "$STUB/ldid"

# --- fetch -----------------------------------------------------------------
if ROBLOX_IPA_URL="" ROBLOX_IPA_LOCAL="$TMP/missing.ipa" bash "$ROOT/Scripts/fetch-ipa.sh" "$TMP/missing-out.ipa" >/dev/null 2>"$TMP/fetch.err"; then
	fail "fetch-ipa.sh must fail when no IPA input exists"
fi
grep -q "no Roblox IPA build input found" "$TMP/fetch.err" || fail "missing clear error for missing IPA"
FETCH_OUT="$(ROBLOX_IPA_URL="" ROBLOX_IPA_LOCAL="$TMP/roblox.ipa" bash "$ROOT/Scripts/fetch-ipa.sh" "$TMP/input.ipa")"
grep -q "IPA input validated" <<<"$FETCH_OUT" || fail "fetch-ipa.sh rejected a valid input"
[[ -f "$TMP/roblox-source.env" ]] || fail "fetch-ipa.sh did not write build metadata"
grep -q "^ROBLOX_BASE_VERSION=2.751.1587$" "$TMP/roblox-source.env" || fail "fetch-ipa.sh recorded the wrong Roblox version"
grep -q "^ROBLOX_BASE_SHA256=[0-9a-f]\{64\}$" "$TMP/roblox-source.env" || fail "fetch-ipa.sh did not record the Roblox SHA-256"
FIXTURE_SHA="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$TMP/roblox.ipa")"
ROBLOX_IPA_URL="" ROBLOX_IPA_LOCAL="$TMP/roblox.ipa" ROBLOX_IPA_SHA256="$FIXTURE_SHA" bash "$ROOT/Scripts/fetch-ipa.sh" "$TMP/input-sha.ipa" >/dev/null || fail "fetch-ipa.sh rejected a matching SHA-256"
if ROBLOX_IPA_URL="" ROBLOX_IPA_LOCAL="$TMP/roblox.ipa" ROBLOX_IPA_SHA256="$(printf '0%.0s' {1..64})" bash "$ROOT/Scripts/fetch-ipa.sh" "$TMP/input-bad-sha.ipa" >/dev/null 2>"$TMP/sha.err"; then
	fail "SHA-256 mismatch accepted"
fi
grep -q "SHA-256 mismatch" "$TMP/sha.err" || fail "SHA-256 mismatch error is not clear: $(cat "$TMP/sha.err")"
if ROBLOX_IPA_URL="" ROBLOX_IPA_LOCAL="$TMP/roblox.ipa" ROBLOX_IPA_EXPECTED_VERSION="0.0.0" bash "$ROOT/Scripts/fetch-ipa.sh" "$TMP/input-bad-version.ipa" >/dev/null 2>"$TMP/version.err"; then
	fail "Roblox version mismatch accepted"
fi
grep -q "version mismatch" "$TMP/version.err" || fail "Roblox version mismatch error is not clear: $(cat "$TMP/version.err")"
ROBLOX_IPA_URL="" ROBLOX_IPA_LOCAL="$TMP/wrong-id.ipa" bash "$ROOT/Scripts/fetch-ipa.sh" "$TMP/wrong-out.ipa" >/dev/null 2>&1 && fail "wrong bundle id accepted"

export LDID_LOG="$TMP/ldid.log"

# --- injection errors ------------------------------------------------------
if PATH="$STUB:$PATH" bash "$ROOT/Scripts/inject.sh" "$TMP/encrypted.ipa" "$TMP/Voltage.dylib" "$TMP/work-enc" >/dev/null 2>"$TMP/enc.err"; then
	fail "encrypted IPA accepted"
fi
grep -qi "FairPlay" "$TMP/enc.err" || fail "encrypted IPA error is not clear: $(cat "$TMP/enc.err")"
if PATH="$STUB:$PATH" bash "$ROOT/Scripts/inject.sh" "$TMP/patched.ipa" "$TMP/Voltage.dylib" "$TMP/work-patched" >/dev/null 2>"$TMP/patched.err"; then
	fail "already patched IPA accepted"
fi
if PATH="$STUB:$PATH" bash "$ROOT/Scripts/inject.sh" "$TMP/wrong-id.ipa" "$TMP/Voltage.dylib" "$TMP/work-wrong" >/dev/null 2>&1; then
	fail "wrong bundle id accepted by inject.sh"
fi

# --- happy path (ad-hoc) ---------------------------------------------------
WORK="$TMP/work"
LOG="$TMP/ldid.log"
INJECT_OUT="$(PATH="$STUB:$PATH" bash "$ROOT/Scripts/inject.sh" "$TMP/input.ipa" "$TMP/Voltage.dylib" "$WORK")"
grep -q "Injected @executable_path/Frameworks/Voltage.dylib" <<<"$INJECT_OUT" || fail "inject.sh did not report the injected dylib"
[[ -f "$WORK/inject.env" ]] || fail "inject.env missing"
[[ -s "$WORK/entitlements.plist" ]] || fail "entitlements missing"
OUT="$TMP/out"
SIGN_OUT="$(PATH="$STUB:$PATH" bash "$ROOT/Scripts/sign.sh" "$WORK" "$OUT" "1.2.3" "7")"
grep -q "(adhoc)" <<<"$SIGN_OUT" || fail "sign.sh did not select ad-hoc mode"
IPA="$OUT/Voltage-1.2.3-7-adhoc.ipa"
[[ -f "$IPA" ]] || fail "ad-hoc IPA missing"
[[ -f "$IPA.sha256" ]] || fail "sha256 sidecar missing"
[[ "$(cat "$WORK/sign-mode.txt")" == "adhoc" ]] || fail "wrong sign mode"
grep -q -- "-S$WORK/entitlements.plist $WORK/stage/Payload/Roblox.app/Roblox" "$LOG" || fail "main binary not signed with original entitlements"
grep -q -- "-S $WORK/stage/Payload/Roblox.app/Frameworks/Voltage.dylib" "$LOG" || fail "dylib not signed"
VERIFY_OUT="$(python3 "$ROOT/Scripts/tools/verify_ipa.py" "$IPA")"
grep -q "Info.plist unchanged" <<<"$VERIFY_OUT" || fail "verify_ipa failed on ad-hoc IPA"

# The same staged tree must package to identical bytes.
python3 "$ROOT/Scripts/tools/package_ipa.py" "$WORK/stage" "$TMP/repro1.ipa" --epoch 1700000000 >/dev/null
python3 "$ROOT/Scripts/tools/package_ipa.py" "$WORK/stage" "$TMP/repro2.ipa" --epoch 1700000000 >/dev/null
cmp -s "$TMP/repro1.ipa" "$TMP/repro2.ipa" || fail "packaging is not deterministic"

# --- signed mode with zsign stub ------------------------------------------
cat > "$STUB/zsign" <<'PY'
#!/usr/bin/env python3
import os, shutil, sys, tempfile, zipfile
from pathlib import Path
args = sys.argv[1:]
out = args[args.index("-o") + 1]
app = args[-1]
assert "-k" in args and "-m" in args and "-e" in args, "missing zsign flags"
root = Path(tempfile.mkdtemp())
dst = root / "Payload" / Path(app).name
shutil.copytree(app, dst)
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as zf:
    for p in sorted(dst.rglob("*")):
        if p.is_file():
            zf.write(p, "Payload/%s/%s" % (dst.name, p.relative_to(dst).as_posix()))
PY
chmod +x "$STUB/zsign"
touch "$TMP/cert.p12" "$TMP/profile.mobileprovision"
OUT2="$TMP/out-signed"
SIGN2_OUT="$(VOLTAGE_P12="$TMP/cert.p12" VOLTAGE_PROFILE="$TMP/profile.mobileprovision" VOLTAGE_P12_PASSWORD="pw" PATH="$STUB:$PATH" bash "$ROOT/Scripts/sign.sh" "$WORK" "$OUT2" "1.2.3" "7")"
grep -q "(signed)" <<<"$SIGN2_OUT" || fail "sign.sh did not select signed mode"
IPA2="$OUT2/Voltage-1.2.3-7-signed.ipa"
[[ -f "$IPA2" ]] || fail "signed IPA missing"
[[ "$(cat "$WORK/sign-mode.txt")" == "signed" ]] || fail "wrong signed mode"
VERIFY2_OUT="$(python3 "$ROOT/Scripts/tools/verify_ipa.py" "$IPA2")"
grep -q "Info.plist unchanged" <<<"$VERIFY2_OUT" || fail "verify_ipa failed on signed IPA"
# PACKAGING_MODE=explicit keeps stub test honest: no secrets must not silently produce signed mode.
if VOLTAGE_PROFILE="$TMP/profile.mobileprovision" PATH="$STUB:$PATH" bash "$ROOT/Scripts/sign.sh" "$WORK" "$OUT2" >/dev/null 2>&1; then
	fail "incomplete signing secrets accepted"
fi

# --- release notes: real artifacts only, pinned Roblox base included --------
NOTES_DIST="$TMP/notes-dist"
mkdir -p "$NOTES_DIST"
cp "$IPA" "$NOTES_DIST/"
IPA_SHA="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$IPA")"
printf '%s  %s\n' "$IPA_SHA" "$(basename "$IPA")" > "$NOTES_DIST/$(basename "$IPA").sha256"
NOTES="$(DIST_DIR="$NOTES_DIST" ROBLOX_SOURCE_META="$TMP/no-build-metadata.env" bash "$ROOT/Scripts/changelog.sh" "v1.2.3" "1.2.3" "7")"
grep -q "Voltage-1.2.3-7-adhoc.ipa" <<<"$NOTES" || fail "release notes miss the ad-hoc IPA"
if grep -q -- "-signed.ipa" <<<"$NOTES"; then
	fail "release notes mention a signed IPA that was not built"
fi
grep -q "Roblox-Basis: \*\*" <<<"$NOTES" || fail "release notes miss the Roblox base"
LOCK_VERSION="$(python3 "$ROOT/Scripts/tools/roblox_source.py" --field version)"
LOCK_URL="$(python3 "$ROOT/Scripts/tools/roblox_source.py" --field url)"
LOCK_SHA="$(python3 "$ROOT/Scripts/tools/roblox_source.py" --field sha256)"
grep -qF "**${LOCK_VERSION}**" <<<"$NOTES" || fail "release notes miss the pinned Roblox version"
grep -qF "$LOCK_URL" <<<"$NOTES" || fail "release notes miss the pinned Roblox URL"
grep -qF "$LOCK_SHA" <<<"$NOTES" || fail "release notes miss the pinned Roblox SHA-256"
grep -qF "$IPA_SHA" <<<"$NOTES" || fail "release notes miss the IPA checksum"

echo "Pipeline tests passed."
