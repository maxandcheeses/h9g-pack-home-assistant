# shellcheck shell=bash
# What the ha-updates actions share (docs/STANDARD.md §7.5): lib/, the
# connection (the host's TARGET_*: the SSH add-on, which has the `ha`
# command), and what needs an update, read from `ha ... info --raw-json`
# here (python3, standard library).
LIB=${HOMELAB_LIB:-$(cd "$(dirname "$0")/../.." && pwd)/lib}
# shellcheck source=/dev/null
source "$LIB/common.sh"
# shellcheck source=/dev/null
source "$LIB/h9g.sh"

# Over Home Assistant's REST API (docs/STANDARD.md §16: H9G_VIA=api, a
# long-lived access token of an admin user): its update entities, which are
# Core, the OS, the Supervisor, each add-on, and integrations' and devices'
# updates too. Ids: core, os, supervisor, update:<entity> for the rest.
if [ "${H9G_VIA:-ssh}" = api ]; then
  # shellcheck source=/dev/null
  source "$LIB/api.sh"
  api_header 'Authorization: Bearer %s'
  # shellcheck disable=SC2034  # the actions' messages say where
  SSH_DEST="the API at ${TARGET_API_URL:-?}"
  ha_rows() {
    api_get /api/states | python3 -c '
import json, re, sys
OWN = {"update.home_assistant_core_update": ("core", 0), "update.home_assistant_supervisor_update": ("supervisor", 1),
       "update.home_assistant_operating_system_update": ("os", 2)}
rows = []
for e in json.load(sys.stdin):
    eid = str(e.get("entity_id", ""))
    m = re.match(r"^update\.([a-z0-9_]+)$", eid)
    if not m:
        continue
    a = e.get("attributes") or {}
    i, rank = OWN.get(eid, ("update:" + m.group(1), 3))
    have, new = str(a.get("installed_version") or ""), str(a.get("latest_version") or "")
    st = {"on": "update available", "off": "up to date"}.get(e.get("state"), "unknown: " + str(e.get("state")))
    if a.get("in_progress") not in (None, False):
        st = "updating"
    name = str(a.get("title") or a.get("friendly_name") or eid)
    backup = "1" if int(a.get("supported_features") or 0) & 8 else "0"   # UpdateEntityFeature.BACKUP
    rows.append((rank, name.lower(), [i, name, have, new, st, eid, backup]))
for _, _, r in sorted(rows):
    print("\t".join(x.replace("\t", " ").replace("\n", " ") for x in r))
'
  }
  return 0
fi
choose_ssh_target "Home Assistant (its SSH add-on)" "" "22" "root"

# ha_rows -> lines ID<TAB>NAME<TAB>INSTALLED<TAB>AVAILABLE<TAB>STATUS
ha_rows() {
  local out
  out=$(ssh_script <<'REMOTE'
command -v ha >/dev/null 2>&1 || { echo "no ha command here: this is the SSH add-on's job (Terminal & SSH)" >&2; exit 1; }
for w in core os supervisor; do printf '== %s\n' "$w"; ha "$w" info --raw-json 2>/dev/null; echo; done
printf '== addons\n'; ha addons --raw-json 2>/dev/null; echo
REMOTE
) || return 1
  printf '%s\n' "$out" | python3 -c '
import json, re, sys
part, blobs = None, {}
for line in sys.stdin:
    m = re.match(r"^== (\w+)$", line.strip())
    if m:
        part = m.group(1); blobs[part] = ""; continue
    if part:
        blobs[part] += line
def data(name):
    try:
        return json.loads(blobs.get(name, "") or "{}").get("data") or {}
    except ValueError:
        return {}
def row(i, name, d):
    have, new = str(d.get("version") or ""), str(d.get("version_latest") or "")
    st = "update available" if d.get("update_available") else ("up to date" if have else "unknown: no answer")
    print("\t".join(x.replace("\t", " ") for x in (i, name, have, new, st)))
for i, name in (("core", "Home Assistant Core"), ("os", "Home Assistant OS"), ("supervisor", "Supervisor")):
    row(i, name, data(i))
for a in sorted(data("addons").get("addons") or [], key=lambda a: a.get("name", "")):
    slug = str(a.get("slug", ""))
    if re.match(r"^[a-z0-9_]+$", slug):
        row("addon:" + slug, str(a.get("name") or slug), a)
'
}
