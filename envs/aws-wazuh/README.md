# envs/aws-wazuh/

The **Wazuh server**: manager, indexer and dashboard on one EC2 server. Nothing on the internet can connect to it. What runs inside is in [`server/wazuh/`](../../server/wazuh/README.md), and the AI agent next to it in [`server/hermes/`](../../server/hermes/README.md).

| Who | Gets in through |
|---|---|
| Agents (port 1514) | Tailscale |
| The dashboard, `https://wazuh.<tailnet>.ts.net/` | Tailscale Serve |
| Hermes's web app, same address on port 9120 | Tailscale Serve, with its own login |
| The Beszel hub (port 45876, resource graphs) | Tailscale |
| Sandeep, first login | Session Manager, in the browser |
| Sandeep, after that | Tailscale SSH: `ssh ubuntu@wazuh` |

| What | Choice | Why |
|---|---|---|
| Region | `us-east-2` | The account's only Region |
| Size | `m7i-flex.large`: 2 vCPU, 8 GB | Wazuh asks for 8 GB, and it's the biggest the Free plan allows |
| Disk | 60 GB gp3, encrypted | The vulnerability feed settles at about 15 GB, but needs over 30 GB free the first time |
| Image | Canonical Ubuntu 24.04 LTS | Session Manager's agent is built in |
| Inbound | **No rules at all** | Tailscale and Session Manager both connect outwards |
| Role | Session Manager only | The server can't touch anything else in the account. Containers can't reach the role |
| State | R2, next to the other servers' | It outlives the AWS account |

**Cost**, from the account's credits (us-east-2 prices, 2027-01-01): server $0.0958 an hour, public address $0.005 an hour while it runs, disk $4.80 a month.

| Hours | A month |
|---|---|
| Day and night | about $78 |
| 10 hours a day | about $35 |

> [!IMPORTANT]
> The Free plan ends on **2027-06-25**, or when the credits run out, and AWS then closes the account. The backups are in R2, outside AWS, so Wazuh can be restored somewhere else.

## Before the first build

1. **Tailscale policy:** `tag:aws` has to exist, or the auth key can't be made.
2. **A Tailscale auth key:** one-off, tagged `tag:aws`.
3. **R2:** a new bucket for these backups, and a token for that bucket only (Object Read & Write). A new restic password, kept in Bitwarden.
4. **Uptime Kuma:** two push monitors. "Wazuh" (the check runs every 5 minutes, so an interval of 15 minutes) and "Wazuh backup" (26 hours).
5. **AWS budget:** the hand-made `monthly-cost` budget is at $90 since 2027-01-01. It counts cost before credits, so a low one goes off in the first week.

## 1. Build (Sandeep, a fresh PowerShell window)

`repo_ref` has to be a commit that is on GitHub, so merge first and be on that same commit locally. Two sign-ins are in play, and they don't mix: the R2 token in `AWS_ACCESS_KEY_ID` opens the state, and the profile named in `providers.tf` signs in to AWS.

```powershell
cd "C:\Users\DSU\OneDrive - Dakota State University\SandeepCloud-IAC\envs\aws-wazuh"
aws login --region us-east-2 --profile sandeep-main
$r2 = Get-Content "$env:USERPROFILE\.secrets\r2-tfstate.txt"
$env:AWS_ACCESS_KEY_ID = $r2[0].Trim(); $env:AWS_SECRET_ACCESS_KEY = $r2[1].Trim(); Remove-Variable r2
Remove-Item Env:AWS_SESSION_TOKEN, Env:AWS_PROFILE -ErrorAction SilentlyContinue
$env:TF_DATA_DIR = "$env:LOCALAPPDATA\terraform-data\aws-wazuh"   # keeps the provider out of OneDrive
Copy-Item ..\cloudflare\backend.hcl backend.hcl
Copy-Item terraform.tfvars.example terraform.tfvars               # then fill it in
terraform init "-backend-config=backend.hcl"
terraform plan -out tfplan
```

**Expected:** `Plan: 15 to add, 0 to change, 0 to destroy.` If the plan stops with an account or credentials error instead, the AWS provider picked up the R2 token: stop there. Read the plan, then:

```powershell
terraform apply tfplan
Remove-Item tfplan
terraform output -raw first_login
```

## 2. Set up Wazuh

Open the `first_login` address (sign in to AWS first). It can take 5 minutes before the server shows up there. In that terminal:

