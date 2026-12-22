#!/usr/bin/env bash
# ha-updates list: Core, the OS, the Supervisor and each add-on, a row each.
set -euo pipefail
# shellcheck source=_lib.sh
source "$(dirname "$0")/_lib.sh"
rows=$(ha_rows) || die "can't ask Home Assistant on ${SSH_DEST} (ha ... info)"
while IFS=$'\t' read -r id name have new st _; do
  [ -n "$id" ] || continue
  h9g_row "$id" "$name" "$have" "$new" "$st"
done <<<"$rows"
