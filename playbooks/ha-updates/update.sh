#!/usr/bin/env bash
# ha-updates update: ha addons update / ha core update / ha supervisor
# update / ha os update, for each with an update (or each given), the OS
# last: it restarts the machine. --backup: Home Assistant's own backup first
# (Core and add-ons).
set -euo pipefail
# shellcheck source=_lib.sh
source "$(dirname "$0")/_lib.sh"
rows=$(ha_rows) || die "can't ask Home Assistant on ${SSH_DEST} (ha ... info)"
want=${H9G_IN_ITEM:-} backup=${H9G_IN_BACKUP:-1}
b=""; [ "$backup" != 1 ] || b=" --backup"
addons=() core="" sup="" os=""
if [ -n "$want" ]; then
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    printf '%s\n' "$rows" | cut -f1 | grep -qx -- "$w" || h9g_refuse "--item: no $w on ${SSH_DEST} (ha-updates lists them)"
  done <<<"$want"
fi
while IFS=$'\t' read -r id _ _ _ st; do
  [ -n "$id" ] || continue
  if [ -n "$want" ]; then printf '%s\n' "$want" | grep -qx -- "$id" || continue
  elif [ "$st" != "update available" ]; then continue; fi
  case "$id" in
    addon:*) slug=${id#addon:}; [[ "$slug" =~ ^[a-z0-9_]+$ ]] || h9g_refuse "not an add-on slug: $slug"
             addons+=("ha addons update $slug$b") ;;
    core) core="ha core update$b" ;;
    supervisor) sup="ha supervisor update" ;;
    os) os="ha os update" ;;
  esac
done <<<"$rows"
if [ "${H9G_VIA:-ssh}" = api ]; then              # update.install per entity, the OS last (see _lib.sh)
  calls=() later=()
  while IFS=$'\t' read -r id _ _ _ st eid canb; do
    [ -n "$id" ] || continue
    if [ -n "$want" ]; then printf '%s\n' "$want" | grep -qx -- "$id" || continue
    elif [ "$st" != "update available" ]; then continue; fi
    [[ "$eid" =~ ^update\.[a-z0-9_]+$ ]] || h9g_refuse "not an update entity: $eid"
    body="{\"entity_id\": \"$eid\"}"
    if [ "$backup" = 1 ] && [ "$canb" = 1 ]; then body="{\"entity_id\": \"$eid\", \"backup\": true}"; fi
    case "$id" in core|supervisor|os) later+=("$id POST /api/services/update/install $body") ;;
                  *) calls+=("$id POST /api/services/update/install $body") ;; esac
  done <<<"$rows"
  for w in core supervisor os; do
    for c in ${later[@]+"${later[@]}"}; do [ "${c%% *}" != "$w" ] || calls+=("$c"); done
  done
  [ ${#calls[@]} -gt 0 ] || h9g_nothing "Nothing to change: Home Assistant at ${TARGET_API_URL} is up to date."
  if h9g_planning; then
    echo "Update ${#calls[@]} part(s) of Home Assistant at ${TARGET_API_URL}$([ "$backup" != 1 ] || echo ', a backup first where the update offers one')"
    case " ${calls[*]}" in *" os POST "*) echo "The OS is last: it restarts the machine, so Home Assistant is away for a few minutes." ;; esac
    for c in "${calls[@]}"; do h9g_plan "${c#* }"; done
    exit 0
  fi
  n=0
  for c in "${calls[@]}"; do
    n=$((n + 1)); id=${c%% *}; c=${c#* }; path=${c#POST }; body=${path#* }; path=${path%% *}
    h9g_progress "$n" "${#calls[@]}" "$id"
    if ! API_TIMEOUT=1800 api_post "$path" "$body" >/dev/null; then
      case "$id" in
        core|os|supervisor)                           # it restarts what answers the API
          rest=$(for r in "${calls[@]:$n}"; do printf ' %s' "${r%% *}"; done)
          [ -z "$rest" ] || die "no answer after $id's update: Home Assistant is restarting; once it's back, Update again for:$rest"
          warn "no answer after $id's update: it restarts Home Assistant; ha-updates list shows it once it's back" ;;
        *) die "stopped at $id" ;;
      esac
    fi
  done
  ok "updated ${#calls[@]} part(s)"
  exit 0
fi
cmds=(${addons[@]+"${addons[@]}"})
for c in "$core" "$sup" "$os"; do [ -z "$c" ] || cmds+=("$c"); done
[ ${#cmds[@]} -gt 0 ] || h9g_nothing "Nothing to change: Home Assistant on ${SSH_DEST} is up to date."
if h9g_planning; then
  echo "Update ${#cmds[@]} part(s) of Home Assistant on ${SSH_DEST}$([ "$backup" != 1 ] || echo ', each Core or add-on update after a backup of it')"
  [ -z "$os" ] || echo "The OS is last: it restarts the machine, so Home Assistant is away for a few minutes."
  for c in "${cmds[@]}"; do h9g_plan "$c"; done
  exit 0
fi
n=0
for c in "${cmds[@]}"; do
  n=$((n + 1)); h9g_progress "$n" "${#cmds[@]}" "$c"
  ssh_run "$c" || die "stopped at: $c"
done
ok "updated ${#cmds[@]} part(s)"
