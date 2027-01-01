# Infrastructure

Ansible for my machines. User settings live in [.dotfiles](https://github.com/un-definedd/.dotfiles).

| To change | Edit |
|---|---|
| Machines and what runs on them | `inventory/hosts.yml` |
| A service | `roles/<service>/` |
| Passwords and tokens | `ansible-vault edit secrets.yml` |

## Set up

Save the Vault key from Bitwarden in `~/.config/home-server/secrets-key`, then:

```sh
mise trust && mise install && mise run setup
```

## Use

```sh
ansible-playbook site.yml --limit pi --check --diff   # preview
ansible-playbook site.yml --limit pi                  # deploy a machine
ansible-playbook site.yml --tags gatus                # deploy one service
ansible-playbook patch.yml --limit pi                 # update now, reboot if needed
mise run test
```

Machines under `unattended` install system (and Pi-hole) updates every night. Those under `dotfiles_hosts`
also update dotfiles and mise tools. The Pi watches itself and `monitored_hosts`, and sends
problems to Telegram. Healthchecks.io warns if the Pi itself goes silent.

Renovate opens pull requests for new container versions. Merge, pull, then run `site.yml`.

A new machine needs SSH, Python and a sudo user first. `provisioning/` has an optional
cloud-init file and the T3OS installer for that.
