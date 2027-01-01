#!/bin/bash
# First install of Wazuh on a fresh server (bootstrap.sh wazuh has run). By hand, as root:
#   sudo /home/ubuntu/SandeepCloud-IAC/server/wazuh/setup.sh
#
# Rebuilding from a backup? Use server/provision/restore.sh wazuh instead: this script would make
# new certificates and passwords.
#
# It asks for a Tailscale auth key, the dashboard password you want, the Discord webhook and
# (optional) the Uptime Kuma push URL. Typed values don't show, and none reaches a command line.
# If it stops halfway, run it again: it skips what's already done.
set -euo pipefail
umask 077

die() {
  echo "setup: $*" >&2
  exit 1
}
[ "$(id -u)" -eq 0 ] || die "run as root (sudo)"
[ -f /var/lib/sandeepcloud-provision/bootstrap.done ] || die "bootstrap.sh hasn't finished (cloud-init status --long)"
here="$(cd "$(dirname "$0")" && pwd)"

echo "== Tailscale"
if tailscale status >/dev/null 2>&1; then
  echo "already connected"
else
  keyfile="$(mktemp -p /run)"
  trap 'rm -f "$keyfile"' EXIT
  read -rsp "Tailscale auth key (one-off, tag:wazuh): " key
  echo
  printf '%s' "$key" >"$keyfile"
  unset key
  tailscale up --auth-key="file:$keyfile" --hostname=wazuh --advertise-tags=tag:wazuh \
    --accept-dns=false --ssh
  rm -f "$keyfile"
fi

echo "== Passwords, certificates and config"
if [ -e /opt/wazuh/.env ]; then
  echo "already made"
else
  # Only characters that mean nothing to sed, JSON and YAML: the images pass it through all three
  while :; do
    read -rsp "Dashboard password for 'admin' (16-64 letters, numbers or . * + _ -): " ADMIN_PASSWORD
    echo
    [[ "$ADMIN_PASSWORD" =~ ^[A-Za-z0-9.*+_-]{16,64}$ ]] || { echo "not allowed: wrong length or character"; continue; }
    read -rsp "The same again: " again
    echo
    [ "$ADMIN_PASSWORD" = "$again" ] && break
    echo "they don't match"
  done
  unset again
  while :; do
    read -rsp "Discord webhook URL: " DISCORD_HOOK
    echo
    DISCORD_HOOK="${DISCORD_HOOK%/slack}"
    [[ "$DISCORD_HOOK" =~ ^https://discord(app)?\.com/api/webhooks/[0-9]+/[A-Za-z0-9_-]+$ ]] && break
    echo "that isn't a Discord webhook URL"
  done
  DISCORD_HOOK="$DISCORD_HOOK/slack"
  ADMIN_PASSWORD="$ADMIN_PASSWORD" DISCORD_HOOK="$DISCORD_HOOK" bash "$here/render.sh"
  unset ADMIN_PASSWORD DISCORD_HOOK
fi

if [ ! -e /opt/wazuh/health.env ]; then
  while :; do
    read -rsp "Uptime Kuma push URL for the health check (Enter to skip): " url
    echo
    url="${url%%\?*}"
    [[ -z "$url" || "$url" =~ ^https://[A-Za-z0-9.:-]+/api/push/[A-Za-z0-9]+$ ]] && break
    echo "that isn't a push URL"
  done
  cat >/opt/wazuh/health.env <<END
# Read by wazuh-health. PUSH_URL: Uptime Kuma push monitor, without the ?status=... part.
PUSH_URL='$url'
# Agents that must be connected (names, separated by spaces). Fill in as each one moves here.
EXPECT_AGENTS=''
END
  unset url
fi

bash "$here/start.sh"

cat <<'END'

Wazuh is set up. Left by hand (envs/aws-wazuh/README.md):
  - Save the dashboard password in Bitwarden, if it isn't there yet.
  - Backups: fill in /etc/restic/r2.env and /etc/restic/password, then make the first one.
END
