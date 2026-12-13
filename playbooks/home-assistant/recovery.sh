#!/usr/bin/env bash
# @name: Home Assistant recovery
# @description: Diagnose and fix a Home Assistant OS host: stuck boot, logs, add-ons, mounts, restarts
# @kind: actions
# @flags: [--action ID] [--host HOST [--port N] [--user U] | --ssh-alias NAME] [--lines N] [--share NAME|all] [--mount NAME] [--timeout SECONDS] [--yes]
# @asks: unblock=share timeout; log=lines; reload-mount=mount
# @tags: ha, haos, supervisor, cifs, nfs, mount, recovery, boot
#
# Works on the HAOS *host* shell (the "debug SSH" on port 22222), which stays
# reachable when Supervisor, Core and the SSH add-on are down. It asks which
# machine to use (configured HA_HOST, a host/IP, or an ssh config alias) and
# which action to run; flags answer those questions for unattended use:
# --lines (log), --share NAME|all (unblock), --mount NAME (reload-mount).
#
# Actions:
#   diagnose      is Supervisor stuck on a network share? (read-only)
#   unblock       force-unmount the stalled share, wait for Core and add-ons
#   log           show the Supervisor log
#   addons        show add-on states
#   reload-mount  reload a network mount (once the NAS serves files again)
#   restart-core  restart Home Assistant Core
#
# Why "unblock": Supervisor mounts network backup shares at boot and reads
# every backup's metadata before starting Core. If the NAS lists files but
# won't serve reads, those reads block in the kernel and boot stops at
# "Found N backup files". Unmounting makes them fail so boot continues; the
# share mounts again on the next reboot.

# Adding an action: write action_<id>() and add "<id>|<label>" to ACTIONS.

set -euo pipefail
# shellcheck source=../../lib/common.sh
source "${HOMELAB_LIB:-$(cd "$(dirname "$0")/../.." && pwd)/lib}/common.sh"

# shellcheck disable=SC2034  # read by action_menu (lib/common.sh)
ACTIONS=(
  "diagnose|Diagnose: is Supervisor stuck on a network share? (read-only)"
  "unblock|Unblock boot: unmount the stalled share and wait for startup"
  "log|Show the Supervisor log"
  "addons|Show add-on states"
  "reload-mount|Reload a network mount (after the NAS is fixed)"
  "restart-core|Restart Home Assistant Core"
)

ACTION='' TIMEOUT=${HA_UNBLOCK_TIMEOUT:-300} LINES='' SHARE='' MOUNT=''
# shellcheck disable=SC2034  # read by choose_ssh_target (lib/common.sh)
TARGET_HOST='' TARGET_PORT='' TARGET_USER='' TARGET_ALIAS=''
# shellcheck disable=SC2034  # TARGET_* are read by choose_ssh_target
while [ $# -gt 0 ]; do
  case "$1" in
    --action) need_value "$@"; shift; ACTION=$1 ;;
    --host) need_value "$@"; shift; TARGET_HOST=$1 ;;
    --port) need_value "$@"; shift; TARGET_PORT=$1 ;;
    --user) need_value "$@"; shift; TARGET_USER=$1 ;;
    --ssh-alias) need_value "$@"; shift; TARGET_ALIAS=$1 ;;
    --lines) need_value "$@"; shift; LINES=$1 ;;
    --share) need_value "$@"; shift; SHARE=$1 ;;
    --mount) need_value "$@"; shift; MOUNT=$1 ;;
    --yes|-y) export HOMELAB_ASSUME_YES=1 ;;
    --timeout) need_value "$@"; shift; TIMEOUT=$1 ;;
    # Same as --action diagnose (kept for muscle memory).
    --check) ACTION=diagnose ;;
    -h|--help) show_help "$0"; exit 0 ;;
    *) usage_error "unknown argument: $1 (try --help)" ;;
  esac
  shift
