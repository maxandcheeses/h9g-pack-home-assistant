#!/usr/bin/env bash
# recovery addons: playbook.json says what it is and takes.
set -euo pipefail
# shellcheck source=_lib.sh
source "$(dirname "$0")/_lib.sh"
connect
show_addons
