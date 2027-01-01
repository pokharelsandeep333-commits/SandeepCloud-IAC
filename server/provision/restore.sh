#!/bin/bash
# Bring a freshly bootstrapped server back from its restic backup. Run by hand, as root:
#   restore.sh [--drill] [--from r2|homelab] sandeepcloud|adblocker|wazuh [SNAPSHOT]
#
# SNAPSHOT defaults to latest. It is looked up once and pinned to its ID, so both restore passes
# (files, then the Nextcloud volume) read the same backup even if a new one lands in between.
#
# --from: which copy to restore. r2 (default) is the nightly one; homelab is the weekly one on the
#   laptop's rest-server, for when R2 is unreachable. It is only reachable over Tailscale, so the
#   snapshot is looked up after joining the tailnet instead of before.
#
# --drill: the old server is still running (fire drill). The copy must not do production work:
#   - Docker containers can't reach anything outside this host (drill-egress.sh, re-applied at
#     every boot), so no mail, no Supabase/Resend/API calls, no image pulls, no Kuma pushes.
#     Images are pulled first, before the block goes on.
#   - The restored ubuntu crontab (wiki sync, Nextcloud cron) is parked, Watchtower and Uptime
#     Kuma don't start, and nothing is published with tailscale serve.
#   - Tailscale joins as <host>-drill with tag:drill, not tag:server. The Cloudflare Tunnel service
#     is masked and tunnel-up.sh refuses to run (marker /var/lib/sandeepcloud-provision/drill).
#   - restic runs with --no-lock, so a read-only R2 token is enough.
#   - The Wazuh agent (same identity) and the backup timers (same repository) stay off.
# Use a fresh VM for a drill, never the live server; delete it and its Tailscale node after.
#
# First fill in what the backup can't hold (server/backup/README.md, "Setting it up"):
#   /etc/restic/r2.env      the R2 repository URL and the bucket-scoped token
#                           (with --from homelab: /etc/restic/homelab.env instead)
#   /etc/restic/password    the restic password
# It then asks for one more key: a Tailscale auth key (one-off, tagged tag:server, tag:aws for
# the Wazuh server, or tag:drill for a drill). The key reaches tailscale through a file in /run that is deleted right after,
# never on a command line.
#
# An app whose image can't be pulled (or a wiki that can't be cloned) is left out, and the end of
# the run says how to add it. Only nextcloud, db, redis and nginx have to be there.
#
# Order: checks, Tailscale, restore files, start the apps, Wazuh agent, backup timers, and a
# list of what's left by hand (DNS, the old Tailscale node).
set -euo pipefail
umask 077

usage() {
  echo "usage: $0 [--drill] [--from r2|homelab] sandeepcloud|adblocker|wazuh [SNAPSHOT]" >&2
  exit 2
}
drill=no
from=r2
while [ $# -gt 0 ]; do
  case "$1" in
    --drill) drill=yes ;;
    --from)
      from="${2:-}"
      [ $# -ge 2 ] && shift
      ;;
    -*) usage ;;
    *) break ;;
  esac
  shift
done
case "$from" in
  r2 | homelab) ;;
  *) usage ;;
esac
[ $# -le 2 ] || usage # an option after the host would otherwise be ignored
host="${1:-}"
snap="${2:-latest}"
case "$snap" in
  -*) usage ;;
esac
started="$(date -u +%FT%TZ)"
# restic: read-only in a drill (no lock files in the repository)
rt=(restic-target "$from")
if [ "$drill" = yes ]; then
  rt+=(--no-lock)
fi
marker_dir=/var/lib/sandeepcloud-provision
case "$host" in
  sandeepcloud | adblocker | wazuh) ;;
  *) usage ;;
esac
if [ "$host" = wazuh ] && { [ "$drill" = yes ] || [ "$from" = homelab ]; }; then
  echo "wazuh: no --drill and no homelab copy, only a normal restore from r2" >&2
  exit 2
