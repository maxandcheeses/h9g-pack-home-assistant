# home-assistant

An h9g playbook pack: Home Assistant OS: recovery when it won't boot (unblock, logs).

Its playbooks are folders with a `playbook.json` (h9g's docs/STANDARD.md
§15) for Home Assistant hosts (`"for": ["haos"]`): rows in their action menu
(`a`) in the live view.

- `recovery`: diagnose a stuck boot, unblock it (force-unmount the share
  Supervisor is stuck reading), the Supervisor log, add-on states, reload a
  mount, restart Core. It connects to the HAOS host shell (the host's
  address, or `HA_HOST`'s when set; `HA_OS_SSH_PORT` 22222, `HA_OS_SSH_USER` root), which still answers
  when Supervisor and the SSH add-on are down.

## Installing

h9g's live view offers it: `:packs` lists `home-assistant` as available, and `n` on
that row shows its review at the commit h9g was tested with and trusts it
once you confirm. Any other commit: `n` on the packs table with this
repository's URL and a tag, branch or commit. To check it yourself first:

```bash
git clone <this repository's URL> && cd h9g-pack-home-assistant
git log -p                                            # what you are about to trust
python3 -m homelab_cli.lint --pack home-assistant   # in h9g's checkout: static checks; never runs it
```

## What it can reach

Pack playbooks run in h9g's container with this checkout and h9g's `lib/`
read-only. They get only the settings listed in `homelab-pack.json` (`env`).
To reach your hosts over ssh they need your keys: set `"packs": true` on the
`~/.ssh` mount in your h9g `runtime.json` (`h9g info` shows where).

Settings a host has under its own name (`NAS_STACKS_DIR` for a host named
`nas`) can't be listed in advance, so they don't reach the pack: name hosts
after their platform (`unraid`, `pve`) or set the playbook's input.
