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
