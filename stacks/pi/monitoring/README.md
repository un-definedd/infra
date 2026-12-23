# Monitoring

Prometheus, Grafana and Alertmanager for the Pi. Based on
[maxandersen/internet-monitoring](https://github.com/maxandersen/internet-monitoring).

Deploy with `ansible/run site.yml --tags monitoring`. Do not run
`docker compose up` in a clone: Ansible writes `.env` and the Alertmanager config
next to the deployed copy in `/opt/home-server/internet-monitoring`.

| Dashboard | Shows |
|---|---|
| DNS health | Pi-hole and Unbound status, refused devices, last backup |
| Pi-hole & Network | Query totals, which device asks for which domain and whether it was blocked, network devices |
| Internet connection | Test websites, speed test |
| Pi hardware | The machine: CPU, memory, disk, network |

Grafana is at `http://<host>:3000`. Prometheus and Alertmanager are not published;
query them through Grafana's Explore page.

- Test websites: `prometheus/pinghosts.yaml`
- Alerts: `prometheus/alert.rules`
- Image versions: `docker-compose.yml`

Alerts are sent from the Pi, so they cannot report that the Pi itself is off.
