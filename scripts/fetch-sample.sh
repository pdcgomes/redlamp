#!/usr/bin/env bash
# Usage: scripts/fetch-sample.sh <raw.pixls.us URL> <destination>
# Downloads a CC0 sample raw from the copies kept on this repository's `ci-samples` release, or from raw.pixls.us
# when it isn't there. A destination that exists is kept.
#
# With REDLAMP_SAMPLES_TO=<folder>, also copies the file there under its name on the release, to upload them all:
#   REDLAMP_SAMPLES_TO=/tmp/samples mise run fixtures && REDLAMP_SAMPLES_TO=/tmp/samples mise run fixtures-shoots
#   gh release create ci-samples --prerelease --title "CI's sample raws" --notes-file <notes> /tmp/samples/*
set -euo pipefail

MIRROR="${REDLAMP_SAMPLE_MIRROR:-https://github.com/pdcgomes/redlamp/releases/download/ci-samples}"
url="$1"
destination="$2"
# The URL's path, in characters GitHub keeps in an asset's name.
asset="$(printf '%s' "${url#https://raw.pixls.us/}" | sed 's#^data/##; s/%20/-/g; s#/#_#g; s/%[0-9A-Fa-f][0-9A-Fa-f]/-/g; s/[^A-Za-z0-9._-]/-/g')"

if [[ -f "$destination" ]]; then
    echo "==> $(basename "$destination") (cached)"
else
    echo "==> $(basename "$destination")"
    mkdir -p "$(dirname "$destination")"
    curl -sfL --retry 3 --connect-timeout 30 -o "$destination.part" "$MIRROR/$asset" \
        || curl -sfL --retry 5 --retry-all-errors --connect-timeout 30 -o "$destination.part" "$url"
    mv "$destination.part" "$destination"
fi

if [[ -n "${REDLAMP_SAMPLES_TO:-}" ]]; then
    mkdir -p "$REDLAMP_SAMPLES_TO"
    cp "$destination" "$REDLAMP_SAMPLES_TO/$asset"
fi
