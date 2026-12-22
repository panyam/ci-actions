#!/usr/bin/env bash
# Tests local-ci/ in throwaway git repos. Nothing here talks to GitHub: local-ci.sh runs with
# --no-status, ci-mode.sh with --dry-run, and pre-push reads CI_MODE from the environment. The
# unchecked tests put a fake gh first on PATH.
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
lacks() { # lacks <name> <text>
  if ! grep -qF -- "$2" <<<"$LAST_OUT"; then echo "ok   $1"; else echo "FAIL $1: output has '$2'"; echo "$LAST_OUT" | sed 's/^/     /'; fails=$((fails + 1)); fi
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
# Port 9 is closed, so the hook never reaches a local-ci-serve running on this machine.
export LOCAL_CI_SERVE=http://127.0.0.1:9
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
art=$(repo 'ci:\n\t@echo report >"$$LOCAL_CI_ARTIFACTS/report.txt"\n')
check "local-ci gives make an artifacts folder" 0 bash -c "cd $art && $here/local-ci.sh --no-status"
check "the artifact is kept beside the log" 0 grep -qx report "$XDG_CACHE_HOME/local-ci/$(basename "$art")/$(git -C "$art" rev-parse HEAD)/report.txt"
mine=$(mktemp -d)
check "local-ci uses the caller's artifacts folder" 0 bash -c "cd $art && LOCAL_CI_ARTIFACTS=$mine $here/local-ci.sh --no-status"
check "the artifact is in the caller's folder" 0 grep -qx report "$mine/report.txt"
check "local-ci refuses a commit that isn't HEAD" 2 bash -c "cd $pass && $here/local-ci.sh --no-status --sha $zero"

# ci-mode.sh
check "ci-mode local sets the variable" 0 "$here/ci-mode.sh" --dry-run local panyam/a panyam/b
contains "ci-mode names each repo" "gh variable set CI_MODE --body local -R panyam/b"
check "ci-mode github deletes the variable" 0 "$here/ci-mode.sh" --dry-run github panyam/a
contains "ci-mode github deletes it" "gh variable delete CI_MODE -R panyam/a"
check "ci-mode auto sets CI_AUTO" 0 "$here/ci-mode.sh" --dry-run auto panyam/a
contains "ci-mode auto leaves CI_MODE alone" "gh variable set CI_AUTO --body 1 -R panyam/a"
lacks "ci-mode auto doesn't touch CI_MODE" "CI_MODE"
check "ci-mode local clears auto" 0 "$here/ci-mode.sh" --dry-run local panyam/a
contains "ci-mode local deletes CI_AUTO" "gh variable delete CI_AUTO -R panyam/a"
check "ci-mode github clears auto" 0 "$here/ci-mode.sh" --dry-run github panyam/a
contains "ci-mode github deletes CI_AUTO" "gh variable delete CI_AUTO -R panyam/a"
check "ci-mode refuses an unknown mode" 2 "$here/ci-mode.sh" --dry-run sideways panyam/a

# pre-push: git passes "<local ref> <local sha> <remote ref> <remote sha>" on stdin.
push() { # push <repo> <mode> <ref> [sha]
  local d=$1 mode=$2 ref=$3 sha=${4:-$(git -C "$1" rev-parse HEAD)}
  (cd "$d" && echo "$ref $sha $ref $zero" | CI_MODE=$mode LOCAL_CI_NO_STATUS=1 "$here/pre-push" origin url)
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
check "pre-push skips a single pr-assets branch" 0 push "$fail" local refs/heads/pr-assets
check "pre-push skips the ci-reports branch" 0 push "$fail" local refs/heads/ci-reports

# A hook runs with git's GIT_DIR exported. A make target that runs git in another repo must
# still see that repo, not the one being pushed.
other_head=$(git -C "$other" rev-parse HEAD)
nested=$(repo "ci:\n\ttest \"\$\$(git -C $other rev-parse HEAD)\" = $other_head\n")
check "pre-push clears git's hook variables" 0 bash -c "cd $nested && export GIT_DIR=$nested/.git GIT_INDEX_FILE=$nested/.git/index && echo \"refs/heads/main \$(git rev-parse HEAD) refs/heads/main $zero\" | CI_MODE=local LOCAL_CI_NO_STATUS=1 $here/pre-push origin url"

# pre-push hands commits to local-ci-serve, through a fake curl (#39). FAKE_SERVE=up answers
# /health and /enqueue, down answers neither, and refuse answers only /health. CURL_LOG records
# calls, and $CURL_LOG.body each body sent.
fakecurl=$(mktemp -d)
cat >"$fakecurl/curl" <<'SH'
#!/usr/bin/env bash
echo "$*" >>"$CURL_LOG"
body=""; url=""
while [ $# -gt 0 ]; do
  case "$1" in -d) body=$2; shift 2 ;; -H | --max-time) shift 2 ;; -*) shift ;; *) url=$1; shift ;; esac
done
case "${FAKE_SERVE:-down}:$url" in
  up:*/health | refuse:*/health) echo ok ;;
  up:*/enqueue) echo "$body" >>"$CURL_LOG.body"; echo '{"id":7}' ;;
  up:*/runs) echo '[{"id":4,"repo":"panyam/fake","branch":"main","sha":"aaaaaaaaaaaaaaaa","state":"passed"},{"id":3,"repo":"panyam/fake","branch":"feature","sha":"bbbbbbbbbbbbbbbb","state":"running"}]' ;;
  *) exit 7 ;;
