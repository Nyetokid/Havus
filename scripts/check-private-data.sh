#!/usr/bin/env bash
# Keeps personal data out of commits. The pre-commit and pre-push hooks in .githooks run it.
#
#   scripts/check-private-data.sh staged          the files staged for the next commit, and who
#                                                 commits them
#   scripts/check-private-data.sh pre-push <remote> <url>
#                                                 what git is about to push, given on stdin as git
#                                                 gives it to a pre-push hook
#   scripts/check-private-data.sh range <rev>...  commits, as git rev-list takes them (main..topic)
#   scripts/check-private-data.sh text <file>     other text that ends up on GitHub, such as a pull
#                                                 request's title and description or release notes
#
# CI runs it too, for commits that never went through the hooks, with the private patterns from
# the HAVUS_PRIVATE_PATTERNS secret. HAVUS_OUTSIDE_CONTRIBUTION=true marks a pull request from a
# fork or Dependabot: those get no secrets, so they're held to the other rules, by any author.
#
# It refuses:
# - an author other than debi@elysiumx.org, the project identity, and a committer other than that
#   or GitHub;
# - a path in someone's home folder, such as /Users/<name>/Desktop. Write ~/Desktop instead, or
#   one of the placeholders in HOME_NAMES below;
# - an email address that isn't in EMAIL_ALLOWED below;
# - the strings in ~/.config/havus/private-patterns, one per line, # starting a comment. Every
#   Havus clone on this Mac reads that one file, and it's never committed, so it can list personal
#   email addresses, private repository names and this Mac's names. A repository may name itself.
#   They match as written regardless of case, and in text also with case, punctuation, spaces and
#   line breaks ignored. After the file changes, the next push updates the HAVUS_PRIVATE_PATTERNS
#   secret of the repository it goes to, so CI checks with the same list.
# Before a push, gitleaks also scans the new commits for secrets, since rebase and cherry-pick skip
# the pre-commit hook. Without private patterns, or before a push without gitleaks, nothing passes.
#
# Each changed file is read whole from git by its object ID. Findings give the place, never the
# text, so the report can't leak it. Runs under the bash 3.2 that ships with macOS.
set -uo pipefail
# Byte by byte: in a UTF-8 locale, BSD tools give up on binary content.
export LC_ALL=C
# A replacement object would show this check one commit while git pushes another.
export GIT_NO_REPLACE_OBJECTS=1

START=$PWD
ROOT=$(git rev-parse --show-toplevel) || exit 2
cd "$ROOT" || exit 2
OUTSIDE=${HAVUS_OUTSIDE_CONTRIBUTION:-false}

PROJECT_EMAIL=debi@elysiumx.org
# Home folders that examples and tests may name.
HOME_NAMES='Shared|USER|name|username|you|your-name|someone|other|nobody|kamu|nama-kamu|kurnia|kurniawan|kurnia[.]old|[.]+'
# Also with its slashes escaped, as JSON writes a path.
HOME_PATH='\\?/Users\\?/[A-Za-z0-9._-]+'
HOME_ALLOWED='^\\?/Users\\?/('"$HOME_NAMES"')$'
EMAIL='[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+[.][A-Za-z]{2,}'
# The project's address, GitHub's, examples, and image names such as icon_16x16@2x.png.
EMAIL_ALLOWED='^(debi@elysiumx[.]org|[^@]+@users[.]noreply[.]github[.]com|(noreply|support)@github[.]com|[^@]+@example[.](com|org|net)|[^@]+@[0-9]x[.]png)$'

found=0
fail() {
  printf '✘ %s\n' "$1" >&2
  found=1
}

scratch=$(mktemp -d) || exit 2
trap 'rm -rf "$scratch"' EXIT

