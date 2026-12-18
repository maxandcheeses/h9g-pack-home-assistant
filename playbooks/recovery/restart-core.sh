#!/usr/bin/env bash
# recovery restart-core: playbook.json says what it is and takes.
set -euo pipefail
# shellcheck source=_lib.sh
source "$(dirname "$0")/_lib.sh"
connect
if h9g_planning; then
  h9g_plan "ha core restart   (then wait up to 300 s for Core on port ${HTTP_PORT})"
  exit 0
fi
step "Restarting Core"
ssh_run "ha core restart" && wait_until 300 5 "Core on port ${HTTP_PORT}" core_up
