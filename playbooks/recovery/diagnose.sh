#!/usr/bin/env bash
# recovery diagnose: playbook.json says what it is and takes.
set -euo pipefail
# shellcheck source=_lib.sh
source "$(dirname "$0")/_lib.sh"
connect
step "Diagnosing"
run_diagnosis
if [ "$STUCK" = 1 ]; then info "Fix: the 'unblock' action."; fi
