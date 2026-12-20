#!/bin/bash
# Prove a MariaDB dump restores: import it into a throwaway MariaDB and, when the
# live database is running, compare the two. Never writes to the live database.
#
#   usage: sudo ./test-db-import.sh [dump.sql.gz]
#          (default: the newest /var/backups/nextcloud/nextcloud-*.sql.gz)
#
# The throwaway server runs with no network, a memory cap, Watchtower disabled
# and an anonymous volume, and is removed on exit. Output is counts, the schema
# version and CHECKSUM TABLE results only, never row contents.
#
# Settings (environment):
#   LIVE_DB  live MariaDB container to compare with (default sandeepcloud_db_1);
#            set it empty, or let it be absent, on a rebuilt server to skip the comparison
#   IMAGE    image for the throwaway server (default: the live container's image,
#            else mariadb:10.11 as in server/sandeepcloud/docker-compose.yml)
#   MEMORY   memory cap (default 512m)
#
# Exit 0 when the dump imports without errors and every table it defines is
# restored. Differences from live are reported, not failed: live keeps changing
# after the 05:30 UTC dump.
set -euo pipefail
umask 077
export LC_ALL=C # one byte order for sort, join and comm

dump="${1:-$(find /var/backups/nextcloud -maxdepth 1 -name 'nextcloud-*.sql.gz' -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -1 | cut -d' ' -f2-)}"
live_db="${LIVE_DB-sandeepcloud_db_1}"
mem="${MEMORY:-512m}"
name="db-import-test-$$"
work=$(mktemp -d)
cleanup() {
  docker rm -f -v "$name" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

[ -n "$dump" ] && [ -s "$dump" ] || { echo "no dump to test" >&2; exit 1; }
gzip -t -- "$dump" || { echo "corrupt or truncated gzip: $dump" >&2; exit 1; }
echo "== dump: $dump ($(stat -c %s -- "$dump") bytes, $(date -u -r "$dump" '+%F %T UTC'))"

compare=no
if [ -n "$live_db" ] && [ "$(docker inspect -f '{{.State.Running}}' "$live_db" 2>/dev/null)" = true ]; then
  compare=yes
fi
image="${IMAGE:-}"
if [ -z "$image" ]; then
  if [ "$compare" = yes ]; then image=$(docker inspect -f '{{.Image}}' "$live_db"); else image=mariadb:10.11; fi
fi

# Find the Nextcloud database and its tables in the dump itself, so the checks
# need no login to the live server and also work on a rebuilt one.
gzip -dc -- "$dump" | awk '
  /^USE `/ { db = $2; gsub(/[`;]/, "", db) }
  /^CREATE TABLE `/ { t = $3; gsub(/`/, "", t); tables[db] = tables[db] " " t; if (t == "oc_filecache") nc = db }
  END { if (nc != "") { print nc; print tables[nc] } }
' >"$work/schema"
db=$(sed -n 1p "$work/schema")
tables=$(sed -n 2p "$work/schema")
[ -n "$db" ] || { echo "no Nextcloud database (oc_filecache) in the dump" >&2; exit 1; }
ntables=$(wc -w <<<"$tables")
echo "== dump defines database $db with $ntables tables"

q_counts=$(for t in $tables; do printf "SELECT '%s', COUNT(*) FROM \`%s\`.\`%s\` UNION ALL " "$t" "$db" "$t"; done | sed 's/ UNION ALL $/;/')
sum_tables=""
for t in oc_users oc_accounts oc_groups oc_group_user oc_share oc_migrations; do
  case " $tables " in *" $t "*) sum_tables="$sum_tables, \`$db\`.$t" ;; esac
done
q_sum="CHECKSUM TABLE ${sum_tables#, };"
q_tables="SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='$db' AND table_type='BASE TABLE';"
q_mig="SELECT MAX(version) FROM \`$db\`.oc_migrations WHERE app='core';"

