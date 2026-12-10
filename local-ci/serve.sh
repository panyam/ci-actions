#!/usr/bin/env bash
# Installs and controls devci, the daemon the pre-push hook hands commits to in local mode. devci
# lives in panyam/devloop (cmd/devci) and was local-ci-serve here up to v0.5.1.
#
#   serve.sh install   installs devci at the version below and runs `devci install`
#   serve.sh status    runs `devci status`
#   serve.sh stop      runs `devci stop`
#
# install needs Go. It puts devci in ${XDG_CACHE_HOME:-~/.cache}/local-ci/serve/gobin, and
# `devci install` copies it to .../serve/bin and starts it at login on macOS. status and stop use
# that devci, or one on PATH.
set -euo pipefail

devci_version=v0.7.0
gobin="${XDG_CACHE_HOME:-$HOME/.cache}/local-ci/serve/gobin"

run_devci() {
  if [ -x "$gobin/devci" ]; then
    "$gobin/devci" "$@"
  elif command -v devci >/dev/null 2>&1; then
    command devci "$@"
  else
    echo "serve: devci isn't installed. \`scripts/local-ci serve install\` installs it." >&2
    exit 1
  fi
}

case "${1:-}" in
  install)
    mkdir -p "$gobin"
    GOBIN="$gobin" go install "github.com/panyam/devloop/cmd/devci@$devci_version"
    echo "serve: installed devci $devci_version"
    run_devci install
    ;;
  status | stop)
    run_devci "$1"
    ;;
  *)
    echo "usage: $0 install|status|stop" >&2
    exit 2
    ;;
esac
