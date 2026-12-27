# Agent hosts

Run from this directory on the machine with your dotfiles and SSH access.
Each target needs a normal user, a POSIX home directory, symlink support and
Python 3.11+ (including tomllib). The controller needs uv and SSH. The core profile needs no root
access, package manager, service manager or desktop. Optional package and
plugin tasks require the corresponding CLI on the target.

## Check and apply

```sh
./run agents cloud-init > user-data.yaml
./run agents bootstrap --limit builder
./run agents audit --list-hosts
./run agents audit
./run agents report
ssh pi sudo -n systemctl start agent-drift-audit.service
./run agents apply --limit builder --check --diff
./run agents apply --limit builder
./run agents audit --limit builder
```

Replace `builder` with the inventory name. Audit runs the apply tasks in
Ansible check mode. A changed task predicts a write. Read the reports too.
Missing tools and local overrides are advisory and can appear with zero
changes. A successful audit means the inspection ran. It can still find drift.
Use `--tags settings`, `--tags skills`, `--tags tools` or `--tags t3code` to select one part.

The agent commands skip the home Vault and home roles. `audit` and `apply`
never change SSH, firewalls, service units, system packages, provider logins,
project trust or MCP registrations. `bootstrap` additionally installs user-local
tooling (`mise`, provider CLIs and optionally the T3 Code user service)
for one explicitly enrolled host. Provider authentication and project
dependencies remain separate.

## Bootstrap a new Linux host

For a fresh Debian or Ubuntu VPS (or any Linux VM with cloud-init), you can go
from an empty instance to a ready coding host without T3OS:

1. Render first-boot user-data (see [provisioning/cloud-init](../provisioning/cloud-init/README.md)):

   ```sh
   ./run agents cloud-init --user dev --key ~/.ssh/id_ed25519.pub > /tmp/user-data.yaml
   ```

   Pass that file as cloud-init user-data when creating the machine. On a host
   provisioned without cloud-init, make sure a non-root user has Python 3.11+,
   `~/.local/bin` on its noninteractive `PATH`, and systemd user lingering if
   running background services.

2. Add a local SSH alias (for example `builder`), verify its host key, and
   confirm `ssh -o BatchMode=yes builder whoami` returns the expected user.

3. Enroll the host under `bootstrap_hosts` — either in the gitignored
   `inventories/agents/local.yml` (for private/temporary hosts) or in
   [inventories/agents/hosts.yml](inventories/agents/hosts.yml):

   ```yaml
   bootstrap_hosts:
     hosts:
       builder:
         # Optional overrides:
         # agent_providers: [claude, codex]
         # agent_bootstrap_t3code: false
   ```

4. Run bootstrap against that single alias:

   ```sh
   ./run agents bootstrap --limit builder
   ```

   `bootstrap` refuses any host not listed in `bootstrap_hosts` and refuses
   multi-host runs, so it cannot accidentally touch existing machines like
   `t3os` or home servers. On first run it:
   - Waits for `cloud-init status --wait` when present.
   - Verifies a supported Linux architecture (`x86_64` or `aarch64`) and
     `~/.local/bin` on `PATH`.
   - Installs the newest `mise` into `~/.local/bin/mise` if absent, checked against
     the checksums of its release.
   - Optionally installs the newest stable `t3` CLI bundle, checked the same way, into
     `~/.local/share/t3-releases/` (`agent_bootstrap_t3code: true` by default in
     [group_vars/bootstrap_hosts.yml](inventories/agents/group_vars/bootstrap_hosts.yml)).
   - Installs CLIs for the selected `agent_providers` plus `agent-browser`
     via `mise`, applies agent settings, skills, and T3 Code server preferences.
   - Installs and starts the `t3code.service` user unit without interactive
     pairing (when `agent_bootstrap_t3code: true`).

5. Complete remote access and provider sign-in:
   - Connect T3 Code from the host (for example `t3 up` or `t3 pair --tailscale`)
     or link the environment from your main T3 Code app, then sign into each
     provider in that environment's settings.
   - Keep the alias in `bootstrap_hosts` to retain its tool and service defaults.
     Routine audit and apply skip first-boot tasks. If moving the alias directly
     under `agent_hosts`, carry over `agent_personal_tools: true` and the other
     group defaults you still want.

## Personal Linux tool profile

