# Migration runbook

Rebuilds SandeepCloud (and the Ad-Blocker) on a new server from code and backups. The same steps cover the **fire drill** (a rebuild next to the live server, then torn down) and a **real recovery or move**. Where they differ, a step says so.

It covers two kinds of destination:

- **☁️ Azure:** a VM on Azure for Students. [`envs/azure-drill/`](../envs/azure-drill/README.md) builds SandeepCloud's, for the fire drill and as the fallback if the homelab laptop is gone. [`envs/azure-adblocker/`](../envs/azure-adblocker/README.md) builds the Ad-Blocker, which has run there since 2026-12-23.
- **🏠 homelab:** the Hyper-V VM on the homelab laptop, behind the Cloudflare Tunnel ([`server/homelab/hyperv/`](../server/homelab/hyperv/README.md)). SandeepCloud has run there since 2026-10-28 and stays there.

**Targets** (set 2026-12-21): lose at most **1 day** of data, be back within **1 day**. The nightly backup covers the first. The drill has to prove the second.

## 🚑 Which case is this?

| Case | Build on | Restore from | Go live by | Not available |
|---|---|---|---|---|
| **Fire drill** | ☁️ Azure | R2, `--drill` | Never: test over the tailnet, then destroy | |
| **A. The VM is lost, the laptop works** | 🏠 homelab | R2, or `--from homelab` if R2 is down or its copies are bad | Running `tunnel-up.sh` on the new VM | |
| **B. The laptop is lost** | ☁️ Azure (or any Ubuntu 24.04 server with 4 GiB) | R2 only | Running `tunnel-up.sh` on the new server | The weekly copy, Wazuh and Beszel all lived on the laptop |

**Cases A and B need no DNS change.** The records point at the tunnel, and the tunnel follows whichever server runs its token. That also means the token must only ever run on **one** server: a second copy takes a share of the live traffic.

