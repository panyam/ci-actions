#!/usr/bin/env bash
# Checks that a migration onto local-ci dropped no CI command (panyam/ci-actions#28).
#
#   parity.sh <base-ref> [--allow local-ci/parity.txt]
#
# <base-ref> is the commit before the migration. For every `run:` command in the workflows there,
# it looks for the same command in what `make ci` reaches now: the Makefiles and the files under
# scripts/. A `make <target>` command also counts when a ci target lists <target> as a
# prerequisite. Each line of a multi-line `run: |` block counts as its own command, apart from
# shell keywords, echo and exit.
#
# A command it can't find has to be in the allow file, as `<command> -> <where it went or why it's
# gone>`. Workflows the current tree marks `# local-ci: github-only` are skipped, since they keep
# their steps. It prints one line per command, and exits 1 if any is missing.
set -euo pipefail

base="" allow=local-ci/parity.txt
while [ $# -gt 0 ]; do
  case "$1" in
    --allow) allow=$2; shift 2 ;;
    -*) echo "parity: unknown argument $1" >&2; exit 2 ;;
    *) base=$1; shift ;;
  esac
done
[ -n "$base" ] || { echo "usage: parity.sh <base-ref> [--allow local-ci/parity.txt]" >&2; exit 2; }
cd "$(git rev-parse --show-toplevel)"
git rev-parse -q --verify "$base^{commit}" >/dev/null || { echo "parity: $base isn't a commit here" >&2; exit 2; }

norm() { tr -s '[:space:]' ' ' <<<"$1" | sed -E 's/^ //; s/ $//'; }

# The run commands in one workflow, one per line, from YAML on stdin.
commands() {
  awk '
    function indent(s) { match(s, /^ */); return RLENGTH }
    block {
      if ($0 ~ /^[[:space:]]*$/) next
      if (indent($0) <= key) { block = 0 } else { print; next }
    }
    /^[[:space:]]*(- )?run:/ {
      line = $0
      key = indent(line)
      if (line ~ /^[[:space:]]*- /) key += 2
      sub(/^[[:space:]]*(- )?run:[[:space:]]*/, "", line)
      if (line ~ /^[|>][-+]?[[:space:]]*$/) { block = 1; next }
      gsub(/^["\x27]|["\x27]$/, "", line)
      print line
    }
  '
}

# The text make ci can reach, one line per line of each file, with whitespace collapsed. Comments
# and echo or printf lines are left out, so a message that mentions a command ("Run: make testds")
# doesn't count as running it.
corpus=$(for f in $(git ls-files 'Makefile' '*/Makefile' '*.mk' 'scripts/*' 'scripts/**/*' 2>/dev/null); do
  [ -f "$f" ] || continue
  grep -vE '^[[:space:]]*#|(^|[[:space:];@&|(])(echo|printf)[[:space:]]' "$f" | tr -s '[:space:]' ' ' | sed 's/^ //'
  echo
done)

# The allow file, normalized, as "<command>\t<reason>" lines. bash 3.2, macOS's, has no
# associative arrays.
allowed=""
if [ -f "$allow" ]; then
  while IFS= read -r line; do
    case "$line" in "" | \#*) continue ;; esac
    allowed+="$(norm "${line%% -> *}")"$'\t'"${line#* -> }"$'\n'
  done <"$allow"
fi
# awk unescapes a -v value and drops its backslashes, so the command goes in through ENVIRON (#61).
reason() { C="$1" awk -F'\t' '$1 == ENVIRON["C"] { print $2; found = 1; exit } END { exit !found }' <<<"$allowed"; }

missing=0
for path in $(git ls-tree --name-only "$base" .github/workflows/ 2>/dev/null); do
  case "$path" in *.yml | *.yaml) ;; *) continue ;; esac
  name=${path##*/}
  if [ -f "$path" ] && head -5 "$path" | grep -q '^# local-ci: github-only'; then
    echo "skip   $name (github-only)"
    continue
  fi
  pending=""
  while IFS= read -r raw; do
    # Join continued lines.
    if [[ "$raw" == *\\ ]]; then pending+="${raw%\\} "; continue; fi
    cmd=$(norm "$pending$raw"); pending=""
    cmd=$(sed -E 's/^(if|while|until|!) +//; s/; *(then|do)$//' <<<"$cmd")
    case "$cmd" in
      "" | \#* | then | fi | else | "done" | "do" | "esac" | "{" | "}" | echo* | exit*) continue ;;
    esac
    if grep -qF -- "$cmd" <<<"$corpus"; then
      echo "found  $cmd"
    elif [[ "$cmd" =~ ^make\ ([A-Za-z0-9_.-]+)$ ]] &&
      grep -qE "(^| )ci[A-Za-z0-9_-]*:[^=]*[ :]${BASH_REMATCH[1]}( |$)|\\\$\(MAKE\) ${BASH_REMATCH[1]}( |$)" <<<"$corpus"; then
      echo "found  $cmd"
    elif why=$(reason "$cmd"); then
      echo "listed $cmd -> $why"
    else
      echo "MISSING $cmd    ($name)"
      missing=1
    fi
  done < <(git show "$base:$path" | commands)
done

if [ "$missing" = 1 ]; then
  echo
  echo "parity: some commands the workflows ran at $base aren't in what make ci runs now."
  echo "Move each into a make ci-<group> target, or list it in $allow as '<command> -> <where it went or why it's gone>'."
  exit 1
fi
