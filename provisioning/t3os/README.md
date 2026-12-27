# T3OS on a fresh VPS

This unofficial installer adapts [T3OS 0.0.8](https://github.com/pingdotgg/t3os/releases/tag/v0.0.8)
to a dedicated Ubuntu 26.04 x86-64 full VM. The [upstream playbook](https://github.com/pingdotgg/t3os/blob/v0.0.8/setup/PLAYBOOK.md)
excludes rented servers. The [agent profile](../../ansible/agents.md) works independently
of this installer. Other operating systems can skip this directory.

## Who owns what

| Layer | Owner |
|---|---|
| OS packages, services, firewall, SSH, swap, Tailscale, Chrome, agent screens, T3 Code server | T3OS, changed for a VPS by `t3os-vps.sh` |
| Claude Code, Codex, `gh`, bun, Node, pnpm, uv, Go and every other developer CLI | `home/.chezmoidata/tools.yaml` in dotfiles, through mise and [`run agents`](../../ansible/agents.md) |

The installer takes the developer tools and their hourly updater out of the
release. It marks the `claude`, `codex` and `tools` steps of first boot as done
and removes `gh`, Go and Rust from the apt lists. T3OS updates do not run first
boot again, so they do not bring these tools back. Automatic synchronization keeps
them on the newest release that `tools.yaml` allows, every hour.

`tig` comes from apt, because mise has no package for it. Four T3OS extras are
left out: Vite+ and fnm bring a second Node, and OpenCode and Rust are not in
dotfiles. Playwright's own Chromium is absent too, but Google Chrome and the
libraries that Playwright needs stay.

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
agent inventory under `bootstrap_hosts` with `agent_bootstrap_t3code: false`,
because T3OS already installed T3 Code, and with `agent_manage_t3code: true`
and `agent_extra_commands: [t3]`. Then install mise and the developer tools
from the controller:

```bash
cd ../../ansible && ./run agents bootstrap --limit <alias>
```

For hourly updates, add the machine's own SSH key to Codeberg with read access to
both repositories, put the verified codeberg.org host key in its `known_hosts`,
[enroll it](../../ansible/agents.md#enroll-a-host), and run `./audit/install-probe <alias>`
and then `./audit/install-sync <alias>`.

Until that finishes, the machine has no Claude Code, Codex or Node. Complete
provider sign-ins separately on each new machine.

## Existing machines

Use the [upstream update procedure](https://github.com/pingdotgg/t3os/blob/v0.0.8/UPDATING.md)
for upgrades. Copy the new `t3os-vps.sh` to the machine and write out the
release with the VPS changes, which is what NEW means in that procedure:

```bash
sudo bash t3os-vps.sh --stage /var/tmp/t3os-new   # add --kernel if it was installed with it
```

Compare the machine with `/var/tmp/t3os-new/stick/root` instead of the plain
checkout, so that the update keeps the VPS changes and brings no developer tools.
Preserve provider networking, SSH host keys, firewall rules, storage layout,
kernel choice and the local instructions. Keep the live `/etc/t3os/firewall.nft`
if it differs: the staged file opens SSH to the internet, as a first installation
needs, while an existing machine may allow it over Tailscale only. Never rerun this installer as an
upgrade. The original 0.0.6 installer is preserved in this directory's Git history.

### Move a machine from T3OS tools to mise

For a machine installed before the developer tools were taken out. Tool files
that mise did not install make `apply` and automatic synchronization stop, so
pause synchronization first. Running agent sessions keep their open binaries,
but new commands can fail between steps 3 and 4.

1. `sudo systemctl stop agent-sync.timer` on the machine. Push dotfiles, then
   this repository, and run `./audit/install-probe <alias>` from `ansible/`.
2. `systemctl --user disable --now t3os-update-agents.timer`. T3OS updates leave
   a disabled timer alone.
3. Move `claude`, `codex`, `uv`, `uvx`, `delta`, `lazygit`, `just`, `tokei`,
   `cloc` and `yt-dlp` out of `~/.local/bin` into a backup folder, and remove the Vite+ lines from
   `~/.bashrc` and `~/.profile`. They put another bun and Node first. After step
   4, delete `~/.local/share/vite-plus`, `~/.config/vite-plus` and
   `~/.cache/vite-plus`.
4. `./run agents apply --limit <alias> --tags tools`, then repeat with `audit`.
   It also checks which copy a login shell finds.
5. Restart the T3 Code server when no agent is working, open a new session and
   check `type -a claude codex gh bun node`. Then
   `sudo systemctl start agent-sync.timer`.

The apt packages `gh` and `golang-go` can stay. They come
after `~/.local/bin` on `PATH`.
