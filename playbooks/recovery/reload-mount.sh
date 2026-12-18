#!/usr/bin/env bash
# recovery reload-mount: playbook.json says what it is and takes.
set -euo pipefail
# shellcheck source=_lib.sh
source "$(dirname "$0")/_lib.sh"
connect
names=$(ssh_run "ha mounts info" | awk '/^- name:/{print $3}')
[ -n "$names" ] || h9g_nothing "No network mounts are configured."
printf '%s\n' "$names" | grep -qx -- "$H9G_IN_MOUNT" \
  || h9g_refuse "--mount $H9G_IN_MOUNT isn't a configured mount: $(printf '%s' "$names" | tr '\n' ' ')"
if h9g_planning; then
  echo "If the NAS still won't serve reads, Supervisor may hang on it again."
  h9g_plan "ha mounts reload '$H9G_IN_MOUNT'"
  exit 0
fi
ssh_run "ha mounts reload '$H9G_IN_MOUNT'" && ok "reloaded $H9G_IN_MOUNT"
