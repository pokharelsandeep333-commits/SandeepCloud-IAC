#!/bin/bash
# Is Wazuh really working? "Container up" isn't enough: the manager can be up with no daemon
# running. Installed as /usr/local/sbin/wazuh-health, run every 5 minutes by wazuh-health.timer.
#   wazuh-health            check, and tell Uptime Kuma (which tells Discord)
#   wazuh-health --check    check and print only
# Kuma hears "down" after 2 bad runs in a row, and raises an alert by itself if nothing comes in.
# Mute for planned work:  sudo touch /opt/wazuh/PAUSE   (delete it afterwards)
# Repairs one thing itself: a running manager with no daemons gets one restart, at most hourly.
set -uo pipefail
umask 077

dir="${WAZUH_DIR:-/opt/wazuh}"                  # overridable for tests only
state="${WAZUH_STATE:-/var/lib/wazuh-health}/state" # overridable for tests only
dash="${WAZUH_DASH:-https://127.0.0.1:10443}"   # overridable for tests only
mode="${1:-}"
now="$(date +%s)"
PUSH_URL="" EXPECT_AGENTS=""
# shellcheck source=/dev/null
[ -r "$dir/health.env" ] && . "$dir/health.env"

problems=()
no_daemons=no
for c in wazuh-manager wazuh-indexer wazuh-dashboard; do
  [ "$(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null)" = true ] || problems+=("$c isn't running")
done
if [ "$(docker inspect -f '{{.State.Running}}' wazuh-manager 2>/dev/null)" = true ]; then
  status="$(docker exec wazuh-manager /var/ossec/bin/wazuh-control status 2>/dev/null)"
  grep -q ' is running' <<<"$status" || no_daemons=yes
  for d in modulesd monitord logcollector remoted syscheckd analysisd execd db authd integratord apid; do
    grep -q "^wazuh-$d is running" <<<"$status" || problems+=("wazuh-$d isn't running")
  done
  filebeat="$(docker exec wazuh-manager filebeat test output 2>/dev/null)"
  grep -q 'talk to server... OK' <<<"$filebeat" || problems+=("alerts can't reach the indexer")
  if [ -n "$EXPECT_AGENTS" ]; then
    agents="$(docker exec wazuh-manager /var/ossec/bin/agent_control -l 2>/dev/null)"
    for a in $EXPECT_AGENTS; do
      grep -qE "Name: $a,.* Active$" <<<"$agents" || problems+=("agent $a isn't connected")
    done
  fi
fi
code="$(curl -sk -o /dev/null -w '%{http_code}' -m 15 "$dash/app/login")"
[ "$code" = 200 ] || problems+=("dashboard answers HTTP $code")
used="$(df --output=pcent / | tr -dc '0-9')"
[ "$used" -lt 85 ] || problems+=("disk ${used}% full")

if [ ${#problems[@]} -eq 0 ]; then
  summary=OK
else
  summary="$(printf '%s; ' "${problems[@]}")"
  summary="${summary%; }"
fi
echo "$summary"
if [ "$mode" = --check ]; then
  [ "$summary" = OK ]
  exit
fi
if [ -e "$dir/PAUSE" ]; then
  echo "muted ($dir/PAUSE exists)"
  exit 0
fi

fails=0 last_restart=0
[ -r "$state" ] && read -r fails last_restart <"$state"

# push up|down MESSAGE. curl reads the URL from stdin, so the token isn't in the process list
push() {
  [ -n "$PUSH_URL" ] || return 0
  local msg
  msg="$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1][:200]))' "$2")"
  printf 'url = "%s?status=%s&msg=%s"\n' "$PUSH_URL" "$1" "$msg" |
    curl -fsS -m 15 -o /dev/null --config - || echo "push to Uptime Kuma failed"
}

if [ "$summary" = OK ]; then
  fails=0
  push up OK
else
  fails=$((fails + 1))
  if [ "$fails" -ge 2 ]; then
    push down "$summary"
    if [ "$no_daemons" = yes ] && [ $((now - last_restart)) -ge 3600 ]; then
      echo "restarting the manager: it's up but runs nothing"
      last_restart="$now"
      docker restart wazuh-manager >/dev/null
    fi
  fi
fi
echo "$fails $last_restart" >"$state"
