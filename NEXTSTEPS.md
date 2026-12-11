# Next steps

Where each line of work left off. Work items live in GitHub issues; this file points at them.
Maintained by /checkpoint: one thread per branch, pruned when the branch merges.

## At a glance

- No open threads. v0.6.2 is the newest release. It fixes `check-workflows` on a
  `defaults: run:` block (PR 65) and `parity` on a backslash in an allow-file entry (PR 62).
- Open: #66, a kind-ingress probe flake in test.yml (low; a rerun clears it), and #11.
- This run: merged PR 65, released v0.6.2, filed #66. Dropped "next migrations": mcpkit,
  chakra, jaala and agni all moved onto local-ci.

## Across threads

- The daemon is devci in panyam/devloop. `local-ci/serve.sh` pins its version: raise
  `devci_version` after a devloop release with daemon changes.
- The 11 repos from the first wave pin v0.6.0. mcpkit, chakra, jaala and agni pin v0.6.1. All
  of them move to v0.6.2 at their next bump: `rev=6b8b2dc046fa0e14db0f03d717bb913a45369750`.
- mcpkit, chakra and jaala run with `CI_MODE=local`. agni is migrated, but its `CI_MODE` is unset,
  so it still runs on GitHub.
- The public repos in local mode require `ci/local` on main, admins exempt. declaire is private
  on GitHub Free, so it can't. Auto-merge is off: a person merges, or runs /automerge.
