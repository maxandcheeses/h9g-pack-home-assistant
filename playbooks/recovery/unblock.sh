#!/usr/bin/env bash
# recovery unblock: playbook.json says what it is and takes.
set -euo pipefail
# shellcheck source=_lib.sh
source "$(dirname "$0")/_lib.sh"
SHARE=${H9G_IN_SHARE:-}
TIMEOUT=${H9G_IN_TIMEOUT:-300}
connect
step "Checking"
run_diagnosis
[ -n "$MOUNTS" ] || h9g_nothing "No network shares are mounted: nothing to unblock."
if [ "$STUCK" = 0 ] && [ -z "$SHARE" ]; then
  h9g_nothing "Supervisor isn't stuck on a share (--share NAME or all unmounts anyway)."
fi

# The shares to unmount: the one(s) Supervisor is blocked on, or --share.
targets='' names=()
while IFS='|' read -r mp _ _; do
  [ -n "$mp" ] || continue
  name=${mp##*/}
  if [ -n "$SHARE" ] || [ -z "$STUCK_NAMES" ] || printf '%s\n' "$STUCK_NAMES" | grep -qx "$name"; then
    targets="${targets}${mp}"$'\n'; names+=("$name")
  fi
done <<LIST
$MOUNTS
LIST
if [ -n "$SHARE" ] && [ "$SHARE" != all ]; then
  printf '%s' "$targets" | grep -q "/${SHARE}\$" || h9g_refuse "--share $SHARE isn't a mounted share: ${names[*]}"
  targets=$(printf '%s' "$targets" | grep "/${SHARE}\$")$'\n'
elif [ -z "$SHARE" ] && [ -z "$STUCK_NAMES" ] && [ ${#names[@]} -gt 1 ]; then
  h9g_refuse "which share? Supervisor's blocked reads don't say: --share NAME or all (${names[*]})"
fi

if h9g_planning; then
  echo "Shares mount again on the next reboot. Then it waits up to ${TIMEOUT}s for add-on startup."
  printf '%s' "$targets" | while IFS= read -r mp; do if [ -n "$mp" ]; then h9g_plan "umount -f -l '$mp'"; fi; done
  exit 0
fi

step "Unmounting"
n=0 total=$(printf '%s' "$targets" | grep -c . || true)
while IFS= read -r mp; do
  [ -n "$mp" ] || continue
  n=$((n + 1)); h9g_progress "$n" "$((total + 2))" "unmount ${mp##*/}"
  if ssh_run "umount -f -l '$mp'"; then ok "unmounted $mp"; else error "umount failed for $mp"; fi
done <<LIST
$targets
LIST
step "Waiting for Supervisor to start Core and add-ons"
h9g_progress "$((total + 1))" "$((total + 2))" "waiting for add-ons"
info "The blocked reads can take a minute or two to fail after the unmount."
wait_until "$TIMEOUT" 5 "add-on startup" application_phase_started "${REMOTE_NOW:-$(date +%s)}" \
  || die "Supervisor didn't finish starting within ${TIMEOUT}s; try the 'log' action"
wait_until 120 5 "Core on port ${HTTP_PORT}" core_up || warn "Core isn't answering yet"
h9g_progress "$((total + 2))" "$((total + 2))" "done"
show_addons
ok "Home Assistant is unblocked"
printf '%s' "$targets" | while IFS= read -r mp; do
  if [ -n "$mp" ]; then warn "'${mp##*/}' mounts again on the next reboot and will hang it again until the NAS serves reads; then reload-mount"; fi
done
