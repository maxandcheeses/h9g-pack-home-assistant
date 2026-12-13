#!/usr/bin/env bash
# @name: Reload a mount
# @description: Reload a network mount (once the NAS serves files again)
# @flags: [--host HOST [--port N] [--user U] | --ssh-alias NAME] [--mount NAME] [--yes]
# @asks: mount
# @settings: HA_HOST HA_OS_SSH_PORT HA_OS_SSH_USER HA_HTTP_PORT
# @mounts: ssh
# @order: 50
#
# Reload a network mount, once the NAS serves files again. --mount NAME picks
# it (else it asks); confirms first (--yes skips that).

set -euo pipefail
# shellcheck source=/dev/null
source "$(dirname "$0")/_lib.sh"
ha_flags "mount yes" "$@"
connect
run() {
  local names=() n pick
  while IFS= read -r n; do [ -n "$n" ] && names+=("$n"); done <<EOF
$(ssh_run "ha mounts info" | awk '/^- name:/{print $3}')
EOF
  [ ${#names[@]} -gt 0 ] || { info "No network mounts configured."; return 0; }
  if [ -n "$MOUNT" ]; then
    for n in "${names[@]}"; do [ "$n" = "$MOUNT" ] && pick=ok; done
    [ "${pick:-}" = ok ] || die "--mount $MOUNT isn't a configured mount: ${names[*]}"
    n=$MOUNT
  else
    is_interactive || die "which mount? pass --mount NAME (one of: ${names[*]})"
    choose pick "Which mount should be reloaded?" "${names[@]}"
    n=${names[$((pick - 1))]}
  fi
  confirm "Reload mount '$n'? If the NAS still won't serve reads, Supervisor may hang on it again." \
    || { info "Nothing changed$(is_interactive || echo ' (unattended runs need --yes)')."; return 0; }
  ssh_run "ha mounts reload '$n'" && ok "reloaded $n"
}
run
