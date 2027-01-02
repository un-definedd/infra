#!/usr/bin/env bash
# Turns a running Ubuntu 26.04 server (a VPS) into a t3os machine, without its installer.
# Unofficial. t3os: https://github.com/pingdotgg/t3os
#
#   bash t3os-vps.sh --verify-release    test upstream patches in a temporary folder
#   sudo bash t3os-vps.sh --check        only look, change nothing
#   sudo bash t3os-vps.sh                install (asks first, reboots at the end)
#   sudo t3os-vps status                 how far it is
#   sudo t3os-vps close-ssh              allow SSH only over Tailscale, once that works
#   sudo bash t3os-vps.sh --stage DIR    write the changed release to DIR, to compare during an update
#
# Options:
#   --user NAME       login user that the agents run as. Default: the user who ran sudo.
#                     As root, a missing user is created with root's SSH keys.
#   --hostname NAME   default: keep the current name
#   --tailscale-key-file FILE
#                     join your tailnet with the auth key in FILE. SSH then closes to the internet
#   --t3-channel NAME T3 Code's stable (default) or nightly releases
#   --kernel          also install Linux 7.3 from Ubuntu 26.10, as t3os does on PCs
#   --yes             do not ask
#
# It downloads one fixed t3os release, checks its hash, copies the same files that the
# installer copies, and then runs t3os's own first-boot script. What it does differently:
#   - no disk changes: no LVM and no separate /home. Swap is a file
#   - your network settings, SSH host keys and passwords stay as they are
#   - no Wi-Fi setup and no hardware watchdog
#   - Ubuntu's own kernel stays, unless you use --kernel
#   - no "install completed" ping to the t3os project
#   - no developer tools (Claude Code, Codex, gh, node, bun, uv, Go, Rust...) and no updater
#     for them. They come from dotfiles through mise, with ansible-playbook site.yml
#   - private addresses get no special access on the internet interface
set -Eeuo pipefail
umask 022