esac
SH
chmod +x "$fakecurl/curl"
curls=$fakecurl/log
spush() { # spush <repo> <FAKE_SERVE> [ref...]: pushes HEAD on each ref in local mode
  local d=$1 serve=$2; shift 2
  local sha; sha=$(git -C "$d" rev-parse HEAD)
  : >"$curls"; : >"$curls.body"
  (cd "$d" && for ref in "${@:-refs/heads/main}"; do echo "${LOCAL_REF:-$ref} $sha $ref $zero"; done |
    PATH="$fakecurl:$PATH" CURL_LOG=$curls FAKE_SERVE=$serve LOCAL_CI_SERVE=http://serve CI_MODE=local LOCAL_CI_NO_STATUS=1 "$here/pre-push" origin url)
}
check "pre-push queues on local-ci-serve" 0 spush "$fail" up refs/heads/feature
contains "pre-push says where the run is" "queued $(git -C "$fail" rev-parse HEAD | cut -c1-12) on local-ci-serve: http://serve/runs/7"
lacks "pre-push doesn't run make ci itself" "broke"
check "the request names the commit" 0 jq -e --arg sha "$(git -C "$fail" rev-parse HEAD)" --arg dir "$(cd "$fail" && pwd -P)" \
  '.sha == $sha and .branch == "feature" and (.runner | endswith("local-ci/local-ci.sh")) and (.dir | . == $dir or endswith($dir))' "$curls.body"
LOCAL_REF=HEAD check "git push origin HEAD:main queues on main" 0 spush "$fail" up refs/heads/main
check "the request names main, not HEAD" 0 jq -e '.branch == "main"' "$curls.body"
LOCAL_REF=HEAD check "git push origin HEAD:ci-reports skips the hook" 0 spush "$fail" up refs/heads/ci-reports
check "no enqueue for HEAD:ci-reports" 0 test ! -s "$curls.body"
check "pre-push queues a commit once for two refs" 0 spush "$pass" up refs/heads/main refs/heads/other
check "one enqueue call" 0 test "$(grep -c /enqueue "$curls")" = 1
check "pre-push runs make ci when local-ci-serve is down" 0 spush "$pass" down
contains "pre-push ran make ci inline" "ran-ci"
contains "pre-push says the daemon is down" "local-ci-serve isn't running"
check "pre-push stops the push when the inline run fails" 1 spush "$fail" down
check "pre-push runs make ci when local-ci-serve refuses" 0 spush "$pass" refuse
contains "pre-push says it fell back" "didn't take"
contains "the fallback ran make ci" "ran-ci"
: >"$curls"
check "LOCAL_CI_SERVE=off skips the daemon" 0 bash -c "cd $pass && echo \"refs/heads/main \$(git rev-parse HEAD) refs/heads/main $zero\" | PATH=$fakecurl:\$PATH CURL_LOG=$curls FAKE_SERVE=up LOCAL_CI_SERVE=off CI_MODE=local LOCAL_CI_NO_STATUS=1 $here/pre-push origin url"
check "no curl call with LOCAL_CI_SERVE=off" 0 test ! -s "$curls"
: >"$curls"
check "github mode doesn't ask the daemon" 0 bash -c "cd $pass && echo \"refs/heads/main \$(git rev-parse HEAD) refs/heads/main $zero\" | PATH=$fakecurl:\$PATH CURL_LOG=$curls FAKE_SERVE=up CI_MODE=github $here/pre-push origin url"
check "no curl call in github mode" 0 test ! -s "$curls"

# serve.sh, with a fake go whose install writes a fake devci that records its arguments.
cat >"$fakecurl/go" <<'SH'
#!/usr/bin/env bash
echo "go $*" >>"$CURL_LOG"
[ "$1" = install ] || exit 1
printf '#!/bin/sh\necho "devci $*" >>"%s"\n' "$CURL_LOG" >"$GOBIN/devci"
chmod +x "$GOBIN/devci"
SH
chmod +x "$fakecurl/go"
sv() { # sv <args...>: runs serve.sh with the fake go
  : >"$curls"
  PATH="$fakecurl:$PATH" CURL_LOG=$curls "$here/serve.sh" "$@"
}
check "serve status before install" 1 env PATH="$fakecurl:/usr/bin:/bin" CURL_LOG=$curls "$here/serve.sh" status
contains "serve status says how to install" "devci isn't installed"
check "serve install" 0 sv install
check "serve install installs devci at its pinned version" 0 grep -qE "^go install github.com/panyam/devloop/cmd/devci@v[0-9]+\.[0-9]+\.[0-9]+$" "$curls"
check "serve install runs devci install" 0 grep -qx "devci install" "$curls"
check "serve status runs devci status" 0 sv status
check "devci got status" 0 grep -qx "devci status" "$curls"
check "serve stop runs devci stop" 0 sv stop
check "devci got stop" 0 grep -qx "devci stop" "$curls"
check "serve refuses an unknown command" 2 sv restart

# check-workflows.sh, against workflow folders written here.
wf() { # wf <file> <body>: writes a workflow into a fresh folder, printed as the folder
  local d; d=$(mktemp -d); printf '%b' "$2" >"$d/$1"; echo "$d"
}
node_major=$(node --version | grep -oE '[0-9]+' | head -1)
good=$(wf ci.yml "jobs:\n  t:\n    if: vars.CI_MODE != 'local' || github.event.pull_request.head.repo.fork\n    steps:\n      - uses: actions/checkout@v4\n      - uses: actions/setup-node@v4\n        with:\n          node-version: $node_major\n      - run: make ci-go\n      - name: UI\n        run: make ci\n")
check "check-workflows passes make ci and make ci-<group>" 0 "$here/check-workflows.sh" --dir "$good"
stray=$(wf ci.yml "jobs:\n  t:\n    steps:\n      - run: go test ./...\n")
check "check-workflows rejects another command" 1 "$here/check-workflows.sh" --dir "$stray"
contains "check-workflows names the step" "go test ./..."
two=$(wf ci.yml "jobs:\n  t:\n    steps:\n      - run: go test ./...\n      - run: go vet ./...\n")
check "check-workflows lists every bad step" 1 "$here/check-workflows.sh" --dir "$two"
check "check-workflows indents the second step too" 0 grep -qE '^  .+ci.yml:5:      - run: go vet' <<<"$LAST_OUT"
block=$(wf ci.yml "jobs:\n  t:\n    steps:\n      - run: |\n          make ci-go\n")
check "check-workflows rejects a run block" 1 "$here/check-workflows.sh" --dir "$block"
nextline=$(wf ci.yml "jobs:\n  t:\n    steps:\n      - run:\n          go test ./...\n")
check "check-workflows rejects a run on the next line" 1 "$here/check-workflows.sh" --dir "$nextline"
contains "check-workflows names the bare run step" "ci.yml:4:      - run:"
defaults=$(wf ci.yml "defaults:\n  run:\n    shell: bash\njobs:\n  t:\n    if: vars.CI_MODE != 'local' || github.event.pull_request.head.repo.fork\n    defaults:\n      run:\n        working-directory: web\n    steps:\n      - run: make ci-go\n")
check "check-workflows passes a defaults run block" 0 "$here/check-workflows.sh" --dir "$defaults"
old_node=$(wf ci.yml "jobs:\n  t:\n    if: vars.CI_MODE != 'local' || github.event.pull_request.head.repo.fork\n    steps:\n      - uses: actions/setup-node@v4\n        with:\n          node-version: 14\n      - run: make ci\n")
check "check-workflows rejects another Node major" 1 "$here/check-workflows.sh" --dir "$old_node"
contains "check-workflows names both versions" "node 14"
unguarded=$(wf ci.yml "jobs:\n  t:\n    steps:\n      - run: make ci-go\n  u:\n    if: vars.CI_MODE != 'local' || github.event.pull_request.head.repo.fork\n    steps:\n      - run: make ci-web\n")
check "check-workflows wants the local-mode guard" 1 "$here/check-workflows.sh" --dir "$unguarded"
contains "check-workflows names the unguarded job" "ci.yml:2: t"
lacks "check-workflows passes the guarded job" ": u"
noforks=$(wf ci.yml "jobs:\n  t:\n    if: vars.CI_MODE != 'local'\n    steps:\n      - run: make ci-go\n")
check "check-workflows wants forks to run on GitHub" 1 "$here/check-workflows.sh" --dir "$noforks"
more=$(wf ci.yml "on:\n  push:\njobs:\n  t:\n    if: (vars.CI_MODE != 'local' || github.event.pull_request.head.repo.fork) \&\& github.event_name == 'push'\n    steps:\n      - run: make ci-zap\n")
check "check-workflows passes a guard with more conditions" 0 "$here/check-workflows.sh" --dir "$more"
overflow=$(wf ci.yml "on:\n  pull_request:\n  workflow_dispatch:\njobs:\n  t:\n    if: vars.CI_MODE != 'local' || github.event.pull_request.head.repo.fork || github.event_name == 'workflow_dispatch'\n    steps:\n      - run: make ci-go\n")
check "check-workflows passes devci's overflow clause" 0 "$here/check-workflows.sh" --dir "$overflow"
setup=$(wf ci.yml "jobs:\n  lint:\n    steps:\n      - uses: actions/checkout@v4\n")
check "check-workflows leaves jobs that run no make ci alone" 0 "$here/check-workflows.sh" --dir "$setup"
exempt=$(wf publish.yml "# local-ci: github-only. npm trusted publishing needs GitHub's OIDC token.\njobs:\n  p:\n    steps:\n      - run: npm publish\n")
check "check-workflows skips a github-only workflow" 0 "$here/check-workflows.sh" --dir "$exempt"

# bootstrap: a repo's scripts/local-ci. LOCAL_CI_HOME points it at this checkout, so nothing
# is downloaded.
boot=$(repo 'ci:\n\t@echo ran-ci\n')
mkdir -p "$boot/scripts" && cp "$here/bootstrap" "$boot/scripts/local-ci"
check "bootstrap runs a local-ci command" 0 bash -c "cd $boot && LOCAL_CI_HOME=$(dirname "$here") scripts/local-ci check-workflows --dir $good"
check "bootstrap runs serve" 2 bash -c "cd $boot && LOCAL_CI_HOME=$(dirname "$here") scripts/local-ci serve"
contains "bootstrap reached serve.sh" "install|status|stop"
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

# parity.sh: an allow-file entry whose command has a backslash (#61).
bs=$(mktemp -d)
git -C "$bs" init -q -b main; git -C "$bs" config user.email t@example.com; git -C "$bs" config user.name t
mkdir -p "$bs/.github/workflows" "$bs/local-ci"
cat >"$bs/.github/workflows/ci.yml" <<'EOF'
jobs:
  t:
    steps:
      - run: sed -n 's/^v\([0-9]*\)$/\1/p' VERSION
EOF
git -C "$bs" add -A; git -C "$bs" commit -qm base
bsbase=$(git -C "$bs" rev-parse HEAD)
cat >"$bs/local-ci/parity.txt" <<'EOF'
sed -n 's/^v\([0-9]*\)$/\1/p' VERSION -> the version check moved to the release workflow
EOF
check "parity matches an allow entry with a backslash" 0 bash -c "cd $bs && $here/parity.sh $bsbase"
contains "parity lists the backslash command" "listed sed -n 's/^v\([0-9]*\)\$/\1/p' VERSION -> the version check moved"

# local-ci.sh carries a `local-ci-summary:` line from make's output.
sum=$(repo 'ci:\n\t@echo local-ci-summary: 3 Go tests\n')
check "local-ci reports the summary" 0 bash -c "cd $sum && $here/local-ci.sh --no-status"
contains "local-ci shows the summary" "passed in"
contains "local-ci includes the count" "s: 3 Go tests"
check "bootstrap runs parity" 0 bash -c "cd $par && LOCAL_CI_HOME=$(dirname "$here") $here/bootstrap parity $base"

# pre-push: a branch with no `make ci` predates the move to local-ci (#30).
check "pre-push stops a branch with no make ci" 1 push "$none" local refs/heads/main
contains "pre-push says to merge the default branch" "Merge the default branch"

# install-hook.sh
ih=$(repo 'ci:\n\t@true\n')
git -C "$ih" config core.hooksPath scripts/hooks
check "install-hook writes the shim" 0 bash -c "cd $ih && $here/install-hook.sh"
check "install-hook unsets core.hooksPath" 1 git -C "$ih" config --get core.hooksPath
check "install-hook's shim is executable" 0 test -x "$ih/.git/hooks/pre-push"
before=$(cat "$ih/.git/hooks/pre-push")
check "install-hook runs again" 0 bash -c "cd $ih && $here/install-hook.sh"
check "install-hook's second run changes nothing" 0 test "$before" = "$(cat "$ih/.git/hooks/pre-push")"
printf '#!/bin/sh\necho mine\n' >"$ih/.git/hooks/pre-push"
check "install-hook keeps a hook it didn't write" 2 bash -c "cd $ih && $here/install-hook.sh"
contains "install-hook names --force" "--force"
check "install-hook --force replaces it" 0 bash -c "cd $ih && $here/install-hook.sh --force"
git -C "$ih" config core.hooksPath .husky
check "install-hook refuses another core.hooksPath" 2 bash -c "cd $ih && $here/install-hook.sh"
contains "install-hook names the hooks path" ".husky"

# The shim, through real pushes to a bare origin. main's first commit is from before the move:
# no make ci, and an old scripts/hooks/pre-push that lets everything through. Its second commit
# moves onto local-ci, with scripts/local-ci pointed at this checkout by LOCAL_CI_HOME.
origin=$(mktemp -d); git -C "$origin" init -q --bare -b main
seed=$(mktemp -d); git -C "$seed" init -q -b main
git -C "$seed" config user.email t@example.com; git -C "$seed" config user.name t
mkdir -p "$seed/scripts/hooks"
printf '#!/bin/sh\necho old-hook\n' >"$seed/scripts/hooks/pre-push"; chmod +x "$seed/scripts/hooks/pre-push"
printf '%b' 'build:\n\t@true\n' >"$seed/Makefile"
git -C "$seed" add -A; git -C "$seed" commit -qm before
printf '%b' 'ci:\n\t@echo ran-ci\n' >"$seed/Makefile"
cp "$here/bootstrap" "$seed/scripts/local-ci"
git -C "$seed" add -A; git -C "$seed" commit -qm migrate
git -C "$seed" push -q "$origin" main
clone=$(mktemp -d); git clone -q "$origin" "$clone"
git -C "$clone" config user.email t@example.com; git -C "$clone" config user.name t
git -C "$clone" config core.hooksPath scripts/hooks
gpush() { # gpush <branch>: commit on <branch> and push it, in local mode
  (cd "$clone" && export LOCAL_CI_HOME; LOCAL_CI_HOME=$(dirname "$here") && git checkout -q "$1" &&
    git commit -q --allow-empty -m "on $1" && CI_MODE=local LOCAL_CI_NO_STATUS=1 git push -q origin "$1")
}
git -C "$clone" branch -q old main~1
git -C "$clone" branch -q new main
check "an old branch's own hook lets the push through" 0 gpush old
contains "the old branch ran its own hook" "old-hook"
check "install-hook installs in the clone" 0 bash -c "cd $clone && $here/install-hook.sh"
check "the shim stops a push from an old branch" 1 gpush old
contains "the shim says to merge the default branch" "Merge the default branch"
lacks "the old branch's own hook didn't run" "old-hook"
check "the shim runs make ci on a new branch" 0 gpush new
contains "the shim ran the new branch's make ci" "ran-ci"
printf '\317\372\355\376bin' >"$clone/stray"
check "the pre-commit shim stops an executable" 1 bash -c "cd $clone && git add stray && LOCAL_CI_HOME=$(dirname "$here") git commit -qm stray"
contains "the pre-commit shim names it" "stray (executable)"
check "the pre-commit shim warns when it can't run" 0 bash -c "cd $clone && LOCAL_CI_HOME=/nonexistent git commit -qm stray"
contains "the pre-commit shim says it didn't check" "wasn't checked for binaries"
git -C "$clone" reset -q --hard HEAD~1
git -C "$clone" remote set-head origin -d
check "the shim needs origin/HEAD" 1 gpush new
contains "the shim says how to set origin/HEAD" "git remote set-head origin -a"
git -C "$clone" remote set-head origin main

# The shim's dagbump dev guard. A fake dagbump logs its arguments and GIT_DIR, and fails while
# $fakebin/fail exists. dev mode is on while the clone's git folder has dagbump-dev.json.
fakebin=$(mktemp -d)
# shellcheck disable=SC2016 # the $ expressions belong to the fake script
printf '#!/bin/sh\necho "dagbump $* GIT_DIR=$GIT_DIR" >>%s/log\n[ -f %s/fail ] && { echo "dev check failed" >&2; exit 1; }\nexit 0\n' "$fakebin" "$fakebin" >"$fakebin/dagbump"
chmod +x "$fakebin/dagbump"
dpush() { PATH="$fakebin:$PATH" gpush new; }
check "the guard runs nothing outside dev mode" 0 dpush
check "the guard didn't call dagbump" 1 test -f "$fakebin/log"
touch "$clone/.git/dagbump-dev.json" "$fakebin/fail"
check "the guard stops a push when dev check fails" 1 dpush
contains "the guard shows dev check's message" "dev check failed"
check "the guard ran dev check without GIT_DIR" 0 grep -qx "dagbump dev check GIT_DIR=" "$fakebin/log"
rm "$fakebin/fail"
check "the guard lets the push through when dev check passes" 0 dpush
contains "the guard went on to make ci" "ran-ci"
nopath() { local PATH; PATH="$(dirname "$(command -v git)"):/usr/bin:/bin"; gpush new; }
check "the guard needs dagbump on PATH in dev mode" 1 nopath
contains "the guard says dagbump isn't on PATH" "dagbump isn't on PATH"
rm "$clone/.git/dagbump-dev.json"

# unchecked.sh, against a fake gh. CI_MODE turned local at 01:25. PR 382 merged after that with
# only skipped check runs, as notation's did. 300 merged before it, and 400 has ci/local. 383's
# head has nothing, but its merge commit has ci/local.
fake=$(mktemp -d)
cat >"$fake/prs.json" <<'JSON'
[
  {"number":401,"headRefOid":"1111111aaaa","title":"open, untested","mergedAt":null,"statusCheckRollup":[]},
  {"number":400,"headRefOid":"2222222bbbb","title":"open, tested","mergedAt":null,"statusCheckRollup":[{"context":"ci/local","state":"SUCCESS"}]},
  {"number":382,"headRefOid":"ab86f039ec9d","title":"merged untested","mergedAt":"2026-11-30T05:40:00Z","mergeCommit":{"oid":"82edda0aaaa"},"statusCheckRollup":[{"name":"test","conclusion":"SKIPPED"},{"name":"build","conclusion":"SKIPPED"}]},
  {"number":383,"headRefOid":"4444444dddd","title":"merge commit tested","mergedAt":"2026-11-30T06:00:00Z","mergeCommit":{"oid":"5555555eeee"},"statusCheckRollup":[]},
  {"number":300,"headRefOid":"3333333cccc","title":"merged before local mode","mergedAt":"2026-11-29T10:00:00Z","statusCheckRollup":[]}
]
JSON
cat >"$fake/gh" <<'SH'
#!/usr/bin/env bash
# A stand-in for gh. FAKE_MODE is the repo's CI_MODE, unset for none. -q filters go to jq.
# FAKE_AUTO, FAKE_BUDGET and FAKE_MODE_UPDATED fill the other variables. FAKE_LINUX and
# FAKE_MACOS are this month's minutes in the private repo fake. The public repo agni always has
# 13300 more, which don't count. FAKE_BILLING=404 refuses the billing call.
# FAKE_ANNOTATION=1 puts the spending-limit annotation on the latest run. FAKE_STICKY=1 gives PR
# 401 a local-ci comment already, and FAKE_NO_PR=1 hides every PR. FAKE_LOG records calls, and
# $FAKE_LOG.body the body of each comment.
q=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
  [ "${args[i]}" = -q ] && q=${args[i + 1]}
  case "${args[i]}" in body=@*) [ -z "${FAKE_LOG:-}" ] || cat "${args[i]#body=@}" >>"$FAKE_LOG.body" ;; esac
