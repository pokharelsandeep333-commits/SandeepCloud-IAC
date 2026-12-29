# envs/azure-adblocker/

The **Ad-Blocker**: AdGuard Home on one small, long-lived VM on Azure for Students, with Uptime Kuma next to it. Encrypted DNS is public, and the dashboards aren't.

| Address | Goes through | Who can reach it |
|---|---|---|
| `https://dns.sandeeppokharel.com.np/dns-query` (iPhone, browsers) | Public IP, nginx on 443 | Everyone |
| `https://dns.sandeeppokharel.com.np/`, the setup page for every kind of device | Public IP, nginx on 443 | Everyone |
| `dns.sandeeppokharel.com.np` on 853, DNS over TLS (Android) | Public IP, AdGuard Home itself | Everyone |
| `https://<machine>.<tailnet>.ts.net:8443`, the AdGuard dashboard | Tailscale Serve | Devices on the tailnet |
| `https://<machine>.<tailnet>.ts.net:3443`, Uptime Kuma | Tailscale Serve | Devices on the tailnet, and SandeepCloud for its pushes |

Every other path on `dns.` answers 404. nginx limits each client to 30 lookups a second, and 10 requests a second for the page. On 853, `dot-limit.service` allows each address 50 connections and 200 packets a second.

| What | Choice | Why |
|---|---|---|
| Region | North Central US | The subscription's policy allows five regions; this is the closest |
| Size | `Standard_B2ats_v2`: 2 vCPU, 1 GiB, x64 | 750 free hours a month. `bootstrap.sh` adds 1 GB of swap |
| Disk | 32 GiB Standard SSD | The old server had 25 GB |
| Image | Canonical Ubuntu 26.04 LTS | Same as the old server. 24.04's nginx is too old for `http2 on;` |
| Inbound | 443, 853 and 80 from everywhere. Port 22 from one IP while `ssh_source_ip` is set | DNS over HTTPS; DNS over TLS; Let's Encrypt renewals and the redirect; the first login |
| State | R2, next to `envs/cloudflare`'s | The server is long-lived |

**Cost:** about **$6.50 a month** from the student credit: public IP $3.65, disk about $2.80 with its operations. The VM showed as free in the charges up to 2026-12-23. A budget emails you when the resource group reaches $8 in a month, or is forecast to pass $10. It only warns.

The VM and the public IP have `prevent_destroy`. A new image, key or `repo_ref` doesn't rebuild the VM.

## 1. Build (Sandeep, a fresh PowerShell window)

