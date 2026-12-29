#!/usr/bin/env bash
# Generate release notes from conventional commits since the previous tag.
# Lists only IPA artifacts that exist in DIST_DIR (default: <repo>/dist) and
# records the Roblox base (version, URL, SHA-256) used for the build.
set -euo pipefail

TAG="${1:-}"
VERSION="${2:-}"
BUILD="${3:-}"
if [[ -z "$TAG" || -z "$VERSION" || -z "$BUILD" ]]; then
	echo "usage: $0 <tag> <version> <build>" >&2
	exit 2
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="${DIST_DIR:-$ROOT/dist}"
[[ "$DIST_DIR" = /* ]] || DIST_DIR="$ROOT/$DIST_DIR"
cd "$ROOT"

PREV=""
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null 2>&1; then
	PREV="$(git describe --tags --abbrev=0 "$TAG^" 2>/dev/null || true)"
	RANGE="${PREV:+$PREV..}$TAG"
else
	PREV="$(git describe --tags --abbrev=0 2>/dev/null || true)"
	RANGE="${PREV:+$PREV..}HEAD"
fi

FEATS=""
FIXES=""
PERF=""
OTHER=""
while IFS= read -r subject; do
	[[ -z "$subject" ]] && continue
	case "$subject" in
		Merge\ *) continue ;;
	esac
	line="- $subject"
	case "$subject" in
		feat:*|feat\(*\)*) FEATS="${FEATS}${line}"$'\n' ;;
		fix:*|fix\(*\)*) FIXES="${FIXES}${line}"$'\n' ;;
		perf:*|perf\(*\)*) PERF="${PERF}${line}"$'\n' ;;
		*) OTHER="${OTHER}${line}"$'\n' ;;
	esac
done < <(git log --no-merges --pretty=tformat:'%s' "$RANGE" 2>/dev/null || git log --no-merges --pretty=tformat:'%s' -n 30)

PIN_VERSION="$(python3 "$ROOT/Scripts/tools/roblox_source.py" --field version)"
PIN_URL="$(python3 "$ROOT/Scripts/tools/roblox_source.py" --field url)"
PIN_SHA="$(python3 "$ROOT/Scripts/tools/roblox_source.py" --field sha256)"
BASE_VERSION="$PIN_VERSION"
BASE_SHA="$PIN_SHA"
BASE_URL="$PIN_URL"
SOURCE_META="${ROBLOX_SOURCE_META:-$ROOT/build/roblox-source.env}"
if [[ -f "$SOURCE_META" ]]; then
	while IFS='=' read -r key value; do
		case "$key" in
			ROBLOX_BASE_VERSION) BASE_VERSION="$value" ;;
			ROBLOX_BASE_SHA256) BASE_SHA="$value" ;;
		esac
	done < "$SOURCE_META"
fi
if [[ "$BASE_VERSION" != "$PIN_VERSION" || "$BASE_SHA" != "$PIN_SHA" ]]; then
	BASE_URL=""
fi

echo "## Voltage ${VERSION} (Build ${BUILD})"
echo
echo "Roblox-Basis: **${BASE_VERSION}** (entschlüsselte arm64-IPA, Bundle-ID \`com.roblox.robloxmobile\`)."
if [[ -n "$BASE_URL" ]]; then
	echo "Roblox-IPA-URL: <${BASE_URL}>"
fi
echo "Roblox-IPA-SHA-256: \`${BASE_SHA}\`"
if [[ -z "$BASE_URL" ]]; then
	echo "Roblox-IPA-URL: eigene Workflow-Eingabe (nicht in den Release-Notizen gespeichert)"
fi
echo
echo "Tag: \`${TAG}\` · Commit: \`$(git rev-parse --short HEAD)\`"
echo
if [[ -n "$PREV" ]]; then
	echo "Änderungen seit \`${PREV}\`:"
	echo
fi
if [[ -n "$FEATS" ]]; then echo "### Neue Funktionen"; printf '%s' "$FEATS"; echo; fi
if [[ -n "$PERF" ]]; then echo "### Performance"; printf '%s' "$PERF"; echo; fi
if [[ -n "$FIXES" ]]; then echo "### Fehlerbehebungen"; printf '%s' "$FIXES"; echo; fi
if [[ -n "$OTHER" ]]; then echo "### Weitere Änderungen"; printf '%s' "$OTHER"; echo; fi

echo "### Artefakte"
echo
shopt -s nullglob
IPS=("$DIST_DIR"/Voltage-"${VERSION}"-"${BUILD}"-*.ipa)
shopt -u nullglob
if [[ ${#IPS[@]} -eq 0 ]]; then
	echo "- Keine IPA-Dateien für Version ${VERSION} (Build ${BUILD}) gefunden."
else
	for ipa in "${IPS[@]}"; do
		name="$(basename "$ipa")"
		case "$name" in
			*-signed.ipa) desc="mit P12 und Provisioning-Profil signiert (AltStore / Sideloadly)." ;;
			*-adhoc.ipa) desc="ad-hoc mit \`ldid -S\` signiert (TrollStore; vor AltStore/Sideloadly neu signieren)." ;;
			*) desc="IPA." ;;
		esac
		sha=""
		if [[ -f "$ipa.sha256" ]]; then
			IFS=' ' read -r sha _ < "$ipa.sha256" || true
		fi
		if [[ -n "$sha" ]]; then
			echo "- \`${name}\`: ${desc} SHA-256: \`${sha}\`"
		else
			echo "- \`${name}\`: ${desc}"
		fi
		if [[ -f "$ipa.sha256" ]]; then
			echo "- \`${name}.sha256\`: SHA-256-Prüfsumme der IPA."
		fi
	done
fi
echo
echo "Enthält Roblox-Code. Nur mit einer Roblox-IPA verwenden, die du rechtmäßig verändern darfst."
