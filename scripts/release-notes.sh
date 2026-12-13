#!/usr/bin/env bash
# Prints a release's notes from CHANGELOG.md: the version's section, with its headings one level up so they
# sit beside the sections added by hand, then the "Full Changelog" line that havus.web.id turns into the
# release's link to its changes.
#
# Usage: scripts/release-notes.sh [version], e.g. 0.6.0. Without a version, the newest one in CHANGELOG.md.
#
# The Release workflow puts these notes in the draft release, and stops before building when the section or
# its compare link is missing. CI runs this on the newest version, so a release pull request that leaves
# either out fails before anything is tagged.
set -euo pipefail
cd "$(dirname "$0")/.."

CHANGELOG=CHANGELOG.md

if [ $# -gt 0 ]; then
  VERSION=$1
else
  VERSION=$(awk 'match($0, /^## \[[0-9]+\.[0-9]+\.[0-9]+\]/) { print substr($0, 5, RLENGTH - 5); exit }' "$CHANGELOG")
fi

if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Version must look like X.Y.Z (e.g. 0.1.0), got: ${VERSION:-nothing}" >&2
  exit 1
fi

if ! awk -v heading="## [$VERSION]" 'index($0, heading) == 1 { found = 1; exit } END { exit !found }' "$CHANGELOG"; then
  echo "$CHANGELOG has no section for $VERSION. Rename \"Unreleased\" to \"## [$VERSION] - YYYY-MM-DD\" first," \
    "as docs/maintainer.md describes." >&2
  exit 1
fi

# The section ends at the next "## " heading, or at the link definitions at the bottom of the file. Blank lines
# before its first line are skipped, and command substitution drops the ones after its last.
SECTION=$(awk -v heading="## [$VERSION]" '
  index($0, heading) == 1 { inside = 1; next }
  inside && (/^## / || /^\[[^]]*\]: /) { exit }
  inside && !started && /^[[:space:]]*$/ { next }
  inside { started = 1; sub(/^###/, "##"); print }
' "$CHANGELOG")

if ! [[ "$SECTION" =~ [^[:space:]] ]]; then
  echo "$CHANGELOG's section for $VERSION is empty." >&2
  exit 1
fi

LINK=$(awk -v ref="[$VERSION]: " 'index($0, ref) == 1 { print substr($0, length(ref) + 1); exit }' "$CHANGELOG")
if [[ "$LINK" != https://* || "$LINK" != *"v$VERSION" || "$LINK" == *[[:space:]]* ]]; then
  echo "$CHANGELOG has no compare link for $VERSION at the bottom, such as" \
    "\"[$VERSION]: https://github.com/Nyetokid/Havus/compare/v<previous>...v$VERSION\"." >&2
  exit 1
fi

printf '%s\n\n' "$SECTION"
# GitHub doesn't show HTML comments, on the release page or to havus.web.id, so this note only shows while
# editing the draft.
printf '%s\n\n' '<!-- Add "Updating from …", "Known limitations" and "## Bahasa Indonesia" here. Write for someone using Havus. Read each language on its own. See docs/maintainer.md#editing-release-notes. -->'
printf '**Full Changelog**: %s\n' "$LINK"
