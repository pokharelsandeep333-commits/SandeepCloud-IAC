# server/

What runs **inside** the servers. Terraform or a Hyper-V script builds the machine; these files tell a fresh one what to run. They began as read-only copies of the live servers on 2026-10-25, and the servers are now kept matching this folder.

> [!NOTE]
> **Where they run:** SandeepCloud on a Hyper-V VM on the homelab laptop, behind a Cloudflare Tunnel ([`homelab/hyperv`](homelab/hyperv/)), since 2026-10-28. The Ad-Blocker on Azure ([`envs/azure-adblocker`](../envs/azure-adblocker/README.md)), since 2026-12-23. The AWS servers they came from were torn down on 2026-10-29.

**No secrets live here.** Anything with a password, key, token or personal IP stays on the server and goes in the encrypted backup (list below).

## 📁 Layout

| File | On the server at | How it got here |
|---|---|---|
| `sandeepcloud/docker-compose.yml` | `/home/ubuntu/sandeepcloud/` | Copied as-is |
| `sandeepcloud/nginx.conf` | `/home/ubuntu/sandeepcloud/` (mounted into the nginx container) | Copied as-is, plus the Cloudflare Tunnel's trusted proxy range (Docker's address pool `10.204.0.0/16` from `host/etc/docker/daemon.json`; added 2026-10-27 as `172.16.0.0/12`, moved 2026-11-10). `provision/restore.sh` installs this copy over the one in the backup |
| `sandeepcloud/logrotate-sandeepcloud-nginx` | `/etc/logrotate.d/sandeepcloud-nginx` | Copied as-is |
| `sandeepcloud/nextcloud-db-dump.sh` | `/usr/local/sbin/` | Copied as-is: nightly MariaDB dump, 7 days kept |
| `sandeepcloud/cron.d-nextcloud-db-dump` | `/etc/cron.d/nextcloud-db-dump` | Copied as-is: runs the dump at 05:30 UTC |
| `sandeepcloud/crontab-ubuntu` | `ubuntu`'s crontab | Copied as-is: Nextcloud `cron.php` every 5 minutes, wiki `git pull` every minute |
| `sandeepcloud/sync-vault.sh` | `/home/ubuntu/Molecular-Zettelkasten/ec2-deployment/` | Rewritten 2026-11-27: pulls the wiki clone `arc-vault` serves (fast-forward only, one run at a time, timestamped errors) and pushes to an Uptime Kuma push monitor. `provision/restore.sh` installs this copy over the one in the backup. GitHub access is a read-only LLM-Wiki deploy key, `~/.ssh/llm-wiki-deploy`, selected by `~/.ssh/config` |
| `sandeepcloud/sync-vault.env.example` | `sync-vault.env` next to the script (ubuntu, 0600) | Template: `PUSH_URL`, the Kuma push monitor "Wiki sync" (Kuma's tailnet address on the Ad-Blocker) |
| `backup/` | `/etc/restic`, `/usr/local/sbin`, systemd | Written new: restic backups to R2 and the homelab. See [`backup/README.md`](backup/README.md) |
| `provision/` | first boot (cloud-init) and `restore.sh` | Written new: sets up either server on any cloud or on Hyper-V, then restores it. See [`provision/README.md`](provision/README.md) |
| `beszel/` | `/usr/local/bin`, `/usr/local/libexec`, `/etc/beszel-agent`, systemd | New 2026-12-23: the resource agent and its statistics-only Docker gateway, one installer for both servers. See [`beszel/README.md`](beszel/README.md) |
| `sandeepcloud/host/etc/...` | the same path under `/etc` | Copied as-is (2026-10-26): the CIS and audit hardening, applied by `provision/bootstrap.sh`. Since 2026-12-24 also the [nightly updates](#nightly-updates). Since 2027-01-01 also the VM's own DNS servers (`systemd/network/`) |
| `adblocker/host/etc/...` | the same path under `/etc` | Copied as-is (2026-10-26): sshd and journald drop-ins. Since 2026-12-24 also the [nightly updates](#nightly-updates) |
| `wazuh/` | the Wazuh server: run from the repo clone, secrets in `/opt/wazuh` | New 2027-01-01: Wazuh on its own server ([`envs/aws-wazuh`](../envs/aws-wazuh/README.md)). See [`wazuh/README.md`](wazuh/README.md) |
| `hermes/` | `/home/hermes`, `/usr/local/sbin`, systemd, on the Wazuh server | New 2027-01-01: an AI agent that reads the Wazuh alerts and reports on Telegram. See [`hermes/README.md`](hermes/README.md) |
| `homelab/rest-server/docker-compose.yml` | the homelab laptop (WSL), not either server | Written new: the append-only restic target for the weekly backups. See [`backup/README.md`](backup/README.md#-the-homelab-end-rest-server) |
| `homelab/hyperv/` | the homelab laptop (Hyper-V), not either server | Written new: SandeepCloud's VM, built from the same cloud-init file as the clouds. See [`homelab/hyperv/README.md`](homelab/hyperv/README.md) |
| `adblocker/adguardhome/docker-compose.yml` | run from the repo clone, `/home/ubuntu/SandeepCloud-IAC` | Rebuilt from `docker inspect` (the old server used `docker run`), then changed 2026-12-23: AdGuard Home v1, DNS over TLS on 853, a health check, a memory limit |
| `adblocker/uptime-kuma/docker-compose.yml` | run from the repo clone, `/home/ubuntu/SandeepCloud-IAC` | Moved here from `sandeepcloud/`: site monitoring runs away from the laptop it watches. Data in `/opt/uptime-kuma/data` |
| `adblocker/nginx/nginx.conf` | `/etc/nginx/nginx.conf` | Copied as-is (Ubuntu default + `server_tokens off`) |
| `adblocker/nginx/conf.d/00-adguard-common.conf` | `/etc/nginx/conf.d/` | Copied, then changed 2026-12-23: a rate limit for the setup page |
| `adblocker/nginx/sites-available/adguard` | `/etc/nginx/sites-available/` (symlinked from `sites-enabled/`) | Copied, then changed 2026-12-23: `dns.` only answers DNS over HTTPS, and the dashboard moved to Tailscale |
| `adblocker/site/`, `adblocker/nginx/snippets/` | `/var/www/adblocker`, `/etc/nginx/snippets/` | New 2026-12-23: the public setup page on `dns.` and its security headers. Plain files, no build step |
| `adblocker/install-site.sh`, `adblocker/sign-profile.sh` | the second as `/usr/local/sbin/adblocker-sign-profile` | New 2026-12-23: install the page, and sign the Apple profile with the `dns.` certificate (again after each renewal) |

"Copied as-is" files were checked with `sha256sum` against the live copy. They still hold the live absolute paths (`/home/ubuntu/...`); tidying those is a later, separate change.

## 🔒 Kept out of this repo (in the encrypted backup instead)

[`backup/`](backup/) backs these up; its include lists are the exact version of this table.

| SandeepCloud | Ad-Blocker |
|---|---|
| `/home/ubuntu/sandeepcloud/.env` (DB passwords) | `/opt/adguardhome/conf/AdGuardHome.yaml` (admin password hash, filters) |
| `/home/ubuntu/portfolio/.env`, `.env.chat` (the chat API's keys) | `/opt/adguardhome/work/` (query log, stats) |
| `/home/ubuntu/Molecular-Zettelkasten/ec2-deployment/.env` | `/opt/uptime-kuma/data/` (login, push tokens, Discord webhook) |
| `/home/ubuntu/ShiftSentry/.env.production` | `/etc/letsencrypt/` (cert for `dns.`; can be reissued) |
| `/home/ubuntu/sandeepcloud/watchtower/config/` (registry login) | |
| `/home/ubuntu/sandeepcloud/secrets/resend_smtp_password` (Nextcloud's sending-only Resend key; root:33, 0640) | |
| `/etc/ssl/cloudflare/origin-key.pem` + `origin.pem` (Cloudflare origin cert) | |
| Docker volumes `sandeepcloud_data` (Nextcloud files) and `sandeepcloud_db_data` (MariaDB) | |
| `/home/ubuntu/Molecular-Zettelkasten/ec2-deployment/LLM-Wiki/` (the wiki the `arc-vault` container serves) | |

Kuma status page `homepage` is stored in the backed-up Kuma data directory. It includes the Nextcloud, Portfolio, ShiftSentry and Wiki monitors. The Homelab Homepage widget reads this page without an API key using the existing Tailscale HTTPS endpoint.

## 🧰 Host setup outside Docker

[`provision/`](provision/) now does all of this: `bootstrap.sh` on first boot, `restore.sh` by hand. The list stays as the plain-language version.

- **SandeepCloud:** Tailscale, with no Serve routes. `/var/log/sandeepcloud-nginx/` for the Wazuh agent, rotated by the logrotate file above. The DB dump cron job and `ubuntu`'s crontab above. A `git clone` of the wiki into `Molecular-Zettelkasten/ec2-deployment/LLM-Wiki`, using the deploy key from the backup.
- **Both, the [Beszel](https://beszel.dev/) resource agent:** [`beszel/install.sh`](beszel/README.md), run by `restore.sh`. The hub in the homelab laptop's WSL polls it over the tailnet for CPU, memory, disk and container graphs.
- **Both:** `server/backup/install.sh <host>`, then the restic credentials and a restore.
- **Ad-Blocker:** Tailscale, with `tailscale serve --bg --https=8443 http://localhost:8080` for the AdGuard dashboard and `tailscale serve --bg --https=3443 http://localhost:3001` for Uptime Kuma (both tailnet only), host nginx, certbot (webroot `/var/www/certbot`, renewed by `certbot.timer`), and `/etc/nginx/sites-enabled/adguard` → `../sites-available/adguard`.

## Nightly updates

All three servers update themselves with Ubuntu's `unattended-upgrades`. SandeepCloud and the Ad-Blocker do it at night (times are US Central):

| Time | What |
| --- | --- |
| 03:45 | Refresh the package lists (`apt-daily.timer`) |
| 04:00 | Install Ubuntu's security and normal updates, plus cloudflared on SandeepCloud (`apt-daily-upgrade.timer`) |
| 04:30 / 04:50 | Restart SandeepCloud / the Ad-Blocker, only if an update asks for it. The setting is in UTC (10:30 / 10:50), so an hour later in summer |

**The Wazuh server** doesn't run day and night, so it goes by its own start: lists after 45 minutes, install after an hour, when Wazuh has loaded. A new kernel takes effect at its next daily start. Restarted later than that, these two timers skip the day and wait for the next start.

- **Updated by hand:** Tailscale, the Wazuh agent, the pinned container images (Dependabot PRs, one per server) and [Hermes](hermes/README.md) on the Wazuh server (`hermes update`, then the pin in `hermes/install.sh`).
- **Check:** `sudo unattended-upgrade --dry-run --debug`, `systemctl list-timers 'apt-daily*'`, and `/var/log/unattended-upgrades/`.
- **Undo:** delete `/etc/apt/apt.conf.d/52nightly-updates` and both `apt-daily*.timer.d` folders, put the old restart time back (04:30 UTC on SandeepCloud, 09:30 UTC on the Ad-Blocker; the Wazuh server had none), then `systemctl daemon-reload` and restart both timers.
