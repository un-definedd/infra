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
tooling (`mise`, pinned provider CLIs and optionally the T3 Code user service)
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
   - Installs a SHA-256-verified `mise` binary into `~/.local/bin/mise` if absent.
   - Optionally installs the SHA-256-verified `t3` CLI bundle into
     `~/.local/share/t3-releases/` (`agent_bootstrap_t3code: true` by default in
     [group_vars/bootstrap_hosts.yml](inventories/agents/group_vars/bootstrap_hosts.yml)).
   - Installs pinned CLIs for the selected `agent_providers` plus `agent-browser`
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

Add a pinned command to `personal.shared` for both desktop and server, or
`personal.server` for all personal servers. For example, `tool: {version: "1.2.3"}`
uses the command name as its mise package. Set `package` for aliases and
`options` for simple backend options. Use a single version per server command.

1. On Arch, run `chezmoi apply` to update the local profile.
2. Run `./run agents audit --limit t3os --tags tools`, then
   `./run agents apply --limit t3os --tags tools` and repeat the audit.
3. Publish dotfiles before publishing any dependent playbook changes.
   The Pi reads main and reports drift. It does not apply updates.

Missing pins count as changes even if an older executable exists.
The role compares the selected binary to the one found on the SSH PATH.
A shadowed command blocks apply until its PATH precedence is fixed.
Removing a declaration stops management and leaves installed files intact.

## Optional host capabilities

Enable these independently in a host or group. Omit them for a settings-only
and skills-only deployment. See [the inventory](inventories/agents/hosts.yml).

- `agent_personal_tools: true` selects the catalog above. Use
  `agent_host_commands` to exempt commands maintained by native installers.
  These receive presence checks only. For example, the existing VPS owns
  Claude, Codex and GitHub CLI. Provider authentication stays local.
- `agent_mise_packages` maps executable names to pinned mise packages. The
  tools role installs missing versions under the login user and links them into
  `~/.local/bin`. Put that directory on the agent PATH. Keep the mise installs
  when pruning unused versions. Existing commands outside the mise tree
  stop deployment for review. The Go backend needs Go and can download a
  newer toolchain during the build. The host still owns native provider CLIs.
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
Override `agent_dotfiles` and `agent_skill_source` with absolute controller
paths if your checkouts differ. It does not apply the desktop chezmoi profile.

- [Settings](roles/agent_settings/tasks/main.yml) reads
  `.chezmoitemplates/personal/agents.yaml`. Review the Claude status command
  as executable code. Only the named fields travel to a host.
- [Skills](roles/agent_skills/tasks/main.yml) reads `.chezmoidata/skills.yaml`,
  the tracked `dot_agents/skills/` trees, local chezmoi link declarations
  and declared external trees installed in `~/.agents/skills/`. The controller
  must have those sources. Install any missing ones through the dotfiles
  workflow. Unlisted and work-only skills stay off the target.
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

A checked-in [lock](inventories/agents/skills.lock.json) pins relative filenames,
contents and executable bits. Source changes stop a full apply before any
provider settings are changed. Audit sends the digests and link plan only.
After inspecting source changes on the controller, refresh the pins explicitly.

```sh
./run agents lock --check --diff
./run agents lock
git diff -- inventories/agents/skills.lock.json
./run agents audit
```

Review and commit the lock with the corresponding manifest change. It records
hashes only. It cannot restore missing sources. Treat skills as executable
code and keep credentials out of their directories.

Apply stages each approved version under
`~/.local/share/agent-profile/skills/<name>/<digest>`. A relative link in
`~/.agents/skills/` selects the version. Provider links point to that shared
entry. Upgrades switch the link only when the old version is intact.
Existing user copies, edited skills and conflicting links remain local.
Removing a declaration stops future management. Old versions stay on disk
for rollback. No automatic pruning runs.

## Drift monitoring

The Pi runs a daily collection with a dedicated non-login user. Each approved
host answers one fixed SSH command, `report`. Its local, administrator-installed
[probe](audit/report) reads selected data from both Codeberg main branches,
runs Ansible locally in check mode, verifies external skills against the lock,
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
Prometheus directly in that case. A daily sample does not detect an SSH
outage immediately. Drift and stale reports use the silent receiver.

On a separate VPS with the existing root-owned `vps-notify` helper and its
own bot, run `./audit/install-watch pi t3os`. The independent timer checks
Grafana database health over Tailscale every two minutes. Three misses trigger
one notification and the next success triggers recovery. This covers loss of
the Pi, home network or Grafana. It cannot detect a simultaneous VPS outage
or prove that every other Pi service works. No new public listener is needed.

Run `./tests/monitoring` to exercise the collector and watchdog offline.

## Verification

Run `./tests/agents` for an isolated integration test. It copies the playbooks
into a temporary project, uses a disposable HOME and local inventory, and
requires no Vault key. It covers inventory isolation, cloud-init rendering and
validation, bootstrap opt-in guards and local runs, drift metrics reporting and
validation, check mode, a provider subset, updates, idempotence, unmanaged
keys, source pinning and local edits. The tests use stand-in CLIs for optional
installs and a temporary server configuration.