done
[ -z "${FAKE_LOG:-}" ] || echo "$*" >>"$FAKE_LOG"
if [ -n "${FAKE_NO_PR:-}" ] && [ "$1 $2" = "pr list" ]; then echo '[]' | jq -r "$q"; exit 0; fi
case "$*" in
  "api --paginate repos/"*"/issues/401/comments"*)
    if [ -n "${FAKE_STICKY:-}" ]; then echo '[{"id":5,"body":"looks good"},{"id":77,"body":"<!-- local-ci report -->\nold"}]'
    else echo '[{"id":5,"body":"looks good"}]'; fi | jq -r "$q" ;;
  "api repos/"*"/actions/variables?per_page=100"*)
    {
      [ -z "${FAKE_MODE:-}" ] || echo "{\"name\":\"CI_MODE\",\"value\":\"$FAKE_MODE\",\"updated_at\":\"${FAKE_MODE_UPDATED:-$(date -u +%Y-%m-01T00:00:00Z)}\"}"
      [ -z "${FAKE_AUTO:-}" ] || echo '{"name":"CI_AUTO","value":"1","updated_at":"2026-11-01T00:00:00Z"}'
      [ -z "${FAKE_BUDGET:-}" ] || echo "{\"name\":\"CI_MINUTES_BUDGET\",\"value\":\"$FAKE_BUDGET\",\"updated_at\":\"2026-11-01T00:00:00Z\"}"
    } | jq -s '{variables: .}' | jq -r "$q" ;;
  "api "*"/settings/billing/usage"*)
    [ "${FAKE_BILLING:-}" != 404 ] || { echo '{"message":"Not Found","status":"404"}'; exit 1; }
    echo "{\"usageItems\":[{\"product\":\"Actions\",\"sku\":\"Actions Linux\",\"unitType\":\"Minutes\",\"quantity\":${FAKE_LINUX:-0},\"repositoryName\":\"fake\"},
      {\"product\":\"actions\",\"sku\":\"Actions Linux\",\"unitType\":\"Minutes\",\"quantity\":13300,\"repositoryName\":\"agni\"},
      {\"product\":\"actions\",\"sku\":\"actions_macos\",\"unitType\":\"minutes\",\"quantity\":${FAKE_MACOS:-0},\"repositoryName\":\"fake\"},
      {\"product\":\"Packages\",\"sku\":\"Packages storage\",\"unitType\":\"GigabyteHours\",\"quantity\":9999}]}" ;;
  "api users/"*) echo "{\"type\":\"${FAKE_OWNER_TYPE:-User}\"}" | jq -r "$q" ;;
  "api repos/"*"/actions/runs?per_page=1"*) echo '{"workflow_runs":[{"id":7}]}' | jq -r "$q" ;;
  "api repos/"*"/actions/runs/7/jobs"*) echo '{"jobs":[{"check_run_url":"https://api.github.com/repos/panyam/fake/check-runs/9"}]}' | jq -r "$q" ;;
  "api repos/"*"/check-runs/9/annotations"*)
    if [ -n "${FAKE_ANNOTATION:-}" ]; then
      echo '[{"message":"The job was not started because recent account payments have failed or your spending limit needs to be increased."}]' | jq -r "$q"
    else echo '[]'; fi ;;
  "api repos/"*"/actions/variables/CI_MODE"*)
    [ -n "${FAKE_MODE:-}" ] || { echo '{"message":"Not Found","status":"404"}'; exit 1; }
    echo "{\"value\":\"$FAKE_MODE\",\"updated_at\":\"2026-11-30T01:25:24Z\"}" | jq -r "$q" ;;
  "pr create"*) echo https://github.com/panyam/fake/pull/402 ;;
  "pr list"*) f=.
    case "$*" in *"--state open"*) f='map(select(.mergedAt == null))' ;; *"--state merged"*) f='map(select(.mergedAt != null))' ;; esac
    jq "$f" "$(dirname "$0")/prs.json" | jq -r "$q" ;;
  "api repos/"*"/commits/5555555eeee/status"*) echo '{"statuses":[{"context":"ci/local","state":"success"}]}' | jq -r "$q" ;;
  "api repos/"*"/commits/"*"/status"*) echo '{"statuses":[]}' | jq -r "$q" ;;
  "repo view"*) echo panyam/fake ;;
  "repo list"*) printf '%s\n' fake dotfiles ;;
  *) exit 0 ;;
