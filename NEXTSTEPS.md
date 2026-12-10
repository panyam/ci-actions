# Next steps

Where each line of work left off. Work items live in GitHub issues; this file points at them.
Maintained by /checkpoint: one thread per branch, pruned when the branch merges.

## At a glance

- No open threads. v0.6.1 is the newest release: `local-ci pr` leaves auto-merge off unless
  `--auto` (PR 59). PR 60 (#58) added the `ci: <step> start` line, unreleased; each repo's
  `ci.sh` already prints it.
- This run: released v0.5.1, v0.6.0 and v0.6.1; merged PRs 55, 57, 59 and 60; dropped the
  devci-moved thread (PR 57 merged) and the repo-settings question (decided, below).

## Across threads

- The daemon is devci in panyam/devloop. `local-ci/serve.sh` pins its version: raise
  `devci_version` after a devloop release with daemon changes.
- 11 repos run in `CI_MODE=local` on ci-actions v0.6.0. Their `rev` moves to v0.6.1 at the next
  bump; until then `scripts/local-ci pr --no-auto` avoids a failing auto-merge call.
- The 10 public ones require `ci/local` on main, admins exempt. declaire is private on GitHub
  Free, so it can't. Auto-merge is off in all 11: a person merges, or runs /automerge.
- Next migrations: mcpkit, chakra, jaala, then agni.
