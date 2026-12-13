#!/usr/bin/env bash
# @name: Diagnose
# @description: Is Supervisor stuck on a network share? (read-only)
# @flags: [--host HOST [--port N] [--user U] | --ssh-alias NAME]
# @settings: HA_HOST HA_OS_SSH_PORT HA_OS_SSH_USER HA_HTTP_PORT
# @mounts: ssh
# @order: 10
#
# Diagnose a stuck boot: is Supervisor blocked reading a network share?
# Read-only.
#
# Works on the HAOS *host* shell (the "debug SSH" on port 22222), which stays
# reachable when Supervisor, Core and the SSH add-on are down. It asks which
# machine to use (configured HA_HOST, a host/IP, or an ssh config alias).
#
# Why a share hangs boot: Supervisor mounts network backup shares at boot and
# reads every backup's metadata before starting Core. If the NAS lists files
# but won't serve reads, those reads block in the kernel and boot stops at
# "Found N backup files". The fix is the unblock action.

set -euo pipefail
# shellcheck source=/dev/null
source "$(dirname "$0")/_lib.sh"
ha_flags "" "$@"
connect
step "Diagnosing"
run_diagnosis
if [ "$STUCK" = 1 ]; then info "Fix: run the 'unblock' action."; fi