esac
SH
chmod +x "$fake/gh"
withgh() { PATH="$fake:$PATH" "$@"; }
check "unchecked lists open PRs with no ci/local" 1 withgh env FAKE_MODE=local "$here/unchecked.sh" panyam/fake
contains "unchecked lists the untested PR" "#401 1111111 open, untested"
lacks "unchecked leaves out a PR with ci/local" "#400"
lacks "unchecked lists only open PRs by default" "#382"
check "unchecked --state merged lists merged PRs" 1 withgh env FAKE_MODE=local "$here/unchecked.sh" --state merged panyam/fake
contains "unchecked lists notation#382's shape" "#382 ab86f03 merged untested"
lacks "unchecked leaves out PRs merged before local mode" "#300"
lacks "unchecked leaves out a PR whose merge commit has ci/local" "#383"
check "unchecked passes in github mode" 0 withgh "$here/unchecked.sh" panyam/fake
contains "unchecked names the mode" "CI_MODE is github"
check "unchecked refuses an unknown state" 2 withgh "$here/unchecked.sh" --state closed panyam/fake
check "ci-mode prints github when the variable is missing" 0 withgh "$here/ci-mode.sh" panyam/fake
contains "ci-mode prints only the mode" "panyam/fake: github"
lacks "ci-mode hides gh's 404 body" "Not Found"