New bootstrap hosts and the existing VPS consume `home/.chezmoidata/tools.yaml`
from the dotfiles checkout. The role selects `tools.shared`, then
`tools.personal.shared`, then `tools.personal.server`. Desktop and work
entries stay on the controller. Ansible filters disabled providers before
installing any commands. The server needs neither chezmoi nor an age identity.

Add a command to `personal.shared` for both desktop and server, or
`personal.server` for all personal servers. For example, `tool: {version: latest}`
uses the command name as its mise package. Set `package` for aliases and
`options` for simple backend options. Use a single version per server command.

`latest` and partial versions such as `"26"` move by themselves. Each run asks
mise for the newest release they allow, installs it, checks that it starts and
then switches the link. If mise cannot reach a release list, the installed
release stays. A new upstream release therefore counts as drift until the next
hourly synchronization. Going back to older inputs does not undo such a move.
To hold a tool back, set an exact version. Releases that no project and no
running process uses are pruned.

1. On Arch, run `chezmoi apply` to update the local profile.
2. Run `./run agents audit --limit t3os --tags tools`, then
   `./run agents apply --limit t3os --tags tools` and repeat the audit.
3. Publish dotfiles before publishing any dependent playbook changes.
   Synchronized hosts apply it within the hour. The Pi only reports.

Missing releases count as changes even if an older executable exists.
The role compares the selected binary to the one found on the SSH PATH and
in an interactive login shell, which T3 Code terminals use.
A shadowed command blocks apply until its PATH precedence is fixed.
Removing a declaration stops management and leaves installed files intact.

## Optional host capabilities

Enable these independently in a host or group. Omit them for a settings-only
and skills-only deployment. See [the inventory](inventories/agents/hosts.yml).

- `agent_personal_tools: true` selects the catalog above. Use
  `agent_host_commands` to exempt commands maintained by native installers.
  These receive presence checks only. No host needs this at present, T3OS
  machines included. Provider authentication stays local.
- `agent_mise_packages` maps executable names to mise packages with a version. The
  tools role installs missing versions under the login user and links them into
  `~/.local/bin`. Put that directory on the agent PATH. Keep the mise installs
  when pruning unused versions. Existing commands outside the mise tree
  stop deployment for review. Missing packages install together, so the Go
  backend can use the Go version from the same catalog.
- `agent_install_claude_plugins: true` installs missing official plugins that
  are enabled in the personal manifest. Already registered plugins keep their
  activation state. The role does not add custom marketplaces.
