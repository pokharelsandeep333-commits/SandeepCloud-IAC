#!/bin/bash
# Fire-drill guard: Docker containers on this host can't open connections to
# anything outside its own Docker networks. A restored copy of SandeepCloud then
# can't send mail (Resend), call Supabase or other APIs, pull images, push to the
# live Uptime Kuma or page anyone. Replies to inbound connections still work, so
# the sites can be tested over the tailnet. The host itself (Tailscale, apt,
# restic, git) is not affected.
#
# Installed only by restore.sh --drill, as /usr/local/sbin/sandeepcloud-drill-egress
# (root-owned: a root unit must not run a script the ubuntu user can edit). It is
# applied again at every boot before Docker starts (sandeepcloud-drill-egress.service)
# and after every Docker start (docker.service drop-in).
#
#   sandeepcloud-drill-egress apply    add the rules (idempotent)
#   sandeepcloud-drill-egress status   show the rules and prove a container can't get out
#   sandeepcloud-drill-egress remove   take the rules out (a drill VM is deleted instead)
#
# How: a chain jumped to first from DOCKER-USER, which Docker evaluates before its own
# FORWARD rules and never edits. IPv4 only: daemon.json gives containers no IPv6.
set -euo pipefail

chain=SC-DRILL-EGRESS
ipt() { iptables -w "$@"; }

apply() {
  ipt -N DOCKER-USER 2>/dev/null || true # exists before Docker's first start too
  ipt -N "$chain" 2>/dev/null || true
  ipt -F "$chain"
  ipt -A "$chain" -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN # replies to inbound tests
  ipt -A "$chain" -o docker0 -j RETURN                                  # into a container
  ipt -A "$chain" -o br-+ -j RETURN
  ipt -A "$chain" -i docker0 -j DROP # out of a container, to anywhere else
  ipt -A "$chain" -i br-+ -j DROP
  while ipt -D DOCKER-USER -j "$chain" 2>/dev/null; do :; done
  ipt -I DOCKER-USER 1 -j "$chain"
  echo "drill egress block applied"
}

status() {
  echo "== DOCKER-USER"
  ipt -S DOCKER-USER
  echo "== $chain"
  ipt -L "$chain" -v -n
  [ "$(ipt -S DOCKER-USER | sed -n 2p)" = "-A DOCKER-USER -j $chain" ] ||
    { echo "FAIL: $chain is not the first rule of DOCKER-USER" >&2; return 1; }
  ipt -S FORWARD | grep -qx -- '-A FORWARD -j DOCKER-USER' ||
    echo "note: FORWARD doesn't jump to DOCKER-USER yet (Docker not started?)"
  # Live proof from a running container that has curl (Nextcloud's does)
  local c=sandeepcloud_nextcloud_1
  if [ "$(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null)" = true ]; then
    if docker exec "$c" curl -sS -m 5 -o /dev/null https://1.1.1.1/ 2>/dev/null; then
      echo "FAIL: $c reached https://1.1.1.1 (egress is open)" >&2
      return 1
    fi
    echo "OK: $c can't reach the internet"
  else
    echo "note: $c isn't running, so there was no live test"
  fi
}

remove() {
  while ipt -D DOCKER-USER -j "$chain" 2>/dev/null; do :; done
  ipt -F "$chain" 2>/dev/null || true
  ipt -X "$chain" 2>/dev/null || true
  echo "drill egress block removed (the boot unit stays until disabled)"
}

[ "$(id -u)" -eq 0 ] || { echo "run as root (sudo)" >&2; exit 1; }
case "${1:-}" in
  apply) apply ;;
  status) status ;;
  remove) remove ;;
  *)
    echo "usage: $0 apply|status|remove" >&2
    exit 2
    ;;
esac