if [ "$compare" = yes ]; then
  live() { docker exec -i "$live_db" sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mariadb -uroot -N -B'; }
  live_tables=$(live <<<"$q_tables")
  live_mig=$(live <<<"$q_mig")
  live <<<"$q_counts" | sort >"$work/live-counts"
  live <<<"$q_sum" | sed "s/^$db\.//" | sort >"$work/live-sum"
fi

start=$(date +%s)
docker run -d --name "$name" --network none --memory "$mem" --pull missing \
  --label com.centurylinklabs.watchtower.enable=false \
  -e MARIADB_ALLOW_EMPTY_ROOT_PASSWORD=1 "$image" >/dev/null
# The entrypoint runs a temporary init server first; wait for the real one.
ready=no
for _ in $(seq 1 90); do
  if docker logs "$name" 2>&1 | grep -q 'init process done' &&
    docker exec "$name" mariadb -uroot -e 'SELECT 1' >/dev/null 2>&1; then
    ready=yes
    break
  fi
  sleep 2
done
[ "$ready" = yes ] || { echo "throwaway server did not start" >&2; exit 1; }
short=${image#sha256:}
echo "== throwaway server up after $(($(date +%s) - start)) s (image ${short:0:19}, no network, $mem)"

# Import and check in ONE session: the dump replaces the mysql grant tables,
# so a fresh login afterwards could fail or behave differently.
t0=$(date +%s)
set +e
{
  gzip -dc -- "$dump"
  echo "SELECT '#TABLES', ($q_tables);" | sed 's/;);$/);/'
  echo "SELECT '#MIG', ($q_mig);" | sed 's/;);$/);/'
  echo "SELECT '#COUNTS';"
  echo "$q_counts"
  echo "SELECT '#SUMS';"
  echo "$q_sum"
} | docker exec -i "$name" mariadb -uroot -N -B >"$work/out" 2>"$work/err"
rc=$?
set -e
echo "== import and checks: exit $rc in $(($(date +%s) - t0)) s, $(grep -c . "$work/err" || true) error lines"
if [ "$rc" -ne 0 ]; then
  head -5 "$work/err" | cut -c1-200 >&2
  echo "RESULT: FAIL (the dump did not import)" >&2
  exit 1
fi

restored=$(awk -F'\t' '$1 == "#TABLES" { print $2 }' "$work/out")
mig=$(awk -F'\t' '$1 == "#MIG" { print $2 }' "$work/out")
sed -n '/^#COUNTS/,/^#SUMS/p' "$work/out" | grep -v '^#' | sort >"$work/counts"
sed -n '/^#SUMS/,$p' "$work/out" | grep -v '^#' | sed "s/^$db\.//" | sort >"$work/sum"
echo "   restored tables: $restored of $ntables; core schema version: $mig"
echo "   key rows: $(awk -F'\t' '$1 == "oc_users" || $1 == "oc_filecache" || $1 == "oc_share" { printf "%s=%s ", $1, $2 }' "$work/counts")"

if [ "$compare" = yes ]; then
  echo "== compared with live $live_db"
  echo "   tables: live $live_tables, restored $restored; core schema version: live $live_mig, restored $mig"
  echo "   row counts identical in $(comm -12 "$work/live-counts" "$work/counts" | wc -l) of $(wc -l <"$work/live-counts") tables; differing (live -> restored):"
  join -t $'\t' "$work/live-counts" "$work/counts" | awk -F'\t' '$2 != $3 { printf "     %s %s -> %s\n", $1, $2, $3 }'
  echo "   checksums:"
  join -t $'\t' "$work/live-sum" "$work/sum" | awk -F'\t' '{ printf "     %-14s %s\n", $1, ($2 == $3 ? "MATCH" : "DIFFER (changed since the dump?)") }'
else
  echo "== comparison skipped: no running live DB${live_db:+ named $live_db}"
fi

if [ "$restored" != "$ntables" ]; then
  echo "RESULT: FAIL ($restored of $ntables tables restored)" >&2
  exit 1
fi
echo "RESULT: PASS"
