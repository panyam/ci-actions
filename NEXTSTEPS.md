# Next steps

Where each line of work left off. Work items live in GitHub issues; this file points at them.
Maintained by /checkpoint: one thread per branch, pruned when the branch merges.

## At a glance

- main — PR 49 merged, unreleased — next: release v0.4.1 and reinstall local-ci-serve
- This run: v0.4.0 released (#45, #46, #47); the GitHub App is created and installed; PR 49
  merged.

## Across threads

- goapplib, servicekit and oneauth run in `CI_MODE=local`; local-ci-serve on Srirams-MacBook-Pro
  runs their CI (http://localci:7317). Its release flow: tag every passing merge to main, then a
  GitHub Release on the newest tag runs the heavy checks.

## main

- **Last touched**: 2026-12-10 08:10 (Srirams-MacBook-Pro:~/newstack/ci-actions)
- **Ticket**: PR 49 (the watcher skipped a repo whose newest job ran in a removed worktree)
- **Where it stopped**: v0.4.0 runs on this Mac. PR 49 is merged but not released, so oneauth's
  main isn't watched yet. The App `local-ci-srirams-mbp` is installed on the three repos and
  loaded by the daemon.
- **Next action**: tag v0.4.1, then `local-ci/serve.sh install` from the tag.
- **Then**: one PR per repo for `ci-heavy` and the gate jobs; `tag-next` once panyam/devloop#91
  ships `dagbump release --next-patch --no-github-release`.
- **Open questions**: the repo settings (allow auto-merge, require `ci/local` on main, admins not
  enforced so `tag-next` can push) wait on the owner's OK.