```bash
sudo cloud-init status --wait --long        # ends with: status: done
sudo cat /var/lib/sandeepcloud-provision/bootstrap.done
sudo /home/ubuntu/SandeepCloud-IAC/server/wazuh/setup.sh
```

`setup.sh` asks for the Tailscale key, a dashboard password, the Discord webhook and the "Wazuh" push URL. It ends with the dashboard's address. From then on, use `ssh ubuntu@wazuh`.

The first hour is busy: Wazuh loads its vulnerability feed. Watch the disk once: `df -h /`.

## 3. Backups

```bash
sudo nano /etc/restic/r2.env                 # only the RESTIC_REPOSITORY line: account ID, bucket, wazuh
sudo /home/ubuntu/SandeepCloud-IAC/server/backup/set-keys.sh   # asks for the keys, without showing them
sudo restic-target r2 init
sudo systemctl start restic-backup@r2.service
journalctl -u restic-backup@r2 -e            # read it to the end
sudo systemctl enable --now restic-backup-r2.timer
```

The repository path in `r2.env` ends in `/wazuh`. The timer fires at 06:15 UTC. If the server is off then, the backup runs at the next start.

## 4. Rebuild the server from its backup

**Passed on 2027-01-01:** all 99 files came back, and the restore itself took under 3 minutes. Everything in the dashboard from before the rebuild is gone; the alerts are back as files.

Pause the "Wazuh" monitor in Uptime Kuma first, and resume it at the end.

1. Make a fresh backup (`sudo systemctl start restic-backup@r2.service`) and write down the server's Tailscale IPv4 address.
2. In `terraform.tfvars`, set `termination_protection = false` and `repo_ref` to the newest commit on `main`. In `main.tf`, take out `prevent_destroy`. Plan and apply. **Expected:** `1 to change`.
3. `terraform plan "-replace=aws_instance.wazuh" -out tfplan`. **Expected:** `1 to add, 0 to change, 1 to destroy`, and the one is the server. Apply.
4. Delete the old `wazuh` machine in Tailscale before the restore, or the new one is called `wazuh-1`. Make a new auth key.
5. Log in with the new `first_login`, wait for cloud-init, fill in the backup keys as above, then:
   ```bash
   sudo /home/ubuntu/SandeepCloud-IAC/server/provision/restore.sh wazuh
   ```
6. In Tailscale, give the new machine the old IPv4 address (Machines, then Edit machine IPv4). Then run `sudo bash /home/ubuntu/SandeepCloud-IAC/server/beszel/install.sh` again, so Beszel's agent listens on it.
7. Check: the old dashboard password works, and last week's alert files are back in `/var/lib/docker/volumes/wazuh_logs/_data/alerts`.
8. Put `termination_protection` and `prevent_destroy` back to `true`, plan and apply. **Expected:** `1 to change`.

## 5. Running hours

On since 2027-01-01. The real hours are only in `terraform.tfvars`, which git ignores: they show when nobody is watching. An example:

```hcl
run_hours = { start = 8, stop = 18 } # example, South Dakota time
```

**Expected** the first time: `5 to add, 0 to change, 0 to destroy`. Set a maintenance window in Uptime Kuma for the hours it's off. Remove the line to go back to day and night. Nothing is watched while the server is off, and agents only hold on to a limited number of events.

To start it outside those hours: `aws ec2 start-instances --instance-ids <ID> --region us-east-2 --profile sandeep-main`. It stops again at the next stop time.

## Taking it down

Set `termination_protection = false` and apply, remove `prevent_destroy`, then read the destroy plan before applying it. The backups in R2 stay.

## Accepted findings

| Check | Why it's accepted |
|---|---|
| `CKV_AWS_130` / `AWS-0164` public address | The cheapest way out. No rule lets anything in, and a NAT gateway costs over $30 a month |
| `AWS-0104` outbound to any address | Updates, images, R2 and Tailscale have no fixed addresses. Limited to TCP 80 and 443, and UDP |
| `CKV2_AWS_11` / `AWS-0178` no flow logs | They cost money, and nothing is let in |
| `CKV_AWS_126` no detailed monitoring | About $2 a month. Uptime Kuma notices within minutes |
| `CKV_AWS_297` schedule without its own key | It holds an hour and a server ID. A key costs $1 a month |