check "ci-mode prints auto with the mode it chose" 0 withgh env FAKE_AUTO=1 FAKE_MODE=local "$here/ci-mode.sh" panyam/fake
contains "ci-mode prints auto (local)" "panyam/fake: auto (local)"
check "ci-mode prints auto (github)" 0 withgh env FAKE_AUTO=1 "$here/ci-mode.sh" panyam/fake
contains "ci-mode prints auto (github) with no CI_MODE" "panyam/fake: auto (github)"

# pre-push in an auto repo (#34). CI_MODE isn't in the environment, so the hook asks the fake gh.
# fresh clears minutes.sh's cache and the call log.
auto=$(repo 'ci:\n\t@echo ran-ci\nprepush:\n\t@echo ran-prepush\n')
git -C "$auto" remote add origin git@github.com:panyam/fake.git
calls=$fake/calls
fresh() { rm -f "$XDG_CACHE_HOME"/local-ci/minutes-* "$XDG_CACHE_HOME"/local-ci/owner-type-*; : >"$calls"; : >"$calls.body"; }
apush() { # apush [VAR=value...]: pushes $auto's HEAD with those fake gh settings
  (cd "$auto" && echo "refs/heads/main $(git rev-parse HEAD) refs/heads/main $zero" |
    env -u CI_MODE PATH="$fake:$PATH" FAKE_LOG="$calls" LOCAL_CI_NO_STATUS=1 "$@" "$here/pre-push" origin url)
}
called() { # called <name> <text>: the fake gh saw a call containing <text>
  if grep -qF -- "$2" "$calls"; then echo "ok   $1"; else echo "FAIL $1: no gh call has '$2'"; sed 's/^/     /' "$calls"; fails=$((fails + 1)); fi
}
not_called() {
  if ! grep -qF -- "$2" "$calls"; then echo "ok   $1"; else echo "FAIL $1: a gh call has '$2'"; sed 's/^/     /' "$calls"; fails=$((fails + 1)); fi
}
fresh; check "auto goes local at 90% of the budget" 0 apush FAKE_AUTO=1 FAKE_LINUX=1800
called "auto sets CI_MODE=local" "variable set CI_MODE --body local -R panyam/fake"
contains "auto runs make ci once local" "ran-ci"
contains "auto says it moved" "auto mode moved panyam/fake from github to local"
fresh; check "auto goes back under the budget" 0 apush FAKE_AUTO=1 FAKE_MODE=local FAKE_LINUX=1200
called "auto deletes CI_MODE" "variable delete CI_MODE -R panyam/fake"
contains "auto runs make prepush once github" "ran-prepush"
lacks "auto doesn't run make ci in github mode" "ran-ci"
fresh; check "auto stays github under the budget" 0 apush FAKE_AUTO=1 FAKE_LINUX=1799
not_called "auto leaves CI_MODE alone" "variable "
fresh; check "public repos' minutes don't count" 0 withgh env FAKE_LINUX=100 "$here/minutes.sh" panyam/fake
contains "only the private repo's minutes count" "used 100 of 2000"
fresh; check "auto counts macOS minutes 10x" 0 apush FAKE_AUTO=1 FAKE_MACOS=180
called "auto went local on 180 macOS minutes" "variable set CI_MODE --body local"
fresh; check "auto reads CI_MINUTES_BUDGET" 0 apush FAKE_AUTO=1 FAKE_BUDGET=3000 FAKE_LINUX=2600
not_called "auto stays github under 90% of 3000" "variable "
fresh; check "auto asks an org's billing" 0 apush FAKE_AUTO=1 FAKE_OWNER_TYPE=Organization
called "auto calls the organizations endpoint" "api organizations/panyam/settings/billing/usage"
fresh; check "a repo without CI_AUTO doesn't check minutes" 0 apush FAKE_LINUX=5000
not_called "no billing call without CI_AUTO" "billing"
fresh; check "CI_MODE from the environment skips auto" 0 apush FAKE_AUTO=1 FAKE_LINUX=5000 CI_MODE=github
not_called "no gh calls with CI_MODE set" "api"
fresh; apush FAKE_AUTO=1 FAKE_LINUX=100 >/dev/null 2>&1
check "a second push inside 5 minutes uses the cache" 0 apush FAKE_AUTO=1 FAKE_LINUX=100
check "the burst made one billing call" 0 test "$(grep -c billing "$calls")" = 1

