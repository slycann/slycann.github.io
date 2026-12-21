#!/bin/bash
# Versions for slycann.github.io
#   tools/site.sh status              what is live, what is on dev, what is unsaved
#   tools/site.sh dev "what changed"  save a new dev version and update the dev site
#   tools/site.sh release 2.0         make the current dev version live as v2.0
# VERSION holds the live version being worked towards.
set -euo pipefail
cd "$(dirname "$0")/.."

DEV_REPO=https://github.com/slycann/site-dev.git
DEV_URL=https://slycann.github.io/site-dev/
LIVE_URL=https://slycann.github.io/

if [ -z "$(git config user.email || true)" ]; then
  export GIT_AUTHOR_NAME=Claude GIT_AUTHOR_EMAIL=noreply@anthropic.com
  export GIT_COMMITTER_NAME=Claude GIT_COMMITTER_EMAIL=noreply@anthropic.com
fi

die() { echo "Stopped: $*" >&2; exit 1; }
has_tag() { git rev-parse -q --verify "refs/tags/$1" >/dev/null; }
message() { printf '%s\n' "$1"; [ -z "${COMMIT_TRAILER:-}" ] || printf '\n%s\n' "$COMMIT_TRAILER"; }
latest_live() { git tag --list 'v*' --sort=-v:refname | grep -v -- -dev | head -1; }
latest_dev() { git tag --list "v$1-dev.*" --sort=-v:refname | head -1; }

on_dev_branch() {
  [ "$(git branch --show-current)" = dev ] || die "switch to the dev branch first"
  git fetch -q --tags origin
  git merge-base --is-ancestor origin/main HEAD || die "live has changes that dev does not; merge main into dev first"
}

# Add an entry under the marker in CHANGELOG.md
log_entry() {
  python3 - "$1" "$2" <<'PY'
import sys
mark = '<!-- new entries go here -->\n'
text = open('CHANGELOG.md').read()
assert text.count(mark) == 1, 'CHANGELOG.md marker is missing'
open('CHANGELOG.md', 'w').write(text.replace(mark, f'{mark}\n## {sys.argv[1]}\n{sys.argv[2]}\n'))
PY
}

# Copy the committed page to the dev repo, marked as dev and hidden from search engines
publish_dev() {
  local tmp; tmp=$(mktemp -d)
  git clone -q "$DEV_REPO" "$tmp/site" 2>/dev/null
  git -C "$tmp/site" rm -rqf --ignore-unmatch . >/dev/null
  git archive HEAD index.html images | tar -x -C "$tmp/site"
  python3 - "$tmp/site/index.html" "$1" "$(date '+%b %-d, %Y')" <<'PY'
import sys
path, version, day = sys.argv[1:]
t = open(path).read()
badge = ('<div style="position:fixed;left:12px;bottom:12px;z-index:9;padding:5px 12px;border-radius:999px;'
         'background:#13201e;color:#fff;font:600 13px/1.4 system-ui,sans-serif">'
         f'DEV {version} · {day}</div>\n')
for old, new in (('<title>', '<title>[DEV] '),
                 ('</head>', '<meta name="robots" content="noindex">\n</head>'),
                 ('</body>', badge + '</body>')):
    assert t.count(old) == 1, old
    t = t.replace(old, new)
open(path, 'w').write(t)
PY
  git -C "$tmp/site" add -A
  git -C "$tmp/site" commit -q -m "$(message "$1")"
  git -C "$tmp/site" push -q origin HEAD:main
  rm -rf "$tmp"
}

case "${1:-status}" in
  status)
    git fetch -q --tags origin
    live=$(latest_live); target=$(cat VERSION); dev=$(latest_dev "$target")
    echo "Live     $live  $LIVE_URL"
    if has_tag "v$target"; then echo "Dev      same as live"; else echo "Dev      ${dev:-none yet}  $DEV_URL"; fi
    if [ -n "$(git status --porcelain)" ]; then echo "Unsaved  changes on this Mac that are not on dev:"; git status --short
    else echo "Unsaved  nothing"; fi
    ;;
  dev)
    note=${2:-}; [ -n "$note" ] || die 'say what changed: tools/site.sh dev "what changed"'
    on_dev_branch
    target=$(cat VERSION)
    if has_tag "v$target"; then target="${target%.*}.$(( ${target##*.} + 1 ))"; echo "$target" > VERSION; fi
    last=$(latest_dev "$target"); version="v$target-dev.$(( ${last##*.} + 1 ))"
    log_entry "$version · $(date +%F) · dev" "$note"
    git add -A
    git commit -q -m "$(message "$version: $note")"
    git tag -a "$version" -m "$note"
    git push -q origin dev "$version"
    publish_dev "$version"
    echo "$version is on its way to $DEV_URL (about a minute)"
    ;;
  release)
    target=$(cat VERSION)
    [ "${2:-}" = "$target" ] || die "name the version to make live: tools/site.sh release $target"
    on_dev_branch
    has_tag "v$target" && die "v$target is already live"
    dev=$(latest_dev "$target"); [ -n "$dev" ] || die "nothing has been on dev for v$target"
    [ -z "$(git status --porcelain)" ] || die "there are unsaved changes; put them on dev first"
    [ "$(git rev-parse HEAD)" = "$(git rev-parse "$dev^{commit}")" ] || die "dev has changes after $dev; put them on dev first"
    log_entry "v$target · $(date +%F) · live" "Released from $dev."
    git commit -qam "$(message "Release v$target")"
    git tag -a "v$target" -m "Released from $dev"
    git push -q --atomic origin dev dev:main "v$target"
    echo "v$target is on its way to $LIVE_URL (about a minute)"
    ;;
  *) die "use status, dev or release" ;;
esac
