# ci-actions

GitHub Actions shared across panyam's repos. Reference each one by a tag.

## setup-browser

Sets up a browser for tests that drive `playwright-core`, without downloading one when the runner already has it.

```yaml
- run: pnpm install --frozen-lockfile
  working-directory: web
- uses: panyam/ci-actions/setup-browser@v0.1.0
  with:
    working-directory: web
```

Then launch with the path the action exports:

```js
const browser = await chromium.launch({ executablePath: process.env.CHROME_PATH || undefined });
```

- When the runner has Google Chrome, as GitHub's Ubuntu images do, the action sets `CHROME_PATH` to it. The job downloads nothing and runs no apt.
- Otherwise it installs Playwright's own Chromium for the `playwright-core` in `working-directory`, cached on that version. It skips `--with-deps`, since the runner already has Chromium's libraries, and the fonts that flag adds came from a mirror that stalled for minutes at a time (panyam/goapplib#191).
- Run locally, `CHROME_PATH` is unset, so the same launch line uses Playwright's Chromium.
- The runner's Chrome moves when GitHub updates the image, not when you bump `playwright-core`. Set `force-download: true` to pin the browser to `playwright-core` instead.

Inputs are `working-directory` (default `.`) and `force-download` (default `false`). The output `chrome-path` is the browser `CHROME_PATH` was set to, or empty.

The `test` workflow runs both paths on every push.

## vulncheck

Runs govulncheck, or your own scan command. When the scan fails, the action files an issue, and while that issue is open each later failure adds a comment to it.

```yaml
on:
  schedule:
    - cron: '30 6 * * 1'
  push:
    tags: ['v*']
  workflow_dispatch:
permissions:
  contents: read
  issues: write
jobs:
  vulncheck:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - uses: panyam/ci-actions/vulncheck@v0.1.4
```

- With no `command`, it runs a pinned `govulncheck ./...` in `working-directory`. A repo with several modules usually has a Makefile target that scans each one, so it passes `command: make vulncheck`.
- The issue's title starts with `title-prefix` (default `vulncheck:`) and says what stopped the scan. It gets `labels` (default `P1,bug`).
  - `advisories reachable from a shipped module` when govulncheck reports a vulnerability the code calls. If some packages also failed to load, the body says so.
  - `the scan could not load packages` when govulncheck couldn't load a module, e.g. `missing go.sum entry`, and reported nothing the code calls.
  - `the scan failed` for anything else, such as a custom `command` that exits non-zero.
- An open issue with the same title gets a comment instead of a second issue. A failure of another kind files its own issue.
- `report: false` fails the job without filing anything.
- The job needs `issues: write`.

Other inputs are `go-version-file` (default `go.mod`) and `cache-dependency-path` (default `**/go.sum`).

## setup-go-pnpm

Sets up Go, pnpm and Node, then runs `pnpm install --frozen-lockfile`, for a job with a Go module and a pnpm frontend.

```yaml
- uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
- uses: panyam/ci-actions/setup-go-pnpm@v0.1.1
  with:
    working-directory: web
```

- With no `pnpm-version`, pnpm comes from the `packageManager` field in `working-directory`'s package.json, so a developer's pnpm and CI's match. Setting both fails, since pnpm/action-setup refuses two versions.
- Node's pnpm cache is keyed on `working-directory`'s `pnpm-lock.yaml`.
- `go-cache: false` turns off setup-go's cache, for a job that keeps its own.

Other inputs are `go-version-file` (default `go.mod`), `go-cache-dependency-path` (default: setup-go's), `node-version` (default `22`) and `install` (default `true`).

## go-build-cache

Restores Go's build cache from the newest earlier run of the same job, and saves it from the default branch only. Packages that did not change then compile from cache on every branch.

```yaml
- uses: actions/setup-go@d8cbb8045d7f43706b9177cceb36c1f91a6644d5 # v7.1.0
  with:
    go-version-file: go.mod
- uses: panyam/ci-actions/go-build-cache@v0.1.2
  with:
    key: browser
- run: make browser-test
```

- setup-go's own cache is keyed on `go.sum`, so it misses after every dependency bump. Only one job saves it, and that job may not build what yours builds. A `GOOS=js` build, for one, never comes from it.
- Each save from the default branch is a new entry named for the run, and a restore takes the newest entry with the job's `key`, Go version, OS and architecture. Go's build cache is addressed by content, so an entry from an older commit still serves every package that has not changed.
- A pull request reads the default branch's entries and saves none, so pull requests don't push the default branch's entries out of the repo's 10 GB cache.
- Go on PATH is required, so run setup-go first.

Inputs are `key` (default `default`), naming the job's builds so jobs that build different packages keep separate entries, and `save` (`auto`, `true` or `false`, default `auto`). The output `matched-key` names the entry restored when the run does not save.

## helm-oci-publish

Lints a Helm chart, packages it at the release's version, and pushes it to GHCR as an OCI chart.

```yaml
permissions:
  contents: read
  packages: write
steps:
  - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
  - uses: panyam/ci-actions/helm-oci-publish@v0.1.5
    with:
      chart: deploy/helm/agni
      version: ${{ github.ref_name }}
      push: ${{ startsWith(github.ref, 'refs/tags/') }}
```

- It runs `helm lint` and `helm template` with the chart's default values, then `helm package` and `helm push`.
- `version` sets the chart's `version` and `appVersion` at package time, so Chart.yaml can keep a placeholder. The chart's version drops a leading `v`, since Helm wants SemVer. `appVersion` keeps it, so a template's default image tag matches an image tagged `v1.2.3`.
- With no `registry`, the chart goes to `oci://ghcr.io/<owner>/charts`, owner lowercased. It logs in with the job's token, so the job needs `packages: write`.
- `push: false` lints and packages only, as a pull request would.
- A chart with `dependencies:` gets `helm dependency build` first.
- `values` names a values file for `helm lint` and `helm template`, for a chart that uses `required` or `fail`. `helm package` ignores it, so the published chart carries only its own `values.yaml`. If the file sits inside the chart folder, list it in the chart's `.helmignore`. Otherwise the step fails rather than publish it.

Outputs are `package` (the `.tgz`), `ref` (e.g. `ghcr.io/owner/charts/agni:1.2.3`) and `digest`. Other inputs are `login` (default `true`), `username` and `password` (default the actor and the job's token), and `plain-http` (default `false`) for a local registry.

## kind-ingress

Creates a kind cluster with ports 80 and 443 mapped to the runner, installs an ingress controller, and loads images the job just built.

```yaml
- run: docker build -t agni:dev .
- id: kind
  uses: panyam/ci-actions/kind-ingress@v0.1.3
  with:
    images: agni:dev
- run: helm install agni deploy/helm/agni --set image.tag=dev --wait
- run: curl -fsS http://localhost/
```

- The cluster comes from a pinned kind binary, checked against its sha256. kubectl's context points at it, so later `kubectl` and `helm` steps use it.
- The controller is ingress-nginx's last release, `controller-v1.15.1`, also checked against its sha256. The project was archived in March 2026. `ingress-manifest` takes another controller's manifest, with `ingress-namespace` and `ingress-selector` naming the pod to wait on.
- A pod uses a loaded image with `imagePullPolicy: Never` or `IfNotPresent`.
- The output `gateway` is the kind network's gateway address. A process on the runner bound to it is reachable from pods, as a fake external service needs.
- At the job's end it prints pods, events and each pod's logs in a collapsed group, then deletes the cluster. A post step can't tell whether the job failed, so it prints them every time.

Other inputs are `name` (default `kind`) and `node-image`, which sets the Kubernetes version (default kind's).

## compose-up

Brings up a docker compose project and waits for it to answer. At the job's end it prints the logs and tears the project down.

```yaml
- uses: panyam/ci-actions/compose-up@v0.1.3
  with:
    file: deploy/compose.yaml
    env-file: deploy/ci.env
    wait-url: https://127.0.0.1:8443/
    ca-file: ${{ runner.temp }}/ca.pem
- run: make e2e
```

- It polls `wait-url` with curl until it answers 2xx or 3xx. After `wait-timeout` seconds (default 60) it prints each service's logs and fails.
- `ca-file` is a CA curl trusts while polling, for a server on TLS from a throwaway CA.
- With no `project`, the name is unique to the run, job and step, so two compose-up steps never share containers or volumes. The output `project` is the name, for later `docker compose -p` steps.
- At the job's end it prints `ps -a` and the logs in a collapsed group, then runs `down -v --remove-orphans`. It does both even when compose-up's own step failed. A post step can't tell whether the job failed, so it prints the logs every time.

Other inputs are `file` (default `compose.yaml`, or several, one per line) and `services` (default all).

## egress-trap

Starts a proxy that logs every request it gets and answers 502. At the job's end it fails the job if anything reached it.

```yaml
- id: trap
  uses: panyam/ci-actions/egress-trap@v0.1.3
- run: hack/exercise_enterprise.sh
  env:
    HTTP_PROXY: ${{ steps.trap.outputs.url }}
    HTTPS_PROXY: ${{ steps.trap.outputs.url }}
    NO_PROXY: 127.0.0.1,localhost
```

- A server that promises to reach only the hosts it names sends everything else through the proxy. `NO_PROXY` lists the hosts it may reach.
- Each line of the log is the host, a tab, then the request line, or `CONNECT host:443` for HTTPS.
- At the job's end it stops the proxy. If the log isn't empty, it fails the job with one error per host.
- `fail: false` reports without failing, for a job that checks the log itself.
- `address` (default `127.0.0.1:0`) sets where it listens, with port 0 picking a free one. To trap traffic from containers, pass a network's gateway, such as kind-ingress's `gateway` output, with a fixed port.

Outputs are `url`, for `HTTP_PROXY` and `HTTPS_PROXY`, and `log`, the log's path.

## local-ci (scripts, not an action)

Runs a repo's whole CI on your machine when GitHub can't run its jobs, for example when a private repo's Actions minutes run out (#24). It also keeps a repo's GitHub runs and local runs the same: the workflows only set up tools and call `make ci-<group>`, and a check fails if they do anything else (#26). [`local-ci/MIGRATING.md`](local-ci/MIGRATING.md) has the steps to move a repo onto it.

**In the repo:**
- `make ci` runs everything CI runs, as `ci-<group>` targets. Each workflow job sets up tools, then runs one `make ci-<group>`, and carries `if: vars.CI_MODE != 'local' || github.event.pull_request.head.repo.fork`, so in local mode it skips except on a fork's PR.
- `scripts/local-ci` is a copy of [`local-ci/bootstrap`](local-ci/bootstrap), with `rev` set to a ci-actions commit. `scripts/local-ci <command>` fetches that commit into `~/.cache` once, then runs it. It's the repo's only pin.
- `install-hook [--force]` writes a pre-push hook into the clone's `.git/hooks` and unsets `core.hooksPath` (#30). A repo's `make hooks` runs it once per clone. The hook runs `scripts/local-ci pre-push` as the default branch (`origin/HEAD`) has it, so a branch cut before the migration can't run an old copy of its own. It refuses when `core.hooksPath` points anywhere but `scripts/hooks`, and won't replace a hook it didn't write without `--force`.
- `unchecked [--state open|merged|all] [owner/repo]` lists PRs whose head commit has no `ci/local` status while `CI_MODE` is `local`. GitHub skipped their jobs, so nothing tested them. It leaves out PRs that merged before `CI_MODE` last changed, and merged PRs whose merge commit has `ci/local`, since a branch from before the migration has no `make ci` to run on its head. It exits 1 when it lists any.

**The commands:**
- `check-workflows [--dir .github/workflows]` fails when a workflow step runs anything but `make ci` or `make ci-<group>`, when a job that runs one lacks the local-mode guard above (#53), or when the workflows set up another Node or pnpm major, or Go minor, than this machine has. A workflow whose first lines say `# local-ci: github-only` is skipped. That's for publishing, Pages, scorecard and vulncheck workflows, which need GitHub's OIDC token or APIs. A repo runs it from one of its `ci-*` groups.
- `ci-mode [local|github|auto] [owner/repo...]` sets each repo's `CI_MODE` variable, so its jobs skip and the hook runs CI instead, or deletes it, which puts the jobs back. `auto` sets `CI_AUTO=1` instead, and the hook then picks the mode on each push (#34). `local` and `github` delete `CI_AUTO`, so a manual choice wins. With no mode, it prints each repo's mode, as `auto (local)` in an auto repo. With no repos, it uses the current one.
- `minutes [--quiet] [owner/repo]` prints `local` when the repo's owner has used 90% of the repo's `CI_MINUTES_BUDGET` variable (default 2000) this month, else `github`, and says why on stderr. It reads the owner's billing API and counts only the owner's private repos, since public repos' minutes are free. It counts macOS minutes 10x and Windows 2x. For a user, that API needs the `user` scope (`gh auth refresh -h github.com -s user`). Without it, it prints a hint once and falls back. A `CI_MODE=local` set this UTC month stays local, one set in an earlier month goes back to github, and otherwise it goes local only when the latest run has a job that wasn't started for the spending limit. It caches the answer for 5 minutes.
- `parity <base-ref> [--allow local-ci/parity.txt]` checks a migration dropped nothing (#28). For every `run:` command in the workflows at `<base-ref>`, the commit before the migration, it looks for the same command in the Makefiles and `scripts/`, leaving out comments and echo lines. A `make <target>` also counts when a ci target lists `<target>` as a prerequisite. A command it can't find has to be in the allow file as `<command> -> <where it went or why it's gone>`. It skips workflows the current tree marks `github-only`, and exits 1 on any command it can't account for.
- `pre-push`, the hook:
  - In a repo with `CI_AUTO=1`, it runs `minutes` first and sets or deletes `CI_MODE` to match. Without admin on the repo it can't change the variable. Then it runs CI locally when `minutes` says local, and otherwise keeps the current mode.
  - With `CI_MODE=local`, it runs `local-ci` on the commit being pushed, and a failure stops the push. A branch with no `make ci` target fails with a message to merge the default branch. Otherwise it runs `make prepush` if the Makefile has that target.
  - With `CI_MODE=local` and `local-ci-serve` running, it hands each pushed commit to the daemon and the push goes through at once (#39). When the daemon is down or refuses a commit, it runs inline and says so. `LOCAL_CI_SERVE` sets the daemon's URL (default `http://127.0.0.1:7317`), and `LOCAL_CI_SERVE=off` always runs inline.
  - It skips branch deletes, tags, a `pr-assets` branch or `pr-assets/*` branches, and `ci-reports`. `git push --no-verify` skips it. Setting `CI_MODE` in the environment overrides the repo variable, which helps when offline.
  - It unsets git's per-repo variables (`git rev-parse --local-env-vars`) first. Git exports `GIT_DIR` to hooks, and a make target that runs git in another repo, such as a dependency's clone, would otherwise act on this one.
- `local-ci [--target ci] [--sha <sha>] [--branch <name>] [--context ci/local] [--no-status]`:
  - It runs `make <target>` in the checkout. The checkout has to be at the commit, with no uncommitted changes to tracked files, so the result is the commit's.
  - It posts a `ci/local` commit status with `gh api`: pending, then success or failure. A PR shows it like any other check, and branch protection can require it. `--no-status` or `LOCAL_CI_NO_STATUS=1` skips the statuses.
  - From the pre-push hook, the commit isn't on GitHub yet, and GitHub refuses a status on it. So it skips the pending status, and posts a pass from the background once the push lands. A failure stops the push and posts nothing.
  - A merge commit GitHub makes gets no status from any hook. In local mode, run `local-ci` on the default branch after a merge. After a pass there, it prints `unchecked`'s list.
  - When `make` prints a `local-ci-summary: <text>` line, such as a test count, the status description carries it. A repo's `ci.sh` writes the same line to GitHub's job summary, so the two runs can be compared on the PR.
  - With each final status, it writes a markdown report of the run, and the status's Details link opens it (#33). The report has the commit, branch, machine, time and summary, a table of the `ci: <step> pass|FAIL, <details>` lines `make` printed, and on a failure the log's last 50 lines. It commits the report as `<sha>.md` to the repo's `ci-reports` branch without touching the checkout, so a private repo's reports stay private. `README.md` on that branch lists the newest `LOCAL_CI_REPORTS_KEEP` runs (default 100), and older reports drop off. Each push replaces the branch with a single commit. `LOCAL_CI_NO_REPORT=1` skips the report.
  - When the branch has an open PR, it also puts the report in one comment on the PR, and edits that comment on each later run, so the PR shows the latest step table (#35). `LOCAL_CI_NO_COMMENT=1` skips the comment.
  - `--branch <name>` names the branch when the checkout is detached, so the report and the PR comment still find it.
  - make sees `LOCAL_CI_ARTIFACTS`, a folder for the run's step logs and reports (#41). It's `<sha>/` beside the log, emptied first, unless the caller passes its own. A repo's `ci.sh` writes each step's log there as `<step>.log`, with `log_dir=${LOCAL_CI_ARTIFACTS:-$(mktemp -d)}`, and copies reports such as a ZAP report into it.
  - The log goes to `~/.cache/local-ci/<owner_repo>/<sha>.log`. It exits 0 on a pass, 1 when the target fails, and 2 when it can't start.
- `serve install|status|stop` controls `local-ci-serve`, one daemon for every repo on the machine (#39):
  - `install` builds it from the repo's pinned ci-actions into `~/.cache/local-ci/serve/bin` and, on macOS, loads it as a launch agent with install's `PATH`. Elsewhere it builds the binary and prints how to run it. It needs Go.
  - The daemon waits for GitHub to have a queued commit, then posts a pending `ci/local` saying it's queued. dagbump's PR wait counts a PR with no checks after a minute as passing, so that status has to come early. Then it runs the hook's own `local-ci` with `--sha` and `--branch` in a detached worktree of the clone that pushed, 3 at a time. `local-ci` posts the final status, the report and the PR comment as it does inline.
  - A newer push to the same branch supersedes an unfinished run, which gets an `error` status naming the newer commit. Commits on the default branch never supersede each other, so every merge commit gets a status.
  - The dashboard at http://127.0.0.1:7317 lists runs with their passed and failed steps, the PRs that contain each commit and the tags on it, and `/?repo=<owner/repo>` lists one repo's. A run's page also lists GitHub's own checks on the commit, apart from skipped ones. A release's heavy jobs run on its tag, so the release commit's page shows them once the release is published. The daemon asks GitHub for PRs and checks when the commit lands and when the run ends, and the run page asks again when it's 30 seconds old.
  - When a tag points at a run's commit, its page has a Release section: the previous release with the same tag prefix (prereleases skipped), each PR merged in between with its title, head and the local run of that head, and the commits pushed straight to the branch, such as the release commit. It reads first-parent history in the clone: a `Merge pull request #N` commit's second parent is the PR's head and its body holds the title, and a subject ending in `(#N)` is a squash merge. `/runs/<id>/release` serves it as JSON.
  - A run's page lists the repo's release workflows at that commit, the ones that run on `release:` and also have `workflow_dispatch:`. Its Run button dispatches the ticked ones on the run's branch with `gh workflow run <file> --ref <branch>`, so a stack of merged PRs gets the heavy checks without a release. Their results show under GitHub checks. Workflows that deploy or publish start unticked: ones that ask for pages, id-token, packages or contents write, push an image, or run npm publish or a Pages deploy. A dispatch runs the branch's current head, so the page warns when the branch has moved past the run's commit. `POST /runs/<id>/heavy` with `{"workflows": [...]}` does the same, and accepts only workflows that list names. A run's page has a step table from the `ci: <step> pass|FAIL, <details>` lines, a link to each step's `<step>.log`, the last 40 lines of each failed step's log, every file in the run's artifacts folder, and the whole log, followed live. `/runs`, `/runs/<id>/steps` and `/runs/<id>/files` serve the same as JSON. Files are read through `os.Root`, so neither a path nor a symlink leaves the folder. With `127.0.0.1 localci local-ci` in `/etc/hosts`, http://localci:7317 and http://local-ci:7317 work too.
  - Anything that reaches `/enqueue` picks the script it runs, so the daemon guards it three ways. It listens on loopback only. It answers only requests addressed to `127.0.0.1`, `localhost`, `localci` or `local-ci`, so a web page can't reach it through a domain that resolves to 127.0.0.1. `/enqueue` requires `Content-Type: application/json`, which a browser won't send cross-origin without a preflight. And it runs only a `local-ci.sh` under `~/.cache/ci-actions`, where `scripts/local-ci` downloads ci-actions. `-runner-root <dir>` adds a folder, such as a ci-actions checkout used with `LOCAL_CI_HOME`.
  - `state.json` under `~/.cache/local-ci/serve` keeps the runs, and a restart runs unfinished ones again. It keeps the newest 500 finished runs (`-keep`), and an older run's log and artifacts folder go with it. `status` lists unfinished runs. `stop` unloads the daemon, and pushes run inline again.

  - The daemon also watches the default branch of each repo it has run, when the repo's `CI_MODE` is `local` (#45). Every minute (`-watch-every`) it reads the branch's head from GitHub, and a head with no run yet gets one, run with the commit's own `scripts/local-ci`. So the merge commits GitHub makes get a run, and ten merges while the daemon was stopped get one run on the newest. A head with a version tag whose parent passed is recorded as skipped, with a green `ci/local`: it's the version commit `make tag-next` pushed.
  - After a run on the default branch passes, when the commit is still the head on origin and no version tag points at it, the daemon runs the commit's `make tag-next` in a fresh worktree, with `LOCAL_CI_BRANCH` set. The target makes the version commit and its tags and pushes them. A repo without the target isn't tagged. The run page shows the tags, or why nothing was tagged, with the target's log.
  - With a GitHub App, each run also posts a `local-ci` check run (#46): the step table, each failed step's last 40 lines, and annotations in the PR's diff from `path:line` findings and Go test failures. GitHub's Checks API takes only an App's token. http://localci:7317/setup/github-app creates a private App with checks: write and no webhook through GitHub's manifest flow, and saves its ID and key under `~/.cache/local-ci/serve/app` with mode 0600. Install the App on the repos it should post to. The `ci/local` status still posts, so branch protection that requires it keeps working without the App.
  - A run page's "Run heavy here" button runs the commit's `make ci-heavy` on this machine (#47). The heavy run posts `ci/local-heavy` and a `local-ci heavy` check run, without touching the light run's PR comment or report. Heavy runs go one at a time in a lane of their own, so light runs never wait behind them. Every `.sarif` file a heavy run leaves in `$LOCAL_CI_ARTIFACTS` uploads to code scanning on the run's branch, so local CodeQL alerts land in the Security tab.
  - http://localci:7317/pipeline shows where each PR is (#50): light CI on its head, merge, the earliest main run that contains it, the earliest version tag and published release that contain it, and the heavy checks on that release's commit. It covers open PRs and those merged since the release before the newest. Each watched repo gets a DAG, PRs to main runs to versions to releases, drawn as plain SVG, and a strip of stages per PR. A run whose commit is a PR's head or merge commit shows that PR's strip.
  - After each watch scan, a PR merged since the daemon first followed PRs (`~/.cache/local-ci/serve/comments-since`) gets one comment, marked `<!-- local-ci pipeline -->`, with its stages. The daemon edits it as stages pass. Its run links go to the runs' ci-reports reports, which anyone reading the PR can open.
  - A finished run's page has a Re-run button (`POST /runs/<id>/rerun`), for a run that failed for a reason outside its commit, such as Docker not running. On a branch other than the default it's refused when a newer commit there has a run.
  - The run list sorts by any column (click its header, again to flip) and filters as you type. It refreshes its rows every 3 seconds, and keeps the sort and filter in the URL's hash. Chips keep runs with a PR, runs without one, runs on the default branch, or releases. A push run on a branch with no PR offers Open PR, which opens one into the default branch titled from the commit's message. On start the daemon links older runs to their PRs and tags, and until then a run counts as neither with nor without a PR.
- `pr [--no-auto] [gh pr create flags]` pushes the branch, opens its PR into the default branch with `gh pr create --fill` unless one is open, and turns on auto-merge with a merge commit (#45). With branch protection requiring `ci/local`, GitHub merges once the daemon's run is green.

The `local-ci` job in `test.yml` runs `test/local-ci/test.sh`, which drives every command in throwaway repos. The `local-ci-serve` job runs the daemon's Go tests, including one that pushes through the real hook.

## local-heavy-gate

Says whether a commit's heavy checks already passed on a machine running local-ci-serve, so a release workflow can skip its own (#47).

```yaml
jobs:
  gate:
    runs-on: ubuntu-latest
    outputs:
      skip: ${{ steps.gate.outputs.skip }}
    steps:
      - id: gate
        uses: panyam/ci-actions/local-heavy-gate@v0.4.0
  codeql:
    needs: gate
    if: needs.gate.outputs.skip != 'true'
    # ...
```

- `skip` is `true` only when the commit's `ci/local-heavy` status is success. Missing, pending or failed means the heavy jobs run on GitHub, as before.
- `context` (default `ci/local-heavy`) names another status. `sha` (default the workflow's commit) reads another commit.
- `state` outputs the status's state, empty when the commit has none.

## npm-publish (reusable workflow)

Publishes one npm package through npm trusted publishing, so the caller needs no `NPM_TOKEN`. It moved here from servicekit, with the same inputs, so a caller changes only its `uses:` line.

```yaml
on:
  push:
    tags: ['v*']
permissions:
  contents: read
  id-token: write
jobs:
  publish:
    uses: panyam/ci-actions/.github/workflows/npm-publish.yml@v0.1.6
    with:
      working-directory: ts
```

- It checks that the tag, less `tag-prefix` (default `v`), matches package.json's version. Then it installs, runs `npm run build` if there is one, and runs `test-command` if given.
- It refuses a tarball with `.test.` files in it, and skips a version npm already has.
- On npm, the package's trusted publisher names the caller's repo and workflow file, not this one: `npm trust github <package> --repo <owner>/<repo> --file publish-npm.yml --allow-publish`.
- `package-manager: pnpm` installs with `pnpm install --frozen-lockfile --ignore-scripts`. Publishing always uses npm.
- An empty `pnpm-version` uses the `packageManager` pin in `working-directory`'s package.json, and pnpm 12 when there is none. Pass a version only for a package with no pin, since pnpm/action-setup refuses two.

Other inputs are `node-version` (default `24`), `pnpm-version`, and two for testing, `tag` and `dry-run`.
