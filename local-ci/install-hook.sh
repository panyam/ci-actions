#!/usr/bin/env bash
# Installs local-ci's pre-push hook in this clone, so every branch runs the same hook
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
[ -z "$hooks_path" ] || git config --unset core.hooksPath
echo "install-hook: wrote $hook"