- `agent_manage_t3code: true` reads the idle compaction and thread-limit
  settings from `.chezmoidata/t3.yaml` and registers Antigravity when selected.
  Automatic resumption can restart work when limits reset. Existing values
  stay local, including explicit opt-outs. This role assumes an existing T3
  installation using its default data directory. It leaves account credentials,
  device approvals and usage consent alone. Complete [remote sign-in](https://t3.codes/docs/providers-antigravity)
  in the target environment's provider settings. Terminal authentication is separate.

For tools, check mode reports missing commands and planned links. Ansible
skips install commands during a preview. Run a second audit after applying.

## Add a host

1. Configure a local SSH alias for the account running the agents. Verify the
   host key independently and check that `ssh -o BatchMode=yes builder whoami`
   returns the expected user. The runner disables agent forwarding.
2. Add the host under `agent_hosts` in [the inventory](inventories/agents/hosts.yml).
   The SSH alias can differ from the inventory name. Keep private connection
   details out of this public repository.

   ```yaml
   agent_hosts:
     hosts:
       builder:
         ansible_host: my-builder
         agent_providers: [codex, claude]
         agent_extra_commands: [go, gopls]
   ```

3. Preview and apply to the new name using the commands above. By default all
   three providers are selected. Selecting a subset skips the other providers'
   settings and links. The shared skills directory is common to all.
4. Open a fresh agent session to verify the CLI sees the expected preferences.
   A tool may need separate authentication or put its runtime elsewhere.

Group similar hosts under `agent_hosts.children` and put differences in
`inventories/agents/group_vars/` or `inventories/agents/host_vars/`. Keep
OS-specific provisioning in separate plays scoped to a capability group.
An OS without POSIX files or symlinks needs a different deployment adapter.
Adding a provider involves its command in [agents.yml](agents.yml), an
allowlist in the settings role, a config path and parser in the settings
module and, if needed, an entry in the skill link mapping.

## Where the desired state lives

The controller reads selected public manifests from `~/.dotfiles/home`.
Override `agent_dotfiles` with an absolute controller path if your checkout
differs. It does not apply the desktop chezmoi profile.

- [Settings](roles/agent_settings/tasks/main.yml) reads
  `.chezmoitemplates/personal/agents.yaml`. Review the Claude status command
  as executable code. Only the named fields travel to a host.
- [Skills](roles/agent_skills/tasks/main.yml) reads `.chezmoidata/skills.yaml`,
  the tracked `dot_agents/skills/` trees, and local chezmoi link declarations.
  External skills are installed directly on each target via `bun x skills@latest`
  (matching Arch's dotfiles workflow), and tracked local skills sync from
  `.dotfiles`. Unlisted and work-only skills stay off the target.
- [Tools](roles/agent_tools/tasks/main.yml) checks the SSH user's PATH for
  selected provider commands and any host-specific extras.

### Updating preferences

Edit the dotfiles manifest once, then audit and apply. The first apply adds
missing values. Existing values remain local even if they currently match.
For JSON, each subsequent run updates only values that still match the last
write. Codex uses a checksummed block above native TOML tables. Local edits to
that block pause its updates. An existing history table without a persistence
entry needs a manual merge. The report lists these exceptions under `local`.
To hand a local setting over, review and remove just that local key (or the
entire managed block for Codex), then audit again. Changes to the set of
managed fields do not delete old keys.

The target keeps private backups and ownership records under
`~/.local/state/agent-profile/`. A backup mirrors the changed paths relative
to the user's home and may contain secrets. Protect and expire it locally.
For rollback, inspect the backup printed by the run, restore both changed
config files and their corresponding state records, and review any newly
created paths. Changes are atomic per file. Avoid simultaneous config edits.

### Updating skills

Edit `.chezmoidata/skills.yaml` (or tracked local skills under
`home/dot_agents/skills/`) in `.dotfiles`, commit and push, then run
`./run agents apply --tags skills` from any machine with `.dotfiles` and
`home-server` cloned—no local `~/.agents/skills/` copy or lockfile is needed.

- External skills are installed into `~/.agents/skills/<name>` via
  `bun x skills@latest add <repo> --global --yes --copy --agent pi --skill ...`
  when missing, and linked into each selected provider directory (`.claude/skills`,
  `.gemini/config/skills`).
- Tracked local skills from `dot_agents/skills/` are staged under
  `~/.local/share/agent-profile/skills/<name>/<digest>` and linked atomically so
  edits propagate cleanly while preserving any local overrides.
- Removing a declaration stops future management and leaves existing files on
  disk. Any fresh machine with `uv`, SSH access, and clones of `.dotfiles` and
  `home-server` can run `bootstrap`, `audit`, and `apply` without your Arch
  laptop.

## Automatic synchronization

A push to `main` in dotfiles is the approval. Enrolled hosts read it every hour
and converge without the laptop or the Pi. Tool, skill, preference and
`hosts.yml` changes travel this way. Playbooks and modules do not: they stay
root-owned on the host until you run `install-probe` again.

```sh
./audit/install-probe t3os            # after changing playbooks, modules or audit/
./audit/install-sync t3os             # once per host, then again if its PATH changes
ssh t3os sudo -n systemctl start agent-sync.service    # do not wait for the hour
ssh t3os journalctl -u agent-sync -n 30
```

Each run checks first and stops when nothing differs. Otherwise it applies and
requires a clean second check. If either step fails it applies the last inputs
that worked, using the same roles, so local edits are left alone. A failing
revision gets three attempts, one per run. After that the host stays on the
previous version until you push a new commit or remove
`/var/lib/agent-sync/failed.json`.

- A rollback restores managed settings, local skills and tool versions. A tool
  or external skill that the failed revision installed for the first time stays
  on disk, like any other removed declaration.
- Provider CLIs listed in `agent_host_commands` keep their own updater.
- The service runs as the login user without sudo and can write only to that
  home directory. Tools and the status line are still code that later runs as
  that user. Anyone who can push to dotfiles `main` controls the host, so
  protect the Codeberg account and its keys accordingly.
- `gt` finds no keyring on a server, so sign in with
  `gt auth login --host codeberg.org --with-token --credential-store file`. The
  token goes into a file that only the login user can read, like those of `gh`,
  Claude and Codex. A keyring would not add protection: without a desktop login,
  its password would have to sit on the same disk to unlock it.
- mise updates itself every day at 04:00 India time through `mise-update.timer`,
  which `install-sync` also sets up. It verifies the signature of each release.
  Check with `journalctl -u mise-update`.
- Pause with `sudo systemctl disable --now agent-sync.timer`. The Pi reports a
  stopped host after three hours.

A new server needs a direct entry under `agent_hosts.hosts` on `main`, then the
[probe and enrollment](#enroll-a-host) and `install-sync`. It needs read access to both
repositories. The Arch desktop and work machines keep using chezmoi.

## Drift monitoring

The Pi runs an hourly collection with a dedicated non-login user. Each approved
host answers one fixed SSH command, `report`. Its local, administrator-installed
[probe](audit/report) reads selected data from both Codeberg main branches,
runs Ansible locally in check mode, checks declared skills and provider links,
and returns numeric metrics. No downloaded playbook or inventory plugin runs.
The probe uses the development user's existing Git access and checks their
local files. A compromised host can misreport its own state.

The Pi key is bound to its tailnet source address and a forced command with
forwarding and PTY disabled. The collector rejects unexpected labels, partial
responses and duplicate counters. Only the systemd publishing steps run as
root. The collector has no sudo, Docker group or repository credentials.
Manual reports print to stdout. To refresh the fleet use the service instead
of the former `--push`, which could overwrite all hosts with a partial report.

### Enroll a host

Use a verified admin SSH alias on the controller. Both machines need Tailscale.
The agent needs noninteractive read access to both Codeberg repositories,
Python with venv support and sudo for installation. Use a direct entry under
`agent_hosts.hosts` with explicit agent options. The probe rejects connection
overrides and templated inventory values. Copy the desired bootstrap group
defaults into the permanent entry before removing a bootstrap alias.

1. Set `agent_audit_targets` in the Pi host variables to the complete alias list.
2. Prepare the identity and enroll each machine. Review the local checkout
   before installing code. Reinstall the probe when changing playbooks,
   Python modules, callbacks or the metrics parser.

```sh
./run site.yml --tags audit_identity --limit pi
./audit/install-probe t3os
./audit/enroll pi t3os
./run site.yml --tags monitoring --limit pi
ssh pi sudo -n systemctl start agent-drift-audit.service
ssh pi 'cat /var/lib/node_exporter/textfile/agent*.prom'
```

Enrollment tests the report and verifies rejection of an arbitrary command.
When rotating keys, revoke the old line in authorized_keys after verifying
the replacement. Remove retired aliases from both the expected list and the
remote authorized keys. Re-enroll after a change of tailnet address.

### Alert paths

The [rules](../stacks/pi/monitoring/prometheus/alert.rules) check missing
reports, collector failures, stale data, Telegram errors and Alertmanager
availability. A Telegram outage can prevent its own notification. Check
Prometheus directly in that case. Collection is hourly, so failed and unreachable
hosts alert after two bad samples in a row. Drift and stale reports use the
silent receiver.

On a separate VPS with the existing root-owned `vps-notify` helper and its
own bot, run `./audit/install-watch pi t3os`. The independent timer checks
Grafana database health over Tailscale every two minutes. Three misses trigger
one notification and the next success triggers recovery. This covers loss of
the Pi, home network or Grafana. It cannot detect a simultaneous VPS outage
or prove that every other Pi service works. No new public listener is needed.

Run `./tests/monitoring` to exercise the collector, watchdog and
synchronization states offline.

## Verification

Run `./tests/sync` to break a revision partway through the real roles in a
disposable HOME and check that the previous one returns.

Run `./tests/agents` for an isolated integration test. It copies the playbooks
into a temporary project, uses a disposable HOME and local inventory, and
requires no Vault key. It covers inventory isolation, cloud-init rendering and
validation, bootstrap opt-in guards and local runs, drift metrics reporting and
validation, check mode, a provider subset, updates, idempotence, unmanaged
keys, `bun x skills` installs, and local edits. The tests use stand-in CLIs for optional
installs and a temporary server configuration.