- **Case A:** steps 2 to 6 for 🏠, then `tunnel-up.sh`, then steps 8 and 9. First put the broken VM aside, in an admin PowerShell on the laptop, so it stays off after a reboot and its name is free:

  ```powershell
  Stop-VM sandeepcloud
  Set-VM sandeepcloud -AutomaticStartAction Nothing
  Rename-VM sandeepcloud sandeepcloud-old
  ```

  Its disk stays in `C:\homelab\vms\sandeepcloud`, so build the new VM in another folder: add `-VmRoot C:\homelab\vms-new` in [step 2](#2-build-the-new-servers), and give it its own static MAC there.
- **Case B:** steps 2 to 6 for ☁️ **without `--drill`**, then `tunnel-up.sh`, then steps 8 and 9. Leave `/etc/restic/homelab.env` unfilled, so only the R2 timer starts. You need the password manager from another device, plus logins for Azure, Cloudflare and Tailscale. The 4 GiB VM costs about $36 a month, so it's a bridge until the homelab is back.

> [!IMPORTANT]
> **First real run, 2026-10-28:** SandeepCloud moved to the homelab VM (no cloud provider, so step 2 was `server/homelab/hyperv/New-SandeepCloudVM.ps1` and step 7 the tunnel switch in `envs/cloudflare`). Restore took 2 minutes; Nextcloud was down about 10. Fixes it turned up are in `restore.sh` (#19 and the Wazuh folder owners). Since then, the ☁️ Azure drill passed on 2026-12-21, and the Ad-Blocker was restored for real on Azure on 2026-12-23. Times without a "Measured" value are still estimates.

## 🔥 The Azure fire drill, start to finish

Note the time at each ⏱️. Steps link to the details below.

| # | Do | Done when |
|---|---|---|
| 1 | [Before the day](#0-before-the-day): the drill keys, the Tailscale policy edit, a fresh backup | Every key opens from the password manager **without** using the live VM |
| 2 | ⏱️ [Build](../envs/azure-drill/README.md#build-sandeep-powershell) the Azure VM | `10 to add`, applied |
| 3 | [Wait for cloud-init](#3-wait-for-cloud-init), [fill in the keys](#4-fill-in-the-keys) | `bootstrap: sandeepcloud ready`, `restic-target r2` lists a snapshot |
| 4 | ⏱️ [Restore](#5-restore): `restore.sh --drill sandeepcloud` | It prints `Drill restore of sandeepcloud done` |
| 5 | [Close port 22](../envs/azure-drill/README.md#close-port-22-once-tailscale-ssh-works) | `ssh ubuntu@sandeepcloud-drill` works, the rule is gone |
| 6 | ⏱️ [Test](#6-test-before-dns-moves) over the tailnet | All 5 sites answer, and a real file and login work in Nextcloud |
| 7 | Reboot once, then `sudo sandeepcloud-drill-egress status` | `OK`: the copy still can't reach the internet |
| 8 | Optional: [rebuild the VM](../envs/azure-drill/README.md#start-again-on-a-clean-server) and restore again with `--from homelab` | The weekly copy works on its own |
| 9 | Check the live sites and the live server's backups | Nothing changed there |
| 10 | [Tear down](#-fire-drill-teardown), write the times in the table below | `az group exists` says `false` |

**Pass:** steps 2 to 6 take less than 1 day, the newest data is less than 1 day old, and production is untouched.

## 🧭 The whole move at a glance

| # | Step | Who | Where | Estimate | Measured |
|---|---|---|---|---|---|
| 0 | [Before the day](#0-before-the-day) | Sandeep | laptop | days ahead | |
| 1 | [Freeze the old servers](#1-freeze-the-old-servers-real-move-only) (real move only) | Sandeep | old servers | 10 min | |
| 2 | [Build the new servers](#2-build-the-new-servers) | Sandeep | laptop, Terraform | 10 min | 1.5 min (☁️ 2026-12-21) |
| 3 | [Wait for cloud-init](#3-wait-for-cloud-init) | Sandeep | new servers | 5–10 min | 2 min (☁️ 2026-12-21) |
| 4 | [Fill in the keys](#4-fill-in-the-keys) | Sandeep | new servers | 5 min | up to 18 min, most of it finding the restic password (☁️ 2026-12-21) |
| 5 | [Restore](#5-restore) | Sandeep | new servers | 10–20 min | 2 min (🏠 SandeepCloud, 2026-10-28); 2 min with the images already pulled (☁️ 2026-12-21) |
| 6 | [Test before DNS moves](#6-test-before-dns-moves) | both | laptop, tailnet | 10 min | |
| 7 | [Go live](#7-go-live) (not in a drill) | Sandeep | new server (tunnel), or Terraform (`envs/cloudflare`) | 5 min | |
| 8 | [Check everything](#8-check-everything) | both | laptop | 15 min | |
| 9 | [Clean up](#9-clean-up) | Sandeep | Tailscale, Wazuh, old servers | 15 min | |
| | **Total** | | | **about 1.5 h** | |

**First Azure drill, 2026-12-21: passed.** 26 minutes from `terraform apply` to a finished restore, including a script bug that was fixed on the way. The copy matched the live server: same users, same 212 files with the same content. It came back from a reboot in 36 seconds with egress still blocked. Not covered: `--from homelab`, closing port 22, going live through the tunnel, and the fixed script from start to finish on a fresh VM.

**Downtime (planned move):** Nextcloud goes read-only at step 1 and comes back at step 7, so about an hour. The other sites keep serving from the old server until then. In cases A and B everything is down from the failure until step 7. Build the new server a day ahead (steps 2 to 4), and only steps 1 and 5 to 8 fall inside the downtime: on 2026-10-28 that was about 10 minutes.

Each server can move alone. Run the steps once per server, or both side by side.

## 📋 What moves

| Server | Sites | Cloudflare record | Data restored (from R2) |
|---|---|---|---|
| **SandeepCloud** | `sandeeppokharel.com.np` + `www.` (portfolio; www redirects to the apex), `drive.` (Nextcloud), `wiki.`, `sentry.` (ShiftSentry) | 4 proxied CNAMEs to the tunnel (apex, `drive`, `wiki`, `sentry`); A records if it ever runs on a public IP. `www` is a CNAME to the apex and follows it. SSL mode is Full (strict), so nginx must serve the Cloudflare origin certificate (expires 2041) | ~1 GB: Nextcloud files, MariaDB dump, every `.env`, origin cert, Watchtower's registry login, Uptime Kuma, `~/.ssh`, cron jobs, Wazuh agent identity |
| **Ad-Blocker** | `dns.sandeeppokharel.com.np` (public DNS over HTTPS and TLS, and the setup page) | 1 A record, **DNS-only** (grey cloud), TTL Auto (300 s), with its own Let's Encrypt certificate | ~5 MB: AdGuard config and stats, `/etc/letsencrypt`, `~/.ssh`, Wazuh agent identity |

The full lists: [`server/backup/sandeepcloud.include`](../server/backup/sandeepcloud.include), [`server/backup/adblocker.include`](../server/backup/adblocker.include).

## 0. Before the day

### The destination is ready

- [ ] ☁️ **Azure:** `az account show` says **Azure for Students, Enabled**, and there is credit left ([Azure Sponsorships portal](https://www.microsoftazuresponsorships.com/)). `envs/azure-drill/terraform.tfvars` is filled in ([its README](../envs/azure-drill/README.md)).
- [ ] The commit to build from is **on GitHub**: the new server clones the repo at `repo_ref`.
- [ ] 🏠 **homelab:** the laptop is ready ([prerequisites](../server/homelab/hyperv/README.md#prerequisites-done-2026-10-27-unless-noted): Hyper-V on, WSL capped so the VM's 4 GB fits, `qemu-img` in WSL). For the tunnel, the Cloudflare token has **Cloudflare One Connector: cloudflared · Edit** (Account API Tokens), and `account_id` is in `envs/cloudflare/terraform.tfvars` ([its README](../envs/cloudflare/README.md#sandeepcloud-through-a-cloudflare-tunnel-sandeepcloud_origin)). SandeepCloud only: the Ad-Blocker's `dns.` stays DNS-only with its own certificate (step 7), so this path doesn't cover it.
- [ ] At least these sizes:

  | Server | Live | Minimum on a new server |
  |---|---|---|
  | SandeepCloud | Hyper-V VM: 2 vCPU, 4 GiB, 60 GB disk (14 GB used), 1 GB swap (`bootstrap.sh` makes it) | 2 vCPU, 4 GiB, 30 GB, x64 |
  | Ad-Blocker | Azure `Standard_B2ats_v2`: 2 vCPU, 1 GiB, 32 GB disk (5 GB used), 1 GB swap | 1 vCPU, 1 GiB, 20 GB, and a public IP with 80, 443 and 853 open |

### The keys are at hand (password manager)

These open the backups, so the backups can't hold them. [`server/backup/README.md`](../server/backup/README.md#-the-three-keys-kept-outside-the-servers-and-this-repo) has the details.

- [ ] The **restic password** (and its offline copy).
- [ ] The **R2 values** for each server's `/etc/restic/r2.env`: repository URL and the bucket-scoped token.
- [ ] The **rest-server login** for each server's `/etc/restic/homelab.env` (for the weekly homelab copy, and for `--from homelab`).
- [ ] The **SSH public key** for the first login (☁️ `ssh_public_key` in `terraform.tfvars`; 🏠 `-SshPublicKey`).
- [ ] 🏠 Nothing to keep for the tunnel: its token is copied from the dashboard on the day (step 2) and lives only on the VM.
- [ ] The two **Cloudflare Terraform tokens** in `C:\Users\DSU\.secrets\`: the zone token and the R2 state token ([`envs/cloudflare/README.md`](../envs/cloudflare/README.md)).
- [ ] Logins for the **Tailscale admin console**, the **Cloudflare dashboard** and the **Wazuh dashboard**.

**Fire drill only,** so the copy can read the backups but can't change anything:

- [ ] A **read-only R2 token**: Cloudflare dashboard → R2 → API Tokens → Manage → create one with **Object Read only**, applied to the backup bucket only, with an expiry a few days out. The drill's `r2.env` gets this one, never the live server's token.
- [ ] The **Tailscale policy** knows `tag:drill`. Add these four pieces in the admin console → Access controls (the editor runs the tests when you save):

  ```jsonc
  // in "tagOwners"
  "tag:drill": ["autogroup:admin"],

  // in "tests": the drill copy reaches nothing on the homelab or the live server
  {
    "src":   "tag:drill",
    "proto": "tcp",
    "deny":  ["wazuh-laptop:22", "wazuh-laptop:443", "wazuh-laptop:1514", "wazuh-laptop:8000",
              "sandeepcloud:22", "sandeepcloud:443", "sandeepcloud:3001"],
  },

  // in "ssh": your own devices can log in to it as ubuntu
  {
    "action": "accept",
    "src":    ["autogroup:member"],
    "dst":    ["tag:drill"],
    "users":  ["ubuntu"],
  },

  // in "grants", ONLY for a restore with --from homelab. Take 8000 out of the "deny" list
  // above while it's there, and remove it after the drill
  { "src": ["tag:drill"], "dst": ["wazuh-laptop"], "ip": ["tcp:8000"] },
  ```

  Your own devices already reach the drill copy through the existing `autogroup:member` grant. Nothing gives `tag:drill` access to anything, and that's the point.

### The backups are fresh

While the old server still runs, both should show a run from the last 24 hours that ended in `success`. In cases A and B, the snapshot list on the new server (step 4) shows how old the newest one is.

```bash
sudo restic-target r2 snapshots --host "$(hostname)" --latest 3
systemctl show restic-backup@r2 -p Result,ExecMainExitTimestamp
```

**After changing something that matters, don't wait for the night.** `nginx.conf` comes from this repo, but Nextcloud's settings come from the backup, so a restore can mix new and old. In the 2026-12-21 drill, Nextcloud had moved to `drive.` an hour after the backup, and the copy answered `Trusted domain error`. The dump goes first, because the backup only picks up the dump that is already there:

```bash
sudo /usr/local/sbin/nextcloud-db-dump.sh && sudo systemctl start restic-backup@r2.service
```

### DNS is ready to move fast (only if a server gets a public IP)

Skip this for the tunnel: cases A and B, and the drill, change no DNS.

The zone is in Terraform: [`envs/cloudflare/`](../envs/cloudflare/), imported 2026-10-26, with state in R2. Every DNS step in this runbook is a value in `envs/cloudflare/terraform.tfvars`, then a plan and an apply. Run them from a **fresh PowerShell window** with the tokens loaded, as in [its README, step 4](../envs/cloudflare/README.md#4-plan-in-a-fresh-powershell-window). Use a new window, so no other `AWS_*` variables clash with the R2 keys.

- [ ] **Check for drift:** `terraform plan` → `No changes.` If it isn't, someone changed the zone in the dashboard. Bring the code back in line first, so step 7's plan shows only the move.
- [ ] **Lower `dns.`'s TTL** (Ad-Blocker only), at least **5 minutes** before the move (one old TTL). In `terraform.tfvars`, set `adblocker_ttl = 60`, then plan: exactly **1 to change**, the `dns` record's `ttl` going from `1` to `60`. Apply. It's DNS-only, so resolvers cache its address for the full TTL. The 5 proxied SandeepCloud records need nothing: Cloudflare answers with its own addresses, so a new origin IP takes effect as soon as it's applied.
- [ ] **The email records don't move:** 3 MX, SPF, DKIM, DMARC, the Google TXT and the routing rules. They're in the same Terraform, protected by `prevent_destroy`. A plan line that touches any of them during a move means something is wrong: stop and read it.

### Fire drill only: a scratch place

`envs/azure-drill` puts everything in its own resource group, so nothing there can touch the live server. Cloudflare DNS isn't changed in a drill: don't touch `envs/cloudflare` at all.

## 1. Freeze the old servers (real move only)

**Skip this in a drill**, and in cases A and B, where the old server is already gone. The goal: one final backup that holds everything, and nothing on the old server that would clash with the new one (the same Wazuh agent, the same backup repository, the same bots).

**SandeepCloud** (`ssh sandeepcloud`):

```bash
# Nextcloud read-only from here on. This is where the downtime starts
docker exec -u www-data sandeepcloud_nextcloud_1 php occ maintenance:mode --on

# Things that shouldn't run twice: Uptime Kuma (double alerts)
docker stop uptime-kuma

# A fresh dump, then the final backup (the dump check needs a dump newer than 26 h)
sudo /usr/local/sbin/nextcloud-db-dump.sh
sudo systemctl start restic-backup@r2.service
systemctl show restic-backup@r2 -p Result           # must be Result=success
sudo restic-target r2 snapshots --host sandeepcloud --latest 1   # note the snapshot ID

# Nothing else from the old server from here on
sudo systemctl disable --now restic-backup-r2.timer restic-backup-homelab.timer
sudo systemctl stop wazuh-agent
```

**Ad-Blocker** (`ssh adblocker`). AdGuard keeps answering DoH until DNS moves. Only the stats from the next hour are lost.

```bash
sudo systemctl start restic-backup@r2.service
systemctl show restic-backup@r2 -p Result           # must be Result=success
sudo restic-target r2 snapshots --host adblocker --latest 1
sudo systemctl disable --now restic-backup-r2.timer restic-backup-homelab.timer
sudo systemctl stop wazuh-agent
```

The maintenance flag lives in Nextcloud's `config.php`, so it is **in the backup too**. The new server comes up in maintenance mode, and step 6 turns it off.

## 2. Build the new servers

☁️ **Azure:** the **Ad-Blocker** has its own page, [`envs/azure-adblocker/README.md`](../envs/azure-adblocker/README.md), which says when to come back here. For SandeepCloud, [`envs/azure-drill/README.md`](../envs/azure-drill/README.md#build-sandeep-powershell) has the commands. The plan must say **10 to add** and nothing else. Read it before the apply. In case B, use the same code: only the restore command and the Tailscale tag differ.

🏠 **homelab:** no Terraform for the server. On the laptop, in an admin PowerShell:

```powershell
cd <repo>\server\homelab\hyperv
.\New-SandeepCloudVM.ps1 -RepoRef <full commit SHA from main> -SshPublicKey "<contents of your .pub file>"
```

It prints the VM's address on the Default Switch (for example `172.27.48.5`).

**Pin its MAC address.** The live VM has a static MAC, because with a dynamic one the Default Switch's own adapter has taken the same address and cut the VM off. The build script doesn't do this yet. With the VM off, read the address it already has and make it static. Two VMs must never share one, so a parallel VM keeps its own:

```powershell
Stop-VM sandeepcloud
$mac = (Get-VMNetworkAdapter -VMName sandeepcloud).MacAddress
Set-VMNetworkAdapter -VMName sandeepcloud -StaticMacAddress $mac
Start-VM sandeepcloud
```

The VM has no public IP, so the sites reach it through the tunnel. If the tunnel already exists (it has since 2026-10-28), there's nothing to create: go to step 3, and run `tunnel-up.sh` only at step 7. If it doesn't, create it now, days ahead if you like, since it moves no DNS: the **first of the two applies** in [the Hyper-V README](../server/homelab/hyperv/README.md#switch-the-sites-to-the-tunnel) (`sandeepcloud_origin = "tunnel"`, a `-target` plan, **2 to add**). Then run `tunnel-up.sh` on the VM after step 3, with the token from the dashboard, and wait for **Healthy**.

> [!WARNING]
> While the records still point at a public IP, a plan with `sandeepcloud_origin = "tunnel"` and **without** `-target` moves the 4 records to the tunnel. Until step 7, only run targeted plans in `envs/cloudflare`.

## 3. Wait for cloud-init

The first login happens before Tailscale is up, so it needs one of these:

- ☁️ **Azure: port 22 from your own IP only**, which `ssh_source_ip` in `terraform.tfvars` opens. `terraform output -raw first_login` prints the command. It's closed again after step 5. (The serial console doesn't help here: `ubuntu` has no password.)
- 🏠 **homelab:** a jump through the laptop, the only machine that can reach the Default Switch: `ssh -J homelab -i ~/.ssh/homelab_ed25519 ubuntu@<VM address>` from the Dell. No firewall change.

```bash
ssh ubuntu@<NEW_IP>
cloud-init status --wait --long         # should end with: bootstrap: <host> ready
cat /var/lib/sandeepcloud-provision/bootstrap.done   # "bootstrap <host> done <time> at <sha>"
```

If the marker is missing, read `/var/log/cloud-init-output.log`. A failed `runcmd` doesn't fail cloud-init on every cloud. `bootstrap.sh` is safe to re-run once the cause is fixed:

```bash
sudo /home/ubuntu/SandeepCloud-IAC/server/provision/bootstrap.sh <host>
```

## 4. Fill in the keys

From the password manager, on each new server:

```bash
sudo nano /etc/restic/r2.env                                                   # repository URL and R2 token (drill: the read-only one)
sudo install -m 0600 /dev/null /etc/restic/password && sudo nano /etc/restic/password
sudo restic-target r2 --no-lock snapshots --host <host> --latest 1             # proves the keys work
```

`homelab.env` can wait until step 9 (real move) or be skipped (drill), unless you restore with `--from homelab`. Then fill in `homelab.env` instead of `r2.env`.

`wrong password or no key found` means the R2 address and token work and only the restic password is wrong. The rest-server login and the R2 keys are different values.

Then make a **Tailscale auth key**: admin console → Settings → Keys → generate, **one-off, tag `tag:server`** (and **Pre-approved**, if the page offers it). For a **drill**, pick **`tag:drill`** and turn on **Ephemeral**, so the node disappears by itself after the teardown. Keep the key at hand for the next step. It works once.

## 5. Restore

Run it inside `tmux new -A -s restore`: a dropped SSH connection then doesn't stop it halfway, and the same command gets you back to it.

```bash
sudo /home/ubuntu/SandeepCloud-IAC/server/provision/restore.sh <host>            # real move
sudo /home/ubuntu/SandeepCloud-IAC/server/provision/restore.sh --drill <host>    # fire drill
```

- **Another snapshot:** add its ID as the last argument. By default it takes the latest (in a planned move, the one noted in step 1). Either way it pins that one ID, so the files and the Nextcloud volume come from the same backup.
- **R2 is down, or its copies are bad:** add `--from homelab` before the host, to use the weekly copy on the laptop. It's reachable over Tailscale only, so the script joins the tailnet first.

It asks for the Tailscale auth key, then works through it in order. [`server/provision/README.md`](../server/provision/README.md#️-what-restoresh-does) has each step:

1. Checks: bootstrap done, keys filled in, the snapshot exists, nothing on the server yet.
2. Joins Tailscale with Tailscale SSH: as `tag:server`, probably named `<host>-1` while the old node exists, or in a drill as `<host>-drill` with `tag:drill`. It's a **new node with a new Tailscale IP**.
3. Restores the files, then fixes the group owners that differ on a fresh install.
4. **SandeepCloud:** clones the wiki (if that fails, it goes on without it and prints how to add it later), pulls the images (an app whose image can't be pulled is left out, and the end says how to add it), restores the Nextcloud volume, imports the newest MariaDB dump, starts everything (Kuma included) and re-adds `tailscale serve` for Kuma.
   **Ad-Blocker:** installs the nginx config, starts AdGuard Home, and adds `tailscale serve` for its dashboard.
5. Starts the Wazuh agent with the restored identity (not with `--drill`).
6. Turns on the backup timers whose keys are filled in (not with `--drill`).
7. Writes `/var/lib/sandeepcloud-provision/restore.info`: snapshot ID, database dump, repo commit, start and end time, and the image digests. Copy it into the build log.

If it stops, fix the cause and look at what it already did before running it again. It refuses a server that already has containers, Docker volumes or `/home/ubuntu/sandeepcloud`. On a new server the clean way is to [rebuild the VM](../envs/azure-drill/README.md#start-again-on-a-clean-server) and start at step 3.

**Real restore on a server that was drilled:** don't. Since 2026-12-20 `--drill` masks the tunnel, blocks container traffic and leaves a marker, so build a fresh VM instead. **Repeating a real restore** on the same server (how the 🏠 move ran): reset it first, so the snapshot lands on empty volumes. Tailscale, the keys and the tunnel stay as they are.

```bash
cd /home/ubuntu/sandeepcloud && sudo docker compose down -v
sudo docker compose -f /home/ubuntu/uptime-kuma/docker-compose.yml down -v
cd / && sudo mv /home/ubuntu/sandeepcloud /home/ubuntu/sandeepcloud.old   # restore.sh wants it gone
sudo tailscale serve --tcp=3001 off
sudo tailscale serve --https=3443 off
sudo /home/ubuntu/SandeepCloud-IAC/server/provision/restore.sh sandeepcloud
```

**Close port 22** now if step 3 opened it ([☁️ how](../envs/azure-drill/README.md#close-port-22-once-tailscale-ssh-works)). From here on, use `ssh ubuntu@<host>-1` (drill: `ubuntu@<host>-drill`) over Tailscale. `restore.sh` keeps the first-login key next to the restored `authorized_keys`, so step 3's way in still works as a fallback.

## 6. Test before DNS moves

DNS still points at the old server, so test the new one by address.

**SandeepCloud** first turns off the maintenance mode that came with the backup (real move only, harmless in a drill):

```bash
docker exec -u www-data sandeepcloud_nextcloud_1 php occ maintenance:mode --off
docker exec -u www-data sandeepcloud_nextcloud_1 php occ status
docker exec -u www-data sandeepcloud_nextcloud_1 php occ files:scan --all
docker ps --format 'table {{.Names}}\t{{.Status}}'      # all up, db and nextcloud healthy
```

Nothing from the internet can reach it directly, so test it **over the tailnet**, from the laptop, with its new Tailscale IP:

```bash
for h in sandeeppokharel.com.np www.sandeeppokharel.com.np drive.sandeeppokharel.com.np wiki.sandeeppokharel.com.np sentry.sandeeppokharel.com.np; do
  curl -sk -o /dev/null -w "%{http_code}  $h\n" --resolve "$h:443:<NEW_TAILSCALE_IP>" "https://$h/"
done
```

Expect 200 or a 30x redirect for each, never 000 or 5xx. `-k` is needed because the origin certificate is only trusted by Cloudflare.

**Ad-Blocker** is public, so test it straight from the laptop with its new public IP. The query is the `www.example.com` example from RFC 8484:

```bash
curl -s -o /dev/null -w '%{http_code} %{content_type}\n' \
  --resolve dns.sandeeppokharel.com.np:443:<NEW_IP> \
  'https://dns.sandeeppokharel.com.np/dns-query?dns=AAABAAABAAAAAAAAA3d3dwdleGFtcGxlA2NvbQAAAQAB'
```

Expect `200 application/dns-message`. The Let's Encrypt certificate comes back with the backup, so the check passes without `-k` while that certificate is valid (backups since 2026-12-23 hold one that runs to 2027-03-23, and later ones the renewed one). If it has expired, add `-k` here and renew it once DNS has moved (step 8).

**Nextcloud needs more than a status code.** Over the tailnet, log in and open a recent file. Your normal browser refuses the origin certificate (the site sends HSTS, so there's no "continue anyway"). Use a throwaway browser profile that sends only this name to the new server:

```powershell
$ip = "<NEW_TAILSCALE_IP>"
& "C:\Program Files\Google\Chrome\Application\chrome.exe" "--user-data-dir=$env:TEMP\drill-browser" "--host-resolver-rules=MAP drive.sandeeppokharel.com.np $ip" --ignore-certificate-errors --no-first-run https://drive.sandeeppokharel.com.np/
```

Use that window for this test only, since it skips certificate checks. Then close it and delete the profile: `Remove-Item -Recurse "$env:TEMP\drill-browser"`.

**Fire drill:** then reboot the copy once and run `sudo sandeepcloud-drill-egress status` (must say `OK`). This is the end of the drill restore. Go to [Fire drill teardown](#-fire-drill-teardown).

## 7. Go live

**Through the tunnel (cases A and B, and any move while the tunnel exists): no DNS change.** Stop the tunnel on the old server if it still runs (`sudo systemctl disable --now cloudflared-tunnel`), then on the new one:

```bash
sudo /home/ubuntu/SandeepCloud-IAC/server/provision/tunnel-up.sh      # asks for the token (dashboard → Networking → Tunnels)
```

The dashboard should show **one** replica and **Healthy**. Go to step 8. The rest of this step is only for a server with its own public IP, or for the first switch to the tunnel.

One variable per server, in `envs/cloudflare/terraform.tfvars`. Moving only one server? Change only its line.

```hcl
sandeepcloud_ip = "<NEW_SANDEEPCLOUD_IP>"   # the apex, drive, wiki and sentry (proxied)
adblocker_ip    = "<NEW_ADBLOCKER_IP>"      # dns. (DNS-only)
```

Then, from the PowerShell window in step 0:

```powershell
terraform plan -out tfplan
```

**Read the plan before applying.** It should be **in-place updates of `content` only**:
- SandeepCloud: exactly 4 (`apex`, `drive`, `wiki`, `sentry`). `www` is a CNAME to the apex, so it doesn't change.
- Ad-Blocker: exactly 1 (`dns`).
- `Plan: 0 to add, 4 (or 1, or 5) to change, 0 to destroy.` No `-/+`, no email record, no routing rule. The server records have no `prevent_destroy` (the tunnel switch has to replace them), so a stray replacement would run: stop at any `-/+`. The email records keep `prevent_destroy`.

🏠 **First switch to the tunnel:** there's no IP to set. This is the tunnel's **second apply**: with `sandeepcloud_origin = "tunnel"` already in tfvars and the tunnel **Healthy**, a full `terraform plan -out tfplan`. Expect **`4 to add, 0 to change, 4 to destroy`**: the apex, `drive`, `wiki` and `sentry` go from A records to proxied CNAMEs to `<tunnel-id>.cfargotunnel.com` (the provider can't change a record's type in place). `www` doesn't change, and nothing else may appear. Read the 4 replacements out loud, then apply.

```powershell
terraform apply tfplan
Remove-Item tfplan      # it holds the IPs and email addresses
```

The proxied records switch at once, and they stay proxied. `dns.` stays DNS-only (DoH clients must reach nginx and its Let's Encrypt certificate directly), and it switches within its TTL: 1 minute after step 0.

## 8. Check everything

From the laptop, with normal DNS (no `--resolve`):

- [ ] **Nextcloud** at `https://drive.sandeeppokharel.com.np/`: log in, open a recent file, upload a small one and delete it.
- [ ] Nextcloud's **admin overview** (Administration → Overview): no new warnings, background jobs ran in the last 10 minutes (the `cron.php` crontab is back).
- [ ] **The apex (portfolio), `www.` (redirects to the apex) and `wiki.`** load. The wiki shows a recent change (the `sync-vault.sh` cron job pulls every minute).
- [ ] **`sentry.`** (ShiftSentry) loads and you can sign in.
- [ ] **DoH:** a device or browser using `https://dns.sandeeppokharel.com.np/dns-query` resolves names and blocks an ad domain. The AdGuard dashboard opens over Tailscale on port 8443 and shows new queries. `https://dns.sandeeppokharel.com.np/` shows the setup page, and an Android phone with the name as its Private DNS (port 853) resolves too.
- [ ] **Watchtower** is running: `docker logs sandeepcloud_watchtower --tail 20`, with no auth errors.
- [ ] **Uptime Kuma** opens over the tailnet on port 3001, and its monitors go green.
- [ ] 🏠 **The tunnel:** the dashboard shows `sandeepcloud` as **Healthy**, and nginx logs real visitor IPs (CF-Connecting-IP), not Docker's gateway.
- [ ] **Wazuh:** both agents show **Active** in the Wazuh dashboard, under their old agent IDs. Container events arrive too: wait a minute after the agent starts, run `docker exec <any container> true`, and look for rule 87907 from that agent (health checks are silenced on the manager by tuning rules 100102–100113).
- [ ] **Beszel** (after step 9 reinstalls it): SandeepCloud is green, and **All Containers** lists its 11 containers with live readings.
- [ ] **Backups:** `systemctl list-timers 'restic-backup-*'` shows the R2 timer for tonight. After the first nightly run, `systemctl show restic-backup@r2 -p Result` is `success`.
- [ ] **Ad-Blocker certificate renewal:** `sudo certbot renew --dry-run` passes. If the certificate in the backup has expired, renew it for real first (`sudo certbot renew`, through port 80, once DNS points at the new server): DoH doesn't work until then.

## 9. Clean up

- [ ] **Tailscale:** free the name first. While the old server is kept as the way back, **rename** its node (for example `<host>-old`) instead of deleting it: a deleted node can't rejoin when that server starts again, and it has no port 22. Delete it once the old server is gone. Then rename the new node (`<host>-1` → `<host>`), so `ssh sandeepcloud` and `ssh adblocker` reach the new servers.
- [ ] **Anything pinned to the old Tailscale IPs:** the homelab watcher's Uptime Kuma check, and any `~/.ssh/config` entry that uses an IP instead of the name.
- [ ] **Beszel (SandeepCloud only):** `restore.sh` doesn't install the resource agent, so reinstall it from the Homelab working folder, on the Dell, after the rename above (both scripts SSH to `sandeepcloud`):
  1. `scripts\install-beszel-sandeepcloud.ps1`, pasting the public key from the hub's **Add System** dialog (the hub's key; it doesn't change). It reads the server's Tailscale IP itself.
  2. `scripts\enable-beszel-containers.ps1 -Target SandeepCloud` for the container stats.
  3. In the dashboard, **edit** the SandeepCloud system's Host/IP to the new Tailscale IP, so its history stays. Don't add a second system.
- [ ] **Homelab backups:** fill in `/etc/restic/homelab.env` on each new server, then `sudo systemctl enable --now restic-backup-homelab.timer`. The next Sunday run should end in `success`.
- [ ] **DNS TTL:** set `dns.` back to Auto. In `terraform.tfvars`, remove `adblocker_ttl` (or set it to `1`), then plan: exactly 1 to change, the `ttl` going from `60` to `1`. Apply, then `terraform plan` → `No changes.`
- [ ] **Ad-Blocker, if its public IP changed:** put the new address in `server/adblocker/site/index.html` and tell the people who set it up on Windows or Linux, since those use the IP.
- [ ] **Old server:** **stop** it (don't delete it), turn off its automatic start (`Set-VM <name> -AutomaticStartAction Nothing`), and keep it for at least a week as the way back, until the new server's first nightly and weekly backups have passed. Stop means off: a running old VM would start its tunnel, bots and backups again.
- [ ] **Record the times** in the table at the top, and append the run to the build log.

## ↩️ Rolling back

Possible until people write to the new Nextcloud. After that, rolling back loses those writes, or you copy them over by hand first.

**Where back is:** the old VM, stopped but kept as `sandeepcloud-old` for at least a week (never `Remove-VM` before that). If the old VM is what failed, there is nothing to roll back to: restore an older snapshot onto a fresh VM instead (step 5, with its ID).

**Only one server may be live at any moment.** Two would share the tunnel's traffic, the Wazuh identity and the backup repository. So stop the new one first:

1. On the **new** server: `sudo systemctl disable --now cloudflared-tunnel wazuh-agent restic-backup-r2.timer restic-backup-homelab.timer`. The sites are down from here.
2. Start the **old** VM (`Start-VM sandeepcloud-old`). If step 7 turned its tunnel off, run `sudo systemctl enable --now cloudflared-tunnel` there. Wait for **Healthy**, with one replica.
3. On the old server, undo step 1 if it ran: `docker exec -u www-data sandeepcloud_nextcloud_1 php occ maintenance:mode --off`, `docker start uptime-kuma`, `sudo systemctl enable --now restic-backup-r2.timer restic-backup-homelab.timer` and `sudo systemctl start wazuh-agent`.
4. Check the sites (step 8), then rename the Tailscale nodes back.
5. Turn the new server off and keep it off (`Set-VM <name> -AutomaticStartAction Nothing`) until you're sure, then destroy it. Give the old VM its automatic start back: `Set-VM sandeepcloud-old -AutomaticStartAction Start -AutomaticStartDelay 60`.

**If the move changed DNS** (a server with a public IP), also put the old values back in `envs/cloudflare/terraform.tfvars`, plan, and apply. Going from the tunnel back to `sandeepcloud_origin = "ip"` replaces the 4 CNAMEs (**4 to add, 4 to destroy**) and **deletes the tunnel**, so coming back later needs a new tunnel and token. Without Terraform at hand, edit the same records in the dashboard, then make the variables match.

## 🔥 Fire drill teardown

The drill skips steps 1, 7 and 9, and `--drill` leaves the Wazuh agent and the backup timers off. To finish:

1. Note the times and anything that broke, and copy `/var/lib/sandeepcloud-provision/restore.info` into the build log.
2. [Destroy the Azure VM](../envs/azure-drill/README.md#destroy). Its disk holds a full copy of your data, so don't leave it for later. `az group exists --name rg-sandeepcloud-drill` must say `false`.
3. Tailscale: the ephemeral node `<host>-drill` disappears about an hour after the VM is gone. If it's still listed, delete it. Remove the temporary `tcp:8000` grant if you added it.
4. Cloudflare: delete the read-only R2 token.
5. Check the live server: the sites answer, and tonight's backup ends in `success`.
6. Fix this runbook and the scripts from what broke, in a PR.

The drill is also where these get tried, since a mistake there can't break a live server:

- Port-restricted egress (80/443, 53/853, NTP, Tailscale UDP 41641 and 3478) instead of all-outbound. Try it after the restore has passed, so a wrong rule doesn't get mixed up with a restore problem. (The wiki's git clone also needs TCP 22.)

## 🧭 Not in code yet

| Missing | Effect on this runbook | Tracked as |
|---|---|---|
| The Beszel agent in `provision/` | Step 9 reinstalls it by hand from the Homelab folder | Open |
| A static MAC in `New-SandeepCloudVM.ps1` | Step 2 sets it by hand | Open |
| Starting Nextcloud when another app's image can't be pulled | `restore.sh` leaves that app out and prints the command to add it later. It still stops if `nextcloud`, `db`, `redis` or `nginx` has no image: fix that, then start again on a clean VM | Changed 2026-12-21, not run in a full restore yet |
| Parts no run has covered | The 🏠 path ran for real on 2026-10-28 and the ☁️ drill on 2026-12-21, both SandeepCloud. The Ad-Blocker was restored on Azure on 2026-12-23. `--from homelab` hasn't run | Open |
