#!/bin/bash
# Type in one server's R2 backup keys without showing them. By hand, as root:
#   sudo ./server/backup/set-keys.sh
#
# Fills in /etc/restic/r2.env and /etc/restic/password (root, 0600). Typed values don't show, and
# none reaches a command line. Safe to re-run: it asks for every value again.
# An existing restic password is never replaced, because the old backups only open with it.
set -euo pipefail
umask 077

conf="${RESTIC_CONF_DIR:-/etc/restic}" # overridable for tests only
die() {
  echo "set-keys: $*" >&2
  exit 1
}
[ "$(id -u)" -eq 0 ] || [ -n "${RESTIC_CONF_DIR:-}" ] || die "run as root (sudo)"
[ -f "$conf/r2.env" ] || die "$conf/r2.env is missing: run install.sh first"
repository="$(sed -n 's/^RESTIC_REPOSITORY=//p' "$conf/r2.env")"
[[ "$repository" =~ ^s3:https://[0-9a-f]{32}\.r2\.cloudflarestorage\.com/[a-z0-9-]+/[a-z]+$ ]] ||
  die "fill in RESTIC_REPOSITORY in $conf/r2.env first (account ID, bucket, server name)"

# ask PROMPT REGEX: read one hidden value into $REPLY, again until it matches
ask() {
  while :; do
    IFS= read -rsp "$1: " REPLY || die "no input"
    echo
    [[ "$REPLY" =~ $2 ]] && break
    echo "that doesn't look right, try again"
  done
}

ask "R2 Access Key ID (32 characters)" '^[0-9a-f]{32}$'
id="$REPLY"
ask "R2 Secret Access Key (64 characters)" '^[0-9a-f]{64}$'
secret="$REPLY"
if [ -s "$conf/password" ]; then
  echo "restic password: already there, kept"
  password=""
else
  while :; do
    ask "restic password (20 or more letters and numbers)" '^[A-Za-z0-9]{20,}$'
    password="$REPLY"
    ask "the same again" '^'
    [ "$REPLY" = "$password" ] && break
    echo "they don't match"
  done
fi
ask "Uptime Kuma push URL for the backup (Enter to skip)" '^(https?://[A-Za-z0-9.:-]+/api/push/[A-Za-z0-9]+(\?.*)?)?$'
url="${REPLY%%\?*}"

tmp="$(mktemp -p "$conf")"
trap 'rm -f "$tmp"' EXIT
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    AWS_ACCESS_KEY_ID=*) line="AWS_ACCESS_KEY_ID=$id" ;;
    AWS_SECRET_ACCESS_KEY=*) line="AWS_SECRET_ACCESS_KEY=$secret" ;;
    PUSH_URL=*) line="PUSH_URL=$url" ;;
  esac
  printf '%s\n' "$line"
done <"$conf/r2.env" >"$tmp"
mv "$tmp" "$conf/r2.env"
if [ -n "$password" ]; then
  printf '%s\n' "$password" >"$conf/password"
fi
echo "Saved. Next: restic-target r2 init (new bucket only), then a first backup."
