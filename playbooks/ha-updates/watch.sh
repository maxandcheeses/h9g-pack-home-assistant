#!/usr/bin/env bash
# ha-updates watch: a warning for each part with an update; read-only.
set -euo pipefail
# shellcheck source=_lib.sh
source "$(dirname "$0")/_lib.sh"
rows=$(ha_rows) || { h9g_check fail "can't ask Home Assistant on ${SSH_DEST} (ha ... info)"; exit 0; }
n=0
while IFS=$'\t' read -r id name have new st _; do
  [ "$st" = "update available" ] || continue
  n=$((n + 1)); h9g_check warn "$name: $have -> $new (ha-updates update)" "$id"
done <<<"$rows"
[ "$n" != 0 ] || h9g_check ok "Home Assistant is up to date"
