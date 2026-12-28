#!/usr/bin/env bash
# Generate release notes from conventional commits since the previous tag.
set -euo pipefail

TAG="${1:-}"
VERSION="${2:-}"
BUILD="${3:-}"
if [[ -z "$TAG" || -z "$VERSION" || -z "$BUILD" ]]; then
	echo "usage: $0 <tag> <version> <build>" >&2
	exit 2
fi

cd "$(git rev-parse --show-toplevel)"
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
		feat:*|feat\(*\)) FEATS="${FEATS}${line}"$'\n' ;;
		fix:*|fix\(*\)) FIXES="${FIXES}${line}"$'\n' ;;
		perf:*|perf\(*\)) PERF="${PERF}${line}"$'\n' ;;
		*) OTHER="${OTHER}${line}"$'\n' ;;
	esac
done < <(git log --no-merges --pretty=format:'%s' "$RANGE" 2>/dev/null || git log --no-merges --pretty=format:'%s' -n 30)

echo "## Voltage ${VERSION} (Build ${BUILD})"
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
echo "### Artefakt"
echo
echo "- \`Voltage-${VERSION}-${BUILD}-signed.ipa\`: mit P12 und Provisioning-Profil signiert (AltStore / Sideloadly)."
echo "- \`Voltage-${VERSION}-${BUILD}-adhoc.ipa\`: ad-hoc mit \`ldid -S\` signiert (TrollStore; vor AltStore/Sideloadly neu signieren)."
echo
echo "Enthält Roblox-Code. Nur mit einer Roblox-IPA verwenden, die du rechtmäßig verändern darfst."
