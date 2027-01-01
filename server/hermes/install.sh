#!/bin/bash
# Installs Hermes Agent (Nous Research) on the Wazuh server, as its own user. By hand, as root:
#   sudo /home/ubuntu/SandeepCloud-IAC/server/hermes/install.sh
# Then sign in (Telegram, web app password, model): sudo hermes-signin
#
# What it changes: the user "hermes" with full sudo, Hermes in /home/hermes/.hermes, a boot service
# (hermes-gateway), and the alert reader and its job's script. It opens no port. Safe to run again.
#
# Full sudo is a deliberate choice: whoever controls Hermes controls this server. The guards are in
# README.md.
set -euo pipefail

# The release, its commit, and the checksum of the installer at that commit
VERSION=v1.1.2
COMMIT=d8778557d325ba4ad5c7da02ec9717c7e7b72e66
INSTALLER_SHA256=3ed57075cda8a8301b3f39347852db0dbaad6fdd9c2f3c92c8719fd7b93cb084
PORT=9120

die() {
  echo "hermes install: $*" >&2
  exit 1
}
[ "$(id -u)" -eq 0 ] || die "run as root (sudo)"
here="$(cd "$(dirname "$0")" && pwd)"
home=/home/hermes
hermes="$home/.local/bin/hermes"
as_hermes() { (cd "$home" && sudo -u hermes -H env PATH="$home/.local/bin:/usr/local/bin:/usr/bin:/bin" "$@") }

name="$(tailscale status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))')"
[[ "$name" =~ ^[a-z0-9.-]+\.ts\.net$ ]] || die "can't read this server's Tailscale name"

echo "== User"
id hermes >/dev/null 2>&1 || useradd --create-home --shell /bin/bash --comment "Hermes Agent" hermes
chmod 0750 "$home"

echo "== Hermes $VERSION"
if [ -x "$hermes" ]; then
  echo "already installed ('hermes update' moves it to a newer release)"
else
  # Node.js needs libatomic
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq libatomic1 git curl >/dev/null
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL "https://raw.githubusercontent.com/NousResearch/hermes-agent/$COMMIT/scripts/install.sh" -o "$tmp/install.sh"
  echo "$INSTALLER_SHA256  $tmp/install.sh" | sha256sum --check --quiet || die "the installer isn't the one that was checked"
  chmod 0755 "$tmp" "$tmp/install.sh"
  # The build needs up to about 3 GB. The limit keeps it from taking memory away from Wazuh.
  systemd-run --quiet --pipe --wait --collect --uid=hermes --gid=hermes --working-directory="$home" \
    --setenv=HOME="$home" --setenv=USER=hermes --setenv=SHELL=/bin/bash \
    --property=MemoryMax=4G --property=OOMScoreAdjust=800 --property=Nice=10 \
    bash "$tmp/install.sh" --commit "$COMMIT" --non-interactive --skip-browser --skip-computer-use \
    --no-gateway-service
fi

echo "== Full sudo"
printf '# Hermes Agent: full sudo, on purpose (server/hermes/README.md)\nhermes ALL=(ALL:ALL) NOPASSWD: ALL\n' >/etc/sudoers.d/.hermes.new
chmod 0440 /etc/sudoers.d/.hermes.new
visudo -cqf /etc/sudoers.d/.hermes.new || die "bad sudoers file"
mv /etc/sudoers.d/.hermes.new /etc/sudoers.d/hermes

echo "== Alert reader, jobs and working folder"
install -m 0755 "$here/wazuh-alerts.py" /usr/local/sbin/hermes-wazuh-alerts
install -m 0755 "$here/signin.sh" /usr/local/sbin/hermes-signin
install -d -m 0755 /usr/local/share/hermes-wazuh
install -m 0644 "$here/prompts/new-alerts.txt" /usr/local/share/hermes-wazuh/
install -d -m 0700 /var/lib/hermes-wazuh
install -d -m 0750 -o hermes -g hermes "$home/soc" "$home/.hermes/scripts"
install -m 0644 -o hermes -g hermes "$here/agent-rules.md" "$home/soc/AGENTS.md"
printf '#!/bin/bash\nexec sudo -n /usr/local/sbin/hermes-wazuh-alerts new\n' >"$home/.hermes/scripts/wazuh-new.sh"
chown hermes:hermes "$home/.hermes/scripts/wazuh-new.sh"

echo "== Settings"
set_() { as_hermes "$hermes" config set "$1" "$2" >/dev/null || die "couldn't set $1"; }
set_ timezone America/Chicago
set_ terminal.cwd "$home/soc"
# Commands on Hermes's danger list: a model decides, and asks in the chat when it isn't sure (the
# owner's choice; "manual" always asks). Jobs that run alone can't get a yes, so they're refused
set_ approvals.mode smart
set_ approvals.cron_mode deny
set_ approvals.unattended_mode deny
# Jobs read text that attackers can write, so they get no tools. "todo" stays: it touches nothing, and
# an empty list could mean "the defaults". The chat keeps every tool
as_hermes "$hermes" tools disable --platform cron web browser terminal file code_execution vision image_gen \
  tts skills memory session_search connections clarify delegation cronjob computer_use mobile_device >/dev/null
# Replying to an alert message continues from it
set_ cron.mirror_delivery true
# The web app: loopback only, Tailscale Serve in front. public_url is what turns its login on
set_ webapp.enabled true
set_ webapp.host 127.0.0.1
set_ webapp.port "$PORT"
set_ webapp.public_url "https://$name:$PORT"

echo "== Web page"
[ -s "$home/.hermes/hermes-agent/apps/desktop/dist-webapp/index.html" ] ||
  systemd-run --quiet --pipe --wait --collect --uid=hermes --gid=hermes --working-directory="$home" \
    --setenv=HOME="$home" --setenv=PATH="$home/.local/bin:/usr/local/bin:/usr/bin:/bin" \
    --property=MemoryMax=4G --property=OOMScoreAdjust=800 --property=Nice=10 "$hermes" webapp --build-only

echo "== Boot service"
# As hermes, through its own sudo: run by root, the service gets another name
as_hermes sudo -n env HERMES_HOME="$home/.hermes" "$hermes" gateway install --system --run-as-user hermes --no-start-now --start-on-login
install -d -m 0755 /etc/systemd/system/hermes-gateway.service.d
cat >/etc/systemd/system/hermes-gateway.service.d/10-limits.conf <<'END'
# If memory runs out, Hermes goes before Wazuh does
[Service]
MemoryMax=4G
OOMScoreAdjust=500
END
systemctl daemon-reload
# The step above ran as root and leaves a few files of root's in there
chown -R hermes:hermes "$home/.hermes"

echo
echo "Hermes is installed. Next: sudo hermes-signin"
