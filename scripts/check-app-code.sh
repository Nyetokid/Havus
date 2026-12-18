#!/usr/bin/env bash
# The app's source is private after Havus 0.8.0. This repository keeps the 0.8.0 source as an
# archive, so every commit after it must build on public main and leave the app as it was. GitHub
# can't refuse files pushed to a public repository, so the pre-push hook runs this before anything
# leaves the Mac, and CI's "Check app code" runs it on every push and pull request and once a day.
#
#   scripts/check-app-code.sh            every branch and tag
#   scripts/check-app-code.sh <rev>...   the history of the given commits
#
# Runs under the bash 3.2 that ships with macOS.
set -uo pipefail
export LC_ALL=C
# A replacement object would show this check one commit while git pushes another.
export GIT_NO_REPLACE_OBJECTS=1
cd "$(git rev-parse --show-toplevel)" || exit 2

ARCHIVE=17ff3275112d73d13cebf7e0a9603282b9288df3 # v0.8.0, the last open-source release
PUBLIC=d219d58a50885143b91e5643a0bf24a58f949853  # the first commit on public main after it (#101)

# What a commit after 0.8.0 may change. Everything else stays as it was in 0.8.0.
ALLOWED=(
  .github .githooks docs
  .gitignore APP-LICENSE.md CHANGELOG.md CODE_OF_CONDUCT.md CONTRIBUTING.md README.md SECURITY.md
  TRADEMARKS.md scripts/check-app-code.sh scripts/check-private-data.sh
)

if ! git cat-file -e "$PUBLIC^{commit}" 2> /dev/null; then
  echo "This clone doesn't have public main after 0.8.0. Fetch it first." >&2
  exit 2
fi

excludes=()
for path in "${ALLOWED[@]}"; do
  excludes+=(":(exclude,literal)$path")
done

[[ $# -gt 0 ]] || set -- --all
if ! commits=$(git rev-list "$@" --not "$ARCHIVE"); then
  echo "Couldn't list the commits to check." >&2
  exit 2
fi

found=0
for commit in $commits; do
  short=$(git rev-parse --short "$commit")
  if ! git merge-base --is-ancestor "$PUBLIC" "$commit"; then
    echo "✘ $short doesn't build on public main after 0.8.0, so it came from elsewhere." >&2
    found=1
    continue
  fi
  if ! changed=$(git diff --name-only "$ARCHIVE" "$commit" -- . "${excludes[@]}"); then
    echo "✘ $short: its changes couldn't be listed." >&2
    found=1
  elif [[ -n $changed ]]; then
    echo "✘ $short changes the app as it was in 0.8.0:" >&2
    printf '%s\n' "$changed" | head -10 | sed 's/^/    /' >&2
    found=1
  fi
done

if [[ $found -ne 0 ]]; then
  cat >&2 << 'EOF'

App code after 0.8.0 is private. A commit after it may change only the files in ALLOWED in
scripts/check-app-code.sh. If CI found this on GitHub, it's public already: delete the branch or
tag at once and treat what it held as published.
EOF
  exit 1
fi
