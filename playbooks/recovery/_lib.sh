# shellcheck shell=bash
# shellcheck disable=SC2034  # STUCK, MOUNTS, REMOTE_NOW... are read by the actions
# What the recovery actions share: lib/, the connection to the HAOS host
# shell, and the diagnosis (diagnose and unblock both run it). playbook.json
# says what each action takes; h9g checks the inputs before this runs.
LIB=${HOMELAB_LIB:-$(cd "$(dirname "$0")/../.." && pwd)/lib}
# shellcheck source=/dev/null
source "$LIB/common.sh"
# shellcheck source=/dev/null
source "$LIB/h9g.sh"
require_cmd ssh curl

# The TARGET_* h9g passes are the host's own ssh: the SSH add-on (its alias,
# port and user). Recovery needs the HAOS host shell instead: the host's
# address (HA_HOST, or the host it runs on when that isn't set: a HAOS host
# named home has HOME_HOST) on HA_OS_SSH_PORT (22222) as HA_OS_SSH_USER (root).
HAOS_ADDRESS=${HA_HOST:-${TARGET_HOST:-}}
[ -n "$HAOS_ADDRESS" ] || h9g_refuse "no address for the Home Assistant host: edit it (e on its row)"
TARGET_ALIAS='' TARGET_HOST=$HAOS_ADDRESS TARGET_PORT=${HA_OS_SSH_PORT:-22222} TARGET_USER=${HA_OS_SSH_USER:-root}

HTTP_PORT=${HA_HTTP_PORT:-8123}
core_up() { http_ok "http://${SSH_HOSTNAME}:${HTTP_PORT}/manifest.json"; }

# ------------------------------------------------------------------ connect

connect() {
  step "Home Assistant host"
  choose_ssh_target "Home Assistant OS host shell" "" "" ""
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


# application_phase_started SINCE: Supervisor has started the add-ons (or is
# up) since SINCE (the host's epoch seconds, from run_diagnosis).
application_phase_started() {
  case "$1" in *[!0-9]*|'') return 1 ;; esac
  ssh_run "docker logs --since $1 hassio_supervisor 2>&1 | grep -qE \"Phase 'application' starting|Supervisor is up and running\""
}

show_addons() {
  step "Add-ons set to start at boot"
  # shellcheck disable=SC2016  # expands on the remote host
  ssh_run 'for s in $(ha apps | awk "/slug:/{print \$2}"); do ha apps info "$s" | awk "/^name:/{n=substr(\$0,7)} /^state:/{st=\$2} /^boot:/{b=\$2} END{if (b==\"auto\") printf \"%-36s %s\n\", n, st}"; done' \
    | while IFS= read -r l; do info "  $l"; done
  info "Add-ons in 'startup' or 'error' right after boot usually settle within a minute."
}