# The private patterns, as written and normalized: lowercase letters and digits only, at least four.
# On a Mac they come from the one file every clone reads, in CI from the secret.
LIST=${HAVUS_PRIVATE_PATTERNS_FILE:-$HOME/.config/havus/private-patterns}
patterns=$scratch/patterns
normalized=$scratch/normalized
listed=$scratch/listed
entries() {
  sed -e 's/#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | grep -v '^$'
}
if [[ -f $LIST ]]; then entries < "$LIST" > "$listed"; else : > "$listed"; fi
{
  [[ -n ${HAVUS_PRIVATE_PATTERNS:-} ]] && printf '%s\n' "$HAVUS_PRIVATE_PATTERNS" | entries
  cat "$listed"
} > "$scratch/all"
# A repository may name itself: the private repository's name is a private pattern for the public one.
own=${GITHUB_REPOSITORY:-$(git remote get-url origin 2> /dev/null |
  sed -E -e 's#/$##' -e 's#\.git$##' -e 's#^.*github\.com[:/]##')}
if [[ -n $own ]]; then
  grep -v -i -x -F -- "$own" "$scratch/all" > "$patterns"
else
  cp "$scratch/all" "$patterns"
fi
if [[ ! -s $patterns ]]; then
  if [[ $OUTSIDE == true ]]; then
    echo "(A contribution from outside gets no private patterns; the other rules still apply.)" >&2
  else
    fail "$LIST lists no private patterns, so nothing personal can be matched (see docs/maintainer.md)"
  fi
fi
tr -cd '[:alnum:]\n' < "$patterns" | tr '[:upper:]' '[:lower:]' | awk 'length >= 4' > "$normalized"

# Whether a file has no NUL byte. In a binary file, ignoring punctuation would join unrelated bytes
# into chance matches, so patterns match there only as written.
is_text() {
  [[ $(tr -d '\000' < "$1" | wc -c) -eq $(wc -c < "$1") ]]
}

# Whether a file holds a private pattern.
has_private_file() {
  [[ -s $patterns ]] || return 1
  grep -a -q -i -F -f "$patterns" "$1" && return 0
  [[ -s $normalized ]] && is_text "$1" &&
    tr -cd '[:alnum:]' < "$1" | tr '[:upper:]' '[:lower:]' | grep -a -q -F -f "$normalized"
}

# Whether a string, such as a path or a ref's name, holds a private pattern.
has_private() {
  printf '%s\n' "$1" > "$scratch/probe"
  has_private_file "$scratch/probe"
}

# The numbers of the lines of a file that match an extended regular expression, leaving out the
# matches of a second one, comma-separated.
lines_matching() {
  grep -a -n -o -E -- "$2" "$1" | grep -v -E -- "^[0-9]+:${3#^}" | cut -d: -f1 | sort -un | paste -sd, -
}

# Fails if a file holds a private pattern, saying on which lines when it's written as is.
check_private() {
  local what=$1 file=$2 lines
  [[ -s $patterns ]] || return 0
  lines=$(grep -a -n -i -F -f "$patterns" "$file" | cut -d: -f1 | sort -un | paste -sd, -)
  if [[ -n $lines ]]; then
    fail "$what: a private pattern on line $lines"
  elif has_private_file "$file"; then
    fail "$what: a private pattern, written with other case, punctuation or line breaks"
  fi
}

# Applies the rules to a file, or to a message, whose trailers may name other contributors.
check_content() {
  local what=$1 file=$2 kind=$3 subject=$2 lines
  lines=$(lines_matching "$file" "$HOME_PATH" "$HOME_ALLOWED")
  [[ -n $lines ]] && fail "$what: a home-folder path on line $lines"
  if [[ $kind == message ]]; then
    awk '{ l = tolower($0); if (l ~ /^[[:space:]]*(co-authored-by|signed-off-by)[[:space:]]*:/) print ""; else print }' \
      "$file" > "$scratch/without-trailers"
    subject=$scratch/without-trailers
  fi
  lines=$(lines_matching "$subject" "$EMAIL" "$EMAIL_ALLOWED")
  [[ -n $lines ]] && fail "$what: an email address that isn't the project's, on line $lines"
  check_private "$what" "$file"
}