fi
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
placeholders() { grep -qE '^[[:space:]]*([^#[:space:]].*)?<' "$1"; }
# pin_snapshot: turn $snap (latest or an ID) into one full snapshot ID of $host. restic ignores
# --host when it gets an ID, and prints [] with exit 0 for an unknown one, so check both here
pin_snapshot() {
  local json found
  json="$("${rt[@]}" snapshots --host "$host" --json "$snap")" || die "can't read the $from repository"
  found="$(python3 -c '
import json, sys
snaps = json.load(sys.stdin) or []
if len(snaps) != 1 or snaps[0]["hostname"] != sys.argv[1]:
    sys.exit(1)
print(snaps[0]["id"], snaps[0]["time"])
' "$host" <<<"$json")" || die "no snapshot of $host matches '$snap' in the $from repository"
  read -r snap snap_time <<<"$found"
  echo "Restoring $host from $from (drill: $drill): snapshot ${snap:0:8}, taken $snap_time."
}

# --- Checks: bootstrapped, keys filled in, repository readable, nothing running yet -----------
step "Checks"
[ -f /var/lib/sandeepcloud-provision/bootstrap.done ] || die "bootstrap.sh hasn't finished (cloud-init status --long)"
[ -f "/etc/restic/$from.env" ] || die "/etc/restic/$from.env is missing"
if placeholders "/etc/restic/$from.env"; then
  die "/etc/restic/$from.env still has <placeholders>"
fi
[ -s /etc/restic/password ] || die "/etc/restic/password is missing or empty"
[ -z "$(docker ps -q)" ] || die "containers are already running: this is for an empty server only"
# A fresh target: leftovers from an earlier run would mix with the restore
[ -z "$(docker volume ls -q)" ] || die "Docker volumes already exist (docker volume ls): start from a fresh server"
[ ! -e /home/ubuntu/sandeepcloud/docker-compose.yml ] || die "/home/ubuntu/sandeepcloud is already there: start from a fresh server"
if [ "$drill" = yes ]; then
  # tailscale status fails while logged out, the normal state of a fresh VM: not an error here
  me="$( (tailscale status --self --peers=false 2>/dev/null || true) | awk 'NR == 1 { print $2 }')"
  [ "$me" != "$host" ] || die "this machine is the live $host Tailscale node: a drill needs a separate VM"
  touch "$marker_dir/drill"
fi
# R2 answers from anywhere, so a wrong key fails here, before the one-off Tailscale key is used
if [ "$from" = r2 ]; then
  pin_snapshot
fi

# --- Tailscale: join as tag:server (a drill as tag:drill). The key file is removed afterwards ---
step "Tailscale"
if tailscale status >/dev/null 2>&1; then
  echo "already connected"
else
  keyfile="$(mktemp -p /run)"
  trap 'rm -f "$keyfile"' EXIT
  ts_name="$host"
  ts_tag=tag:server
  if [ "$host" = wazuh ]; then
    ts_tag=tag:aws # agents may reach it, and it may reach almost nothing
  fi
  if [ "$drill" = yes ]; then
    ts_name="$host-drill"
    ts_tag=tag:drill # its own tag, so the policy can keep it away from the homelab
  fi
  read -rsp "Tailscale auth key (one-off, $ts_tag): " key
  echo
  printf '%s' "$key" >"$keyfile"
  unset key
  tailscale up --auth-key="file:$keyfile" --hostname="$ts_name" --advertise-tags="$ts_tag" \
    --accept-dns=false --ssh
  rm -f "$keyfile"
fi
tailscale ip -4
if [ "$from" = homelab ]; then
  pin_snapshot
fi
# Backups and the wiki sync report to Uptime Kuma by the Ad-Blocker's Tailscale name. Only Tailscale's
# DNS knows that name, and this server doesn't use it (--accept-dns=false), so /etc/hosts has it
if [ "$host" = sandeepcloud ] && [ "$drill" = no ]; then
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
    echo "the Ad-Blocker isn't on the tailnet: add its address and name to /etc/hosts later, or Uptime Kuma hears nothing" >&2
  fi
fi

# --- Files: everything but Docker volumes now; SandeepCloud's Nextcloud volume after compose create
step "Restore files"
# The backup holds the old server's ~/.ssh, whose authorized_keys would replace the key this
# server was built with (cloud-init); keep a copy and merge it back in after the restore
ak=/home/ubuntu/.ssh/authorized_keys
ak_built="$(mktemp -p /run)"
if [ -f "$ak" ]; then
  cp "$ak" "$ak_built"
