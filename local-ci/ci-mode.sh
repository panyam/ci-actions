#!/usr/bin/env bash
# Shows or switches where repos run CI, through each repo's CI_MODE variable (panyam/ci-actions#24).
#
#   ci-mode.sh [--dry-run] [local|github] [owner/repo...]
#
# Jobs that carry `if: vars.CI_MODE != 'local'` skip when it's `local`, and the pre-push hook runs
# local-ci.sh instead. `github` deletes the variable, which puts the jobs back. With no mode it
# prints each repo's mode. With no repos it uses the current one. --dry-run prints the gh commands.
set -euo pipefail

dry=0
[ "${1:-}" = --dry-run ] && { dry=1; shift; }
mode=""
case "${1:-}" in local | github) mode=$1; shift ;; "" | */*) ;; *) echo "ci-mode: mode is local or github, not $1" >&2; exit 2 ;; esac
repos=("$@")
[ ${#repos[@]} -gt 0 ] || repos=("$(gh repo view --json nameWithOwner -q .nameWithOwner)")

run() { if [ "$dry" = 1 ]; then echo "$*"; else "$@"; fi; }
for r in "${repos[@]}"; do
  case "$mode" in
    local) run gh variable set CI_MODE --body local -R "$r" ;;
    github) run gh variable delete CI_MODE -R "$r" 2>/dev/null || true ;;
    "")
      current=$(gh api "repos/$r/actions/variables/CI_MODE" -q .value 2>/dev/null) || current=github
      echo "$r: $current"
      ;;
  esac
done
