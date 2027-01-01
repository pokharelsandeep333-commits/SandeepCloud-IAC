# server/provision/

Builds a server from nothing on any cloud that ships an Ubuntu 24.04 or 26.04 image with cloud-init, then brings it back from its restic backup. Two stages, because the first one can't hold secrets:

| Stage | Who runs it | Holds secrets? | Does |
|---|---|---|---|
| [`cloud-init.yaml.tftpl`](cloud-init.yaml.tftpl) → [`bootstrap.sh`](bootstrap.sh) | The cloud, on first boot | **No** | User `ubuntu` (uid 1000), packages, Docker, Tailscale, the Wazuh agent (4.14.12, held, off), restic and the backup units, `cloudflared` and its unit on SandeepCloud (off), and the host hardening from [`../sandeepcloud/host/`](../sandeepcloud/host/) or [`../adblocker/host/`](../adblocker/host/) |
| [`restore.sh`](restore.sh) | Sandeep, by hand, as root | Typed in at run time | Joins Tailscale, restores the backup, starts the apps, turns on the Wazuh agent and the backup timers. The Wazuh server joins as `tag:wazuh`; its very first install uses [`../wazuh/setup.sh`](../wazuh/setup.sh) instead |
| [`tunnel-up.sh`](tunnel-up.sh) | Sandeep, by hand, as root, only on a host with no public IP | Typed in at run time | Stores the Cloudflare Tunnel token root-only and starts [`cloudflared-tunnel.service`](cloudflared-tunnel.service), which reads it as a systemd credential |
| [`drill-egress.sh`](drill-egress.sh) + [`sandeepcloud-drill-egress.service`](sandeepcloud-drill-egress.service) | `restore.sh --drill` only | No | Blocks every connection from Docker containers to outside the host, re-applied at each boot before Docker starts. Never installed on the live server |

`bootstrap.sh` also runs [`docker-listener.sh`](docker-listener.sh), which builds `/opt/wazuh-docker-venv` with the Python Docker library ([hash-pinned](docker-listener-requirements.txt)) and points the agent's `DockerListener` at it. Without it the `docker-listener` wodle in the restored `ossec.conf` runs but sees nothing (as on the homelab VM from 2026-10-28 to 2026-11-02). An agent upgrade puts the system Python back, so **run `sudo server/provision/docker-listener.sh` after every Wazuh agent upgrade**.

User data ends up in Terraform state and can be read from inside the VM, so the keys never go in it. `restore.sh` gets them from three places: `/etc/restic/r2.env` and `/etc/restic/password` (filled in with `nano`, same as a first backup setup), and a Tailscale auth key it asks for and passes to `tailscale up` through a file in `/run`.

## 🧩 How each cloud gets the file

The cloud-config is the same everywhere; only the field it goes in changes. Terraform renders it with `templatefile()`:

```hcl
user_data = templatefile("${path.root}/../../server/provision/cloud-init.yaml.tftpl", {
  host           = "sandeepcloud"            # or "adblocker"
  ssh_public_key = var.ssh_public_key        # public key only
  repo_ref       = var.provision_repo_ref    # a commit SHA, so a rebuild is repeatable
})
```

| Cloud | Field | Notes |
|---|---|---|
| AWS | `aws_instance.user_data` | 16 KB limit. Done in [`envs/aws-wazuh/`](../../envs/aws-wazuh/) |
| Azure | `azurerm_linux_virtual_machine.custom_data`, wrapped in `base64encode()` | 64 KB limit. Set `admin_username = "ubuntu"`. Changing it rebuilds the VM, so `ignore_changes`. Done in [`envs/azure-drill/`](../../envs/azure-drill/) and [`envs/azure-adblocker/`](../../envs/azure-adblocker/), which also turn Windows line endings back into LF |
| GCP | `metadata.user-data` | |
| Oracle | `metadata.user_data`, wrapped in `base64encode()` | Oracle's Ubuntu images add their own iptables rules; check 80/443 on the first drill |
| Homelab (Hyper-V) | A NoCloud seed disk, built by [`../homelab/hyperv/New-SandeepCloudVM.ps1`](../homelab/hyperv/) | No Terraform: the script fills in the same three variables. No public IP, so the sites go through a Cloudflare Tunnel (`tunnel-up.sh`) |

