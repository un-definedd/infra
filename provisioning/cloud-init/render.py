"""Render first-boot user-data for a Debian-family cloud image."""
import argparse
from pathlib import Path
import re
import subprocess

import yaml


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--key", type=Path, default=Path.home() / ".ssh/id_ed25519.pub")
    parser.add_argument("--user", default="dev")
    args = parser.parse_args()
    if not re.fullmatch("[a-z_][a-z0-9_-]{0,30}", args.user) or args.user == "root":
        parser.error("Choose a new, non-root Linux username")
    try:
        lines = args.key.read_text().strip().splitlines()
    except (OSError, UnicodeError):
        parser.error("Cannot read the SSH public key")
    if len(lines) != 1 or not lines[0].startswith(("ssh-", "ecdsa-", "sk-")):
        parser.error("Expected one OpenSSH public key")
    key = " ".join(lines[0].split()[:2])
    if subprocess.run(["ssh-keygen", "-lf", "-"], input=key + "\n", text=True,
                      capture_output=True).returncode:
        parser.error("Invalid SSH public key")

    # Debian's .bashrc returns early for noninteractive SSH commands.
    setup = r'''set -eu
mkdir -p "$HOME/.local/bin"
cd "$HOME"
touch .bashrc
line='export PATH="$HOME/.local/bin:$PATH"'
if ! grep -Fqx "$line" .bashrc; then
  { echo "$line"; cat .bashrc; } > .bashrc.new
  mv .bashrc.new .bashrc
fi'''
    config = {
        "users": ["default", {"name": args.user, "lock_passwd": True,
                              "shell": "/bin/bash", "ssh_authorized_keys": [key]}],
        "package_update": True,
        "packages": ["python3", "git", "ca-certificates", "curl", "jq", "unzip",
                     "tar", "gzip", "xz-utils", "dbus-user-session"],
        "runcmd": [
            ["runuser", "-u", args.user, "--", "bash", "-c", setup],
            ["loginctl", "enable-linger", args.user],
        ],
    }
    print("#cloud-config")
    print(yaml.safe_dump(config, sort_keys=False, width=120), end="")


if __name__ == "__main__":
    main()
