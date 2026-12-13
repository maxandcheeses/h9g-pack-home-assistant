#!/usr/bin/env bash
# @name: Restart Core
# @description: Restart Home Assistant Core
# @flags: [--host HOST [--port N] [--user U] | --ssh-alias NAME] [--yes]
# @settings: HA_HOST HA_OS_SSH_PORT HA_OS_SSH_USER HA_HTTP_PORT
# @mounts: ssh
# @order: 60
#
# Restart Home Assistant Core and wait until it answers. Confirms first
# (--yes skips that); automations stop for a minute or two.

set -euo pipefail
# shellcheck source=/dev/null
source "$(dirname "$0")/_lib.sh"
ha_flags "yes" "$@"
connect
run() {
  confirm "Restart Home Assistant Core? Automations stop for a minute or two." \
    || { info "Nothing changed$(is_interactive || echo ' (unattended runs need --yes)')."; return 0; }
  step "Restarting Core"
  ssh_run "ha core restart" && wait_until 300 5 "Core on port ${HTTP_PORT}" core_up
}
run
