#!/usr/bin/env bash
# Tests local-ci/: local-ci.sh, ci-mode.sh and pre-push, in throwaway git repos. Nothing here
# talks to GitHub: local-ci.sh runs with --no-status, ci-mode.sh with --dry-run, and pre-push
# reads CI_MODE from the environment.
set -uo pipefail
here=$(cd "$(dirname "$0")/../../local-ci" && pwd)
fails=0
check() { # check <name> <want exit> <command...>
  local name=$1 want=$2; shift 2
  local out got
  out=$("$@" 2>&1); got=$?
  if [ "$got" = "$want" ]; then echo "ok   $name"; else echo "FAIL $name: exit $got, want $want"; echo "$out" | sed 's/^/     /'; fails=$((fails + 1)); fi
  LAST_OUT=$out
}
contains() { # contains <name> <text>
  if grep -qF -- "$2" <<<"$LAST_OUT"; then echo "ok   $1"; else echo "FAIL $1: output lacks '$2'"; echo "$LAST_OUT" | sed 's/^/     /'; fails=$((fails + 1)); fi
}

repo() { # repo <Makefile body>: a fresh repo with one commit, printed as its path
  local d; d=$(mktemp -d)
  git -C "$d" init -q -b main
  git -C "$d" config user.email t@example.com; git -C "$d" config user.name t
  printf '%b' "$1" >"$d/Makefile"
  git -C "$d" add Makefile; git -C "$d" commit -qm init
  echo "$d"
}
export XDG_CACHE_HOME; XDG_CACHE_HOME=$(mktemp -d)
zero=0000000000000000000000000000000000000000

pass=$(repo 'ci:\n\t@echo ran-ci\n')
fail=$(repo 'ci:\n\t@echo broke; exit 3\n')
other=$(repo 'check:\n\t@echo ran-check\n')
pre=$(repo 'ci:\n\t@echo ran-ci\nprepush:\n\t@echo ran-prepush\n')
none=$(repo 'build:\n\t@true\n')

# local-ci.sh
check "local-ci passes when make ci passes" 0 bash -c "cd $pass && $here/local-ci.sh --no-status"
contains "local-ci shows make's output" "ran-ci"
check "local-ci keeps the log" 0 bash -c "ls $XDG_CACHE_HOME/local-ci/*/$(git -C "$pass" rev-parse HEAD).log"
check "local-ci fails when make ci fails" 1 bash -c "cd $fail && $here/local-ci.sh --no-status"
contains "local-ci names the failing target" "make ci failed"
check "local-ci runs another target" 0 bash -c "cd $other && $here/local-ci.sh --no-status --target check"
contains "local-ci ran the target" "ran-check"
echo dirty >>"$pass/Makefile"
check "local-ci refuses uncommitted changes" 2 bash -c "cd $pass && $here/local-ci.sh --no-status"
contains "local-ci says why it refused" "uncommitted"
git -C "$pass" checkout -q -- Makefile
check "local-ci refuses a commit that isn't HEAD" 2 bash -c "cd $pass && $here/local-ci.sh --no-status --sha $zero"

# ci-mode.sh
check "ci-mode local sets the variable" 0 "$here/ci-mode.sh" --dry-run local panyam/a panyam/b
contains "ci-mode names each repo" "gh variable set CI_MODE --body local -R panyam/b"
check "ci-mode github deletes the variable" 0 "$here/ci-mode.sh" --dry-run github panyam/a
contains "ci-mode github deletes it" "gh variable delete CI_MODE -R panyam/a"
check "ci-mode refuses an unknown mode" 2 "$here/ci-mode.sh" --dry-run sideways panyam/a

# pre-push: git passes "<local ref> <local sha> <remote ref> <remote sha>" on stdin.
push() { # push <repo> <mode> <ref> [sha]
  local d=$1 mode=$2 ref=$3 sha=${4:-$(git -C "$1" rev-parse HEAD)}
  (cd "$d" && echo "$ref $sha refs/heads/x $zero" | CI_MODE=$mode LOCAL_CI_NO_STATUS=1 "$here/pre-push" origin url)
}
check "pre-push runs local-ci in local mode" 0 push "$pre" local refs/heads/main
contains "pre-push ran make ci" "ran-ci"
check "pre-push runs make prepush in github mode" 0 push "$pre" github refs/heads/main
contains "pre-push ran make prepush" "ran-prepush"
check "pre-push does nothing without a prepush target" 0 push "$none" github refs/heads/main
check "pre-push stops a push when local ci fails" 1 push "$fail" local refs/heads/main
check "pre-push skips a branch delete" 0 push "$fail" local refs/heads/main "$zero"
check "pre-push skips a tag" 0 push "$fail" local refs/tags/v1
check "pre-push skips pr-assets branches" 0 push "$fail" local refs/heads/pr-assets/12

# A hook runs with git's GIT_DIR exported. A make target that runs git in another repo must
# still see that repo, not the one being pushed.
other_head=$(git -C "$other" rev-parse HEAD)
nested=$(repo "ci:\n\ttest \"\$\$(git -C $other rev-parse HEAD)\" = $other_head\n")
check "pre-push clears git's hook variables" 0 bash -c "cd $nested && export GIT_DIR=$nested/.git GIT_INDEX_FILE=$nested/.git/index && echo \"refs/heads/main \$(git rev-parse HEAD) refs/heads/x $zero\" | CI_MODE=local LOCAL_CI_NO_STATUS=1 $here/pre-push origin url"