# Fails unless the author is the project identity, and the committer it or GitHub. Takes
# "Name <address>" for both.
check_identity() {
  local what=$1 author committer
  printf '%s\n%s\n' "$2" "$3" > "$scratch/who"
  has_private_file "$scratch/who" && fail "$what: a name or address holding a private pattern"
  author=$(printf '%s\n' "$2" | sed -n 's/.*<\(.*\)>.*/\1/p' | tr '[:upper:]' '[:lower:]')
  committer=$(printf '%s\n' "$3" | sed -n 's/.*<\(.*\)>.*/\1/p' | tr '[:upper:]' '[:lower:]')
  # A fork's or Dependabot's commits carry their own author.
  [[ $OUTSIDE == true ]] && return
  [[ $author == "$PROJECT_EMAIL" ]] || fail "$what: the author isn't $PROJECT_EMAIL"
  [[ $committer == "$PROJECT_EMAIL" || $committer == noreply@github.com ]] ||
    fail "$what: the committer isn't $PROJECT_EMAIL"
}

# Turns `git diff --raw -z` output on stdin into "mode sha path" records, keeping the new side.
records_from_raw() {
  local header path
  while IFS= read -r -d '' header && IFS= read -r -d '' path; do
    set -- $header
    printf '%s %s %s\0' "$2" "$4" "$path"
  done
}

