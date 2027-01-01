#!/bin/bash
# Install or upgrade the Beszel resource agent on this server. Run as root from a checkout of
# this repo, once the server is on the tailnet:
#   sudo ./server/beszel/install.sh
#
# Same on SandeepCloud, the Ad-Blocker and the Wazuh server. Safe to re-run; it restarts only
# the agent and its statistics gateway, never Docker or an app. No secrets: hub-key.pub is the
# hub's public key.
# restore.sh runs it on a rebuilt server. Then set the server's address in the Beszel dashboard.
set -euo pipefail
umask 022

# Same version as the hub (Homelab deploy/beszel/compose.yaml): upgrade the hub first
BESZEL_VERSION=0.21.2
# SHA-256 of beszel-agent_linux_amd64.tar.gz, from the release's checksums file
BESZEL_SHA256=0359a4c3b9d800ba865b2be4081c7f0df8ba29a8c5c0ac76e72f490f28496909

if [ "$(id -u)" -ne 0 ]; then
  echo "run as root (sudo)" >&2
  exit 1
fi
if [ "$(uname -m)" != x86_64 ]; then
  echo "x86_64 only (this is $(uname -m))" >&2
  exit 1
fi
for cmd in curl docker python3 sha256sum tailscale; do
  if ! command -v "$cmd" >/dev/null; then
    echo "missing $cmd: run bootstrap.sh first" >&2
    exit 1
  fi
done
ip="$(tailscale ip -4 | head -n 1)"
here="$(cd "$(dirname "$0")" && pwd)"

if [ "$(/usr/local/bin/beszel-agent -v 2>/dev/null)" != "beszel-agent $BESZEL_VERSION" ]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL -o "$tmp/agent.tar.gz" \
    "https://github.com/henrygd/beszel/releases/download/v$BESZEL_VERSION/beszel-agent_linux_amd64.tar.gz"
  echo "$BESZEL_SHA256  $tmp/agent.tar.gz" | sha256sum -c --quiet -
  tar -xzf "$tmp/agent.tar.gz" -C "$tmp" beszel-agent
  install -m 0755 -o root -g root "$tmp/beszel-agent" /usr/local/bin/beszel-agent
fi

# Members may read the filtered statistics socket, nothing else
getent group beszel-metrics >/dev/null || groupadd --system beszel-metrics

install -d -m 0755 /usr/local/libexec
install -m 0755 "$here/beszel-agent-start.sh" /usr/local/libexec/beszel-agent-start
install -m 0755 "$here/metrics_proxy.py" /usr/local/libexec/beszel-docker-metrics.py
install -d -m 0700 /etc/beszel-agent
install -m 0600 "$here/hub-key.pub" /etc/beszel-agent/key.pub
install -m 0644 "$here/beszel-agent.service" "$here/beszel-docker-metrics.service" \
  "$here/beszel-docker-metrics.socket" /etc/systemd/system/
# The first install on SandeepCloud (2026-10-29) kept these settings in a drop-in
rm -f /etc/systemd/system/beszel-agent.service.d/docker-metrics.conf

systemctl daemon-reload
systemctl enable --now beszel-docker-metrics.socket
systemctl try-restart beszel-docker-metrics.service
systemctl enable beszel-agent.service
systemctl restart beszel-agent.service

for _ in 1 2 3 4 5 6 7 8 9 10; do
  if [ -n "$(ss -H -ltn "src $ip and sport = :45876")" ]; then
    /usr/local/bin/beszel-agent -v
    echo "listening on $ip:45876 (tailnet only)"
    exit 0
  fi
  sleep 1
done
echo "the agent isn't listening on $ip:45876: journalctl -u beszel-agent" >&2
exit 1
