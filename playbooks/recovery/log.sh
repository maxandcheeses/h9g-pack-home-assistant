#!/usr/bin/env bash
# recovery log: playbook.json says what it is and takes.
set -euo pipefail
# shellcheck source=_lib.sh
source "$(dirname "$0")/_lib.sh"
connect
lines=${H9G_IN_LINES:-50}
step "Supervisor log (last $lines lines)"
ssh_run "docker logs --tail $lines hassio_supervisor 2>&1 | tr -d '\033' | sed 's/\[[0-9;]*m//g'"
