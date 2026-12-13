#!/usr/bin/env bash
# @name: Supervisor log
# @description: Show the Supervisor log
# @flags: [--host HOST [--port N] [--user U] | --ssh-alias NAME] [--lines N]
# @asks: lines
# @settings: HA_HOST HA_OS_SSH_PORT HA_OS_SSH_USER HA_HTTP_PORT
# @mounts: ssh
# @order: 30
#
# Show the end of the Supervisor log. Read-only. --lines how many (default 50).

set -euo pipefail
# shellcheck source=/dev/null
source "$(dirname "$0")/_lib.sh"
ha_flags "lines" "$@"
connect
run() {
  local lines=$LINES
  [ -n "$lines" ] || ask lines "How many lines of the Supervisor log?" 50
  case "$lines" in *[!0-9]*|'') die "not a number: $lines" ;; esac
  step "Supervisor log (last $lines lines)"
  ssh_run "docker logs --tail $lines hassio_supervisor 2>&1 | tr -d '\033' | sed 's/\[[0-9;]*m//g'"
}
run
