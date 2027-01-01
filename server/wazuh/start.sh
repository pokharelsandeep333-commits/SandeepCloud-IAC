#!/bin/bash
# Start Wazuh, wait until it really works, then publish the dashboard on the tailnet and turn on
# the health check. setup.sh and restore.sh both end here. Needs /opt/wazuh. Safe to re-run.
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "run as root (sudo)" >&2; exit 1; }

# This server doesn't use Tailscale's DNS (--accept-dns=false), so the name that its pushes to
# Uptime Kuma go to needs a line in /etc/hosts
kuma="$(tailscale status --json | python3 -c '
import json, sys
for p in (json.load(sys.stdin).get("Peer") or {}).values():
    name = p["DNSName"].rstrip(".")
    if name.split(".")[0] == "adblocker":
        print(next(ip for ip in p["TailscaleIPs"] if ":" not in ip), name)
')"
if [ -n "$kuma" ]; then
  sed -i '/# uptime-kuma$/d' /etc/hosts
  echo "$kuma # uptime-kuma" >>/etc/hosts
else
  echo "The Ad-Blocker isn't visible on the tailnet, so pushes to Uptime Kuma will fail. Apply the" >&2
  echo "Tailscale policy that lets tag:wazuh reach it, then run this script again." >&2
fi

echo "== Starting Wazuh (the first start downloads about 3 GB)"
wazuh-compose up -d --quiet-pull

echo "== Waiting for it to work (up to 10 minutes)"
ok=no
for _ in $(seq 60); do
  if wazuh-health --check >/dev/null 2>&1; then
    ok=yes
    break
  fi
  sleep 10
done
wazuh-health --check || true
[ "$ok" = yes ] || { echo "Wazuh isn't healthy yet. Look at: wazuh-compose logs --tail 50" >&2; exit 1; }

tailscale serve --bg --https=443 https+insecure://127.0.0.1:10443 >/dev/null
systemctl enable --now wazuh-health.timer
echo "Dashboard (Tailscale only): https://$(tailscale status --self --peers=false --json |
  python3 -c 'import json, sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))')/  user: admin"
