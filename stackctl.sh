#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'

usage() {
  echo "Usage: $0 <server|pi> <update|restart>"
  exit 1
}

[[ $# -eq 2 ]] || usage

host="$1"
action="$2"

case "$host" in
  server|pi) ;;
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

readonly server=(
  # authentik
  # beszel
  # caddy
  # cloudcmd
  # copyparty
  # dozzle
  # emby
  # glances
  # homepage
  # immich
  # jellyfin
  # joplin
  paperless-ngx
  portainer
  qbittorrent
  secrets
  stirling_pdf
  syncthing
  uptime-kuma
  vaultvarden
)

readonly pi=(
  internet_monitoring
)

declare -n services="$host"

echo "Host: $host"
echo "Action: $action"
echo

for service in "${services[@]}"; do
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "Processing: $service"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

  if [[ ! -d "$service" ]]; then
    echo "Directory not found: $service — skipping"
    continue
  fi

  (
    cd "$service"

    if [[ ! -f docker-compose.yml && ! -f compose.yml ]]; then
      echo "No compose file found in $service — skipping"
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
