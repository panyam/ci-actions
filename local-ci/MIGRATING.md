# Moving a repo onto local-ci

When a repo is on local-ci, its GitHub workflows and a run on your machine execute the same make
targets, and a check fails if they ever differ. When GitHub can't run jobs, for example when a
private repo's Actions minutes run out, one command moves CI onto your machine. Each push then
runs it, and the commit gets a `ci/local` status. panyam/notation#379 was the first repo moved,
and its `scripts/ci.sh` is a worked example.

Do the steps in order, and check each one before going on.

## 1. Sort the workflows

List `.github/workflows/`. Each workflow either tests the code or does something only GitHub can.

- **Tests the code** (build, vet, lint, unit and integration tests, exercises). It moves to make
  targets in step 2.
- **GitHub-only**: publishing with OIDC (npm trusted publishing, PyPI), Pages deploys, scorecard,
  vulncheck that files issues, release workflows. Leave its steps alone, and make its first line a
  comment saying why:

  ```yaml
  # local-ci: github-only. npm trusted publishing needs GitHub's OIDC token.
  ```

Check: every workflow is in one of the two groups. Ask the owner about any you can't place.

## 2. Move every command into make targets

For each step that runs a command in a code-testing workflow, put the command in a script the
Makefile calls. Group them the way the jobs are grouped, one target per job, named `ci-<group>`
(`ci-go`, `ci-ui`). Then `make ci` runs every group.

```make
ci:
	./scripts/ci.sh all
ci-go:
	./scripts/ci.sh go
```

- A command that needs a service (a database emulator, a server) starts its own, on a free port,
  so a run sits beside another session's. notation's `ci.sh` starts its Datastore emulator with
  `docker run` and passes the port down.
- `make ci` has to leave tracked files as it found them. Restore generated files it rewrites.
- A command the workflow runs to set up the checkout, like cloning a sibling repo, belongs in the
  repo's `make deps`, and `ci-<group>` calls it. That's where notation's two runs had drifted.

