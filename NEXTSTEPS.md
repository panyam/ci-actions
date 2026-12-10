# Next steps

Where each line of work left off. Work items live in GitHub issues; this file points at them.
Maintained by /checkpoint: one thread per branch, pruned when the branch merges.

## At a glance

- main — PR 51 merged (#50), unreleased — next: release v0.4.2, reinstall, re-run oneauth's run 13
- This run: v0.4.1 released (PR 49); PR 51 merged: the pipeline page, PR comments, Re-run and
  the sortable run list.

## Across threads

- goapplib, servicekit and oneauth run in `CI_MODE=local`; local-ci-serve on Srirams-MacBook-Pro
  runs their CI (http://localci:7317). Its release flow: tag every passing merge to main, then a
  GitHub Release on the newest tag runs the heavy checks.

## main

- **Last touched**: 2026-12-10 08:50 (Srirams-MacBook-Pro:~/newstack/ci-actions)
- **Ticket**: #50 (PR 51, merged as b4a4e62)
- **Where it stopped**: v0.4.1 runs on this Mac and watches all three repos. PR 51 is merged but
  not released. oneauth's main is red: run 13 failed at its Datastore step because Docker
  wasn't running.
- **Next action**: tag v0.4.2 and `local-ci/serve.sh install` from it; start Docker, then Re-run
  run 13. The pipeline comments start with PRs merged after v0.4.2 first runs.
- **Then**: one PR per repo for `ci-heavy` and the gate jobs; `tag-next` once panyam/devloop#91
  ships `dagbump release --next-patch --no-github-release`.
- **Open questions**: the repo settings (allow auto-merge, require `ci/local` on main, admins not
  enforced so `tag-next` can push) wait on the owner's OK.
