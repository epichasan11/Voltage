#!/usr/bin/env bash
# Resolve version, build number, release tag and publish flag for CI jobs.
# Inputs: VERSION_INPUT, BUILD_NUMBER_INPUT, RELEASE_INPUT (environment).
# Outputs (GITHUB_OUTPUT): version, build_number, tag, publish_release,
# source_date_epoch, commit.
set -euo pipefail

VERSION="${VERSION_INPUT:-}"
BUILD="${BUILD_NUMBER_INPUT:-}"
RELEASE_INPUT="${RELEASE_INPUT:-false}"

if [[ -z "$VERSION" && "${GITHUB_REF_TYPE:-}" == "tag" && "${GITHUB_REF_NAME:-}" == v* ]]; then
	VERSION="${GITHUB_REF_NAME#v}"
fi
if [[ -z "$VERSION" ]]; then
	VERSION="1.0.0"
fi
if [[ -z "$BUILD" ]]; then
	BUILD="${GITHUB_RUN_NUMBER:-1}"
fi

if [[ ! "$VERSION" =~ ^[0-9A-Za-z._+-]+$ ]]; then
	echo "error: invalid version '$VERSION' (allowed: letters, digits, . _ + -)" >&2
	exit 2
fi
if [[ ! "$BUILD" =~ ^[0-9]+$ ]]; then
	echo "error: invalid build number '$BUILD' (must be numeric)" >&2
	exit 2
fi

TAG="v${VERSION}"
PUBLISH="false"
if [[ "${GITHUB_EVENT_NAME:-}" == "workflow_dispatch" && "$RELEASE_INPUT" == "true" ]]; then
	PUBLISH="true"
fi
if [[ "${GITHUB_EVENT_NAME:-}" == "push" && "${GITHUB_REF:-}" == refs/tags/v* ]]; then
	TAG="${GITHUB_REF_NAME:-$TAG}"
	PUBLISH="true"
fi

COMMIT="${GITHUB_SHA:-unknown}"
EPOCH="$(git log -1 --format=%ct 2>/dev/null || date +%s)"
if [[ ! "$EPOCH" =~ ^[0-9]+$ ]]; then EPOCH="$(date +%s)"; fi

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
	{
		echo "version=$VERSION"
		echo "build_number=$BUILD"
		echo "tag=$TAG"
		echo "publish_release=$PUBLISH"
		echo "source_date_epoch=$EPOCH"
		echo "commit=$COMMIT"
	} >> "$GITHUB_OUTPUT"
fi
echo "version=$VERSION build=$BUILD tag=$TAG release=$PUBLISH"
