#!/usr/bin/env bash
# ha-updates api-check (docs/STANDARD.md §16 rule 5): the REST API answers
# and takes the token, and its version. Updates need an admin user's token:
# Home Assistant says so when it refuses one (the update's error shows it).
set -euo pipefail
# shellcheck source=_lib.sh
source "$(dirname "$0")/_lib.sh"
if ! v=$(api_get /api/config 2>&1); then
  h9g_check fail "the API at ${TARGET_API_URL} didn't take the token: ${v##*api: }" api
  exit 0
fi
printf '%s' "$v" | python3 -c 'import json, sys
d = json.load(sys.stdin)
print("::h9g check\tok\tHome Assistant %s answers (the token is accepted)\tapi" % d.get("version", "?"))'