Every one of them needs the same `ignore_changes = [user_data]` (or its equivalent), because cloud-init only reads the file on first boot.

## 🚀 Rebuilding a server

1. **Terraform** builds the VM with the user data above. For the first login, open port 22 to your own IP only, or use the cloud's serial console. SSH is Tailscale-only once `restore.sh` has run.
2. **Wait for cloud-init:** `cloud-init status --wait --long`. It should end with `bootstrap: <host> ready`. A failing `runcmd` doesn't fail cloud-init on every cloud, so read `/var/log/cloud-init-output.log` if the marker `/var/lib/sandeepcloud-provision/bootstrap.done` is missing.
3. **Fill in the backup keys** (from the password manager):
   ```bash
   sudo nano /etc/restic/r2.env
   sudo install -m 0600 /dev/null /etc/restic/password && sudo nano /etc/restic/password
   ```
4. **Make a Tailscale auth key:** admin console → Settings → Keys → one-off, tag `tag:server`. For a drill: tag `tag:drill`, ephemeral.
5. **Restore:**
   ```bash
   sudo /home/ubuntu/SandeepCloud-IAC/server/provision/restore.sh sandeepcloud           # the real move
   sudo /home/ubuntu/SandeepCloud-IAC/server/provision/restore.sh --drill sandeepcloud   # old server still running
   ```
   `--from homelab` restores the weekly copy on the laptop instead of R2 (fill in `/etc/restic/homelab.env` instead of `r2.env`). A snapshot ID as the last argument picks an older backup.
6. **By hand afterwards:** point the Cloudflare records at the new IP, delete the old Tailscale node, check the Wazuh agent is Active. `restore.sh` prints the list.

## ♻️ What `restore.sh` does

1. **Checks:** bootstrap finished, the backup keys are filled in, and the server is empty: no containers, no Docker volumes (it refuses to restore over a live server). Then it looks up the snapshot once and pins its ID, so both restore passes read the same backup. With `--from homelab` that happens after step 2, because the laptop is only reachable over Tailscale.
2. **Tailscale:** `tailscale up` as `tag:server` (`tag:drill` in a drill) with Tailscale SSH and `--accept-dns=false`, like the live servers. It's a new node with a new Tailscale IP. Anything that pins the old IP needs updating.
3. **Files:** `restic restore` of everything except Docker volumes. Then it fixes the owners whose group ID differs on a fresh install (`crontab`, `docker`, `wazuh`), including the `/var/ossec` and `/var/ossec/etc` folders, which restic restores with the old server's numeric owners.
4. **SandeepCloud:** puts the repo's `nginx.conf` over the backed-up one (the same file plus the tunnel's trusted proxy range). Clones the wiki with the restored deploy key; if that fails it carries on with an empty wiki and prints how to add it later. Pulls images using Watchtower's restored registry login; an app whose image can't be pulled is left out and listed at the end (only `nextcloud`, `db`, `redis` and `nginx` are required). Then `docker compose create`. Restores the Nextcloud volume into the volume Compose just made. Starts MariaDB and imports the newest dump. Then starts everything.
5. **Ad-Blocker:** nginx config from the repo, the certificate from the backup, and a hook that reloads nginx after each renewal. `nginx -t`, then AdGuard Home, then `tailscale serve` for its dashboard on 8443 (not in a drill). Then Uptime Kuma and its Serve route on 3443 (neither in a drill). Without its data in the backup, or its image, Kuma is left out and the end of the run says how to add it.
6. **Wazuh agent:** starts with the restored `client.keys`, so it keeps its agent ID. Skipped with `--drill`.
7. **Backups:** the nightly R2 timer and the weekly homelab timer, each once its file in `/etc/restic/` is filled in. Skipped with `--drill`.
8. **Beszel agent:** [`../beszel/install.sh`](../beszel/README.md). If it fails, the restore carries on and says so at the end. Skipped with `--drill`.
9. **Record:** `/var/lib/sandeepcloud-provision/restore.info` gets the snapshot ID, the database dump, the repo commit, start and end times, and the image digests.

## 🧯 Fire drill (`--drill`)

A drill restores onto a **fresh VM while the live server keeps running**, so the copy must not do anything the live one does. Before 2026-12-20 the drill restored the cron jobs and started every app, Kuma and the Kuma Serve routes; only Wazuh and the backup timers were skipped (DR audit finding 2). Now `--drill` also:

