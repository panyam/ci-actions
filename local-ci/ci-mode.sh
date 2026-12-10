#!/usr/bin/env bash
# Shows or switches where repos run CI, through each repo's CI_MODE variable (panyam/ci-actions#24).
#
#   ci-mode.sh [--dry-run] [local|github|auto] [owner/repo...]
#
# Jobs that carry `if: vars.CI_MODE != 'local' || github.event.pull_request.head.repo.fork` skip
# when it's `local`, except on a fork's PR, and the pre-push hook runs local-ci.sh instead. `github` deletes the variable, which puts the jobs back. `auto` sets CI_AUTO=1
# and leaves CI_MODE alone: each push then sets CI_MODE from this month's Actions minutes (#34).
# `local` and `github` delete CI_AUTO, so a manual choice wins. With no mode it prints each repo's
# mode, as `auto (local)` in an auto repo. With no repos it uses the current one. --dry-run prints
# the gh commands.
set -euo pipefail

dry=0
[ "${1:-}" = --dry-run ] && { dry=1; shift; }
mode=""
case "${1:-}" in local | github | auto) mode=$1; shift ;; "" | */*) ;; *) echo "ci-mode: mode is local, github or auto, not $1" >&2; exit 2 ;; esac
repos=("$@")
[ ${#repos[@]} -gt 0 ] || repos=("$(gh repo view --json nameWithOwner -q .nameWithOwner)")

run() { if [ "$dry" = 1 ]; then echo "$*"; else "$@"; fi; }
for r in "${repos[@]}"; do
  case "$mode" in
    local)
      run gh variable set CI_MODE --body local -R "$r"
      run gh variable delete CI_AUTO -R "$r" 2>/dev/null || true
      ;;
    github)
      run gh variable delete CI_MODE -R "$r" 2>/dev/null || true
      run gh variable delete CI_AUTO -R "$r" 2>/dev/null || true
      ;;
    auto) run gh variable set CI_AUTO --body 1 -R "$r" ;;
    "")
      vars=$(gh api "repos/$r/actions/variables?per_page=100" -q '.variables[] | "\(.name)=\(.value)"' 2>/dev/null) || vars=""
      current=$(sed -n 's/^CI_MODE=//p' <<<"$vars")
      current=${current:-github}
      if grep -qx 'CI_AUTO=1' <<<"$vars"; then current="auto ($current)"; fi
      echo "$r: $current"
      ;;
  esac
done
