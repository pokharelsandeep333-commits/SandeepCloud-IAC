#!/bin/bash
# Bring a freshly bootstrapped server back from its restic backup. Run by hand, as root:
#   restore.sh [--drill] sandeepcloud|adblocker [SNAPSHOT]      (SNAPSHOT defaults to latest)
#
# --drill: the old server is still running (fire drill). The copy must not do production work:
#   - Docker containers can't reach anything outside this host (drill-egress.sh, re-applied at
#     every boot), so no mail, no Supabase/Resend/API calls, no image pulls, no Kuma pushes.
#     Images are pulled first, before the block goes on.
#   - The restored ubuntu crontab (wiki sync, Nextcloud cron) is parked, Watchtower and Uptime
#     Kuma don't start, and nothing is published with tailscale serve.
#   - Tailscale joins as <host>-drill; the Cloudflare Tunnel service is masked and tunnel-up.sh
#     refuses to run (marker /var/lib/sandeepcloud-provision/drill).
#   - restic runs with --no-lock, so a read-only R2 token is enough.
#   - The Wazuh agent (same identity) and the backup timers (same repository) stay off.
# Use a fresh VM for a drill, never the live server; delete it and its Tailscale node after.
#
# First fill in what the backup can't hold (server/backup/README.md, "Setting it up"):
#   /etc/restic/r2.env      the R2 repository URL and the bucket-scoped token
#   /etc/restic/password    the restic password
# It then asks for one more key: a Tailscale auth key (one-off, tagged tag:server). The key
# reaches tailscale through a file in /run that is deleted right after, never on a command line.
#
# Order: checks, Tailscale, restore files, start the apps, Wazuh agent, backup timers, and a
# list of what's left by hand (DNS, the old Tailscale node).
set -euo pipefail
umask 077

drill=no
if [ "${1:-}" = --drill ]; then
  drill=yes
  shift
fi
host="${1:-}"
snap="${2:-latest}"
# restic: read-only in a drill (no lock files in the repository)
rt=(restic-target r2)
if [ "$drill" = yes ]; then
  rt+=(--no-lock)
fi
marker_dir=/var/lib/sandeepcloud-provision
case "$host" in
  sandeepcloud | adblocker) ;;
  *)
    echo "usage: $0 [--drill] sandeepcloud|adblocker [SNAPSHOT]" >&2
    exit 2
    ;;
esac
if [ "$(id -u)" -ne 0 ]; then
  echo "run as root (sudo)" >&2
  exit 1
fi
repo="$(cd "$(dirname "$0")/../.." && pwd)"

step() { printf '\n== %s\n' "$*"; }
die() {
  echo "restore: $*" >&2
  exit 1
}
# placeholders FILE: true if a non-comment line still holds a <PLACEHOLDER>
placeholders() { grep -v '^[[:space:]]*#' "$1" | grep -q '<'; }

# --- Checks: bootstrapped, keys filled in, repository readable, nothing running yet -----------
step "Checks"
[ -f /var/lib/sandeepcloud-provision/bootstrap.done ] || die "bootstrap.sh hasn't finished (cloud-init status --long)"
if placeholders /etc/restic/r2.env; then
  die "/etc/restic/r2.env still has <placeholders>"
fi
[ -s /etc/restic/password ] || die "/etc/restic/password is missing or empty"
[ -z "$(docker ps -q)" ] || die "containers are already running: this is for an empty server only"
# A fresh target: leftovers from an earlier run would mix with the restore
[ -z "$(docker volume ls -q)" ] || die "Docker volumes already exist (docker volume ls): start from a fresh server"
[ ! -e /home/ubuntu/sandeepcloud/docker-compose.yml ] || die "/home/ubuntu/sandeepcloud is already there: start from a fresh server"
if [ "$drill" = yes ]; then
  me="$(tailscale status --self --peers=false 2>/dev/null | awk 'NR == 1 { print $2 }')"
  [ "$me" != "$host" ] || die "this machine is the live $host Tailscale node: a drill needs a separate VM"
  touch "$marker_dir/drill"
fi
"${rt[@]}" snapshots --host "$host" --latest 1
echo "Restoring snapshot '$snap' of $host (drill: $drill)."