`repo_ref` has to be a commit that is on GitHub, so merge first and be on that same commit locally. The state is in R2, so this needs the R2 state token, as in [`envs/cloudflare`](../cloudflare/README.md#4-plan-in-a-fresh-powershell-window). `backend.hcl` is the same file.

```powershell
cd "C:\Users\DSU\OneDrive - Dakota State University\SandeepCloud-IAC\envs\azure-adblocker"
$r2 = Get-Content "$env:USERPROFILE\.secrets\r2-tfstate.txt"
$env:AWS_ACCESS_KEY_ID = $r2[0].Trim(); $env:AWS_SECRET_ACCESS_KEY = $r2[1].Trim(); Remove-Variable r2
Remove-Item Env:AWS_SESSION_TOKEN, Env:AWS_PROFILE -ErrorAction SilentlyContinue
$env:TF_DATA_DIR = "$env:LOCALAPPDATA\terraform-data\azure-adblocker"   # keeps the provider out of OneDrive
az account show --query "{name:name, state:state}"                      # Azure for Students, Enabled
Copy-Item ..\cloudflare\backend.hcl backend.hcl
Copy-Item terraform.tfvars.example terraform.tfvars                     # then fill it in
terraform init "-backend-config=backend.hcl"
terraform plan -out tfplan
```

**Expected:** `Plan: 14 to add, 0 to change, 0 to destroy.` Read the plan, then:

```powershell
terraform apply tfplan
Remove-Item tfplan
terraform output -raw first_login
```

## 2. Restore

Follow the runbook with `adblocker` as the host: [wait for cloud-init](../../docs/RUNBOOK-migrate.md#3-wait-for-cloud-init), [fill in the keys](../../docs/RUNBOOK-migrate.md#4-fill-in-the-keys), [restore](../../docs/RUNBOOK-migrate.md#5-restore). The Ad-Blocker has its **own restic password** and R2 token. The Tailscale key gets `tag:server`.

```bash
sudo /home/ubuntu/SandeepCloud-IAC/server/provision/restore.sh adblocker
```

## 3. Close port 22 (once `ssh adblocker` works over Tailscale)

Set `ssh_source_ip = null` in `terraform.tfvars`, then `terraform plan -out tfplan`. **Expected:** `0 to add, 0 to change, 1 to destroy`, and the one is `azurerm_network_security_rule.first_login`. Then `terraform apply tfplan`.

## 4. Point `dns.` at it

In `envs/cloudflare/terraform.tfvars`, set `enable_adblocker = true` and `adblocker_ip` to `terraform output -raw public_ip`, then plan there. **Expected:** `1 to add, 0 to change, 0 to destroy`, and the one is `dns`. Apply.

## 5. Check the certificate, then test

The certificate comes back with the backup, and `certbot.timer` renews it. If the one in the backup has expired, or is about to, renew it by hand: Let's Encrypt can only do that once `dns.` points here. Use `ssh -t adblocker`, so certbot has a terminal:

```bash
sudo certbot certificates      # the expiry date
sudo certbot renew             # only renews when it's due
```

Then from the laptop. **Expected:** `200 application/dns-message`, `200 text/html`, then `200 application/x-apple-aspen-config`:

```bash
curl -s -o /dev/null -w '%{http_code} %{content_type}\n' 'https://dns.sandeeppokharel.com.np/dns-query?dns=AAABAAABAAAAAAAAA3d3dwdleGFtcGxlA2NvbQAAAQAB'
curl -s -o /dev/null -w '%{http_code} %{content_type}\n' https://dns.sandeeppokharel.com.np/
curl -s -o /dev/null -w '%{http_code} %{content_type}\n' https://dns.sandeeppokharel.com.np/adblocker-dns.mobileconfig
```

Open the dashboard at the address `restore.sh` printed. Move devices to `dns.` only after all of this works.

## 6. Phones and computers

The setup page has the steps for Windows, iPhone, Mac, Linux and Android: <https://dns.sandeeppokharel.com.np/>. In short, for phones:

- **Android 9 or newer:** Settings, Network & internet, Private DNS, "Private DNS provider hostname": `dns.sandeeppokharel.com.np`.
- **iPhone and iPad:** download the profile from the page and install it (Settings, General, VPN & Device Management), then choose it under DNS on that same page. The server signs [the plain file](../../server/adblocker/ios/adblocker-dns.mobileconfig) with its own certificate, again after each renewal. It holds the name only, so it keeps working if the server's IP changes.

**Windows needs the IP**, and so does Linux: if the address ever changes, change it in `server/adblocker/site/index.html` and tell the people who use it.

## 7. Afterwards

- **Wazuh:** this server was registered as a new agent on 2026-12-23. Backups since then hold its identity, so a rebuild from one of them comes back as the same agent.
- **Backups:** check that the first nightly run ends in `success`.
- **AdGuard Home:** the restore starts the version pinned in `server/adblocker/adguardhome/docker-compose.yml`. v1 reads a 0.107 config and upgrades it by itself (done live 2026-12-23).
- **Uptime Kuma** shares this server (`server/adblocker/uptime-kuma/`). Each container has a memory limit, so one can't take the other down. If available memory stays under about 100 MB, or DNS gets slow, give Kuma its own server.

## Taking it down

First set `enable_adblocker = false` in `envs/cloudflare` and apply. A record left pointing at a released address can be taken over by whoever gets that address next. Then remove both `prevent_destroy` lines here, and read the destroy plan before applying it.

## Accepted findings

| Check | Why it's accepted |
|---|---|
| `AZU-0047` open to the internet, `CKV_AZURE_160` port 80 | Public encrypted DNS is the product. Port 80 only answers Let's Encrypt and redirects |
| `CKV_AZURE_119` / `AZU-0076` public IP on the network interface | `dns.` has to be reachable from the internet. Only 80, 443 and 853 are open |
