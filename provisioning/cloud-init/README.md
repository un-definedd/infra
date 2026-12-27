# Cloud-init for a fresh Linux host

Renders a `#cloud-config` user-data file for Debian-family cloud images
(Debian, Ubuntu). It prepares a minimal, unprivileged login account ready for
`./run agents bootstrap` without coupling the host to T3OS or any specific
cloud provider.

## Render user-data

Run from `ansible/` on the controller:

```sh
./run agents cloud-init > user-data.yaml
./run agents cloud-init --user dev --key ~/.ssh/id_ed25519.pub > user-data.yaml
```

The renderer validates the username (non-root) and checks the public key with
`ssh-keygen`, stripping any trailing comment.

## What first boot configures

- Creates the non-root user with a locked password, `/bin/bash`, and the chosen
  SSH public key.
- Updates package metadata and installs baseline tools: `python3`, `git`,
  `ca-certificates`, `curl`, `jq`, `unzip`, `tar`, `gzip`, `xz-utils`, and
  `dbus-user-session`.
- Prepends `$HOME/.local/bin` to the top of `~/.bashrc` so noninteractive SSH
  sessions find user-installed tools.
- Enables systemd lingering (`loginctl enable-linger`) so user services stay
  running after logout.

## Next steps

1. Pass `user-data.yaml` as cloud-init user-data when creating the VM, and
   configure a local SSH alias once the host key is verified.
2. Add the alias to `bootstrap_hosts` (in `ansible/inventories/agents/local.yml`
   or `hosts.yml`) and run `./run agents bootstrap --limit <alias>`.
3. See [Agent hosts](../../ansible/agents.md) for the full bootstrap, pairing,
   and ongoing drift workflow.

Hosts provisioned another way (non-Debian distros, bare metal, existing VMs)
can skip this directory as long as they provide a non-root user, Python 3.11+,
`$HOME/.local/bin` on the noninteractive `PATH`, and `dbus-user-session` plus
lingering if running background user services.