# Billing refused: a hint once, then the weaker signals.
fresh; check "a 404 from billing falls back to the annotation" 0 apush FAKE_AUTO=1 FAKE_BILLING=404 FAKE_ANNOTATION=1
called "the fallback read the run's annotations" "check-runs/9/annotations"
called "the annotation moved it local" "variable set CI_MODE --body local"
contains "the 404 prints the scope hint" "gh auth refresh -h github.com -s user"
contains "the fallback ran make ci" "ran-ci"
fresh; check "the hint prints once" 0 apush FAKE_AUTO=1 FAKE_BILLING=404
lacks "no hint on the second 404" "gh auth refresh"
not_called "no annotation means github" "variable "
fresh; check "a 404 keeps local within the month" 0 apush FAKE_AUTO=1 FAKE_BILLING=404 FAKE_MODE=local
not_called "local set this month stays" "variable "
contains "local this month runs make ci" "ran-ci"
fresh; check "a 404 goes back to github in a new month" 0 apush FAKE_AUTO=1 FAKE_BILLING=404 FAKE_MODE=local FAKE_MODE_UPDATED=2026-01-15T00:00:00Z
called "a new month deletes CI_MODE" "variable delete CI_MODE -R panyam/fake"
fresh; check "minutes prints its reasoning" 0 withgh env FAKE_LINUX=1900 "$here/minutes.sh" panyam/fake
contains "minutes prints the answer" "local"
contains "minutes says how many minutes" "used 1900 of 2000"