- Have each step print `ci: <step> start` before it runs and `ci: <step> pass|FAIL, <details>`
  when it ends, with its output in `<step>.log` (#58). The report and the PR comment build their
  step table from the pass and FAIL lines. devci's run page also uses the start lines, to show the
  running step and follow its log. A `step()` in `ci.sh` that does both:

  ```bash
  log_dir=${LOCAL_CI_ARTIFACTS:-$(mktemp -d)}
  failed=0
  step() { # step <name> <command...>
    local name=$1; shift
    local start=$SECONDS
    echo "ci: $name start"
    if "$@" >"$log_dir/$name.log" 2>&1; then
      echo "ci: $name pass, $((SECONDS - start))s"
    else
      echo "ci: $name FAIL, $((SECONDS - start))s. Log: $log_dir/$name.log" >&2
      tail -20 "$log_dir/$name.log" | sed 's/^/  /' >&2
      failed=1
    fi
  }
  ```

- Have `make ci` print one `local-ci-summary: <text>` line at the end, such as
  `local-ci-summary: 214 Go tests, 189 exercise checks, 11 pending`. `local-ci` puts it in the
  `ci/local` status. Write the same line to `$GITHUB_STEP_SUMMARY` when it's set, so GitHub's job
  summary shows it too, and a gap between the two runs shows on the PR. Go's `go test` emits
  JSON under `GOFLAGS=-json`, so a script can count `"Action":"pass"` events with a `"Test"` field
  without repeating the package list.

Check: `make ci` passes on a clean checkout, and `git status` is clean afterwards.

## 3. Shrink the workflows to setup and one make call

Each job keeps its `uses:` setup steps (checkout, setup-go, setup-node, pnpm) and one
`run: make ci-<group>`. Every job also gets the `CI_MODE` guard, so it skips when CI runs
locally, and still runs for a PR from a fork, which the pre-push hook never sees.
`check-workflows` fails a job that runs `make ci` without both parts:

```yaml
jobs:
  test:
    if: vars.CI_MODE != 'local' || github.event.pull_request.head.repo.fork
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-go@v5
        with:
          go-version-file: go.mod
      - run: make ci-go
```

A job with more conditions keeps both parts:
`if: (vars.CI_MODE != 'local' || github.event.pull_request.head.repo.fork) && github.event_name == 'push'`.

## 4. Pin local-ci, and check the workflows from make ci

Copy [`bootstrap`](bootstrap) to `scripts/local-ci`, make it executable, and set `rev` to the
commit of the ci-actions release you're pinning. Take it from git, not by hand:

```bash
git -C ~/newstack/ci-actions rev-parse v0.1.8^{commit}
```

Then make one of the `ci-*` groups run the workflows check first:

```bash
scripts/local-ci check-workflows
```

It fails when a workflow step runs anything but `make ci` or `make ci-<group>`, or sets up
another Node or pnpm major, or Go minor, than the machine has. GitHub-only workflows are skipped.

Check: plant a stray step (`run: go test ./...`) in a workflow, and the group fails. Take it out,
and the group passes.

## 5. Check that nothing was dropped

Run the parity check against the commit before the migration started:

```bash
scripts/local-ci parity <base-ref>
```

For every `run:` command the workflows had at `<base-ref>`, it looks for the same command in the
Makefiles and `scripts/`, leaving out comments and echo lines. A command that moved under another
name, or was dropped on purpose, goes in `local-ci/parity.txt` with where it went:

```text
# old command -> where it went, or why it's gone
make testds -> scripts/ci.sh datastore-tests, on its own emulator
```

Check: it exits 0, and each `listed` line's reason is true. Paste its output in the migration PR.
It matches text, so a `found` only says the command is still written somewhere make ci reaches.
Read the `found` lines too.

## 6. Install the pre-push hook

Add a `hooks` target, and run it once per clone:

```make
hooks:
	scripts/local-ci install-hook
```

It writes a pre-push hook into the clone's `.git/hooks`, and unsets `core.hooksPath` if an older
`hooks` target set it to `scripts/hooks`. The hook reads `scripts/local-ci` from the default
branch (`origin/HEAD`), not from the branch being pushed. A branch cut before the migration has
no `make ci`, so in local mode its push fails and says to merge the default branch. Before this,
the hook lived in the tree. panyam/notation#382's branch ran its own old copy, and the PR merged
with no CI at all (#30). With `CI_MODE` at `local`, the hook runs `make ci`. Otherwise it runs
`make prepush` if the Makefile has one, for checks the repo always runs locally, and does nothing
if it doesn't.

The hook also runs `check-binaries --push` in every mode, and `install-hook` writes a pre-commit
hook that runs `check-binaries --staged`. Both stop executables, archives, and other binary files
over 1 MB. Add `scripts/local-ci check-binaries` to one of the `ci-*` groups too, so a commit made
without the hooks still fails CI. A file that belongs in the repo gets `<path> allow-binary` in
`.gitattributes`.

Check: push a branch. Nothing extra runs while `CI_MODE` is unset, apart from `make prepush`.

## 7. Try local mode, then decide which mode the repo stays in

```bash
scripts/local-ci ci-mode local      # this repo's jobs skip
git push                            # the hook runs make ci, and posts ci/local on the commit
scripts/local-ci ci-mode            # prints the mode
scripts/local-ci ci-mode github     # the jobs run on GitHub again
```

Check: after the push, the PR shows the GitHub jobs as skipped and `ci/local` as passed.

In local mode, GitHub's merge button makes a merge commit that no hook ever saw, so it has no
`ci/local` status. After a merge, update the default branch and run `scripts/local-ci local-ci`
there. It runs `make ci` on the merge commit and posts the status. Then it lists open PRs with no
`ci/local` status. `scripts/local-ci unchecked --state merged` lists merged ones.

To stop the push from waiting on `make ci`, run the daemon. It serves every repo on the machine,
so this happens once per machine, from any repo on local-ci:

```bash
scripts/local-ci serve install      # installs devci and starts it at login (macOS)
git push                            # returns at once; the push prints the run's page
scripts/local-ci serve status       # lists unfinished runs
```

Check: the push prints `queued <sha> on local-ci-serve`, the PR shows `ci/local` pending, and
http://127.0.0.1:7317 lists the run. A failure no longer stops the push; it shows on the PR as a
failed `ci/local`, the same as a failed GitHub job.

A run's page on the dashboard shows the same steps GitHub's job would, from the
`ci: <step> start` and `ci: <step> pass|FAIL, <details>` lines. For each step's log, and for reports, write them to
`$LOCAL_CI_ARTIFACTS`:

```bash
log_dir=${LOCAL_CI_ARTIFACTS:-$(mktemp -d)}   # step logs go to $log_dir/<step>.log
[ -z "${LOCAL_CI_ARTIFACTS:-}" ] || cp -R build/zap "$LOCAL_CI_ARTIFACTS/"
```

Click Details on the `ci/local` check. It opens the run's report on the repo's `ci-reports`
branch, with a table of the steps. The PR also gets one comment with the same table, which each
later push edits.

Which mode the repo stays in is the owner's call. A public repo runs GitHub's jobs free, so it
usually goes back to `github`, and the check keeps the two from drifting. A private repo has three
choices:

- `github` while the account has Actions minutes to spare.
- `local` when you'd rather not spend minutes on it at all.
- `auto` when the account's minutes run out some months. Each push checks this month's usage and
  sets `CI_MODE` to `local` at 90% of the budget. Once the minutes reset, a push deletes it again.

```bash
gh auth refresh -h github.com -s user           # lets auto read your Actions usage
gh variable set CI_MINUTES_BUDGET --body 3000   # your plan's included minutes; 2000 if unset
scripts/local-ci ci-mode auto
scripts/local-ci minutes                        # prints local or github, and why
```

Without the `user` scope, auto prints a hint once and still works. It switches only after a job
on GitHub fails to start, and switches back on the 1st of the month. Switching needs admin on the
repo, since it changes a repo variable. `ci-mode local` or `ci-mode github` turns auto off.

## 7b. Let merges, tags and heavy checks run locally (optional, local mode)

These need the repo in `local` mode, with devci running.

**Merge through PRs.** Add a branch protection rule on the default branch that requires the
`ci/local` status. Leave "Do not allow bypassing" off, so `make tag-next` can push the version
commit. Then open PRs with:

```bash
scripts/local-ci pr          # push, open the PR if needed; someone reviews and merges it
scripts/local-ci pr --auto   # also merge once ci/local is green (needs "Allow auto-merge")
```

**Tag passing merges.** Add a `tag-next` target. The daemon runs it after a pass on the default
branch's head when no version tag points at it, with `LOCAL_CI_BRANCH` set. It should make the
version commit and its tags, and push both. A repo released with dagbump:

```make
tag-next:
	dagbump release --next-patch --no-github-release   # panyam/devloop#91
```

**Heavy checks on this machine.** Add `ci-heavy`, which runs the checks a release runs, and
writes SARIF under `$LOCAL_CI_ARTIFACTS` for code scanning. For example, a CodeQL step that
writes `$LOCAL_CI_ARTIFACTS/codeql/go.sarif`, then the repo's conformance suite.

Then gate the release workflows' heavy jobs with `local-heavy-gate` (README), so a release whose
commit passed "Run heavy here" skips them on GitHub.

**Check runs.** Open http://localci:7317/setup/github-app once per machine, create the App, and
install it on the repo. Each run then also posts a `local-ci` check run with its steps and
annotations.

**Send runs to GitHub when devci is busy.** devci sends a push run that has waited longer than
`serve -overflow-after` (5 minutes) to GitHub Actions, in a public repo (panyam/devloop#138).
It posts `ci/local` from the workflows' results, so branch protection needs no change. A
workflow opts in with a `workflow_dispatch:` trigger and a third clause in each guarded job:

```yaml
on:
  pull_request:
    branches: [main]
  workflow_dispatch:
jobs:
  test:
    if: vars.CI_MODE != 'local' || github.event.pull_request.head.repo.fork || github.event_name == 'workflow_dispatch'
```

`check-workflows` accepts the extra clause. A private repo keeps every run on this machine,
since GitHub bills its Actions minutes.

## 8. Write it down

Add a line to the repo's CLAUDE.md or README: where CI lives (`make ci`, the groups), that
workflows only set up tools and call `make ci-<group>`, and that `make hooks` installs the hook.
