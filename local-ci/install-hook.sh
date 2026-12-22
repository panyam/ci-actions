#!/usr/bin/env bash
# Installs local-ci's pre-push and pre-commit hooks in this clone, so every branch runs the same hook
# (panyam/ci-actions#30).
#
#   install-hook.sh [--force]
#
# It writes a shim to the clone's shared hooks folder, `$(git rev-parse --git-common-dir)/hooks`,
# so worktrees get it too, and unsets core.hooksPath. The shim runs the default branch's
# scripts/local-ci, read from origin/HEAD, rather than the copy in the branch being pushed. A
# branch cut before the repo moved onto local-ci would otherwise run its own old hook.
#
# It refuses when core.hooksPath points anywhere but scripts/hooks, because unsetting it would
# turn off that folder's other hooks. It also refuses to replace a pre-push hook it didn't write,
# unless --force is given. Running it again changes nothing.
#
# The shim also runs dagbump's dev guard (panyam/devloop#131). In a worktree that
# \`dagbump dev on\` linked to local clones, it runs \`dagbump dev check\`, which stops a push
# until \`dagbump dev push\` has pinned the clones. Elsewhere the guard does nothing.
set -euo pipefail

force=0
case "${1:-}" in
  --force) force=1 ;;
  "") ;;
  *) echo "usage: $0 [--force]" >&2; exit 2 ;;
esac

marker="# local-ci shim (panyam/ci-actions#30)"
hooks_path=$(git config --get core.hooksPath || true)
case "$hooks_path" in
  "" | scripts/hooks | scripts/hooks/) ;;
  *)
    echo "install-hook: core.hooksPath is $hooks_path. Unsetting it would turn off the hooks there, so add local-ci's pre-push to that folder by hand." >&2
    exit 2
    ;;
esac

hooks_dir="$(git rev-parse --git-common-dir)/hooks"
hook="$hooks_dir/pre-push"
if [ -e "$hook" ] && ! grep -qF "$marker" "$hook" && [ "$force" = 0 ]; then
  echo "install-hook: $hook exists and local-ci didn't write it. Run with --force to replace it." >&2
  exit 2
fi

mkdir -p "$hooks_dir"
cat >"$hook" <<EOF
#!/usr/bin/env bash
$marker
# Runs the default branch's scripts/local-ci pre-push, whatever branch is being pushed. Written by
# \`scripts/local-ci install-hook\`. \`git push --no-verify\` skips it.
# dagbump dev guard (panyam/devloop#131)
if [ -f "\$(git rev-parse --git-path dagbump-dev.json)" ]; then
  command -v dagbump >/dev/null || { echo "dagbump dev guard: this worktree is in dev mode, but dagbump isn't on PATH. git push --no-verify skips the guard." >&2; exit 1; }
  (unset \$(git rev-parse --local-env-vars); dagbump dev check </dev/null) || exit 1
fi
set -euo pipefail
if ! git rev-parse -q --verify origin/HEAD >/dev/null; then
  echo "local-ci: origin/HEAD isn't set, so the hook can't find the default branch. Run: git remote set-head origin -a" >&2
  exit 1
fi
tmp=\$(mktemp)
trap 'rm -f "\$tmp"' EXIT
if ! git show origin/HEAD:scripts/local-ci >"\$tmp" 2>/dev/null; then
  echo "local-ci: the default branch has no scripts/local-ci, so the hook has nothing to run." >&2
  exit 0
fi
# git passes the refs being pushed on stdin, and the hook reads them from there.
bash "\$tmp" pre-push "\$@"
EOF
chmod +x "$hook"
echo "install-hook: wrote $hook"

# The pre-commit shim runs check-binaries.sh on the staged files. It leaves a pre-commit hook it
# didn't write alone, and says so, since that hook may do other work.
commit_hook="$hooks_dir/pre-commit"
if [ -e "$commit_hook" ] && ! grep -qF "$marker" "$commit_hook" && [ "$force" = 0 ]; then
  echo "install-hook: $commit_hook exists and local-ci didn't write it, so it doesn't check for binaries. Add \`scripts/local-ci check-binaries --staged\` to it, or run with --force to replace it." >&2
else
  cat >"$commit_hook" <<EOF
#!/usr/bin/env bash
$marker
# Runs the default branch's scripts/local-ci check-binaries --staged, which stops a commit that
# adds an executable, an archive, or a binary file over 1 MB. Written by
# \`scripts/local-ci install-hook\`. \`git commit --no-verify\` skips it.
set -euo pipefail
tmp=\$(mktemp)
trap 'rm -f "\$tmp"' EXIT
git show origin/HEAD:scripts/local-ci >"\$tmp" 2>/dev/null || exit 0
# A default branch pinned before check-binaries existed has nothing to run.
grep -q check-binaries "\$tmp" || exit 0
# Only a finding stops the commit. A failed download, such as when offline, warns instead.
out=\$(mktemp)
trap 'rm -f "\$tmp" "\$out"' EXIT
rc=0
bash "\$tmp" check-binaries --staged 2>"\$out" || rc=\$?
cat "\$out" >&2
[ "\$rc" = 1 ] && grep -q '^check-binaries: ' "\$out" && exit 1
[ "\$rc" = 0 ] || echo "pre-commit: couldn't run check-binaries (exit \$rc), so this commit wasn't checked for binaries." >&2
exit 0
EOF
  chmod +x "$commit_hook"
  echo "install-hook: wrote $commit_hook"
fi
[ -z "$hooks_path" ] || git config --unset core.hooksPath
