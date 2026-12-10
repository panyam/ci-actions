#!/usr/bin/env bash
# Opens this branch's PR into the default branch (#45).
#
#   pr.sh [--auto] [gh pr create flags...]
#
# It pushes the branch, which runs the pre-push hook: in local mode local-ci-serve then runs the
# light checks and posts ci/local. It opens a PR into the default branch with `gh pr create
# --fill` and any flags given, unless the branch has an open PR already. Someone reviews and
# merges it. --auto also turns on auto-merge with a merge commit, so GitHub merges once the checks
# branch protection requires, such as ci/local, are green; the repo has to allow auto-merge.
# --no-auto is accepted and does nothing, since auto-merge is off by default. It refuses on the
# default branch.
set -euo pipefail

auto=0
case "${1:-}" in
  --auto) auto=1; shift ;;
  --no-auto) shift ;;
esac

branch=$(git symbolic-ref -q --short HEAD) || { echo "pr: HEAD is detached. Check out a branch first." >&2; exit 2; }
base=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)
base=${base#origin/}
if [ -z "$base" ]; then
  echo "pr: origin/HEAD isn't set, so the default branch is unknown. Run: git remote set-head origin -a" >&2
  exit 2
fi
if [ "$branch" = "$base" ]; then
  echo "pr: $branch is the default branch. Make a branch for the PR." >&2
  exit 2
fi

git push -u origin "$branch"

pr=$(gh pr list --head "$branch" --state open --json number -q '.[0].number // empty' 2>/dev/null) || pr=""
if [ -z "$pr" ]; then
  url=$(gh pr create --base "$base" --head "$branch" --fill "$@")
  echo "$url"
  pr=${url##*/}
else
  echo "pr: #$pr is already open for $branch"
fi
if [ "$auto" = 1 ]; then
  gh pr merge "$pr" --auto --merge
  echo "pr: #$pr merges once its required checks pass"
fi