# --- Tailscale: join as tag:server, with the key read from a file that is removed afterwards ---
step "Tailscale"
if tailscale status >/dev/null 2>&1; then
  echo "already connected"
else
  keyfile="$(mktemp -p /run)"
  trap 'rm -f "$keyfile"' EXIT
  read -rsp "Tailscale auth key (one-off, tag:server): " key
  echo
  printf '%s' "$key" >"$keyfile"
  unset key
  ts_name="$host"
  if [ "$drill" = yes ]; then
    ts_name="$host-drill"
  fi
  tailscale up --auth-key="file:$keyfile" --hostname="$ts_name" --advertise-tags=tag:server \
    --accept-dns=false --ssh
  rm -f "$keyfile"
fi
tailscale ip -4

# --- Files: everything but Docker volumes now; SandeepCloud's Nextcloud volume after compose create
step "Restore files"
# The backup holds the old server's ~/.ssh, whose authorized_keys would replace the key this
# server was built with (cloud-init); keep a copy and merge it back in after the restore
ak=/home/ubuntu/.ssh/authorized_keys
ak_built="$(mktemp -p /run)"
if [ -f "$ak" ]; then
  cp "$ak" "$ak_built"
fi
"${rt[@]}" restore "$snap" --host "$host" --target / --exclude /var/lib/docker/volumes
if [ -s "$ak_built" ] && [ -f "$ak" ]; then
  awk 'NF && !seen[$0]++' "$ak" "$ak_built" >"$ak.new"
  install -m 0600 -o ubuntu -g ubuntu "$ak.new" "$ak"
  rm -f "$ak.new"
  echo "authorized_keys: restored keys plus this server's own"
fi
rm -f "$ak_built"

# restic keeps numeric owners; these groups get a different gid on a new install
for f in /var/ossec/etc/ossec.conf /var/ossec/etc/local_internal_options.conf; do
  if [ -f "$f" ]; then
    chown root:wazuh "$f"
    chmod 0640 "$f"
  fi
done
if [ -f /var/ossec/etc/client.keys ]; then
  chown wazuh:wazuh /var/ossec/etc/client.keys
  chmod 0640 /var/ossec/etc/client.keys
fi
# restic restores the parent folders' owners too: without these the agent can't enter its own
# folders and its start times out
if [ -d /var/ossec/etc ]; then
  chown root:wazuh /var/ossec
  chown wazuh:wazuh /var/ossec/etc
fi

