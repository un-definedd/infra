# Ansible

Sets up a Debian or Raspberry Pi OS machine from scratch, and keeps it that way.
The only thing needed on your laptop is [uv](https://docs.astral.sh/uv/).

```bash
./run set-key                        # once per machine you deploy from
./run site.yml --check --diff        # preview, changes nothing
./run site.yml                       # apply
./run patch.yml                      # back up, patch, reboot if needed, check DNS
```

Add `--limit <machine>` for one machine or `--tags <role>` for one role.

If your SSH key has a passphrase, unlock it once first: `ssh-add`. A new machine
that still uses passwords needs `-k` on the first run, and `sshpass` installed.

## Secrets

Every password and token is in `secrets.yml`, encrypted with Ansible Vault, so
it is committed like any other file. Ansible writes the `.env` files from it.
The only thing to keep is the key, in Bitwarden.

```bash
./run set-key        # paste the key from Bitwarden; asked once per machine
./run edit-secrets   # change a secret, then ./run site.yml and commit
```

- The key is a generated password of 64 letters and numbers. It is saved in
  `~/.config/home-server/secrets-key`, readable only by you.
- Git refuses to commit `secrets.yml` unencrypted. `./run` turns that check on.
- This repository is public and keeps old versions. If the key ever leaks,
  changing the key is not enough: change every secret in the file too.

## What each role does

| Role | Does |
|---|---|
| `base` | Daily security updates. Never reboots by itself; an alert says when to |
| `ssh` | Who can log in, port, no root login, password login on or off |
| `firewall` | ufw, open to the home network only, published Docker ports included |
| `docker` | Docker from Docker's own repository |
| `unbound` | Recursive resolver on `127.0.0.1:5335` |
| `pihole` | Install, settings, local names, blocklists |
| `pihole_backup` | Verified daily backup in `/var/backups/pihole`, kept 30 days |
| `tailscale` | Reach the home network from anywhere |
| `pi_apps` | Lightweight always-on apps on the Pi (`gatus`, `homepage`, `stirling-pdf`) |
| `caddy` | HTTPS addresses for this machine's own pages |
| `monitoring` | The [`stacks/pi/monitoring`](../stacks/pi/monitoring) stack and the DNS/Unbound/Tailscale check |

Pi-hole itself is upgraded by hand: read the release notes, then
`sudo pihole-backup && sudo pihole -up`.

## Add a machine

1. Install Debian or Raspberry Pi OS with SSH and a sudo user, and give it a
   fixed address on the router.
2. Add it to `inventory.yml` under the groups it needs. A machine in no group
   still gets `base`, `ssh` and `firewall`.
3. Create `host_vars/<name>.yml` only for what differs from the defaults, such
   as `ssh_port`. Everything DNS machines share is in `group_vars/dns.yml`.
4. If `ssh_port` is not 22, the first run has to connect on the old port:
   `./run site.yml --limit <name> -e ansible_port=22`

Settings a new DNS machine does not get from here: anything changed only in the
Pi-hole web interface. Restore a backup for those:
`sudo pihole-FTL --teleporter <archive.zip>`

## Turn off SSH passwords

Check that the key works, then set `ssh_password_authentication: false`:

```bash
ssh -o PasswordAuthentication=no pi true && echo key works
```

## Who can log in

`ssh_authorized_keys` in `group_vars/all.yml` lists the public keys every machine
accepts. The private halves stay in Bitwarden, or on the machine they belong to.
Add a line and run `./run site.yml --tags ssh`. To remove a key, set
`state: absent` on it and run the same command before deleting the line.

## Tailscale

Machines in `remote_access` let your Tailscale devices reach the home network.
Only signing in is by hand: the first run prints a link. Then, in the
[admin console](https://login.tailscale.com/admin/machines), approve the route
and turn off key expiry for that machine.

- Tailscale opens every port of the machine to your own Tailscale devices, ahead
  of ufw. Limit that in Tailscale's access rules, not here.
- Pi-hole answers any address it can be reached from on these machines
  (`dns.listeningMode: ALL`). The firewall keeps out everything except the home
  network and Tailscale.
- The Pi also offers itself as an exit node. Approve it in the admin console
  (machine > Edit route settings), then select it on a device when needed.
- To block ads away from home, add the Pi's Tailscale address as a global
  nameserver under DNS in the admin console, with "Override DNS servers" on. If
  the Pi is off, devices connected to Tailscale then have no DNS.

## Web addresses

Machines in `proxy` run a small Caddy for their own pages, listed as
`caddy_sites` in `host_vars`. Each name also needs a line in `pihole_hosts`
(`group_vars/dns.yml`). `cctv` is the NVR, passed on by the Pi. The server keeps its own Caddy, in [`stacks/server/caddy/`](../stacks/server/caddy).