done
case "$LINES" in ''|[0-9]|[0-9][0-9]|[0-9][0-9][0-9]|[0-9][0-9][0-9][0-9]) ;; *) usage_error "--lines must be a number up to 9999: $LINES" ;; esac
case "$TIMEOUT" in ''|*[!0-9]*) usage_error "--timeout must be a number of seconds: $TIMEOUT" ;; esac
# Share and mount names reach remote commands: plain names only.
for v in "$SHARE" "$MOUNT"; do
  case "$v" in -*|*[!A-Za-z0-9_.-]*) usage_error "not a share or mount name: $v" ;; esac
done
require_cmd ssh curl

HTTP_PORT=${HA_HTTP_PORT:-8123}
core_up() { http_ok "http://${SSH_HOSTNAME}:${HTTP_PORT}/manifest.json"; }

# ------------------------------------------------------------------ connect

connect() {
  step "Home Assistant host"
  choose_ssh_target "Home Assistant OS host shell" "${HA_HOST:-}" "${HA_OS_SSH_PORT:-22222}" "${HA_OS_SSH_USER:-root}"
  info "using ${SSH_DEST}${SSH_PORT:+ port $SSH_PORT}"
  if ! ssh_run true 2>/dev/null; then
    die "can't SSH to ${SSH_DEST}${SSH_PORT:+:$SSH_PORT} (VM down, wrong port, or key not authorized)"
  fi
  if ! ssh_run 'test -d /mnt/data/supervisor && command -v docker >/dev/null' 2>/dev/null; then
    die "connected, but that isn't the HAOS host shell (no /mnt/data/supervisor). The SSH add-on (often port 22 or 1022) won't do: use the debug SSH on port 22222"
  fi
  ok "HAOS host shell reachable"
  if core_up; then ok "Core answers on ${SSH_HOSTNAME}:${HTTP_PORT}"; else warn "Core isn't answering on ${SSH_HOSTNAME}:${HTTP_PORT}"; fi
}

# ------------------------------------------------------------------ diagnose

STUCK=0 MOUNTS='' STUCK_NAMES='' BLOCKED_FILES='' REMOTE_NOW=''

