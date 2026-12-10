#!/usr/bin/env bash
# Installs and controls local-ci-serve, the daemon the pre-push hook hands commits to in local mode
# (panyam/ci-actions#39). One daemon serves every repo on the machine.
#
#   serve.sh install   builds local-ci-serve from this ci-actions and starts it at login (macOS)
#   serve.sh status    says whether it answers, and what it's running
#   serve.sh stop      stops it and removes the login item
#
# install builds with go into ${XDG_CACHE_HOME:-~/.cache}/local-ci/serve/bin, so the daemon matches
# the ci-actions rev of the repo it was installed from. Running install from another repo replaces
# it. The launch agent gets the PATH install ran with, so runs find the same go, node, gh and make.
# It also gets install's cache folders, so it accepts the local-ci.sh that scripts/local-ci downloads.
# On other systems install builds the binary and prints how to run it. LOCAL_CI_SERVE is the URL
# status asks (default http://127.0.0.1:7317).
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
label=com.github.panyam.local-ci-serve
cache="${XDG_CACHE_HOME:-$HOME/.cache}/local-ci/serve"
bin="$cache/bin/local-ci-serve"
agents=${LOCAL_CI_LAUNCH_AGENTS:-$HOME/Library/LaunchAgents}
plist="$agents/$label.plist"
url=${LOCAL_CI_SERVE:-http://127.0.0.1:7317}
os=${LOCAL_CI_OS:-$(uname -s)}
domain="gui/$(id -u)"

xml() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' <<<"$1"; }

case "${1:-}" in
  install)
    mkdir -p "$cache/bin"
    (cd "$here/.." && go build -o "$bin" ./local-ci/cmd/local-ci-serve)
    echo "serve: built $bin"
    if [ "$os" != Darwin ]; then
      echo "serve: start it with \`$bin\`, from a systemd user unit or a login script. Only macOS gets a login item."
      exit 0
    fi
    mkdir -p "$agents"
    cat >"$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array>
    <string>$(xml "$bin")</string>
    <string>-root</string><string>$(xml "$cache")</string>
    <string>-runner-root</string><string>$(xml "${XDG_CACHE_HOME:-$HOME/.cache}/ci-actions")</string>
  </array>
  <key>EnvironmentVariables</key><dict><key>PATH</key><string>$(xml "$PATH")</string></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$(xml "$cache/daemon.log")</string>
  <key>StandardErrorPath</key><string>$(xml "$cache/daemon.log")</string>
</dict>
</plist>
EOF
    launchctl bootout "$domain/$label" >/dev/null 2>&1 || true
    # bootout returns before launchd drops the old service, and a bootstrap before that fails
    # with "5: Input/output error". Wait for it to go, for up to 10s.
    for _ in $(seq 1 20); do
      launchctl print "$domain/$label" >/dev/null 2>&1 || break
      sleep 0.5
    done
    launchctl bootstrap "$domain" "$plist"
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      if curl -fsS --max-time 1 "$url/health" >/dev/null 2>&1; then
        echo "serve: running at $url"
        exit 0
      fi
      sleep 0.5
    done
    echo "serve: started, but $url doesn't answer yet. Its log is $cache/daemon.log" >&2
    exit 1
    ;;
  status)
    if ! curl -fsS --max-time 1 "$url/health" >/dev/null 2>&1; then
      echo "serve: not running at $url"
      exit 1
    fi
    curl -fsS --max-time 5 "$url/runs" | jq -r --arg url "$url" '
      [.[] | select(.state == "waiting" or .state == "queued" or .state == "running")] as $live |
      "serve: running at \($url), \($live | length) unfinished",
      ($live[] | "  #\(.id) \(.repo) \(.branch) \(.sha[0:12]) \(.state)")'
    ;;
  stop)
    if [ "$os" = Darwin ]; then
      launchctl bootout "$domain/$label" >/dev/null 2>&1 || true
      rm -f "$plist"
    fi
    echo "serve: stopped. Pushes in local mode run make ci inline again."
    ;;
  *)
    echo "usage: $0 install|status|stop" >&2
    exit 2
    ;;
esac