# local-ci.sh publishes a report to origin's ci-reports branch and links the status to it (#33).
rorigin=$(mktemp -d); git -C "$rorigin" init -q --bare -b main
rp=$(repo 'ci:\n\t@echo "ci: go start"\n\t@echo "ci: go pass, 12s"\n\t@echo "ci: web start"\n\t@echo "ci: web pass, 30s (221 browser checks)"\n\t@echo local-ci-summary: 3 Go tests\n')
git -C "$rp" remote add origin "$rorigin"
rsha=$(git -C "$rp" rev-parse HEAD)
fresh; check "local-ci publishes a report" 0 bash -c "cd $rp && PATH=$fake:\$PATH FAKE_LOG=$calls $here/local-ci.sh"
contains "local-ci prints the report's link" "blob/ci-reports/$rsha.md"
called "the status links the report" "target_url=https://github.com/"
check "the report is on ci-reports" 0 git -C "$rorigin" show "ci-reports:$rsha.md"
contains "the report has the step table" "| go | pass | 12s |"
contains "the report keeps a step's details" "| web | pass | 30s (221 browser checks) |"
contains "the report has the summary" "3 Go tests"
lacks "a start line makes no row" "| start |"
check "one row per step" 0 test "$(git -C "$rorigin" show "ci-reports:$rsha.md" | grep -c '^| go |')" = 1
lacks "a passing report has no log tail" "Last 50 lines"
called "the report goes into a new PR comment" "issues/401/comments -F body=@"
check "the comment starts with the marker" 0 grep -qF "<!-- local-ci report -->" "$calls.body"
check "the comment has the step table" 0 grep -qF "| go | pass | 12s |" "$calls.body"
check "the comment has no start row" 1 grep -qF "| start |" "$calls.body"
check "the comment links the report" 0 grep -qF "blob/ci-reports/$rsha.md" "$calls.body"
check "the checkout stays on its branch" 0 test "$(git -C "$rp" symbolic-ref --short HEAD)" = main
printf '%b' 'ci:\n\t@echo "ci: go FAIL, 4s"\n\t@echo secret-free-tail; exit 3\n' >"$rp/Makefile"
git -C "$rp" commit -qam broken
rsha2=$(git -C "$rp" rev-parse HEAD)
fresh; check "local-ci reports a failure on a pushed commit" 1 bash -c "cd $rp && PATH=$fake:\$PATH FAKE_LOG=$calls FAKE_STICKY=1 $here/local-ci.sh"
called "a later run edits the PR's comment" "-X PATCH repos/"
called "it edits the comment with the marker" "issues/comments/77 -F body=@"
not_called "it doesn't add a second comment" "issues/401/comments -F body=@"
check "the failure report is on ci-reports" 0 git -C "$rorigin" show "ci-reports:$rsha2.md"
contains "the failure report has the log tail" "secret-free-tail"
contains "the failure report marks the step" "| go | FAIL | 4s |"
check "the index lists both runs" 0 git -C "$rorigin" show ci-reports:README.md
contains "the index lists the pass" "($rsha.md) | passed"
contains "the index lists the failure" "($rsha2.md) | failed"
check "ci-reports is one commit" 0 test "$(git -C "$rorigin" rev-list --count ci-reports)" = 1
git -C "$rp" commit -q --allow-empty -m again
check "local-ci keeps the newest reports" 1 bash -c "cd $rp && PATH=$fake:\$PATH LOCAL_CI_REPORTS_KEEP=2 $here/local-ci.sh"
check "the oldest report dropped off" 128 git -C "$rorigin" cat-file -e "ci-reports:$rsha.md"
check "the newer one stays" 0 git -C "$rorigin" cat-file -e "ci-reports:$rsha2.md"
git -C "$rp" commit -q --allow-empty -m quiet
check "LOCAL_CI_NO_REPORT skips the report" 1 bash -c "cd $rp && PATH=$fake:\$PATH LOCAL_CI_NO_REPORT=1 $here/local-ci.sh"
check "no report for that commit" 128 git -C "$rorigin" cat-file -e "ci-reports:$(git -C "$rp" rev-parse HEAD).md"
fresh; check "a branch with no PR" 1 bash -c "cd $rp && PATH=$fake:\$PATH FAKE_LOG=$calls FAKE_NO_PR=1 $here/local-ci.sh"
not_called "gets no comment" "comments"
fresh; check "LOCAL_CI_NO_COMMENT skips the comment" 1 bash -c "cd $rp && PATH=$fake:\$PATH FAKE_LOG=$calls LOCAL_CI_NO_COMMENT=1 $here/local-ci.sh"
not_called "no comment call" "comments"
called "but still links the report" "target_url="

# A detached checkout, as in local-ci serve's worktrees, has no branch unless --branch names it.
git -C "$rp" commit -q --allow-empty -m detached
git -C "$rp" checkout -q --detach
fresh; check "a detached run" 1 bash -c "cd $rp && PATH=$fake:\$PATH FAKE_LOG=$calls $here/local-ci.sh"
not_called "gets no comment without --branch" "comments"
git -C "$rp" commit -q --allow-empty -m detached-named
fresh; check "a detached run with --branch" 1 bash -c "cd $rp && PATH=$fake:\$PATH FAKE_LOG=$calls $here/local-ci.sh --branch feature"
called "--branch finds the PR" "--head feature"
called "--branch gets the comment" "issues/401/comments -F body=@"
check "the index names the branch" 0 git -C "$rorigin" show ci-reports:README.md
contains "the index row has --branch" "| \`feature\` |"
git -C "$rp" checkout -q main

# pr.sh against the fake gh: a branch with no PR gets one, one with a PR keeps it, auto-merge
# only comes with --auto, and the default branch is refused.
prclone=$(mktemp -d); git clone -q "$origin" "$prclone"
git -C "$prclone" config user.email t@example.com; git -C "$prclone" config user.name t
git -C "$prclone" remote set-head origin main
git -C "$prclone" checkout -q -b feature && git -C "$prclone" commit -q --allow-empty -m feature
fresh; check "pr opens a PR" 0 bash -c "cd $prclone && PATH=$fake:\$PATH FAKE_LOG=$calls FAKE_NO_PR=1 $here/pr.sh --title t"
called "pr creates the PR into main" "pr create --base main --head feature --fill --title t"
not_called "pr leaves auto-merge off by default" "pr merge"
fresh; check "pr --auto turns on auto-merge" 0 bash -c "cd $prclone && PATH=$fake:\$PATH FAKE_LOG=$calls FAKE_NO_PR=1 $here/pr.sh --auto --title t"
called "pr --auto passes the rest to gh pr create" "pr create --base main --head feature --fill --title t"
called "pr turns on auto-merge for the new PR" "pr merge 402 --auto --merge"
check "the branch reached origin" 0 git -C "$origin" rev-parse -q --verify refs/heads/feature
fresh; check "pr reuses an open PR" 0 bash -c "cd $prclone && PATH=$fake:\$PATH FAKE_LOG=$calls $here/pr.sh"
not_called "no second PR" "pr create"
not_called "no auto-merge on the open PR" "pr merge"
fresh; check "pr --no-auto still works" 0 bash -c "cd $prclone && PATH=$fake:\$PATH FAKE_LOG=$calls $here/pr.sh --no-auto"
not_called "no auto-merge" "pr merge"
git -C "$prclone" checkout -q main
check "pr refuses the default branch" 2 bash -c "cd $prclone && PATH=$fake:\$PATH $here/pr.sh"
contains "pr says why" "is the default branch"

