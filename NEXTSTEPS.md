# Next steps

Where each line of work left off. Work items live in GitHub issues; this file points at them.
Maintained by /checkpoint: one thread per branch, pruned when the branch merges.

## At a glance

- devci-moved: the daemon moved to panyam/devloop as devci (devloop PR 95, v0.7.0). This
  branch removes the Go code, makes `serve.sh` install devci, and fixes the hook's branch for
  `git push origin HEAD:main`. Next: merge, release v0.6.0.

## Across threads

- 11 repos run in `CI_MODE=local` (goapplib, servicekit, oneauth, devloop, tlex, goutils,
  gocurrent, templar, megh, massrelay, declaire). devci on Srirams-MacBook-Pro runs their CI
  (http://localci:7317). Work on the daemon happens in devloop now.
- Next migrations: mcpkit, chakra, jaala, then agni.
- Open questions: the repo settings (allow auto-merge, require `ci/local` on main, admins not
  enforced so `tag-next` can push) wait on the owner's OK.

## devci-moved

- **Last touched**: 2026-12-10 (Srirams-MacBook-Pro:~/newstack/ci-actions-devci)
- **Where it stopped**: the PR is open. devci v0.7.0 already runs on this Mac (`devci install`
  replaced local-ci-serve's agent and kept all 32 runs).
- **Next action**: merge, then tag v0.6.0 and bump repos' `rev` when convenient. Only `serve.sh`
  and the hook changed, so bumps can wait.
- **Then**: the cross-repo tree view in devloop. Move issue 56 (SQLite history) to devloop.
