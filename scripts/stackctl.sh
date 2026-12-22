#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_STACKS="$REPO_ROOT/stacks/server"

usage() {
  echo "Usage: $0 server <update|restart>"
  echo "The Pi is managed by Ansible: see ansible/README.md"
  exit 1
}

[[ $# -eq 2 ]] || usage

host="$1"
action="$2"

case "$host" in
  server) ;;
  *) echo "Invalid host: $host"; usage ;;
esac

case "$action" in
  update|restart) ;;
  *) echo "Invalid action: $action"; usage ;;
esac

command -v docker >/dev/null 2>&1 || {
  echo "Docker is not installed"
  exit 1
}

# homepage and gatus (replaced uptime-kuma) live in stacks/pi/ and are managed by Ansible.
readonly server=(
  authentik
  beszel
  caddy
  cloudcmd
  copyparty
  dozzle
  emby
  glances
  immich
  jellyfin
  joplin
  paperless-ngx
  portainer
  qbittorrent
  stirling_pdf
  syncthing
  vaultvarden
)

echo "Host: $host"
echo "Action: $action"
echo

for service in "${server[@]}"; do
  dir="$SERVER_STACKS/$service"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "Processing: $service"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

  if [[ ! -d "$dir" ]]; then
    echo "Directory not found: $dir — skipping"
    continue
  fi

  (
    cd "$dir"

    if [[ ! -f docker-compose.yml && ! -f compose.yml ]]; then
      echo "No compose file found in $dir — skipping"
      exit 0
    fi

    case "$action" in
      update)
        docker compose pull
        docker compose up -d --force-recreate --remove-orphans
        ;;
      restart)
        docker compose up -d --force-recreate --remove-orphans
        ;;
    esac
  )
done

echo
echo "Running Docker cleanup..."
docker image prune -f >/dev/null
docker container prune -f >/dev/null
echo "Done."
