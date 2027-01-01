#!/bin/bash
# Make Wazuh's certificates, passwords and config files in /opt/wazuh. setup.sh runs it; it asks
# for nothing itself. It reads two secrets from the environment: ADMIN_PASSWORD (the dashboard
# login) and DISCORD_HOOK. The other two passwords are random: only Wazuh's own parts use them.
# No secret is printed or put on a command line.
set -euo pipefail
umask 077

: "${ADMIN_PASSWORD:?}" "${DISCORD_HOOK:?}"
here="$(cd "$(dirname "$0")" && pwd)"
dir="${WAZUH_DIR:-/opt/wazuh}" # overridable for tests only
# Certificate tool, pinned like the images in docker-compose.yml
certs_image=wazuh/wazuh-certs-generator:0.0.5@sha256:1be9f9abfb6a37ac7bd3d6d707e1b43589c2b81b23c01a46992e93832795abf9
indexer_image="$(sed -n 's/^ *image: \(wazuh\/wazuh-indexer:.*\)$/\1/p' "$here/docker-compose.yml")"
[ -n "$indexer_image" ]

if [ -e "$dir/.env" ]; then
  echo "$dir/.env already exists: this server is set up. Nothing changed." >&2
  exit 1
fi
install -d -m 0711 "$dir" "$dir/config" # containers read single files in here by path

if [ ! -s "$dir/certs/wazuh.manager-key.pem" ]; then
  echo "Making the certificates"
  rm -rf "$dir/certs"
  install -d -m 0755 "$dir/certs"
  docker run --rm -e CERT_TOOL_VERSION=4.14 \
    -v "$dir/certs:/certificates" -v "$here/config/certs.yml:/config/certs.yml:ro" \
    "$certs_image" >/dev/null
  for f in root-ca root-ca-manager admin admin-key wazuh.{indexer,manager,dashboard}{,-key}; do
    if [ ! -s "$dir/certs/$f.pem" ]; then
      echo "certificate $f.pem is missing" >&2
      exit 1
    fi
  done
fi

# The API wants upper and lower case, a number and a symbol. No character here means anything to
# the sed, JSON and YAML that the images put passwords through
random_password() {
  python3 -c 'import secrets, string
print("Aa1" + "".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(29)) + ".*-")'
}
DASHBOARD_PASSWORD="$(random_password)"
API_PASSWORD="$(random_password)"

# hash VARIABLE: the bcrypt hash of that variable's value, made by the indexer's own tool. -e with
# only a name passes the value along without it showing in the process list
hash() {
  docker run --rm --network none --hostname localhost -e "$1" --entrypoint bash "$indexer_image" -c \
    "export JAVA_HOME=/usr/share/wazuh-indexer/jdk; bash /usr/share/wazuh-indexer/plugins/opensearch-security/tools/hash.sh -env $1" |
    grep -oE '\$2[aby]\$[0-9]+\$[./A-Za-z0-9]{53}' | tail -n 1
}
echo "Hashing the passwords"
export ADMIN_PASSWORD DISCORD_HOOK DASHBOARD_PASSWORD API_PASSWORD
ADMIN_HASH="$(hash ADMIN_PASSWORD)"
DASHBOARD_HASH="$(hash DASHBOARD_PASSWORD)"
export ADMIN_HASH DASHBOARD_HASH

echo "Writing the config files"
python3 - "$here/config" "$dir" <<'PY'
import os, re, sys
from xml.sax.saxutils import escape

src, dst = sys.argv[1:]
env = os.environ
for name in ("wazuh_manager.conf", "internal_users.yml", "wazuh.yml"):
    with open(f"{src}/{name}.tmpl", encoding="utf-8") as f:
        text = f.read()
    for key in re.findall(r"@@([A-Z_]+)@@", text):
        if not env.get(key):
            sys.exit(f"{name}: no value for {key}")
        value = escape(env[key]) if name.endswith(".conf") else env[key]
        text = text.replace(f"@@{key}@@", value)
    with open(f"{dst}/config/{name}", "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
# Last, because this file marks the server as set up. Single quotes: compose takes it literally
with open(f"{dst}/.env", "w", encoding="utf-8", newline="\n") as f:
    for key, var in (("INDEXER_PASSWORD", "ADMIN_PASSWORD"), ("DASHBOARD_PASSWORD",) * 2, ("API_PASSWORD",) * 2):
        f.write(f"{key}='{env[var]}'\n")
PY
# The indexer and the dashboard run as uid 1000; the manager starts as root
chown 1000:1000 "$dir/config/internal_users.yml" "$dir/config/wazuh.yml"
echo "Wrote $dir"