# check-workflows.sh, against workflow folders written here.
wf() { # wf <file> <body>: writes a workflow into a fresh folder, printed as the folder
  local d; d=$(mktemp -d); printf '%b' "$2" >"$d/$1"; echo "$d"
}
node_major=$(node --version | grep -oE '[0-9]+' | head -1)
good=$(wf ci.yml "jobs:\n  t:\n    steps:\n      - uses: actions/checkout@v4\n      - uses: actions/setup-node@v4\n        with:\n          node-version: $node_major\n      - run: make ci-go\n      - name: UI\n        run: make ci\n")
check "check-workflows passes make ci and make ci-<group>" 0 "$here/check-workflows.sh" --dir "$good"
stray=$(wf ci.yml "jobs:\n  t:\n    steps:\n      - run: go test ./...\n")
check "check-workflows rejects another command" 1 "$here/check-workflows.sh" --dir "$stray"
contains "check-workflows names the step" "go test ./..."
block=$(wf ci.yml "jobs:\n  t:\n    steps:\n      - run: |\n          make ci-go\n")
check "check-workflows rejects a run block" 1 "$here/check-workflows.sh" --dir "$block"
old_node=$(wf ci.yml "jobs:\n  t:\n    steps:\n      - uses: actions/setup-node@v4\n        with:\n          node-version: 14\n      - run: make ci\n")
check "check-workflows rejects another Node major" 1 "$here/check-workflows.sh" --dir "$old_node"
contains "check-workflows names both versions" "node 14"
exempt=$(wf publish.yml "# local-ci: github-only. npm trusted publishing needs GitHub's OIDC token.\njobs:\n  p:\n    steps:\n      - run: npm publish\n")
check "check-workflows skips a github-only workflow" 0 "$here/check-workflows.sh" --dir "$exempt"

# bootstrap: a repo's scripts/local-ci. LOCAL_CI_HOME points it at this checkout, so nothing
# is downloaded.
boot=$(repo 'ci:\n\t@echo ran-ci\n')
mkdir -p "$boot/scripts" && cp "$here/bootstrap" "$boot/scripts/local-ci"
check "bootstrap runs a local-ci command" 0 bash -c "cd $boot && LOCAL_CI_HOME=$(dirname "$here") scripts/local-ci check-workflows --dir $good"
check "bootstrap refuses an unknown command" 2 bash -c "cd $boot && LOCAL_CI_HOME=$(dirname "$here") scripts/local-ci nope"

# parity.sh: a base commit whose workflows run commands, then a migration that moves them.
par=$(mktemp -d)
git -C "$par" init -q -b main; git -C "$par" config user.email t@example.com; git -C "$par" config user.name t
mkdir -p "$par/.github/workflows"
printf '%b' "jobs:\n  t:\n    steps:\n      - uses: actions/checkout@v4\n      - name: Build\n        run: go build ./... && go vet ./...\n      - run: make test\n      - name: UI\n        working-directory: web\n        run: |\n          pnpm install --frozen-lockfile\n          npm run build\n      - run: make testds\n" >"$par/.github/workflows/ci.yml"
printf '%b' "jobs:\n  p:\n    steps:\n      - run: npm publish\n" >"$par/.github/workflows/publish.yml"
printf '%b' "test:\n\tgo test ./...\n" >"$par/Makefile"
git -C "$par" add -A; git -C "$par" commit -qm base
base=$(git -C "$par" rev-parse HEAD)
mkdir -p "$par/scripts"
printf '%b' "#!/bin/sh\ngo build ./... && go vet ./...\nmake test\n(cd web && pnpm install --frozen-lockfile && npm run build)\n" >"$par/scripts/ci.sh"
printf '%b' "test:\n\tgo test ./...\nci: ci-go\nci-go:\n\t./scripts/ci.sh\n" >"$par/Makefile"
printf '%b' "jobs:\n  t:\n    steps:\n      - run: make ci-go\n" >"$par/.github/workflows/ci.yml"
printf '%b' "# local-ci: github-only. npm publishing needs GitHub's OIDC token.\njobs:\n  p:\n    steps:\n      - run: npm publish\n" >"$par/.github/workflows/publish.yml"
git -C "$par" add -A; git -C "$par" commit -qm migrate
printf '%b' "\nemulator:\n\t@echo \"Emulator ready. Run: make testds\"\n" >>"$par/Makefile"
git -C "$par" commit -qam "a message naming make testds"
check "parity fails on a dropped command" 1 bash -c "cd $par && $here/parity.sh $base"
contains "parity names the dropped command" "make testds"
contains "parity finds a moved command" "found  go build ./... && go vet ./..."
contains "parity finds each line of a run block" "found  npm run build"
contains "parity skips a github-only workflow" "skip   publish.yml"
printf '%s\n' "# old command -> where it went, or why it's gone" "make testds -> scripts/ci.sh runs the Datastore tests on its own emulator" >"$par/local-ci-parity.txt"
mkdir -p "$par/local-ci" && mv "$par/local-ci-parity.txt" "$par/local-ci/parity.txt"
check "parity passes once the drop is explained" 0 bash -c "cd $par && $here/parity.sh $base"
contains "parity shows the explanation" "listed make testds -> scripts/ci.sh runs the Datastore tests"

# local-ci.sh carries a `local-ci-summary:` line from make's output.
sum=$(repo 'ci:\n\t@echo local-ci-summary: 3 Go tests\n')
check "local-ci reports the summary" 0 bash -c "cd $sum && $here/local-ci.sh --no-status"
contains "local-ci shows the summary" "passed in"
contains "local-ci includes the count" "s: 3 Go tests"
check "bootstrap runs parity" 0 bash -c "cd $par && LOCAL_CI_HOME=$(dirname "$here") $here/bootstrap parity $base"

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