| Risk | Control |
|---|---|
| Real mail (Resend), Supabase, Portfolio or wiki API calls, image pulls, pushes to the live Kuma | `drill-egress.sh`: containers can't open connections outside the host's Docker networks. Replies to inbound tests still work. Images are pulled first. Applied before Docker at boot (the unit is `RequiredBy=docker.service`, so if it fails Docker doesn't start) and again after every Docker start. `restore.sh` stops if a live test from the Nextcloud container gets out |
| Wiki sync pushing to the live Kuma, Nextcloud cron sending notifications | The restored `ubuntu` crontab is parked in `/var/lib/sandeepcloud-provision/drill-parked/` |
| Watchtower pulling and restarting images | Not started (`--scale watchtower=0`) |
| Uptime Kuma checking the live sites and paging Discord | Not started, and no `tailscale serve` routes. Its data is restored for checking by hand |
| A replica of the production tunnel taking live traffic (even with no DNS change) | `cloudflared-tunnel.service` masked (its unit file is parked in `drill-parked/` first, or `systemctl mask` refuses); `tunnel-up.sh` refuses to run on a host with the drill marker |
| Clashing with the live Tailscale node, or reaching the homelab | Joins as `<host>-drill` with `tag:drill`, which the policy gives access to nothing; refuses to run on the node named `<host>` |
| Writing to the backup repository | restic runs with `--no-lock`, so give the drill a **read-only R2 token**. Backup timers stay off |
| Leftovers from an earlier attempt | Refuses to run if Docker volumes or `/home/ubuntu/sandeepcloud` already exist (also for a real restore) |
| Wazuh agent identity | Left off, as before |

After the restore: **reboot once** and run `sudo sandeepcloud-drill-egress status` (it must print `OK`), test the sites over the tailnet with `curl --resolve`, then **delete the VM and its Tailscale node**. Mail can't be tested with egress blocked; a local mail sink is a later addition.

Needed first: `tag:drill` in the Tailscale policy and a read-only R2 token ([runbook, step 0](../../docs/RUNBOOK-migrate.md#0-before-the-day)). The Ad-Blocker drill gets the Tailscale name, `--no-lock` and the marker, not the egress block (AdGuard needs upstream DNS).

## 🧭 Choices and limits

- **`restore.sh` has run for real three times**: SandeepCloud on the homelab VM on 2026-10-28 and with `--drill` on Azure on 2026-12-21, and the Ad-Blocker on Azure on 2026-12-23. The drill found one bug, masking the tunnel, now fixed. The 2026-12-21 changes (pinned snapshot, `--from`, optional wiki, `tag:drill`) were tested in a throwaway Linux sandbox with real restic repositories and stand-ins for Docker and Tailscale. Leaving out an app with no image came after that drill: tested with a stand-in for Docker and a `docker compose --dry-run` on the VM's Compose 2.40.3, not in a full restore yet. The drill's egress block (2026-12-20) was tested on the live VM's Docker 29 with a copy scoped to one throwaway bridge: container egress dropped (`1.1.1.1`, `smtp.resend.com`), container-to-container and an inbound request over the tailnet still worked, `apply` is idempotent, and the live containers were unaffected.
- **The repo is cloned at `repo_ref`.** Pin a commit SHA in Terraform, so a rebuild next month runs the same scripts as the drill did.
- **Package versions float** (Docker, Tailscale, nginx, cloudflared come from the Ubuntu and vendor repos). Only the Wazuh agent is pinned, because it must match the manager. The apt signing keys are pinned by fingerprint.
- **`cloudflared` is installed on every SandeepCloud host but stays off** unless `tunnel-up.sh` runs. A host with a public IP never needs it. The token isn't in the backup, so a rebuild asks for it again.
- **Same hardening as the live servers, not more.** SandeepCloud's CIS files (auditd rules, sudo log, sysctl, sshd, modprobe, core dumps, unattended reboot) and the Ad-Blocker's sshd and journald drop-ins were copied as they are on 2026-10-26. The nightly update settings were added on 2026-12-24.
- **Not reinstalled:** host packages that look left over on SandeepCloud (`xvfb`, browser libraries, `build-essential`, fonts) and the legacy `docker-compose` v1. Nothing in the compose files or cron jobs uses them.