# Renovate updates these two lines together.
RELEASE=v0.0.9
SHA256=63e9c5e9b88e728c9fe035f71e848f36e03e580a5d42b3c0cc5e0dc1bbd74627
VERSION=${RELEASE#v}
URL=https://github.com/pingdotgg/t3os/releases/download/$RELEASE/t3os.tar.gz
STATE=/var/lib/t3os
SRC=/usr/local/share/t3os-vps # the changed release, for the part after the reboot
SELF=/usr/local/sbin/t3os-vps
FIREWALL=/etc/t3os/firewall.nft

say() { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
fail() {
  printf 'STOPPED: %s\n' "$*" >&2
  exit 1
}
trap 'echo "STOPPED: line $LINENO failed: $BASH_COMMAND. Fix it and run this again." >&2' ERR

# ------------------------------------------------------------ after the reboot

status() {
  local text
  [[ -d $STATE ]] || {
    echo "t3os is not installed."
    return 1
  }
  text=$(sed -n 's/^  t3os: //p' /etc/issue.d/t3os.issue 2>/dev/null || true)
  echo "First boot: ${text:-not started}"
  if [[ ! -e $STATE/done ]]; then
    echo "It is still working. Follow it with: sudo journalctl -fu t3os-firstboot"
  elif [[ -e $STATE/vps-finished ]]; then
    echo "Agent screens: set up"
    if [[ $text == ready:* ]]; then
      echo "Everything is done. Check it with: t3os doctor"
    else
      echo "It works, but something is missing (see above). To install what is missing, give an agent"
      echo "the output of: t3os doctor"
    fi
  else
    echo "Agent screens: $(systemctl is-active t3os-vps-finish.service || true)"
    echo "Log: sudo journalctl -u t3os-vps-finish"
  fi
  if grep -q 'set public_tcp .*elements' "$FIREWALL"; then
    echo "SSH: open to the internet. Once this server is on your tailnet, run: sudo t3os-vps close-ssh"
  else
    echo "SSH: only over Tailscale"
  fi
}

on_tailnet() {
  tailscale status --json 2>/dev/null |
    python3 -c 'import json, sys; s = json.load(sys.stdin); sys.exit(s["BackendState"] != "Running" or not s["Self"]["Online"])' 2>/dev/null
}

# Tailscale is then the only way in, next to the provider's console.
close_ssh() {
  local new
  on_tailnet || fail "this server is not on your tailnet. Run: sudo tailscale up"
  new=$(mktemp)
  sed -E '/^ *set public_tcp /s/ elements = \{[^}]*\}//' "$FIREWALL" >"$new"
  nft -c -f "$new" || fail "the new firewall rules do not load. Nothing was changed"
  install -m 644 "$new" "$FIREWALL"
  rm "$new"
  systemctl reload t3os-firewall.service
  rm -f "$STATE/close-ssh"
  echo "SSH now works only over Tailscale: ssh $(. /etc/t3os/settings && echo "$T3OS_USER")@$(tailscale ip -4)"
  echo "Turn off key expiry for this machine, or you lose access when its key expires:"
  echo "https://login.tailscale.com/admin/machines"
}

# t3os sets up the agent screens from another computer, with stick/desktop.sh over SSH.
# Here that script runs on the server itself, with an `ssh` that runs the command locally.
finish() {
  local user uid home shim
  # shellcheck source=/dev/null
  . /etc/t3os/settings
  user=$T3OS_USER
  uid=$(id -u "$user")
  home=$(getent passwd "$user" | cut -d: -f6)
  shim=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '$shim'" EXIT
  cat >"$shim/ssh" <<'EOF'
#!/bin/bash
# ssh [-o option]... host command... : runs the command here, as sshd would.
while [[ ${1:-} == -o ]]; do shift 2; done
shift
cd ~ || exit
exec /bin/bash -c ". ~/.bashrc
$*"
EOF
  chmod 755 "$shim" "$shim/ssh"
  for _ in $(seq 60); do
    [[ ! -S /run/user/$uid/bus ]] || break
    sleep 1
  done
  runuser -u "$user" -- env -i HOME="$home" USER="$user" LOGNAME="$user" SHELL=/bin/bash LANG=C.UTF-8 \
    XDG_RUNTIME_DIR="/run/user/$uid" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
    PATH="$shim:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    bash "$SRC/stick/desktop.sh" localhost
  touch "$STATE/vps-finished"
  echo "t3os-vps: everything is set up"
}

# --------------------------------------------------------------------- options

user='' hostname='' stage='' tailscale_key='' channel=stable kernel=0 yes=0 check=0 verify=0
while (($#)); do
  case $1 in
    status)
      status || exit 1
      exit
      ;;
    finish)
      finish
      exit
      ;;
    close-ssh)
      close_ssh
      exit
      ;;
    --tailscale-key-file)
      tailscale_key=${2:?--tailscale-key-file needs a file}
      shift
      ;;
    --t3-channel)
      channel=${2:?--t3-channel needs a name}
      shift
      ;;
    --user)
      user=${2:?--user needs a name}
      shift
      ;;
    --hostname)
      hostname=${2:?--hostname needs a name}
      shift
      ;;
    --kernel) kernel=1 ;;
    --yes) yes=1 ;;
    --check) check=1 ;;
    --verify-release) verify=1 ;;
    --stage)
      stage=${2:?--stage needs a folder}
      shift
      ;;
    -h | --help)
      sed -n '2,/^set -E/{/^set -E/d;s/^# \{0,1\}//;p}' "$0"
      exit
      ;;
    *) fail "unknown option $1. See --help" ;;
  esac
  shift
done

# What the installer turns on, without Wi-Fi and the hardware watchdog. They are for PCs.
services=(t3os-firstboot.service net-watchdog.timer chrony-wait.service cpu-performance.service
  t3os-kernel-check.service t3os-firewall.service t3os-vm-power-key.service)

