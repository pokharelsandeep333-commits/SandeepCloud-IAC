# server/wazuh/

Wazuh 4.14.12 on its own server: the official single-node Docker stack, with new certificates and passwords. Building the server, the first setup and the rebuild test are in [`envs/aws-wazuh/`](../../envs/aws-wazuh/README.md).

## 📁 Files

| File | On the server | Does |
|---|---|---|
| `docker-compose.yml` | run from the repo clone | Manager, indexer, dashboard. Only 1514 (agents) is published; the dashboard is on `127.0.0.1:10443` for Tailscale Serve |
| `config/*.tmpl` | rendered into `/opt/wazuh/config` | The official config files, with `@@PLACEHOLDERS@@` for the secrets |
| `config/wazuh.indexer.yml`, `opensearch_dashboards.yml`, `certs.yml` | mounted from the clone | The official files, unchanged |
| `rules/` | copied into the manager when it starts | The custom rules: 100100-100199 quiet known noise, 100200 and up detect. **This is the master copy** |
| `setup.sh` | by hand, once | First install: asks for the keys, then runs the next two |
| `render.sh` | from `setup.sh` | Makes the certificates, the passwords and the config. Refuses to run on a server that's set up |
| `start.sh` | from `setup.sh` and `restore.sh` | Starts Wazuh, waits until it works, publishes the dashboard, turns on the health check |
| `health.sh`, `wazuh-health.*` | `/usr/local/sbin/wazuh-health`, systemd | Every 5 minutes: containers, all 11 daemons, alerts reaching the indexer, expected agents, dashboard, disk. Tells Uptime Kuma |
| `wazuh-compose` | `/usr/local/sbin/wazuh-compose` | `docker compose` with the right files |
| `host/etc/` | `/etc` | sshd and journald settings, [daily updates](../README.md#nightly-updates), and the memory setting the indexer needs |

## 🔒 Secrets

All in `/opt/wazuh` (root), and in the encrypted backup. None in this repo or in Terraform.

- `.env`: the three passwords. Only the dashboard's (`admin`) is one you type; the other two are random and only used inside.
- `config/wazuh_manager.conf`: holds the Discord webhook.
- `certs/`: the certificates and their CA key.
- `health.env`: the Uptime Kuma push URL, and the agents that must be connected.

The official stack also has four demo users with published passwords. They're left out.

## 🛠️ Everyday

```bash
sudo wazuh-health --check                                                       # is it working?
sudo wazuh-compose ps
sudo docker exec wazuh-manager /var/ossec/bin/agent_control -l                  # the agents
sudo touch /opt/wazuh/PAUSE                                                     # mute before planned work; delete it after
sudo wazuh-compose up -d --force-recreate --no-deps wazuh.manager               # after a rule or config change
```

- **Change a rule:** edit it here, merge, `git pull` on the server, then the last command.
- **Add an agent:** 1515 isn't open. Register it by hand in the manager (`manage_agents`) and carry its key over, then add its name to `EXPECT_AGENTS` in `/opt/wazuh/health.env`.
- **Upgrade:** the manager before the agents, always. All three images move together.
- **Change the dashboard password:** follow Wazuh's own [guide](https://documentation.wazuh.com/4.14/deployment-options/docker/changing-default-password.html), with `/opt/wazuh/.env` and `/opt/wazuh/config/internal_users.yml`.

## ♻️ What a restore brings back

Agents, rules, certificates, passwords and every alert **as files**. The dashboard itself starts empty, because its database isn't in the backup. To see old alerts there again, they have to be fed back in, which isn't automated.