case "$host" in
  sandeepcloud)
    chown ubuntu:crontab /var/spool/cron/crontabs/ubuntu
    chmod 0600 /var/spool/cron/crontabs/ubuntu
    if [ "$drill" = yes ]; then
      # The wiki sync pushes to the live Uptime Kuma and Nextcloud's cron sends mail: park both
      install -d -m 0700 "$marker_dir/drill-parked"
      mv /var/spool/cron/crontabs/ubuntu "$marker_dir/drill-parked/crontab-ubuntu"
      echo "drill: ubuntu's crontab parked in $marker_dir/drill-parked/"
    fi
    chgrp docker /home/ubuntu/sandeepcloud
    # The backup holds the old server's nginx.conf; the repo's copy is the same file plus the
    # tunnel's trusted proxy range, so it goes in before nginx starts
    install -m 0644 -o root -g root "$repo/server/sandeepcloud/nginx.conf" /home/ubuntu/sandeepcloud/nginx.conf

    step "Wiki clone (deploy key ~/.ssh/llm-wiki-deploy and ~/.ssh/config restored)"
    # The repo's sync script replaces the backup's copy (same as nginx.conf above)
    install -m 0775 -o ubuntu -g ubuntu "$repo/server/sandeepcloud/sync-vault.sh" \
      /home/ubuntu/Molecular-Zettelkasten/ec2-deployment/sync-vault.sh
    wiki=/home/ubuntu/Molecular-Zettelkasten/ec2-deployment/LLM-Wiki
    # Before the containers start: Docker would create the bind-mount path as root
    if [ ! -d "$wiki/.git" ]; then
      sudo -u ubuntu git clone --quiet git@github.com:pokharelsandeep333-commits/LLM-Wiki.git "$wiki"
    fi

    step "Nextcloud stack"
    cd /home/ubuntu/sandeepcloud
    # Watchtower's registry login (restored) also covers the first pull of the private images
    if [ -f watchtower/config/config.json ]; then
      DOCKER_CONFIG="$PWD/watchtower/config" docker compose pull --quiet
    else
      docker compose pull --quiet
    fi
    if [ "$drill" = yes ]; then
      step "Drill: block container egress (images are pulled, so nothing needs the internet now)"
      install -m 0755 -o root -g root "$repo/server/provision/drill-egress.sh" /usr/local/sbin/sandeepcloud-drill-egress
      install -m 0644 -o root -g root "$repo/server/provision/sandeepcloud-drill-egress.service" /etc/systemd/system/
      install -d -m 0755 /etc/systemd/system/docker.service.d
      printf '[Service]\nExecStartPost=/usr/local/sbin/sandeepcloud-drill-egress apply\n' \
        >/etc/systemd/system/docker.service.d/sandeepcloud-drill-egress.conf
      systemctl daemon-reload
      systemctl enable --now sandeepcloud-drill-egress.service
      systemctl disable --now cloudflared-tunnel.service 2>/dev/null || true
      systemctl mask cloudflared-tunnel.service
    fi
    docker compose create
    "${rt[@]}" restore "$snap" --host "$host" --target / \
      --include /var/lib/docker/volumes/sandeepcloud_sandeepcloud_data

    docker compose up -d db redis
    for _ in $(seq 60); do
      [ "$(docker inspect -f '{{.State.Health.Status}}' sandeepcloud_db_1)" = healthy ] && break
      sleep 5
    done
    [ "$(docker inspect -f '{{.State.Health.Status}}' sandeepcloud_db_1)" = healthy ] || die "MariaDB isn't healthy"
    # shellcheck disable=SC2012 # dump names are fixed (nextcloud-YYYY-MM-DD.sql.gz)
    dump="$(ls -1t /var/backups/nextcloud/nextcloud-*.sql.gz | head -1)"
    echo "Importing $dump"
    gzip -t "$dump"
    gunzip -c "$dump" | docker exec -i sandeepcloud_db_1 sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mariadb -uroot'
    # The dump (--all-databases) replaced the grant tables; load them
    docker exec sandeepcloud_db_1 sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mariadb -uroot -e "FLUSH PRIVILEGES"'
    # That includes the image's healthcheck user, which now has the old server's password. Point
    # it back at this container's .my-healthcheck.cnf, or MariaDB stays unhealthy. The password
    # only goes through pipes (the image leaves quotes and backslashes out; escaped anyway).
    docker exec -i sandeepcloud_db_1 sh -s <<'EOF'
