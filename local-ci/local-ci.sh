#!/usr/bin/env bash
# Runs a repo's CI on this machine, and posts the result on the commit as a status, so a PR still
# shows a check when GitHub can't run jobs (panyam/ci-actions#24).
#
#   local-ci.sh [--target ci] [--sha <sha>] [--context ci/local] [--no-status]
#
# It runs `make <target>` (default `ci`) in the checkout it's called from. That checkout has to be
# at <sha> (default HEAD) with no uncommitted changes to tracked files, so the result is the
# commit's. It posts a pending status, then success or failure, with `gh api` on the repo's
# origin. When GitHub doesn't have the commit yet, as from a pre-push hook, it posts only a pass,
# in the background, once the push lands. --no-status, or LOCAL_CI_NO_STATUS=1, skips the statuses. The log goes to
# ${XDG_CACHE_HOME:-~/.cache}/local-ci/<owner_repo>/<sha>.log.
#
# After a pass with the default branch (origin/HEAD) checked out, it runs unchecked.sh, which
# lists open PRs with no ci/local status (#30). --no-status skips that too.
#
# Exit codes: 0 passed, 1 the target failed, 2 it couldn't start (bad arguments, a dirty tree, or
# the checkout isn't at <sha>).
set -euo pipefail
# shellcheck disable=SC2046
unset $(git rev-parse --local-env-vars)

target=ci sha="" context=ci/local status=1
[ "${LOCAL_CI_NO_STATUS:-}" = 1 ] && status=0
while [ $# -gt 0 ]; do
  case "$1" in
    --target) target=$2; shift 2 ;;
    --sha) sha=$2; shift 2 ;;
    --context) context=$2; shift 2 ;;
    --no-status) status=0; shift ;;
    *) echo "local-ci: unknown argument $1" >&2; exit 2 ;;
  esac
done

here=$(cd "$(dirname "$0")" && pwd)
root=$(git rev-parse --show-toplevel)
cd "$root"
head=$(git rev-parse HEAD)
sha=${sha:-$head}
if [ "$sha" != "$head" ]; then
  echo "local-ci: this checkout is at ${head:0:12}, not ${sha:0:12}. Check that commit out, then run it again." >&2
  exit 2
fi
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  echo "local-ci: tracked files have uncommitted changes. Commit or stash them, so the run tests the commit." >&2
  exit 2
fi

# owner/repo from the origin URL, for the statuses and the log's folder.
url=$(git remote get-url origin 2>/dev/null || true)
repo=$(sed -E 's#^(https?://[^/]+/|git@[^:]+:|ssh://git@[^/]+/)##; s#\.git$##' <<<"$url")
[ -n "$repo" ] || repo=$(basename "$root")
log_dir="${XDG_CACHE_HOME:-$HOME/.cache}/local-ci/${repo//\//_}"
mkdir -p "$log_dir"
log="$log_dir/$sha.log"

post() { # post <state> <description>
  gh api -X POST "repos/$repo/statuses/$sha" -f state="$1" -f context="$context" -f description="$2" >/dev/null 2>&1
}

# From a pre-push hook the commit isn't on GitHub yet, and GitHub refuses a status on it. Then the
# pending status is skipped, and a pass is posted from the background once the push lands. A
# failure stops the push, so it posts nothing.
# A pending status posted late could land after the final one and replace it.
on_github=0
if [ "$status" = 1 ] && gh api "repos/$repo/commits/$sha" --silent >/dev/null 2>&1; then on_github=1; fi
report() { # report <state> <description>
  [ "$status" = 1 ] || return 0
  if [ "$on_github" = 1 ]; then
    post "$1" "$2" || echo "local-ci: couldn't post the $1 status to $repo (is gh logged in?)" >&2
    return 0
  fi
  # A failure stops the push, so that commit never arrives, and there's nothing to post on.
  [ "$1" = success ] || return 0
  echo "local-ci: posting the $1 status once ${sha:0:12} reaches $repo"
  (
    for _ in $(seq 1 60); do
      sleep 5
      post "$1" "$2" && exit 0
    done
    echo "$(date): gave up posting $1 to $repo at $sha" >>"$log_dir/status-errors.log"
  ) </dev/null >/dev/null 2>&1 &
  disown || true
}

host=$(hostname -s 2>/dev/null || hostname)
report pending "make $target running on $host"
echo "local-ci: make $target at ${sha:0:12} (log: $log)"
start=$SECONDS
set +e
make "$target" 2>&1 | tee "$log"
code=${PIPESTATUS[0]}
set -e
took=$((SECONDS - start))
# A `local-ci-summary: <text>` line from make, such as a test count, goes into the status, so a
# PR can compare it with the same line in GitHub's job summary.
summary=$(grep -E '^local-ci-summary: ' "$log" | tail -1 | sed 's/^local-ci-summary: //' || true)
suffix=${summary:+: $summary}
if [ "$code" = 0 ]; then
  report success "$(cut -c1-140 <<<"make $target passed on $host in ${took}s$suffix")"
  echo "local-ci: make $target passed in ${took}s$suffix"
  default=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)
  branch=$(git symbolic-ref -q --short HEAD 2>/dev/null || true)
  if [ "$status" = 1 ] && [ -n "$branch" ] && [ "origin/$branch" = "$default" ]; then
    "$here/unchecked.sh" --context "$context" "$repo" || true
  fi
else
  report failure "$(cut -c1-140 <<<"make $target failed on $host after ${took}s$suffix")"
  echo "local-ci: make $target failed after ${took}s. Log: $log" >&2
  exit 1
fi