fi
"${rt[@]}" restore "$snap" --target / --exclude /var/lib/docker/volumes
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
    # Optional: without it only wiki. is empty, so a GitHub or deploy key problem must not stop
    # Nextcloud from coming back. BatchMode and the time limit keep it from waiting on a prompt
    wiki_ok=yes
    if [ ! -d "$wiki/.git" ]; then
      sudo -u ubuntu env GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=15" timeout 300 \
        git clone --quiet git@github.com:pokharelsandeep333-commits/LLM-Wiki.git "$wiki" || wiki_ok=no
    fi
    if [ "$wiki_ok" = no ]; then
      echo "wiki clone failed: going on without it (how to add it later is at the end)" >&2
      # Before the containers start: Docker would create the bind-mount path as root
      install -d -m 0775 -o ubuntu -g ubuntu "$wiki"
    fi

    step "Nextcloud stack"
    cd /home/ubuntu/sandeepcloud
    # Watchtower's registry login (restored) also covers the first pull of the private images
    pull=(docker compose pull --quiet)
    if [ -f watchtower/config/config.json ]; then
      pull=(env DOCKER_CONFIG="$PWD/watchtower/config" "${pull[@]}")
    fi
    missing=()  # apps left out: no image
    services=() # only filled when a pull failed: the apps to start
    if ! "${pull[@]}"; then
      echo "not every image could be pulled: trying them one at a time" >&2
      all="$(docker compose config --services)"
      for s in $all; do
        if [ "$drill" = yes ] && [ "$s" = watchtower ]; then
          continue # doesn't run in a drill
        fi
        if "${pull[@]}" --policy missing "$s"; then
          services+=("$s")
          continue
        fi
        case "$s" in
          nextcloud | db | redis | nginx) die "no image for $s, and Nextcloud can't run without it" ;;
        esac
        echo "no image for $s: going on without it (how to add it later is at the end)" >&2
        missing+=("$s")
      done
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
      # mask refuses to replace a real unit file, and bootstrap.sh installed one: park it first
      tunnel_unit=/etc/systemd/system/cloudflared-tunnel.service
      if [ -f "$tunnel_unit" ] && [ ! -L "$tunnel_unit" ]; then
        mv "$tunnel_unit" "$marker_dir/drill-parked/"
      fi
      systemctl mask cloudflared-tunnel.service
    fi
    if [ ${#services[@]} -gt 0 ]; then
      # --no-deps: nginx depends on every app, and would bring the missing ones back in
      docker compose up --no-start --no-deps "${services[@]}"
    else
      docker compose create
    fi
    "${rt[@]}" restore "$snap" --target / \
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
    if [ ${#services[@]} -gt 0 ]; then
      docker compose up -d --no-deps "${services[@]}"
    elif [ "$drill" = yes ]; then
      docker compose up -d --scale watchtower=0 # it would pull and restart images
    else
      docker compose up -d
    fi
    if [ "$drill" = yes ]; then
      sandeepcloud-drill-egress status || die "the drill's egress block isn't working: stop here and tear down"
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

    ;;

  adblocker)
    step "nginx (config from the repo, certificate from the backup)"
    install -m 0644 "$repo/server/adblocker/nginx/nginx.conf" /etc/nginx/nginx.conf
    install -m 0644 "$repo/server/adblocker/nginx/conf.d/00-adguard-common.conf" /etc/nginx/conf.d/
    install -m 0644 "$repo/server/adblocker/nginx/sites-available/adguard" /etc/nginx/sites-available/
    install -m 0644 "$repo/server/adblocker/nginx/snippets/adblocker-page-headers.conf" /etc/nginx/snippets/
    # The setup page, with the Apple profile signed by the certificate
    bash "$repo/server/adblocker/install-site.sh"
    ln -sfn ../sites-available/adguard /etc/nginx/sites-enabled/adguard
    rm -f /etc/nginx/sites-enabled/default
    # nginx and AdGuard (port 853) only read the certificate when they start or reload, so reload
    # both after each renewal, and sign the Apple profile again
    install -d -m 0755 /etc/letsencrypt/renewal-hooks/deploy
    printf '#!/bin/sh\nsystemctl reload nginx\ndocker kill --signal=HUP adguardhome\n/usr/local/sbin/adblocker-sign-profile\n' \
      >/etc/letsencrypt/renewal-hooks/deploy/reload-nginx
    chmod 0755 /etc/letsencrypt/renewal-hooks/deploy/reload-nginx
    nginx -t
    systemctl reload nginx
    systemctl enable --now certbot.timer

    step "AdGuard Home"
    systemctl daemon-reload
    systemctl enable --now dot-limit.service
    docker compose -f "$repo/server/adblocker/adguardhome/docker-compose.yml" up -d
    if [ "$drill" = no ]; then
      # The dashboard, for the tailnet only. nginx has 443 on every address, so Serve uses 8443
      tailscale serve --bg --https=8443 http://localhost:8080
    fi

    # After AdGuard, and never fatal: DNS matters more than the monitoring
    step "Uptime Kuma"
    if [ "$drill" = yes ]; then
      # It would check the live sites and page Discord. Its files are restored; check them by hand
      echo "drill: not started (data restored in /opt/uptime-kuma/data)"
    else
      kuma_ok=yes
      if [ ! -s /opt/uptime-kuma/data/kuma.db ]; then
        # Started empty, Kuma would offer its first-run setup page and watch nothing
        kuma_ok=no
        echo "no Uptime Kuma data in this backup: not started (what to do is at the end)" >&2
      elif ! docker compose -f "$repo/server/adblocker/uptime-kuma/docker-compose.yml" up -d; then
        kuma_ok=no
        echo "Uptime Kuma didn't start: going on without it (how to start it later is at the end)" >&2
      fi
      # Tailnet only. People, the homelab watcher and SandeepCloud's pushes all use this address
      tailscale serve --bg --https=3443 http://localhost:3001
    fi
    ;;

  wazuh)
    step "Wazuh"
    # create makes the volumes; then the backup's files go over the image's defaults
    wazuh-compose create --quiet-pull
    "${rt[@]}" restore "$snap" --target / \
      --include /var/lib/docker/volumes/wazuh_etc \
      --include /var/lib/docker/volumes/wazuh_api \
      --include /var/lib/docker/volumes/wazuh_logs
    # An unhealthy start must not stop the backups below from being turned on
    wazuh_ok=yes
    bash "$repo/server/wazuh/start.sh" || wazuh_ok=no
    ;;
esac

# --- Wazuh agent: same identity as before if the backup holds it ------------------------------
step "Wazuh agent"
if [ "$drill" = yes ]; then
  echo "drill: left off (the live server's agent uses the same identity)"
elif [ -s /var/ossec/etc/client.keys ]; then
  # An agent that won't start must not stop the backups below from being turned on
  if systemctl enable --now wazuh-agent; then
    echo "started with the restored identity"
  else
    echo "the agent didn't start: journalctl -u wazuh-agent" >&2
  fi
else
  echo "no client.keys in the backup: register this agent on the manager by hand"
fi

# --- Backups: nightly R2 now; the homelab once its env is filled in ---------------------------
step "Backup timers"
if [ "$drill" = yes ]; then
  echo "drill: left off (the live server backs up to the same repository as $host)"
else
  for t in r2 homelab; do
    [ -f "/etc/restic/$t.env" ] || continue # the Wazuh server has no homelab copy
    if placeholders "/etc/restic/$t.env"; then
      echo "$t: fill in /etc/restic/$t.env, then: systemctl enable --now restic-backup-$t.timer"
    else
      systemctl enable --now "restic-backup-$t.timer"
    fi
  done
fi

# --- Beszel agent: resource graphs on the homelab hub. Not worth failing a restore for --------
step "Beszel agent"
beszel_ok=yes
if [ "$drill" = yes ]; then
  echo "drill: left off (the hub watches the live server)"
else
  bash "$repo/server/beszel/install.sh" || beszel_ok=no
fi

step "Running containers"
docker ps --format 'table {{.Names}}\t{{.Status}}'

# What was restored, from where and how long it took. No secrets: IDs, times and image digests
step "Restore record ($marker_dir/restore.info)"
{
  echo "host=$host drill=$drill from=$from"
  echo "snapshot=$snap taken=$snap_time"
  echo "database_dump=${dump:-none}"
  echo "missing_apps=${missing[*]:-none}"
  echo "repo_commit=$(git -c safe.directory="$repo" -C "$repo" rev-parse HEAD)"
  echo "started=$started finished=$(date -u +%FT%TZ)"
  docker ps -q | while read -r c; do
    docker inspect -f '{{.Name}} {{.Config.Image}} {{.Image}}' "$c"
  done
} | tee "$marker_dir/restore.info"

if [ "${wiki_ok:-yes}" = no ]; then
  cat <<EOF

The wiki is missing (wiki. is empty). Once GitHub and the deploy key work:
  sudo -u ubuntu git clone git@github.com:pokharelsandeep333-commits/LLM-Wiki.git $wiki
  docker restart arc-vault
EOF
fi
if [ -n "${missing[*]:-}" ]; then
  scale=""
  if [ "$drill" = yes ]; then
    scale=" --scale watchtower=0"
  fi
  cat <<EOF

Not running, because the image couldn't be pulled: ${missing[*]}
Their sites answer 502 until then. Fix the image or the Docker Hub login, then:
  cd /home/ubuntu/sandeepcloud
  sudo env DOCKER_CONFIG=/home/ubuntu/sandeepcloud/watchtower/config docker compose up -d$scale
EOF
fi
if [ "${kuma_ok:-yes}" = no ]; then
  cat <<EOF

Uptime Kuma isn't running. It needs its data in /opt/uptime-kuma/data (backups from before it
moved to this server don't have it: SandeepCloud's do, in /home/ubuntu/uptime-kuma/data) and its image:
  sudo docker compose -f $repo/server/adblocker/uptime-kuma/docker-compose.yml up -d
EOF
fi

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
if [ "$host" = wazuh ]; then
  cat <<EOF

Restore of wazuh done. Left by hand (envs/aws-wazuh/README.md):
  - Tailscale: delete the old wazuh node, rename this one if it came up as wazuh-1, and give it the
    old node's IPv4 address (Machines, then Edit machine IPv4). The agents connect to that address.
  - Check that every agent is Active: sudo docker exec wazuh-manager /var/ossec/bin/agent_control -l
  - The dashboard starts empty. Older alerts are back as files, in the wazuh_logs volume.
  - Beszel: after changing the IPv4 address, run $repo/server/beszel/install.sh again. Its agent
    listens on the address it found when it started.
  - Hermes: sudo bash $repo/server/hermes/install.sh, then sudo hermes-signin. Its memory and jobs
    are back, its chats and logins aren't.
EOF
  if [ "$beszel_ok" = no ]; then
    echo "  - The Beszel agent didn't install. Try again: sudo bash $repo/server/beszel/install.sh"
  fi
  if [ "$wazuh_ok" = no ]; then
    echo "  - Wazuh isn't healthy yet. Look at it, then run: sudo bash $repo/server/wazuh/start.sh" >&2
    exit 1
  fi
  exit 0
fi
cat <<EOF

Restore of $host done. Left by hand (docs/RUNBOOK-migrate.md):
  - Point the Cloudflare DNS records at this server's public IP (Terraform), then check each site.
  - Tailscale: delete the old $host node, then rename this one if it came up as $host-1.
    Keeping the old server stopped as a way back? Rename its node instead: a deleted node
    can't rejoin when the server starts again.
  - Wazuh: check the agent shows Active on the manager.
  - Beszel: edit this server's Host/IP in the dashboard to $(tailscale ip -4 | head -n 1), so its history stays.
EOF
if [ "$beszel_ok" = no ]; then
  echo "  - The Beszel agent didn't install. Try again: sudo bash $repo/server/beszel/install.sh"
fi
if [ "$host" = sandeepcloud ]; then
  echo "  - Nextcloud: docker exec -u www-data sandeepcloud_nextcloud_1 php occ files:scan --all"
  echo "  - No public IP (homelab VM)? Connect the Cloudflare Tunnel: $repo/server/provision/tunnel-up.sh"
else
  echo "  - Certificate: once dns. points here, run: sudo certbot renew"
  echo "  - Dashboard: https://$(tailscale status --self --peers=false --json | python3 -c 'import json, sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))'):8443 (Tailscale only)"
fi
