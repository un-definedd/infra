# home-server

Everything that runs at home.

| Machine | Runs | Managed by |
|---|---|---|
| `pi` (192.168.1.200) | Pi-hole, Unbound, Prometheus, Grafana, Alertmanager, Tailscale, Caddy for its own pages | [`ansible/`](ansible/README.md) |
| `server` (192.168.1.100) | The Docker stacks in this repository | `stackctl.sh server update`, by hand for now |

Devices get their DNS server from the ISP router's DHCP, which hands out
`192.168.1.200`. The router's firmware hides that field, and an ISP update may
reset it to `192.168.1.1`. If Pi-hole then shows almost all queries coming from
`192.168.1.1`, that is why.

This repository is public. The Pi's secrets are in `ansible/secrets.yml`,
encrypted, with the key in Bitwarden: see [ansible/README.md](ansible/README.md#secrets).
The server's stacks still use git-ignored `.env` files, each with an
`.example` next to it, until they move to Ansible.
