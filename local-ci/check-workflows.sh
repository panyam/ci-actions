#!/usr/bin/env bash
# Fails when a repo's GitHub workflows could run something its `make ci` doesn't
# (panyam/ci-actions#26). Each `run:` step has to be `make ci` or `make ci-<group>`, so both
# runs execute the same make targets. And the Node, pnpm and Go versions the workflows set up have
# to match this machine's, Node and pnpm by major and Go by minor.
#
#   check-workflows.sh [--dir .github/workflows]
#
# Every job that runs `make ci` or `make ci-<group>` also needs the local-mode guard (#53):
#
#   if: vars.CI_MODE != 'local' || github.event.pull_request.head.repo.fork
#
# In local mode the job skips, and local-ci-serve runs the group instead. A fork's PR still runs
# on GitHub, since the pre-push hook and the daemon never see it. A job with more conditions
# keeps both parts, as `(vars.CI_MODE != 'local' || ...fork) && <more>`.
#
# A workflow that starts with a `# local-ci: github-only` comment is skipped. Use it for
# publishing, Pages, scorecard and vulncheck workflows, which need GitHub's OIDC token or APIs.
set -euo pipefail

dir=.github/workflows
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) dir=$2; shift 2 ;;
    *) echo "check-workflows: unknown argument $1" >&2; exit 2 ;;
  esac
done

files=()
for f in "$dir"/*.yml "$dir"/*.yaml; do
  [ -f "$f" ] || continue
  head -5 "$f" | grep -q '^# local-ci: github-only' && continue
  files+=("$f")
done
[ ${#files[@]} -gt 0 ] || exit 0

bad=0
# A bare `run:` right under `defaults:` opens defaults.run (shell, working-directory), not a step
# (#63). A bare `run:` anywhere else is a step whose command is on the next line.
steps=$(awk '
  FNR == 1 { prev = "" }
  /^[[:space:]]*(- )?run:/ && !/run:[[:space:]]+make ci(-[a-z0-9-]+)?[[:space:]]*$/ {
    if (!(/run:[[:space:]]*$/ && prev ~ /^[[:space:]]*defaults:[[:space:]]*$/)) print FILENAME ":" FNR ":" $0
  }
  { prev = $0 }
' "${files[@]}")
if [ -n "$steps" ]; then
  echo "These workflow steps run something other than make ci-<group>. Move each command into a make ci-<group> target:"
  echo "  ${steps//$'\n'/$'\n'  }"
  bad=1
fi

# A job's `if:` sits at four spaces under its two-space name; its steps' `run:` lines come after.
# Print file:line:job for each job that runs make ci without both parts of the guard.
unguarded=$(awk '
  FNR == 1 { if (job != "" && runs && !guarded) print where; job = ""; injobs = 0 }
  /^jobs:/ { injobs = 1; next }
  injobs && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ {
    if (job != "" && runs && !guarded) print where
    job = $1; sub(/:$/, "", job); where = FILENAME ":" FNR ": " job; runs = 0; guarded = 0; next
  }
  injobs && /^[^ #]/ { if (job != "" && runs && !guarded) print where; job = ""; injobs = 0 }
  job != "" && /^    if:/ { guarded = index($0, "vars.CI_MODE != \047local\047") && index($0, "github.event.pull_request.head.repo.fork") }
  job != "" && /run:[[:space:]]+make ci(-[a-z0-9-]+)?[[:space:]]*$/ { runs = 1 }
  END { if (job != "" && runs && !guarded) print where }
' "${files[@]}")
if [ -n "$unguarded" ]; then
  echo "These jobs run make ci without the local-mode guard. Give each one:"
  echo "    if: vars.CI_MODE != 'local' || github.event.pull_request.head.repo.fork"
  echo "  ${unguarded//$'\n'/$'\n'  }"
  bad=1
fi

# want <action> <key>: the distinct values `key:` takes in the two lines after `uses: <action>`.
want() { grep -hA3 "uses: $1" "${files[@]}" | grep -oE "^[[:space:]]+$2:[[:space:]]*['\"]?[0-9][0-9.x]*" | grep -oE '[0-9][0-9.x]*$' | sort -u || true; }
# compare <tool> <wanted> <have> <parts>: the first <parts> numbers of each have to agree.
compare() {
  local tool=$1 wanted=$2 have=$3 parts=$4 w h
  for w in $wanted; do
    w=$(cut -d. -f1-"$parts" <<<"$w")
    h=$(cut -d. -f1-"$parts" <<<"$have")
    if [ -z "$have" ]; then
      echo "The workflows set up $tool $w, and this machine has no $tool."; bad=1
    elif [ "$w" != "$h" ]; then
      echo "The workflows set up $tool $w, and this machine has $tool $h."; bad=1
    fi
  done
}
compare node "$(want actions/setup-node node-version)" "$(node --version 2>/dev/null | tr -d v)" 1
compare pnpm "$(want pnpm/action-setup version)" "$(pnpm --version 2>/dev/null)" 1
compare go "$(want actions/setup-go go-version)" "$(go env GOVERSION 2>/dev/null | sed 's/^go//')" 2

exit "$bad"
