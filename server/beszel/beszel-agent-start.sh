#!/bin/sh
# Start the Beszel agent on this server's own Tailscale IPv4 and nowhere else. The address is
# looked up at every start, so a rebuilt server needs no edit. Not on the tailnet yet: exit, and
# systemd tries again in 10 seconds. It never falls back to listening on every address.
ip="$(tailscale ip -4 2>/dev/null | head -n 1)"
case "$ip" in
  100.*) ;;
  *)
    echo "no Tailscale address yet" >&2
    exit 1
    ;;
esac
LISTEN="$ip:45876" exec /usr/local/bin/beszel-agent