# local-ci.sh prints the unchecked list after a pass on the default branch, and nowhere else.
check "local-ci on the default branch runs unchecked" 0 bash -c "cd $clone && git checkout -q main && PATH=$fake:\$PATH FAKE_MODE=local $here/local-ci.sh"
contains "local-ci lists the untested PR" "#401"
check "local-ci on another branch skips unchecked" 0 bash -c "cd $clone && git checkout -q new && PATH=$fake:\$PATH FAKE_MODE=local $here/local-ci.sh"
lacks "local-ci on another branch lists nothing" "#401"

# check-binaries.sh
cb=$(repo 'ci:\n\t@true\n')
macho() { printf '\317\372\355\376\014\000\000\001rest-of-binary' >"$1"; }
macho "$cb/tool"
git -C "$cb" add tool
check "check-binaries --staged stops an executable" 1 bash -c "cd $cb && $here/check-binaries.sh --staged"
contains "check-binaries names the file" "tool (executable)"
git -C "$cb" rm -q --cached tool; rm "$cb/tool"
(cd "$cb" && mkdir d && echo hi >d/a && tar cf t.tar d && gzip -k t.tar && git add t.tar t.tar.gz)
check "check-binaries --staged stops archives" 1 bash -c "cd $cb && $here/check-binaries.sh --staged"
contains "check-binaries catches tar" "t.tar (archive)"
contains "check-binaries catches gzip" "t.tar.gz (archive)"
git -C "$cb" rm -q --cached t.tar t.tar.gz
head -c 2000000 /dev/zero >"$cb/big.png"; head -c 500000 /dev/zero >"$cb/small.png"
awk 'BEGIN{for(i=0;i<40000;i++) print "a line of text that repeats"}' >"$cb/big.txt"
git -C "$cb" add big.png small.png big.txt
check "check-binaries --staged stops a binary over 1 MB" 1 bash -c "cd $cb && $here/check-binaries.sh --staged"
contains "check-binaries names the big binary" "big.png (binary"
lacks "check-binaries passes a small binary" "small.png"
lacks "check-binaries passes a big text file" "big.txt"
# Latin-1 bytes aren't valid UTF-8. The NUL count must not depend on the locale.
awk 'BEGIN{for(i=0;i<60000;i++) printf "caf\351 au lait, encore\n"}' >"$cb/latin1.txt"
git -C "$cb" add latin1.txt
check "check-binaries --staged passes a big Latin-1 text file" 1 bash -c "cd $cb && LC_ALL=en_US.UTF-8 $here/check-binaries.sh --staged"
lacks "check-binaries didn't flag the Latin-1 file" "latin1.txt"
lacks "check-binaries had no tr error" "Illegal byte sequence"
echo 'big.png allow-binary' >"$cb/.gitattributes"; git -C "$cb" add .gitattributes
check "check-binaries honours allow-binary" 0 bash -c "cd $cb && $here/check-binaries.sh --staged"
git -C "$cb" commit -qm assets
check "check-binaries passes the tree" 0 bash -c "cd $cb && $here/check-binaries.sh"
macho "$cb/tool"; git -C "$cb" add tool; git -C "$cb" commit -qm tool --no-verify
check "check-binaries stops a tracked executable in the tree" 1 bash -c "cd $cb && $here/check-binaries.sh"
git -C "$cb" rm -q tool
check "check-binaries --staged lets a binary be deleted" 0 bash -c "cd $cb && $here/check-binaries.sh --staged"
git -C "$cb" commit -qm untool
# --push looks at every commit no remote has, so a binary added and then deleted still counts.
cbr=$(mktemp -d); git init -q --bare "$cbr"
git -C "$cb" remote add origin "$cbr"; git -C "$cb" push -q origin main 2>/dev/null
pushline() { echo "refs/heads/main $(git -C "$cb" rev-parse HEAD) refs/heads/main $zero"; }
check "check-binaries --push passes what the remote has" 0 bash -c "cd $cb && echo '$(pushline)' | $here/check-binaries.sh --push"
macho "$cb/tool2"; git -C "$cb" add tool2; git -C "$cb" commit -qm tool2 --no-verify
git -C "$cb" rm -q tool2; git -C "$cb" commit -qm untool2
check "check-binaries --push finds a binary deleted before the push" 1 bash -c "cd $cb && echo '$(pushline)' | $here/check-binaries.sh --push"
contains "check-binaries --push names it" "tool2 (executable)"
check "check-binaries --push with no input passes" 0 bash -c "cd $cb && $here/check-binaries.sh --push </dev/null"
check "pre-push runs check-binaries" 1 bash -c "cd $cb && echo '$(pushline)' | CI_MODE=github $here/pre-push origin url"
contains "pre-push says why" "build artifacts would enter the repo"
check "install-hook writes the pre-commit shim" 0 bash -c "cd $cb && $here/install-hook.sh"
check "the pre-commit shim is executable" 0 test -x "$cb/.git/hooks/pre-commit"
printf '#!/bin/sh\necho mine\n' >"$cb/.git/hooks/pre-commit"
check "install-hook keeps a pre-commit hook it didn't write" 0 bash -c "cd $cb && $here/install-hook.sh"
contains "install-hook says the pre-commit hook was left" "doesn't check for binaries"
check "install-hook left it as it was" 0 grep -q mine "$cb/.git/hooks/pre-commit"

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