# The SSH ports to keep open, and the interfaces that lead to the internet.
detect_network() {
  sshd -t || fail "cannot validate the current SSH configuration"
  mapfile -t ports < <(sshd -T 2>/dev/null | awk '$1 == "port" { print $2 }' | sort -un)
  # With socket activation, the port can also come from ssh.socket.
  mapfile -t -O "${#ports[@]}" ports < <(systemctl show -p Listen --value ssh.socket 2>/dev/null | { grep -oE ':[0-9]+ ' || true; } | tr -d ': ' | sort -un)
  mapfile -t ports < <(printf '%s\n' 22 "${ports[@]}" | grep -E '^[0-9]+$' | sort -un)
  mapfile -t uplinks < <({
    ip -o route show default
    ip -6 -o route show default
  } 2>/dev/null |
    { grep -oP '\bdev \K[a-zA-Z0-9_.-]+' || true; } | sort -u)
  ((${#uplinks[@]})) || fail "there is no default route, so the internet interface is unknown"
}

prepare_release() {
  say "Downloading t3os $VERSION"
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  curl -fsSL --retry 5 --retry-all-errors -o "$work/t3os.tar.gz" "$URL"
  echo "$SHA256  $work/t3os.tar.gz" | sha256sum -c --quiet || fail "the download has the wrong checksum"
  tar xzf "$work/t3os.tar.gz" -C "$work" --no-same-owner
  t=$work/t3os
  root=$t/stick/root

  # --------------------------------------------------------- changes for a server

  # Fails when the release does not have the text, so a change can never be lost silently.
  edit() { # <file> <text that must be there> <sed expression>
    grep -qF -- "$2" "$1" || fail "t3os changed ${1#"$t"/}. This script does not fit it"
    sed -i "$3" "$1"
  }
  # The server keeps all of its own SSH host keys.
  edit "$root/etc/ssh/sshd_config.d/00-t3os.conf" 'HostKey ' '/^HostKey /d; /^# The build.s host key/d'
  cat >"$root/etc/ssh/sshd_config.d/00-local-hardening.conf" <<'EOF'
# Agents run code from strangers. Keep them from using SSH to reach further.
PermitRootLogin no
X11Forwarding no
AllowAgentForwarding no
AllowTcpForwarding local
AllowStreamLocalForwarding local
PermitTunnel no
EOF
  # A provider can pause a VM for longer than 30 s. The watchdog would then reset it.
  edit "$root/etc/systemd/system.conf.d/90-t3os.conf" 'RuntimeWatchdogSec' '/WatchdogSec/d; /^# Reboot the box/d'
  edit "$root/etc/t3os/firewall.nft" 'elements = { 22 } }' "s/elements = { 22 } }/elements = { $(
    IFS=,
    echo "${ports[*]}"
  ) } }/"
  # Strangers can share the provider's network, also with private addresses. Containers and a
  # separate private interface keep their access.
  local wan
  wan=$(printf '"%s", ' "${uplinks[@]}")
  edit "$root/etc/t3os/firewall.nft" '    ip saddr @private4 accept' "s/^    ip saddr @private4 accept/    iifname != { ${wan%, } } ip saddr @private4 accept/"
  edit "$root/etc/t3os/firewall.nft" '    ip6 saddr @private6 accept' "s/^    ip6 saddr @private6 accept/    iifname != { ${wan%, } } ip6 saddr @private6 accept/"
  own_tools
  edit "$root/etc/t3os/AGENTS.md" 'on the computer that they used for the setup' 's/ on the computer that they used for the setup/ on this server/'
  cat >>"$root/etc/t3os/AGENTS.md" <<EOF
- This is a rented server (VPS). t3os was put on a running Ubuntu with \`t3os-vps\`, not with its installer. So there is no LVM, \`/home\` is on the root disk, and there is no Wi-Fi and no hardware watchdog. This is not a fault.
- Developer tools and their versions come from the user's dotfiles (\`home/.chezmoidata/tools.yaml\`) through mise. Do not install or update them with apt, npm or an install script. For a tool that one project needs, use its \`mise.toml\`. For any other, ask your user to add it to the dotfiles.
- On the internet interface, private addresses are refused like all others. Use Tailscale to reach a port.
- Do not change \`/etc/netplan\`, the SSH settings or the firewall without a yes from your user. A mistake there locks everybody out.
EOF
  # Some providers start the kernel without GRUB. First boot would then try again forever.
  edit "$root/usr/local/sbin/t3os-firstboot" '  update-grub' 's/^  update-grub$/  ! command -v update-grub >\/dev\/null || update-grub/'
  if ((kernel == 0)); then
    # linux-base is always installed, so first boot installs nothing here.
    edit "$root/usr/local/lib/t3os/packages.sh" 'kernel_package=linux-image' 's/^kernel_package=.*/kernel_package=linux-base/'
    rm "$root/etc/apt/sources.list.d/t3os-kernel.sources" "$root/etc/apt/preferences.d/t3os-kernel" \
      "$root/etc/apt/apt.conf.d/52t3os-kernel"
  fi

  # What build.sh adds to root/.
  share=$root/usr/local/share/t3os
  mkdir -p "$share/guide"
  cp "$t/stick/install-linux-user.sh" "$share/"
  cp "$t/bin/t3os-doctor" "$root/usr/local/bin/"
  while read -r _ file _; do
    file=${file%%#*}
    mkdir -p "$share/guide/$(dirname "$file")"
    cp "$t/$file" "$share/guide/$file"
  done < <(echo "- docs/guide.txt" && grep -v '^#' "$t/docs/guide.txt")
  chmod -R u=rwX,go=rX "$t"
  chmod 755 "$root"/usr/local/{bin,sbin}/* "$root"/usr/local/lib/t3os/{console,panel,release} \
    "$root/etc/networkd-dispatcher/routable.d/50-t3os-wifi-powersave" "$root/etc/update-motd.d/01-t3os"
}

# Developer tools belong to dotfiles and mise. Take them out of the release, so that neither
# first boot nor a later t3os-desktop-setup brings a second copy.
own_tools() {
  local boot=$root/usr/local/sbin/t3os-firstboot lib=$root/usr/local/lib/t3os/packages.sh
  edit "$lib" 'base_packages=(git gh git-lfs' 's/^base_packages=(git gh git-lfs/base_packages=(git tig git-lfs/'
  edit "$lib" 'sqlite3 golang-go avahi-daemon' 's/sqlite3 golang-go avahi-daemon/sqlite3 avahi-daemon/'
  edit "$boot" '  add_github_source' '/^  add_github_source$/d'
  edit "$root/etc/apt/apt.conf.d/53t3os-apps" 'site=cli.github.com' '/site=cli.github.com/d; s/Chrome, the GitHub CLI and Tailscale/Chrome and Tailscale/'
  edit "$root/usr/local/sbin/t3os-desktop-setup" 'install "${rust_packages[@]}"' '/^# Installing Ubuntu.s Rust removes rustup/d; /rust_packages/d'
  # Playwright's own step for these needs npx, and that arrives later.
  edit "$boot" 'install "${base_packages[@]}"' 's/install "${base_packages\[@\]}"/install "${base_packages[@]}" "${browser_packages[@]}"/'
  edit "$boot" ' && systemctl --user enable --now t3os-update-agents.timer' 's/ && systemctl --user enable --now t3os-update-agents.timer//'
  rm "$root/etc/systemd/user/t3os-update-agents.service" "$root/etc/systemd/user/t3os-update-agents.timer" \
    "$root/usr/local/bin/t3os-update-agents"
  edit "$t/bin/t3os-doctor" 'return WARN, f"hourly CLI updates are off.' 's/return WARN, f"hourly CLI updates are off.*/return SKIP, "Claude Code and Codex are updated with mise"/'
  edit "$t/bin/t3os-doctor" '"build": ["go", "cargo"]' 's/"build": \["go", "cargo"\]/"build": ["go"]/'
  edit "$root/etc/t3os/AGENTS.md" 'If a tool is missing, install it: `sudo apt-get install -y <package>`.' 's/If a tool is missing, install it: /If a system package is missing, install it: /'
  # The agent screens need no `claude` command, only its entry for the desktop MCP server.
  edit "$t/stick/desktop.sh" 'claude mcp add --scope user desktop' "s|^r .*claude mcp add --scope user desktop.*|r 'python3 -' <\"\$here/claude-mcp.py\"|"
  edit "$t/stick/desktop.sh" 'claude mcp get desktop' '/claude mcp get desktop/d'
  cat >"$t/stick/claude-mcp.py" <<'EOF'
import json, os
from pathlib import Path

path = Path.home() / ".claude.json"
data = json.loads(path.read_text()) if path.exists() else {}
data.setdefault("mcpServers", {})["desktop"] = {
    "type": "stdio",
    "command": "/usr/bin/python3",
    "args": ["/usr/local/lib/t3os/desktop_mcp.py"],
    "env": {},
}
new = path.with_name(".claude.json.t3os")
with os.fdopen(os.open(new, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as file:
    json.dump(data, file, indent=2)
os.replace(new, path)
print("claude desktop MCP: ok")
EOF
}

# Exercise the release-specific edits without root, apt or contact with a target.
if ((verify)); then
  ports=(22 2222) uplinks=(eth0 ens3)
  prepare_release
  grep -qx "version=$VERSION" "$t/VERSION"
  grep -Fq 'elements = { 22,2222 }' "$root/etc/t3os/firewall.nft"
  grep -Fq 'iifname != { "eth0", "ens3" } ip saddr @private4 accept' "$root/etc/t3os/firewall.nft"
  grep -Fq 'iifname != { "eth0", "ens3" } ip6 saddr @private6 accept' "$root/etc/t3os/firewall.nft"
  # Nothing that still runs may install or update a developer tool.
  if grep -rnE 'update-agents\.timer|cli\.github\.com' "$root/etc" "$root/usr/local/sbin" ||
    grep -nE '^ *(add_github_source|.*rust_packages)' "$root/usr/local/sbin/"* ||
    grep -nE 'claude mcp' "$t/stick/desktop.sh"; then
    fail "a developer tool is still part of the release"
  fi
  (
    # shellcheck source=/dev/null disable=SC2154
    . "$root/usr/local/lib/t3os/packages.sh"
    for package in "${base_packages[@]}"; do
      [[ $package != @(gh|golang*|nodejs|npm|cargo|rustc) ]] || fail "$package is still in base_packages"
    done
    ((${#browser_packages[@]}))
  )
  for name in claude codex tools; do
    grep -qE "^ *(try_)?step $name " "$root/usr/local/sbin/t3os-firstboot" || fail "first boot has no step $name to skip"
  done
  HOME=$work python3 "$t/stick/claude-mcp.py"
  HOME=$work python3 "$t/stick/claude-mcp.py"
  grep -q desktop_mcp.py "$work/.claude.json"
  python3 - "$t/bin/t3os-doctor" <<'EOF'
import ast, sys

ast.parse(open(sys.argv[1]).read())
EOF
  # A service that a new release turns on must be turned on here, or be one that a server skips.
  for name in $(sed -n '/systemctl enable/,/[^\\]$/p' "$t/stick/late.sh" | grep -oE '[a-z0-9-]+\.(service|timer)'); do
    [[ " ${services[*]} t3os-wifi.service hw-watchdog-load.service " == *" $name "* ]] ||
      fail "t3os now turns on $name. Add it to services, or skip it here"
  done
  grep -Fq '>/etc/issue.d/t3os.issue' "$root/usr/local/lib/t3os/console" || fail "the status text moved"
  grep -qE '^ *set public_tcp .* elements = \{[^}]*\}' "$root/etc/t3os/firewall.nft" || fail "close-ssh no longer fits the firewall"
  grep -Fq 'key=/etc/t3os/tailscale-authkey' "$root/usr/local/sbin/t3os-tailscale-join" || fail "the Tailscale key file moved"
  grep -Fq 'This is a rented server' "$root/etc/t3os/AGENTS.md"
  grep -Fq '|| update-grub' "$root/usr/local/sbin/t3os-firstboot"
  if grep -Eq '^HostKey ' "$root/etc/ssh/sshd_config.d/00-t3os.conf" ||
    grep -q WatchdogSec "$root/etc/systemd/system.conf.d/90-t3os.conf"; then
    fail "VPS-specific settings did not apply"
  fi
  if ((kernel == 0)); then
    grep -qx 'kernel_package=linux-base' "$root/usr/local/lib/t3os/packages.sh"
  else
    grep -q '^kernel_package=linux-image' "$root/usr/local/lib/t3os/packages.sh"
  fi
  bash -n "$root/usr/local/sbin/t3os-firstboot"
  bash -n "$root/usr/local/sbin/t3os-desktop-setup"
  bash -n "$root/usr/local/lib/t3os/packages.sh"
  bash -n "$t/stick/desktop.sh"
  echo "Verified t3os $VERSION archive and VPS patches (kernel=$kernel)."
  exit 0
fi

# ------------------------------------------------------- checks, changes nothing

((EUID == 0)) || fail "run it with sudo"
# shellcheck source=/dev/null
os=$(. /etc/os-release && echo "$ID $VERSION_ID") # in a subshell, because that file sets VERSION too
[[ $os == "ubuntu 26.04" ]] || fail "this needs Ubuntu 26.04, and this is $os"
[[ $(uname -m) == x86_64 ]] || fail "t3os needs an Intel or AMD processor, and this is $(uname -m)"
[[ -d /run/systemd/system ]] || fail "systemd is not running here"
if systemd-detect-virt --quiet --container && [[ ${T3OS_VPS_TEST:-} != 1 ]]; then
  fail "this is a container. t3os needs a real machine or a full VM (KVM)"
fi
if [[ -n $stage ]]; then
  [[ ! -e $stage ]] || fail "$stage already exists"
  detect_network
  prepare_release
  cp -R "$t" "$stage"
  echo "Wrote t3os $VERSION with the changes for this server to $stage. Nothing was installed."
  exit 0
fi
[[ ! -e $STATE/done ]] || {
  status
  fail "t3os is already installed here"
}

user=${user:-${SUDO_USER:-}}
[[ -n $user && $user != root ]] || fail "name the user that agents run as, for example: --user dev"
[[ $user =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || fail "'$user' is not a valid user name"
new_user=0
if id "$user" &>/dev/null; then
  (($(id -u "$user") >= 1000)) || fail "$user is a system user. Use another name"
  keys=$(getent passwd "$user" | cut -d: -f6)/.ssh/authorized_keys
else
  new_user=1
  keys=/root/.ssh/authorized_keys
fi
# Password login ends, so without a working key nobody gets in again.
ssh-keygen -lf "$keys" &>/dev/null ||
  fail "there is no SSH key in $keys, and t3os turns off password login. On your own computer run: ssh-copy-id $( ((new_user)) && echo root || echo "$user")@<this server>"

[[ $channel == @(stable|nightly) ]] || fail "--t3-channel is stable or nightly"
[[ -z $tailscale_key ]] || grep -q '^tskey-auth-' "$tailscale_key" || fail "$tailscale_key has no Tailscale auth key (tskey-auth-...)"

hostname=${hostname:-$(hostname -s)}
hostname=${hostname,,}
[[ $hostname =~ ^[a-z0-9]([a-z0-9-]{0,40}[a-z0-9])?$ ]] || fail "'$hostname' is not a valid host name. Use --hostname with a-z, 0-9 and -"

detect_network

ram=$(awk '/^MemTotal/ { print int($2 / 1048576 + 0.99) }' /proc/meminfo)
free=$(($(df --output=avail -B1 / | tail -n 1) / 1073741824))
disk=$(($(df --output=size -B1 / | tail -n 1) / 1073741824))
((ram >= 7)) || warn "this server has $ram GB of RAM. t3os asks for 8 GB"
((free >= 25)) || fail "only $free GB of disk are free. This needs 25 GB"

swap=0
if [[ -z $(swapon --show --noheadings) && $(findmnt -no FSTYPE /) == @(ext4|xfs) ]]; then
  # The rule of t3os: 32 GB or the RAM, but at most an eighth of the disk.
  swap=$((ram > 32 ? ram : 32))
  ((swap <= disk / 8)) || swap=$((disk / 8))
  ((free - swap >= 20)) || swap=$((free - 20))
fi

open=$(ss -Hltun | awk '$5 !~ /^(127\.|\[::1\])/ { n = split($5, a, ":"); print $1 "/" a[n] }' | sort -u |
  grep -vE "^tcp/($(
    IFS='|'
    echo "${ports[*]}"
  ))\$|^udp/(68|546|5353|41641)\$" | paste -sd' ' || true)

cat <<EOF

t3os $VERSION on this server
  User for agents:   $user$( ((new_user)) && echo " (new, with root's SSH keys)")
  Host name:         $hostname
  SSH:               keys only, port ${ports[*]}
  Firewall:          the internet reaches only $([[ -n $tailscale_key ]] && echo "Tailscale, and SSH until Tailscale works" || echo "SSH and Tailscale"). ufw is turned off
  T3 Code:           $channel releases
  Developer tools:   none. Install them with ansible-playbook site.yml afterwards
  Swap:              $( ((swap > 0)) && echo "a new $swap GB file" || echo "stays as it is")
  Kernel:            $( ((kernel)) && echo "Linux 7.3 from Ubuntu 26.10" || echo "Ubuntu's own")
  Memory and disk:   $ram GB RAM, $free of $disk GB free

What you should know:
  - Agents get full control: $user can use sudo without a password.
  - snapd and all snaps are removed. All packages are updated.
  - Password login over SSH ends. It still works on the provider's VNC console.
  - The server reboots at the end. There is no uninstall.
EOF
[[ -z $open ]] || printf '  - These open ports will be closed to the internet: %s\n' "$open"
echo
((check == 0)) || {
  echo "Only checked. Nothing was changed."
  exit 0
}
if ((yes == 0)); then
  { read -rp "Type yes to install: " answer </dev/tty; } 2>/dev/null || fail "there is no terminal to ask you. Use --yes"
  [[ $answer == yes ]] || fail "you did not type yes. Nothing was changed"
fi

# ------------------------------------------------------------- get the release

say "Installing what the first steps need"
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
apt=(apt-get -y -o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
"${apt[@]}" update
# The Ubuntu Server ISO has these. The small image of a provider may not.
"${apt[@]}" install ca-certificates curl nftables chrony iproute2 iputils-ping pciutils e2fsprogs kbd python3 \
  sudo dbus-user-session needrestart unattended-upgrades networkd-dispatcher tar rsync zstd strace linux-perf less nano lsof

prepare_release

# ----------------------------------------------------------- the user, and swap

say "Preparing the user $user"
if ((new_user)); then
  id "$user" &>/dev/null || adduser --disabled-password --gecos "" "$user"
  home=$(getent passwd "$user" | cut -d: -f6)
  install -d -m 700 -o "$user" -g "$user" "$home/.ssh"
  install -m 600 -o "$user" -g "$user" "$keys" "$home/.ssh/authorized_keys"
fi
home=$(getent passwd "$user" | cut -d: -f6)
[[ $home == /home/$user ]] || fail "t3os needs the home folder /home/$user, and $user has $home"
usermod -aG sudo "$user"
usermod -s /bin/bash "$user"
[[ -e $home/.bashrc ]] || install -m 644 -o "$user" -g "$user" /etc/skel/.bashrc "$home/.bashrc"
echo "$user ALL=(ALL) NOPASSWD:ALL" >"$work/sudoers"
visudo -cqf "$work/sudoers"
install -m 440 "$work/sudoers" /etc/sudoers.d/90-t3os

if ((swap > 0)) && [[ ! -e /swapfile ]]; then
  say "Making $swap GB of swap"
  fallocate -l "${swap}G" /swapfile
  chmod 600 /swapfile
  mkswap /swapfile >/dev/null
  if swapon /swapfile; then
    echo '/swapfile none swap sw 0 0' >>/etc/fstab
  else
    warn "swap does not work here. Going on without it"
    rm -f /swapfile
  fi
fi

# ----------------------------------------------------------------- copy it in

say "Copying the t3os files"
mkdir -p "$STATE"
if [[ ! -e $STATE/before-t3os.tar.gz ]]; then
  # Your versions of the files that this replaces.
  (cd "$root" && find . -type f -printf '%P\n') | while read -r f; do [[ ! -e /$f ]] || echo "$f"; done >"$work/replaced"
  tar czf "$work/before.tar.gz" -C / -T "$work/replaced"
  mv "$work/before.tar.gz" "$STATE/before-t3os.tar.gz"
fi
cp -R --no-preserve=ownership "$root/." /
rm -rf "$SRC"
mkdir -p "$SRC"
cp -R --no-preserve=ownership "$t/stick" "$t/bin" "$SRC/"
[[ $(readlink -f "$0") == "$SELF" ]] || install -m 755 "$0" "$SELF"

build=vps-$(date -u +%Y%m%d-%H%M%S)
echo "$build" >/etc/t3os/build-id
cat >/etc/t3os/settings <<EOF
T3OS_USER=$user
T3OS_HOSTNAME=$hostname
T3OS_HOSTNAME_PREFIX=t3os
T3CODE_CHANNEL=$channel
T3OS_INSTALL_PING=0
T3OS_LOCK_PASSWORD=0
EOF
if [[ -n $tailscale_key ]]; then
  install -m 600 "$tailscale_key" /etc/t3os/tailscale-authkey
  touch /etc/t3os/tailscale-tags "$STATE/close-ssh" # the tags file tells first boot to expect a join
fi
if [[ ! -e $STATE/history.jsonl ]]; then
  commit=$(sed -n 's/^commit=//p' "$t/VERSION")
  printf '{"time":"%s","kind":"install","version":"%s","stage":"alpha","commit":"%s","modified":true,"build":"%s","by":"t3os-vps"}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$VERSION" "$commit" "$build" >"$STATE/history.jsonl"
fi
touch "$STATE/storage.done"                                 # its storage step needs the disk layout of the installer
touch "$STATE"/{claude,codex,tools}.done "$STATE/tools.log" # dotfiles and mise own these

cat >/etc/systemd/system/t3os-vps-finish.service <<EOF
[Unit]
Description=t3os on a VPS: set up the agent screens after first boot
Wants=network-online.target
After=network-online.target user@$(id -u "$user").service
ConditionPathExists=$STATE/done
ConditionPathExists=!$STATE/vps-finished
StartLimitIntervalSec=1h
StartLimitBurst=5

[Service]
Type=oneshot
ExecStart=$SELF finish
TimeoutStartSec=20min
Restart=on-failure
RestartSec=60

[Install]
WantedBy=multi-user.target
EOF

# Only when the install got a Tailscale key. It is a unit of its own, so that no other
# step can hold it up. It tries until the server is on the tailnet, as you could not get
# in before that.
cat >/etc/systemd/system/t3os-vps-close-ssh.service <<EOF
[Unit]
Description=t3os on a VPS: close SSH to the internet once Tailscale works
After=tailscaled.service t3os-firewall.service
ConditionPathExists=$STATE/close-ssh
StartLimitIntervalSec=0

[Service]
Type=oneshot
ExecStart=$SELF close-ssh
Restart=on-failure
RestartSec=30

[Install]
WantedBy=multi-user.target
EOF

# ------------------------------------------------------- firewall, SSH, services

say "Turning on the firewall and key-only SSH"
nft -c -f /etc/t3os/firewall.nft || fail "the firewall rules do not load here. SSH and ufw are unchanged"
systemctl daemon-reload
systemctl enable t3os-firewall.service
systemctl restart t3os-firewall.service
if command -v ufw >/dev/null; then ufw --force disable; fi
sshd -t || {
  rm -f /etc/ssh/sshd_config.d/00-{t3os,local-hardening}.conf
  fail "sshd refuses the new settings. They were removed"
}
systemctl try-reload-or-restart ssh.service || true

systemctl enable "${services[@]}" t3os-vps-finish.service t3os-vps-close-ssh.service
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target
systemctl mask tmp.mount # from the next start, /tmp is on the disk and not in RAM
/usr/local/lib/t3os/console "first boot pending"
sync

say "Starting t3os's own setup. It takes 10 to 30 minutes and ends with a reboot"
systemctl start --no-block t3os-firstboot.service
cat <<EOF
It runs in the background, so you can disconnect at any time. After the reboot:
  ssh $user@<this server>
  sudo t3os-vps status
With a Tailscale key, connect by its Tailscale name instead, as the internet can no longer reach SSH.
Then install the developer tools from your own computer. Run ansible-playbook site.yml --limit vps
EOF
[[ ! -t 1 ]] || {
  echo "Following the log. Ctrl+C stops only this view."
  exec journalctl -n 0 -o cat -fu t3os-firstboot.service
}
