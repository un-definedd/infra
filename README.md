# home-server

Home services and portable coding environments, organized by machine.

## Layout

| Path | Contents |
|---|---|
| [`ansible/`](ansible/README.md) | Separate home and agent inventories, roles, and encrypted home secrets |
| [`provisioning/`](provisioning/cloud-init/README.md) | First-boot cloud-init renderer for fresh Linux hosts and optional [T3OS VPS installer](provisioning/t3os/README.md) |
| [`stacks/pi/`](stacks/pi) | Always-on Pi services: `monitoring`, `unbound`, `gatus`, `homepage`, `stirling-pdf`, `go2rtc` |
| [`stacks/server/`](stacks/server) | Home server Docker stacks (Immich, Jellyfin, Emby, Paperless, Caddy, etc.) |
| [`scripts/`](scripts) | Helper scripts (`stackctl.sh` for the home server) |
| [`legacy/`](legacy) | Retired configs kept for reference (`nginx`, replaced by Caddy) |

## Machines

| Machine | Runs | Managed by |
|---|---|---|
| `pi` (`192.168.1.200`) | Pi-hole, Unbound, Prometheus, Grafana (`grafana`), Alertmanager (Telegram), Gatus (`status`), Homepage (`home`), Stirling PDF (`pdf`), go2rtc live cameras (`cams`), the NVR's page (`nvr`), Tailscale, Caddy | [`ansible/`](ansible/README.md) |
| `server` (`192.168.1.100`) | Media, photos, documents, and heavier stacks in `stacks/server/` | `scripts/stackctl.sh server update` (until moved to Ansible) |

Names such as `grafana` are web addresses below `home_domain`, which is set once in
[`home_hosts.yml`](ansible/inventories/home/group_vars/home_hosts.yml).

For coding machines, see [Agent hosts](ansible/agents.md). Each one uses a local SSH alias and a selection of providers.

Devices get their DNS server from the ISP router's DHCP (`192.168.1.200`). The
router's firmware hides that field, and an ISP update may reset it to
`192.168.1.1`. If Pi-hole then shows almost all queries coming from
`192.168.1.1`, that is why.

Treat everything here as public. The Pi's secrets and camera details live in `ansible/secrets.yml`,
encrypted with Ansible Vault (key stored in Bitwarden): see
[ansible/README.md](ansible/README.md#secrets).
