# T3OS on a fresh VPS

This unofficial installer adapts [T3OS 0.0.8](https://github.com/pingdotgg/t3os/releases/tag/v0.0.8)
to a dedicated Ubuntu 26.04 x86-64 full VM. The [upstream playbook](https://github.com/pingdotgg/t3os/blob/v0.0.8/setup/PLAYBOOK.md)
excludes rented servers. The [agent profile](../../ansible/agents.md) works independently
of this installer. Other operating systems can skip this directory.

## Verify the archive on a development machine

Run in this directory as a normal user on Linux with Bash, curl and GNU utilities.

```bash
./t3os-vps.sh --verify-release
./t3os-vps.sh --verify-release --kernel
```

These commands download the pinned release, verify SHA-256, stage the VPS
edits in a temporary directory, check the resulting files and run Bash syntax
checks. They do not test package installation, remote access, boot or recovery.
Test those on a disposable VM before deploying a revised installer.

## First installation

Use an empty machine with a working recovery console, at least 25 GiB free,
a verified login key and a snapshot. The script changes the firewall, switches
SSH to key-only, grants the agent user passwordless sudo, removes snaps, updates
packages and reboots. There is no automatic rollback. Use the distro kernel
unless you deliberately choose the optional kernel.

Copy the script onto that VM, review it, and run the preflight there. Select
the intended non-root login user. For a new user the script copies root's
authorized keys. Check that they grant access only to intended operators.

```bash
sudo bash t3os-vps.sh --user dev --check
```

Only after reviewing the plan, run the same command without `--check` and
answer its confirmation prompt. After reboot, check `sudo t3os-vps status`,
verify connectivity and the background service, and add the SSH alias to the
agent inventory. Apply the portable profile from the controller. Complete
provider sign-ins separately on each new machine.

## Existing machines

Use the [upstream update procedure](https://github.com/pingdotgg/t3os/blob/v0.0.8/UPDATING.md)
for upgrades and compare each change with the installed VPS adaptations.
Preserve provider networking, SSH host keys, firewall rules, storage layout,
kernel choice and the local instructions. Never rerun this installer as an
upgrade. The original 0.0.6 installer is preserved in this directory's Git history.