pw="$(sed -n 's/^password=//p' /var/lib/mysql/.my-healthcheck.cnf | sed "s/[\\\\']/\\\\&/g")"
[ -n "$pw" ] || { echo "no password in .my-healthcheck.cnf" >&2; exit 1; }
for h in localhost 127.0.0.1 ::1; do
  printf "CREATE USER IF NOT EXISTS 'healthcheck'@'%s';\nALTER USER 'healthcheck'@'%s' IDENTIFIED BY '%s';\nGRANT USAGE ON *.* TO 'healthcheck'@'%s';\n" "$h" "$h" "$pw" "$h"
done | MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mariadb -uroot
EOF
    docker exec sandeepcloud_db_1 healthcheck.sh --connect --innodb_initialized ||
      die "MariaDB's healthcheck still fails after the import"
    if [ "$drill" = yes ]; then
      docker compose up -d --scale watchtower=0 # it would pull and restart images
      sandeepcloud-drill-egress status || die "the drill's egress block isn't working: stop here and tear down"
    else
      docker compose up -d
    fi
    # The restored config.php names the old server's proxy network. Point it at Docker's pool
    # (daemon.json). Apache's remoteip in the image already trusts 10.0.0.0/8, so this is tidy-up
    for _ in $(seq 60); do
      docker exec -u www-data sandeepcloud_nextcloud_1 php occ status >/dev/null 2>&1 && break
      sleep 5
    done
    docker exec -u www-data sandeepcloud_nextcloud_1 php occ config:system:set trusted_proxies 0 \
      --value=10.204.0.0/16
    # The backup leaves the thumbnails out, but the imported database still lists them, and
    # Nextcloud answers 500 for a listed one that isn't on disk. Clear the list so it makes new ones
    docker exec -u www-data sandeepcloud_nextcloud_1 php occ preview:cleanup ||
      echo "preview:cleanup failed: run it by hand, or old thumbnails give HTTP 500" >&2

    step "Uptime Kuma"
    if [ "$drill" = yes ]; then
      # It would check the live sites and page Discord. Its files are restored; check them by hand
      echo "drill: not started (data restored in /home/ubuntu/uptime-kuma/data)"
    else
      docker compose -f /home/ubuntu/uptime-kuma/docker-compose.yml up -d
      tailscale serve --bg --tcp=3001 tcp://localhost:3001
      # HTTPS with the tailnet's *.ts.net certificate (2026-11-22). 3001 stays for the homelab watcher's push URL.
      tailscale serve --bg --https=3443 http://localhost:3001
    fi
    ;;

  adblocker)
    step "nginx (config from the repo, certificate and allowlist from the backup)"
    install -m 0644 "$repo/server/adblocker/nginx/nginx.conf" /etc/nginx/nginx.conf
    install -m 0644 "$repo/server/adblocker/nginx/conf.d/00-adguard-common.conf" /etc/nginx/conf.d/
    install -m 0644 "$repo/server/adblocker/nginx/sites-available/adguard" /etc/nginx/sites-available/
    ln -sfn ../sites-available/adguard /etc/nginx/sites-enabled/adguard
    rm -f /etc/nginx/sites-enabled/default
    nginx -t
    systemctl reload nginx
    systemctl enable --now certbot.timer

    step "AdGuard Home"
    docker compose -f "$repo/server/adblocker/adguardhome/docker-compose.yml" up -d
    ;;
esac

# --- Wazuh agent: same identity as before if the backup holds it ------------------------------
step "Wazuh agent"
if [ "$drill" = yes ]; then
  echo "drill: left off (the live server's agent uses the same identity)"
elif [ -s /var/ossec/etc/client.keys ]; then
  systemctl enable --now wazuh-agent
  echo "started with the restored identity"
else
  echo "no client.keys in the backup: register this agent on the manager by hand"
fi

# --- Backups: nightly R2 now; the homelab once its env is filled in ---------------------------
step "Backup timers"
if [ "$drill" = yes ]; then
  echo "drill: left off (the live server backs up to the same repository as $host)"
else
  systemctl enable --now restic-backup-r2.timer
  if placeholders /etc/restic/homelab.env; then
    echo "homelab: fill in /etc/restic/homelab.env, then: systemctl enable --now restic-backup-homelab.timer"
  else
    systemctl enable --now restic-backup-homelab.timer
  fi
fi

step "Running containers"
docker ps --format 'table {{.Names}}\t{{.Status}}'

if [ "$drill" = yes ]; then
  cat <<EOF

Drill restore of $host done. It has no way out: containers can't reach the internet, cron is
parked, Kuma, Watchtower, Wazuh and the backup timers are off, and the tunnel is masked.
DNS still points at the live server, so test this copy over the tailnet:
  curl -sk --resolve <SITE>:443:$(tailscale ip -4 2>/dev/null | head -1) https://<SITE>/
Reboot once and run: sudo sandeepcloud-drill-egress status   (the block must survive it)
Never run tunnel-up.sh here. When done, delete this VM and its Tailscale node ($host-drill).
EOF
  exit 0
fi
cat <<EOF

Restore of $host done. Left by hand (docs/RUNBOOK-migrate.md):
  - Point the Cloudflare DNS records at this server's public IP (Terraform), then check each site.
  - Tailscale: delete the old $host node, then rename this one if it came up as $host-1.
    Keeping the old server stopped as a way back? Rename its node instead: a deleted node
    can't rejoin when the server starts again.
  - Wazuh: check the agent shows Active on the manager.
EOF
if [ "$host" = sandeepcloud ]; then
  echo "  - Nextcloud: docker exec -u www-data sandeepcloud_nextcloud_1 php occ files:scan --all"
  echo "  - No public IP (homelab VM)? Connect the Cloudflare Tunnel: $repo/server/provision/tunnel-up.sh"
fi
