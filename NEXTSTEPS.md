# Next steps

Where each line of work left off. Work items live in GitHub issues; this file points at them.
Maintained by /checkpoint: one thread per branch, pruned when the branch merges.

## At a glance

- main — PR 48 merged (#45, #46, #47) — next: release v0.4.0 and reinstall local-ci-serve
- This run: created NEXTSTEPS.md for the staged local-ci flow.

## Across threads

- goapplib, servicekit and oneauth run in `CI_MODE=local`; local-ci-serve on Srirams-MacBook-Pro
  runs their CI (http://localci:7317). Its release flow: tag every passing merge to main, then a
  GitHub Release on the newest tag runs the heavy checks.

## main

- **Last touched**: 2026-12-09 22:00 (Srirams-MacBook-Pro:~/newstack/ci-actions)
- **Ticket**: #45, #46, #47 (PR 48, merged as 6308ea5)
- **Why**: merges, tags and heavy checks for local-mode repos run on this machine, with GitHub
  holding PRs, review and releases.
- **Where it stopped**: the code is merged but not released. The live daemon still runs v0.3.3.
- **Next action**: tag v0.4.0 (README's `local-heavy-gate@v0.4.0` line expects it), then
  `local-ci/serve.sh install` from the tag.
- **Then**: create the App at http://localci:7317/setup/github-app and install it on the three
  repos; one PR per repo for `ci-heavy` and the gate jobs; `tag-next` once panyam/devloop#91
  ships `dagbump release --next-patch --no-github-release`.
- **Open questions**: the repo settings (allow auto-merge, require `ci/local` on main, admins not
  enforced so `tag-next` can push) wait on the owner's OK.
