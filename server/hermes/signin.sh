#!/bin/bash
# The parts of Hermes only its owner can do: Telegram, the web app password, the AI model. As root:
#   sudo hermes-signin
# Typed secrets don't show and never reach a command line. Safe to run again: it asks before it
# replaces something that's already set.
set -euo pipefail
umask 077

home=/home/hermes
hermes="$home/.local/bin/hermes"
env_file="$home/.hermes/.env"
share=/usr/local/share/hermes-wazuh
PORT=9120

die() {
  echo "hermes-signin: $*" >&2
  exit 1
}
[ "$(id -u)" -eq 0 ] || die "run as root (sudo)"
[ -x "$hermes" ] || die "Hermes isn't installed (server/hermes/install.sh)"
as_hermes() { (cd "$home/soc" && sudo -u hermes -H env PATH="$home/.local/bin:/usr/local/bin:/usr/bin:/bin" "$@") }
has() { grep -qE "^$1=.+" "$env_file"; }
again() {
  local answer
  read -rp "$1 is already set. Change it? [y/N] " answer
  [[ "$answer" =~ ^[Yy] ]]
}
# name, value: into .env, without the value reaching a command line
put() {
  local new
  new="$(mktemp -p "$home/.hermes")"
  grep -vE "^$1=" "$env_file" >"$new" || true
  printf '%s=%s\n' "$1" "$2" >>"$new"
  chown hermes:hermes "$new"
  mv "$new" "$env_file"
}

echo "== 1. Telegram"
if ! has TELEGRAM_BOT_TOKEN || again "The Telegram bot"; then
  while :; do
    read -rsp "Bot token from @BotFather: " token
    echo
    [[ "$token" =~ ^[0-9]+:[A-Za-z0-9_-]{30,}$ ]] || { echo "that isn't a bot token"; continue; }
    bot="$(printf 'url = "https://api.telegram.org/bot%s/getMe"\n' "$token" | curl -fsS -m 15 -K - 2>/dev/null |
      python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["username"])' 2>/dev/null)" && break
    echo "Telegram doesn't accept that token"
  done
  while :; do
    read -rp "Your own user ID, a number (ask @userinfobot): " user
    [[ "$user" =~ ^[0-9]{5,15}$ ]] && break
    echo "only digits"
  done
  put TELEGRAM_BOT_TOKEN "$token"
  put TELEGRAM_ALLOWED_USERS "$user"
  put TELEGRAM_HOME_CHANNEL "$user"
  unset token
  echo "Bot @$bot answers to user $user only."
  echo "Open https://t.me/$bot and press Start, or it can't write to you."
fi

echo
echo "== 2. Web app password (user: hermes)"
if ! grep -q 'password_hash:' "$home/.hermes/config.yaml" || again "The web app password"; then
  as_hermes "$hermes" webapp password --username hermes
fi

echo
echo "== 3. AI model"
if [ ! -s "$home/.hermes/auth.json" ] || again "A model sign-in"; then
  echo "Pick 'ChatGPT or Codex Subscription', open the link on any device, then pick the model."
  as_hermes "$hermes" model
fi

echo
echo "== 4. Jobs"
jobs="$(as_hermes "$hermes" cron list --all 2>/dev/null || as_hermes "$hermes" cron list)"
if grep -q wazuh-new-alerts <<<"$jobs"; then
  echo "wazuh-new-alerts is there"
else
  as_hermes "$hermes" cron create "every 5m" "$(cat "$share/new-alerts.txt")" \
    --name wazuh-new-alerts --script wazuh-new.sh --deliver telegram --no-wrap-response
fi
if grep -q wazuh-daily-summary <<<"$jobs"; then
  echo "wazuh-daily-summary is there"
else
  while :; do
    read -rp "Daily summary at (HH:MM, South Dakota time, while the server runs; Enter for none): " at
    [[ -z "$at" || "$at" =~ ^([01]?[0-9]|2[0-3]):[0-5][0-9]$ ]] && break
  done
  if [ -n "$at" ]; then
    as_hermes "$hermes" cron create "$((10#${at#*:})) $((10#${at%:*})) * * *" "$(cat "$share/daily-summary.txt")" \
      --name wazuh-daily-summary --script wazuh-summary.sh --deliver telegram --no-wrap-response
  fi
fi

echo
echo "== 5. Start"
systemctl restart hermes-gateway
status=""
for _ in $(seq 60); do
  status="$(curl -fsS -m 5 "http://127.0.0.1:$PORT/api/status" 2>/dev/null)" && break
  sleep 2
done
# Never publish a web app that lets people in without a login
python3 -c 'import json,sys; sys.exit(json.loads(sys.argv[1] or "{}").get("auth_required") is not True)' "$status" ||
  die "the web app isn't up, or doesn't ask for a login: not published. See: journalctl -u hermes-gateway -n 50"
tailscale serve --bg --https=$PORT "http://127.0.0.1:$PORT" >/dev/null
name="$(tailscale status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))')"
echo "Web app and phone app: https://$name:$PORT   (user: hermes)"
echo "Now send your bot a message."