# Checks the files listed in NUL-terminated "mode sha path" records: each path, then the file.
scan_blobs() {
  local what=$1 list=$2 record mode rest sha path label
  while IFS= read -r -d '' record; do
    mode=${record%% *}
    rest=${record#* }
    sha=${rest%% *}
    path=${rest#* }
    if has_private "$path"; then
      fail "$what: a path holding a private pattern"
      label="$what: a file"
    else
      label="$what: $(printf '%q' "$path")"
    fi
    if [[ $mode == 160000 ]]; then
      fail "$label: a submodule, which this check can't look into"
      continue
    fi
    if ! git cat-file blob "$sha" > "$scratch/blob" 2> /dev/null; then
      fail "$label: couldn't be read"
      continue
    fi
    check_content "$label" "$scratch/blob" file
  done < "$list"
}

# Checks commits: who made them, their messages, and every file they add or change, merges included.
scan_range() {
  local commit short
  if ! git rev-list --reverse "$@" > "$scratch/commits" 2> /dev/null; then
    fail "couldn't list the commits to check"
    return
  fi
  while IFS= read -r commit; do
    short=$(git rev-parse --short "$commit")
    check_identity "commit $short" "$(git show -s --format='%an <%ae>' "$commit")" \
      "$(git show -s --format='%cn <%ce>' "$commit")"
    git show -s --format=%B "$commit" > "$scratch/message"
    check_content "commit $short's message" "$scratch/message" message
    if ! git diff-tree -r -m --root --raw -z --no-abbrev --no-commit-id --no-renames --diff-filter=ACMT \
      "$commit" > "$scratch/raw"; then
      fail "commit $short: its changes couldn't be listed"
      continue
    fi
    records_from_raw < "$scratch/raw" | sort -z -u > "$scratch/records"
    scan_blobs "commit $short" "$scratch/records"
  done < "$scratch/commits"
}

# Checks an annotated tag's tagger and message.
check_tag() {
  local tagger
  if ! git cat-file tag "$1" > "$scratch/tag" 2> /dev/null; then
    fail "a pushed tag couldn't be read"
    return
  fi
  tagger=$(sed -n 's/^tagger //p' "$scratch/tag" | head -1 | sed 's/ [0-9]* [-+][0-9]*$//')
  check_identity "a pushed tag" "$tagger" "$tagger"
  sed '1,/^$/d' "$scratch/tag" > "$scratch/tag-message"
  check_content "a pushed tag's message" "$scratch/tag-message" message
}

mode=${1:-}
[[ $# -gt 0 ]] && shift
case $mode in
  staged)
    check_identity "this commit" "$(git var GIT_AUTHOR_IDENT 2> /dev/null | sed 's/ [0-9]* [-+][0-9]*$//')" \
      "$(git var GIT_COMMITTER_IDENT 2> /dev/null | sed 's/ [0-9]* [-+][0-9]*$//')"
    if git diff --cached --raw -z --no-abbrev --no-renames --diff-filter=ACMT > "$scratch/raw"; then
      records_from_raw < "$scratch/raw" > "$scratch/records"
      scan_blobs "staged" "$scratch/records"
    else
      fail "the staged changes couldn't be listed"
    fi
    ;;
  pre-push)
    url=${2:-${1:-}}
    zero=$(git hash-object --stdin < /dev/null | tr '0-9a-f' '0')
    cat > "$scratch/push"
    # The commits the remote already has, as the remote itself tells: this clone's tracking refs
    # can be stale.
    have=()
    if git ls-remote "$url" > "$scratch/remote-refs" 2> /dev/null; then
      while read -r sha ref; do
        git cat-file -e "$sha^{commit}" 2> /dev/null && have+=("^$sha")
      done < "$scratch/remote-refs"
    else
      fail "couldn't ask the remote which commits it already has"
    fi
    tips=()
    while read -r local_ref local_sha remote_ref remote_sha; do
      # A ref being deleted carries nothing.
      [[ $local_sha == "$zero" ]] && continue
      has_private "$local_ref $remote_ref" && fail "a ref's name holds a private pattern"
      [[ $(git cat-file -t "$local_sha" 2> /dev/null) == tag ]] && check_tag "$local_sha"
      if ! target=$(git rev-parse --verify --quiet "$local_sha^{commit}"); then
        fail "a pushed ref points at something other than a commit"
        continue
      fi
      tips+=("$target")
      scan_range "$target" ${have[@]+"${have[@]}"}
    done < "$scratch/push"
    # Secrets too: rebase and cherry-pick skip the pre-commit hook's scan.
    if [[ ${#tips[@]} -gt 0 ]]; then
      log_opts="${tips[*]}"
      [[ ${#have[@]} -gt 0 ]] && log_opts="$log_opts ${have[*]}"
      if ! command -v gitleaks > /dev/null; then
        fail "gitleaks isn't installed (brew install gitleaks), so the new commits can't be scanned for secrets"
      elif ! gitleaks git --log-opts="$log_opts" --redact --verbose --no-banner --log-level warn . >&2; then
        fail "gitleaks found something that looks like a secret in the new commits, or couldn't scan them"
      fi
    fi
    # Keep CI's copy of the list current: after the file changes, the next push to a repository on
    # GitHub updates its HAVUS_PRIVATE_PATTERNS secret. A failure only waits for the next push.
    repo=$(printf '%s\n' "$url" | sed -E -e 's#/$##' -e 's#\.git$##' |
      sed -n -E 's#^(https://([^@/]+@)?github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$#\3#p')
    if [[ $found -eq 0 && -n $repo && -s $listed ]]; then
      stamp=$(git rev-parse --git-path info/private-patterns.synced)
      synced="$repo $(shasum -a 256 < "$listed" | cut -d' ' -f1)"
      if [[ ! -f $stamp || $(cat "$stamp") != "$synced" ]]; then
        if gh secret set HAVUS_PRIVATE_PATTERNS --repo "$repo" < "$listed" > /dev/null 2>&1; then
          printf '%s\n' "$synced" > "$stamp"
          echo "(Updated the HAVUS_PRIVATE_PATTERNS secret of $repo from $LIST.)" >&2
        else
          echo "(Couldn't update the HAVUS_PRIVATE_PATTERNS secret of $repo; the next push tries again.)" >&2
        fi
      fi
    fi
    ;;
  range)
    [[ $# -gt 0 ]] || { echo "Usage: scripts/check-private-data.sh range <rev>..." >&2; exit 2; }
    scan_range "$@"
    ;;
  text)
    file=${1:-}
    [[ -n $file && $file != /* ]] && file=$START/$file
    [[ $# -eq 1 && -f $file ]] || { echo "Usage: scripts/check-private-data.sh text <file>" >&2; exit 2; }
    check_content "the text" "$file" message
    ;;
  *)
    echo "Usage: scripts/check-private-data.sh staged | pre-push <remote> <url> | range <rev>..." >&2
    echo "       scripts/check-private-data.sh text <file>" >&2
    exit 2
    ;;
esac

if [[ $found -ne 0 ]]; then
  cat >&2 << 'EOF'

Remove what was found and try again. For a placeholder or an address that belongs in the
repository, see the top of scripts/check-private-data.sh.
EOF
  exit 1
fi
[[ $mode == range || $mode == text ]] && echo "No personal data found." >&2
exit 0
