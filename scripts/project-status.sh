#!/usr/bin/env bash
# A read-only session check. Local tracking refs, build products and tags are not evidence of publication.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=Nyetokid/Havus

git status --short --branch
git log -1 --format='Local HEAD: %h %s'
if ! command -v gh >/dev/null 2>&1; then
  echo 'GitHub status unverified: gh is unavailable.' >&2
  exit 1
fi

main=$(gh api "repos/$repo/commits/main" --jq .sha) || {
  echo 'GitHub main unverified. Do not infer it from a local branch.' >&2
  exit 1
}
echo "GitHub main: $main"
if git cat-file -e "$main^{commit}" 2>/dev/null; then
  git rev-list --left-right --count "$main...HEAD" | awk '{print "HEAD vs GitHub main: " $1 " behind, " $2 " ahead"}'
else
  echo 'GitHub main is not in the local clone. Fetch before comparing commits.'
fi

failed=0
report() {
  local label=$1 result
  shift
  if result=$(gh "$@"); then
    printf '%s: %s\n' "$label" "${result:-none returned}"
  else
    echo "$label: unverified" >&2
    failed=1
  fi
}
report 'Published release' api "repos/$repo/releases/latest" --jq '[.tag_name, .published_at, .html_url] | join(" ")'
report 'CI for GitHub main' run list --repo "$repo" --workflow ci.yml --branch main --commit "$main" --limit 1 \
  --json status,conclusion,url --jq '.[] | [.status, .conclusion, .url] | join(" ")'
report 'Open PRs' pr list --repo "$repo" --state open --limit 100 --json number,title,headRefName \
  --jq '.[] | "#\(.number) \(.title) [\(.headRefName)]"'
report 'Open roadmap issues' issue list --repo "$repo" --state open --label roadmap --limit 100 \
  --json number,title --jq '.[] | "#\(.number) \(.title)"'
exit "$failed"