run_diagnosis() {
  local diag line value sup_pid='' blocked_threads=0 last_log='' kernel_last=''
  STUCK=0 MOUNTS='' STUCK_NAMES='' BLOCKED_FILES='' REMOTE_NOW=''
  diag=$(ssh_script <<'REMOTE'
SP=$(pgrep -f 'python3 -m supervisor' | head -1)
echo "supervisor_pid=${SP}"
D=0
if [ -n "$SP" ]; then
  for t in /proc/"$SP"/task/*; do
    st=$(sed 's/.*) //' "$t/stat" 2>/dev/null | cut -d' ' -f1)
    [ "$st" = D ] && D=$((D + 1))
  done
  ls -l /proc/"$SP"/fd 2>/dev/null | awk '/ -> \/data\/mounts\//{print "blocked_file=" $NF}'
fi
echo "blocked_threads=${D}"
mount | awk '$3 ~ /^\/mnt\/data\/supervisor\/mounts\// && $5 ~ /^(cifs|smb3|nfs|nfs4)$/ {print "mount=" $3 "|" $5 "|" $1}'
echo "last_log=$(docker logs --tail 1 hassio_supervisor 2>&1 | tr -d '\033' | sed 's/\[[0-9;]*m//g')"
echo "kernel_last=$(dmesg 2>/dev/null | grep -iE 'not responding|has not responded' | tail -1)"
echo "now=$(date +%s)"
REMOTE
  ) || die "diagnostic commands failed on the host"

  while IFS= read -r line; do
    value=${line#*=}
    case "$line" in
      supervisor_pid=*)  sup_pid=$value ;;
      blocked_threads=*) blocked_threads=$value ;;
      blocked_file=*)    BLOCKED_FILES="${BLOCKED_FILES}${value}"$'\n' ;;
      mount=*)           MOUNTS="${MOUNTS}${value}"$'\n' ;;
      last_log=*)        last_log=$value ;;
      kernel_last=*)     kernel_last=$value ;;
      now=*)             REMOTE_NOW=$value ;;
    esac
  done <<EOF
$diag
EOF

  [ -n "$sup_pid" ] || { error "Supervisor isn't running on the host (check: docker ps -a)"; return 1; }
  info "Supervisor last log: ${last_log:-<none>}"
  if [ -z "$MOUNTS" ]; then
    ok "no network shares mounted: not the network-mount hang"
    return 0
  fi
  info "network shares:"
  while IFS='|' read -r mp fstype src; do
    if [ -n "$mp" ]; then info "  ${src} on ${mp} (${fstype})"; fi
  done <<EOF
$MOUNTS
EOF
  if [ -n "$kernel_last" ]; then warn "kernel: ${kernel_last#*] }"; fi
  if [ -n "$BLOCKED_FILES" ]; then
    STUCK_NAMES=$(printf '%s' "$BLOCKED_FILES" | cut -d/ -f4 | sort -u)
  fi
  if [ "$blocked_threads" -gt 0 ] && [ -n "$STUCK_NAMES" ]; then
    STUCK=1
    error "Supervisor has ${blocked_threads} thread(s) blocked reading from the share:"
    printf '%s' "$BLOCKED_FILES" | while IFS= read -r f; do if [ -n "$f" ]; then info "  $f"; fi; done
  elif printf '%s' "$last_log" | grep -q 'Found [0-9]* backup files'; then
    STUCK=1
    warn "Supervisor's log stops right after loading backups: likely stuck on the share"
  else
    ok "Supervisor isn't blocked on a network share right now"
  fi
}

action_diagnose() {
  step "Diagnosing"
  run_diagnosis
  if [ "$STUCK" = 1 ]; then info "Fix: run the 'unblock' action."; fi
}

# ------------------------------------------------------------------ unblock

application_phase_started() {
  ssh_run "docker logs --since $1 hassio_supervisor 2>&1 | grep -q \"Phase 'application' starting\""
}

action_unblock() {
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
  action_addons
  ok "Home Assistant is unblocked"
  printf '%s' "$targets" | while IFS= read -r mp; do
    if [ -n "$mp" ]; then warn "'${mp##*/}' mounts again on the next reboot and will hang it again until the NAS serves reads; then use 'reload-mount'"; fi
  done
}

# ------------------------------------------------------------------ others

action_log() {
  local lines=$LINES
  [ -n "$lines" ] || ask lines "How many lines of the Supervisor log?" 50
  case "$lines" in *[!0-9]*|'') die "not a number: $lines" ;; esac
  step "Supervisor log (last $lines lines)"
  ssh_run "docker logs --tail $lines hassio_supervisor 2>&1 | tr -d '\033' | sed 's/\[[0-9;]*m//g'"
}

action_addons() {
  step "Add-ons set to start at boot"
  # shellcheck disable=SC2016  # expands on the remote host
  ssh_run 'for s in $(ha apps | awk "/slug:/{print \$2}"); do ha apps info "$s" | awk "/^name:/{n=substr(\$0,7)} /^state:/{st=\$2} /^boot:/{b=\$2} END{if (b==\"auto\") printf \"%-36s %s\n\", n, st}"; done' \
    | while IFS= read -r l; do info "  $l"; done
  info "Add-ons in 'startup' or 'error' right after boot usually settle within a minute."
}

action_reload-mount() {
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

action_restart-core() {
  confirm "Restart Home Assistant Core? Automations stop for a minute or two." \
    || { info "Nothing changed$(is_interactive || echo ' (unattended runs need --yes)')."; return 0; }
  step "Restarting Core"
  ssh_run "ha core restart" && wait_until 300 5 "Core on port ${HTTP_PORT}" core_up
}

# ------------------------------------------------------------------ main

action_check "$ACTION"
connect
action_menu "$ACTION" diagnose   # unattended default: read-only
