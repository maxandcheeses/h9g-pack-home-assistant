#!/usr/bin/env bash
# @name: Add-ons
# @description: Show add-on states
# @flags: [--host HOST [--port N] [--user U] | --ssh-alias NAME]
# @settings: HA_HOST HA_OS_SSH_PORT HA_OS_SSH_USER HA_HTTP_PORT
# @mounts: ssh
# @order: 40
#
# Show the state of the add-ons set to start at boot. Read-only.

set -euo pipefail
# shellcheck source=/dev/null
source "$(dirname "$0")/_lib.sh"
ha_flags "" "$@"
connect
show_addons
