#!/usr/bin/env bash
# @name: Unblock boot
# @description: Unmount the stalled share and wait for Core and add-ons to start
# @flags: [--host HOST [--port N] [--user U] | --ssh-alias NAME] [--share NAME|all] [--timeout SECONDS] [--yes]
# @asks: share timeout
# @settings: HA_HOST HA_OS_SSH_PORT HA_OS_SSH_USER HA_HTTP_PORT HA_UNBLOCK_TIMEOUT
# @mounts: ssh
# @order: 20
#
# Unblock a boot stuck on a network share: force-unmount the share
# Supervisor is blocked on, then wait for Supervisor to start Core and the
# add-ons. Shows what it unmounts and asks first (--yes skips that).
#
# --share NAME|all picks the share (else the stuck one, or it asks),
# --timeout how long to wait for startup (default HA_UNBLOCK_TIMEOUT or 300 s).
# The share mounts again on the next reboot: once the NAS serves reads, use
# reload-mount.

set -euo pipefail
# shellcheck source=/dev/null
source "$(dirname "$0")/_lib.sh"
ha_flags "share timeout yes" "$@"
TIMEOUT=${TIMEOUT:-${HA_UNBLOCK_TIMEOUT:-300}}
connect
run() {
  step "Checking before unblocking"
  if core_up; then
    ok "Core is already answering"
    confirm "Nothing looks stuck. Check the shares anyway?" || return 0
  fi
  run_diagnosis
  [ -n "$MOUNTS" ] || return 0
  if [ "$STUCK" = 0 ]; then
    if ! confirm "Supervisor doesn't look stuck. Unmount network shares anyway?"; then
      info "Nothing changed$(is_interactive || echo ' (unattended runs need --yes)')."; return 0
    fi
  fi

  # Shares Supervisor is blocked on; if unknown, ask which (default: all).
  local targets='' mp name names=() pick=''
  while IFS='|' read -r mp _ _; do
    [ -n "$mp" ] || continue
    name=${mp##*/}
    if [ -z "$STUCK_NAMES" ] || printf '%s\n' "$STUCK_NAMES" | grep -qx "$name"; then
      targets="${targets}${mp}"$'\n'; names+=("$name")
    fi
  done <<EOF
$MOUNTS
EOF
  if [ -n "$SHARE" ] && [ "$SHARE" != all ]; then
    printf '%s' "$targets" | grep -q "/${SHARE}\$" \
      || die "--share $SHARE isn't one of the shares to unmount: ${names[*]}"
    targets=$(printf '%s' "$targets" | grep "/${SHARE}\$")$'\n'
  elif [ -z "$SHARE" ] && [ -z "$STUCK_NAMES" ] && [ ${#names[@]} -gt 1 ]; then
    choose pick "Which share should be unmounted?" "all of them (${names[*]})" "${names[@]}"
    if [ "$pick" -gt 1 ]; then
      targets=$(printf '%s' "$targets" | grep "/${names[$((pick - 2))]}\$")$'\n'
    fi
  fi

  step "Unmounting"
  printf '%s' "$targets" | while IFS= read -r mp; do if [ -n "$mp" ]; then info "  $mp"; fi; done
  confirm "Force-unmount now? Shares mount again on the next reboot." \
    || { info "Left as is$(is_interactive || echo ' (unattended runs need --yes)')."; return 0; }
  printf '%s' "$targets" | while IFS= read -r mp; do
    [ -n "$mp" ] || continue
    if ssh_run "umount -f -l '$mp'"; then ok "unmounted $mp"; else error "umount failed for $mp"; fi
  done

  step "Waiting for Supervisor to start Core and add-ons"
  info "The blocked reads can take a minute or two to fail after the unmount."
  wait_until "$TIMEOUT" 5 "add-on startup" application_phase_started "${REMOTE_NOW:-$(date +%s)}" \
    || die "Supervisor didn't finish starting within ${TIMEOUT}s; try the 'log' action"
  wait_until 120 5 "Core on port ${HTTP_PORT}" core_up || warn "Core isn't answering yet"
  show_addons
  ok "Home Assistant is unblocked"
  printf '%s' "$targets" | while IFS= read -r mp; do
    if [ -n "$mp" ]; then warn "'${mp##*/}' mounts again on the next reboot and will hang it again until the NAS serves reads; then use 'reload-mount'"; fi
  done
}
run
