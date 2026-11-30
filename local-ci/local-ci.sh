#!/usr/bin/env bash
# Runs a repo's CI on this machine, and posts the result on the commit as a status, so a PR still
# shows a check when GitHub can't run jobs (panyam/ci-actions#24).
#
#   local-ci.sh [--target ci] [--sha <sha>] [--context ci/local] [--no-status]
#
# It runs `make <target>` (default `ci`) in the checkout it's called from. That checkout has to be
# at <sha> (default HEAD) with no uncommitted changes to tracked files, so the result is the
# commit's. It posts a pending status, then success or failure, with `gh api` on the repo's
# origin. --no-status, or LOCAL_CI_NO_STATUS=1, skips the statuses. The log goes to
# ${XDG_CACHE_HOME:-~/.cache}/local-ci/<owner_repo>/<sha>.log.
#
# Exit codes: 0 passed, 1 the target failed, 2 it couldn't start (bad arguments, a dirty tree, or
# the checkout isn't at <sha>).
set -euo pipefail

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
  [ "$status" = 1 ] || return 0
  gh api -X POST "repos/$repo/statuses/$sha" -f state="$1" -f context="$context" -f description="$2" >/dev/null 2>&1 ||
    echo "local-ci: couldn't post the $1 status to $repo (is gh logged in?)" >&2
}

host=$(hostname -s 2>/dev/null || hostname)
post pending "make $target running on $host"
echo "local-ci: make $target at ${sha:0:12} (log: $log)"
start=$SECONDS
set +e
make "$target" 2>&1 | tee "$log"
code=${PIPESTATUS[0]}
set -e
took=$((SECONDS - start))
if [ "$code" = 0 ]; then
  post success "make $target passed on $host in ${took}s"
  echo "local-ci: make $target passed in ${took}s"
else
  post failure "make $target failed on $host after ${took}s"
  echo "local-ci: make $target failed after ${took}s. Log: $log" >&2
  exit 1
fi
