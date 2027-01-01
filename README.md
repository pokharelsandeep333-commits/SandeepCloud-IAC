<div align="center">

# 🏗️ SandeepCloud IaC

**My self-hosted cloud as code: a Nextcloud and apps server on my own hardware behind a Cloudflare Tunnel, and a public encrypted-DNS ad-blocker on Azure. It began as a live AWS stack, adopted into Terraform without replacing a single resource. Every pull request is scanned.**

[![IaC checks](https://github.com/pokharelsandeep333-commits/SandeepCloud-IAC/actions/workflows/iac.yml/badge.svg?branch=main)](https://github.com/pokharelsandeep333-commits/SandeepCloud-IAC/actions/workflows/iac.yml)
![Terraform](https://img.shields.io/badge/Terraform-1.17-7B42BC?logo=terraform&logoColor=white)
![Cloudflare provider](https://img.shields.io/badge/Cloudflare%20provider-5.x-F38020?logo=cloudflare&logoColor=white)
![Azure provider](https://img.shields.io/badge/Azure%20provider-5.x-0078D4)
![Checkov](https://img.shields.io/badge/scan-Checkov-6E40C9)
![Trivy](https://img.shields.io/badge/scan-Trivy-1904DA?logo=aqua&logoColor=white)
![gitleaks](https://img.shields.io/badge/secrets-gitleaks-E05D44)
![Actions pinned](https://img.shields.io/badge/actions-SHA--pinned-2EA44F?logo=githubactions&logoColor=white)

</div>

---

> [!NOTE]
> **Moved 2026-10-28:** SandeepCloud now runs on a Hyper-V VM on the homelab laptop, behind a Cloudflare Tunnel ([`server/homelab/hyperv`](server/homelab/hyperv/), `sandeepcloud_origin = "tunnel"`), and **stays there** (decided 2026-12-07). **Both AWS servers were torn down on 2026-10-29**, and the AWS Terraform was **archived on 2026-12-09** in [`archive/aws/`](archive/aws/README.md) after its state bucket was deleted. The Ad-Blocker has been live again since 2026-12-23, on Azure ([`envs/azure-adblocker`](envs/azure-adblocker/README.md)), and a Wazuh server runs on AWS since 2027-01-01, in a new account ([`envs/aws-wazuh`](envs/aws-wazuh/README.md)). Other AWS details here describe the stack before the teardown.

## ✨ At a glance

| | |
|---|---|
| 🎯 **Goal** | If the stack ever has to move, rebuild it from code in **about an hour**, not a weekend |
| 📦 **Managed** | The Cloudflare zone: its DNS records, the tunnel, Access, alerts and the Email Routing rules, the Ad-Blocker's VM on Azure, and the Wazuh server on AWS. All three keep their state in R2. Before: 58 live AWS resources while both EC2 servers ran (Elastic IPs, security groups, CloudTrail and its bucket, EBS snapshot policy, budget, alarms), archived 2026-12-09 |
| 🔁 **Adopted, not rebuilt** | The AWS stack and the Cloudflare zone were brought in with `import` blocks until `terraform plan` said **`No changes.`**, and the AWS code was then refactored into a module with `moved` blocks, still `No changes.` |
| 🧩 **Modular** | One `cloudflare-zone` module, where moving a server is one variable. The archived AWS code has a `web-host` module, called once per server, each with its own on/off switch |
| 🛡️ **Scanned** | `fmt` · `validate` · TFLint · Checkov · Trivy · gitleaks on every PR, with findings in GitHub code scanning. **Zero open findings**: every one was fixed or accepted in code with a reason |
| 🔐 **No secrets in code** | No passwords, keys or tokens in `.tf`, tfvars, outputs or state. Personal values stay in a gitignored `terraform.tfvars` |

## 🗺️ Architecture

### Now: SandeepCloud on the homelab behind a Cloudflare Tunnel, the Ad-Blocker on Azure, Wazuh on AWS

```mermaid
flowchart TB
    user([🌍 Visitors])
    devices([📱 Phones and computers<br/>that use the Ad-Blocker])
    admin([🧑‍💻 Admin PC<br/>on the tailnet])
    gh([GitHub Actions]) -->|push images| hub[(Docker Hub)]

    subgraph cf["☁️ Cloudflare · zone in Terraform"]
        edge["Edge: proxy + DNS<br/>apex · www · drive · wiki · sentry"]
        r2[("🪣 R2<br/>restic backups (SandeepCloud, Ad-Blocker, Wazuh)<br/>+ Terraform state")]
    end

    tailnet{{"🔒 Tailscale tailnet<br/>WireGuard + access policy"}}

    subgraph laptop["💻 Homelab laptop"]
        subgraph vm["🗄️ SandeepCloud VM · Hyper-V · Ubuntu 24.04 · no open ports"]
            cfd["cloudflared<br/>public door: the 5 sites"]
            ts["tailscaled<br/>private door: Tailscale SSH, Beszel :45876"]
            nginx["nginx :443<br/>origin certificate"]
            apps["Nextcloud · MariaDB · Redis<br/>Portfolio · ShiftSentry · wiki"]
            wt["Watchtower<br/>every 5 min"]
            jobs["restic timers · Wazuh agent · Beszel agent"]
        end
        subgraph wsl["WSL · Docker"]
            beszel["📊 Beszel hub<br/>localhost:8090"]
            rest[("rest-server<br/>append-only")]
        end
    end

    subgraph azure["☁️ Azure for Students · VM in Terraform"]
        subgraph ab["🚫 Ad-Blocker VM · Ubuntu 26.04"]
            abnginx["nginx :443<br/>DNS over HTTPS + setup page"]
            agh["AdGuard Home<br/>DNS over TLS :853"]
            kuma["Uptime Kuma<br/>Tailscale only :3443"]
            abjobs["restic timer · Wazuh agent · Beszel agent"]
        end
    end

    subgraph aws["☁️ AWS · EC2 server in Terraform · 10 hours a day"]
        wazuh["🛰️ Wazuh<br/>manager · indexer · dashboard<br/>nothing open to the internet"]
        hermes["🤖 Hermes<br/>AI agent, reads the alerts"]
    end

    telegram([📱 Telegram])

    devices -->|HTTPS| abnginx --> agh
    devices -->|TLS| agh
    abjobs -->|nightly| r2
    abjobs -->|"alerts :1514, via tailnet"| wazuh
    tailnet -.->|"SSH · dashboard"| ab
    tailnet -.->|"SSH · dashboard"| wazuh
    wazuh -->|daily| r2
    wazuh -.->|"pushes, via tailnet"| kuma
    wazuh -->|"level 7 and up"| hermes
    hermes -->|"only when needed"| telegram
    tailnet -.->|"web app"| hermes

    user -->|HTTPS| edge
    cfd ==>|"① VM dials out once, stays open"| edge
    edge -.->|"② each request comes back down ①"| cfd
    cfd -->|"localhost:443"| nginx --> apps

    admin -.->|"ssh sandeepcloud"| tailnet
    tailnet -.-> ts
    ts -.->|"shell"| apps
    kuma -.->|"checks the sites"| edge
    jobs -.->|"pushes, via tailnet"| kuma

    wt -->|pull| hub
    wt -.->|recreate| apps
    jobs -->|nightly| r2
    jobs -.->|"weekly, via tailnet"| rest
    jobs -->|"alerts :1514, via tailnet"| wazuh
    beszel -.->|"polls metrics :45876, via tailnet"| jobs
    beszel -.->|"polls metrics :45876, via tailnet"| abjobs
```

- **Two doors, both opened from the inside, so the VM has no open ports.** `cloudflared` is the public door: ① it dials out to Cloudflare once and keeps the connection open, ② each visitor's request comes back down that connection to nginx on `localhost:443`. `tailscaled` is the private door: Tailscale SSH, only for devices on the tailnet.
- **Wazuh has its own server on AWS since 2027-01-01,** in a new account. Nothing is open to the internet: the agents, the dashboard and SSH all come in over the tailnet. It runs 10 hours a day to save credits ([`envs/aws-wazuh`](envs/aws-wazuh/README.md)).
- **Hermes, an AI agent, runs next to Wazuh since 2027-01-01.** It reads the new alerts every 5 minutes, messages on Telegram only when something needs attention, and helps fix things in a chat. Its web app is on the tailnet only ([`server/hermes`](server/hermes/README.md)).
- **The old AWS stack is gone.** Both servers were torn down on 2026-10-29. The CloudTrail trail, both S3 buckets (trail logs and Terraform state) and the Wazuh reader were deleted on 2026-12-09; the account closed on 2026-12-27.
- **The Ad-Blocker is public on purpose.** Anyone can use its encrypted DNS: over HTTPS, and over TLS on port 853 for Android. [`dns.sandeeppokharel.com.np`](https://dns.sandeeppokharel.com.np/) has the setup steps for each device. Its dashboard and SSH are on the tailnet only. It was off from 2026-10-29 to 2026-12-23, then restored from its R2 backup with `restore.sh`.
- **Uptime Kuma runs next to the Ad-Blocker, not on the laptop it watches,** so an outage of the laptop or the home internet still sends an alert. It checks the public sites and expects regular pushes from the laptop and the backups. Tailnet only.
- **Resource history in Beszel (since 2026-10-29, the Ad-Blocker since 2026-12-23).** The hub in WSL polls each server's agent over the tailnet; the agent sees container stats through a filtered, stats-only Docker gateway, never the Docker socket. One installer for both servers: [`server/beszel`](server/beszel/README.md).
- **Deploys didn't change:** CI pushes to Docker Hub, and Watchtower on the server pulls every 5 minutes.

How the path from Cloudflare to nginx changed:

```mermaid
flowchart LR
    subgraph before["Before: AWS"]
        v1([Visitor]) --> e1[Cloudflare edge]
        e1 -->|"inbound to the server's public IP<br/>security group allows Cloudflare's ranges"| n1[nginx on EC2]
    end
    subgraph now["Now: Cloudflare Tunnel"]
        v2([Visitor]) --> e2[Cloudflare edge]
        c2[cloudflared on the VM] ==>|"① VM dials out once, stays open"| e2
        e2 -.->|"② each request comes back down ①"| c2
        c2 -->|localhost:443| n2[nginx on the VM]
    end
```

### Before the move: AWS (until 2026-10-28)

```mermaid
flowchart LR
    user([🌍 Internet])
    admin([🧑‍💻 Admin])

    subgraph cf[☁️ Cloudflare · zone in Terraform]
        proxy[Proxy + DNS]
        r2[(🪣 R2<br/>restic backups + Terraform state)]
    end

    subgraph aws[AWS · us-east-1 · default VPC]
        direction TB
        subgraph sc[🗄️ SandeepCloud · t3.small]
            nc[Nextcloud + apps<br/>Docker Compose]
        end
        subgraph ab[🚫 Ad-Blocker · t3.micro]
            dns[AdGuard Home<br/>DNS-over-HTTPS]
        end
        trail[(📜 CloudTrail bucket)]
        dlm[📸 DLM daily snapshots<br/>keep 7]
    end

    tailnet{{🔒 Tailscale}}
    wazuh[🛰️ Wazuh SIEM]
    home[(🏠 Homelab<br/>append-only rest-server)]

    user -->|HTTPS| proxy -->|80/443<br/>Cloudflare ranges only| nc
    user -->|DoH 443| dns
    admin -.->|SSH, no port 22 open| tailnet -.-> sc & ab
    trail -->|read-only| wazuh
    dlm -.-> sc & ab
    sc & ab -->|restic, nightly| r2
    sc & ab -.->|restic, weekly, over the tailnet| home
```

- **SandeepCloud** accepts web traffic **only from Cloudflare's published IP ranges** (30 rules: 15 ranges × ports 80 and 443).
- **The Ad-Blocker** is public on 80/443 by design: public DNS-over-HTTPS is the product. Its dashboard is IP-locked in nginx on the host.
- **Neither security group opens port 22.** SSH runs only over Tailscale.
- **CloudTrail** covers every region and validates its log files. A Wazuh SIEM reads the bucket as its own read-only IAM user, managed outside this repo.
- **Backups leave the account.** restic encrypts on each server, then copies nightly to Cloudflare R2 and weekly to an append-only rest-server on the homelab. Both are restore-tested.
- **DNS is code too.** The Cloudflare zone lives in `envs/cloudflare`, with state in R2, so it outlives the AWS account. Pointing a site at a new server is one variable and an apply.

## 🔄 CI pipeline

```mermaid
flowchart LR
    pr([🔀 Pull request / push to main]) --> lint & scan & leaks
    lint[🎨 Format · Validate · Lint<br/>fmt · validate · TFLint]
    scan[🛡️ Security scan<br/>Checkov + Trivy]
    leaks[🔐 Secret scan<br/>gitleaks, full history]
    scan -->|SARIF| cs[(📊 GitHub code scanning)]
```

| Job | What it runs | Fails the build? |
|---|---|---|
| 🎨 **Format · Validate · Lint** | `terraform fmt -check` (whole repo), `init -backend=false` + `validate` for `envs/cloudflare`, `envs/azure-drill`, `envs/azure-adblocker` and `envs/aws-wazuh`, TFLint | ✅ Yes |
| 🛡️ **Security scan** | Checkov (Terraform + this workflow) and Trivy, uploaded to code scanning, then a 🚦 gate | ✅ Yes, on any finding not skipped in code with a reason |
| 🔐 **Secret scan** | gitleaks across the **whole git history** | ✅ Yes |

`archive/` is frozen: validate, TFLint, Checkov and Trivy skip it; `fmt` and gitleaks still cover it.

**How the pipeline is locked down**

- 📌 Every action is pinned to a **full commit SHA**, and only to releases at least a week old.
- 🔑 `permissions: {}` at the top. Each job gets `contents: read`, and only the scan job gets `security-events: write`.
- 🧾 Trivy and gitleaks come from their release tarballs, **checked against SHA-256 hashes written in the workflow** rather than through third-party actions. (In March 2026 `trivy-action`'s tags were hijacked; see [GHSA-69fq-xp46-6x23](https://github.com/aquasecurity/trivy/security/advisories/GHSA-69fq-xp46-6x23).)
- 🚫 No `pull_request_target`, no cloud credentials in CI, and **`apply` never runs in CI**.
- 🤖 **Dependabot** ([`.github/dependabot.yml`](.github/dependabot.yml)) checks every Monday for newer Actions, Terraform providers and Docker images, with a 7-day cooldown, and opens PRs (minor and patch updates grouped). It never merges anything. A Terraform PR waits for a `No changes.` plan, and a Docker PR is deployed on its server when it merges. Own images and major upgrades of Nextcloud, MariaDB and Redis are ignored.

Each run writes a summary table per job to the run page.

## 🛡️ Security controls in the code

The rows under `archive/aws/` describe the former AWS stack.

| Control | Where |
|---|---|
| 🧷 `prevent_destroy` on the Ad-Blocker's VM and public IP, and on every mail record | `envs/azure-adblocker`, `modules/cloudflare-zone` |
| 🚪 No SSH from the internet: port 22 opens to one IP for the first login, then Tailscale SSH takes over | `envs/azure-adblocker`, `envs/azure-drill` |
| 🧱 A WAF rule blocks hidden files (`/.env`, `/.git`), and the wiki sits behind Cloudflare Access | `envs/cloudflare/waf.tf`, `access.tf` |
| 🔑 The tunnel token and the backup keys stay out of Terraform and its state | `envs/cloudflare/tunnel.tf`, `server/provision/` |
| 🚪 No inbound rules at all on the Wazuh server; IMDSv2 with one hop, encrypted disk, termination protection, `allowed_account_ids` | `envs/aws-wazuh` |
| 🧷 `prevent_destroy` + `ignore_changes = [ami, user_data]` on both servers: a new AMI can never replace a live box | `archive/aws/modules/web-host` |
| 🚪 No ingress on port 22; the module's input validation refuses it | `archive/aws/modules/web-host` |
| 🔐 IMDSv2 required, encrypted gp3 root volumes, termination protection | `archive/aws/modules/web-host` |
| 🛑 `allowed_account_ids`: Terraform refuses to run against any other AWS account | `archive/aws/*/providers.tf` |
| 🗄️ Remote state in S3: versioned, encrypted, public access blocked, TLS-only, S3-native locking | `archive/aws/bootstrap/` |
| 📜 Multi-region CloudTrail with log-file validation, bucket locked to the trail | `archive/aws/envs/prod/account.tf` |

## ⚠️ Accepted risks

Phase 3 took the first scan's **25 findings (Checkov 16, Trivy 9)** to zero: **7 fixed** and **18 accepted**. The rule was to fix what's free and accept what costs money or adds risk, with a reason. Each accepted risk is a `#checkov:skip=ID:reason` or `#trivy:ignore:ID` line next to the resource. Skipped checks are kept out of code scanning, so this table is where they're recorded.

**Fixed:** versioning on the CloudTrail bucket (deleted logs recoverable for 30 days), cleanup of unfinished uploads, and descriptions on every security group rule.

| Check | Resource | Why it's accepted |
|---|---|---|
| `CKV_AWS_35` / `AVD-AWS-0015`, `CKV_AWS_145` / `AVD-AWS-0132` customer-managed KMS key | CloudTrail, trail bucket, state bucket | SSE-S3 already encrypts at rest. A key costs $1/month, and the Wazuh reader would need `kms:Decrypt` in a stack managed outside this repo |
| `CKV_AWS_18` / `AVD-AWS-0089` access logging | trail bucket, state bucket | Needs a second bucket. CloudTrail already records bucket-level changes |
| `CKV_AWS_144` cross-region replication | trail bucket, state bucket | Doubles storage. Wazuh keeps an off-account copy of the trail, and state is rebuilt from code in a new account |
| `CKV2_AWS_62` event notifications | trail bucket, state bucket | Nothing consumes them. Wazuh polls the bucket |
| `CKV2_AWS_10` / `AVD-AWS-0162` CloudWatch Logs | CloudTrail | Ingestion is billed. Wazuh is where the logs get analysed |
| `CKV_AWS_252` SNS topic | CloudTrail | Nothing consumes per-file notifications |
| `CKV_AWS_126` detailed monitoring | both servers | About $2.10/instance/month. The status-check alarms already get free 1-minute metrics |
| `CKV2_AWS_41` no IAM role | both servers | Neither server calls AWS APIs. No role means no AWS credentials on the box to steal through IMDS |
| `CKV_AWS_260` port 80 open to all | Ad-Blocker | The HTTP-to-HTTPS redirect and Let's Encrypt HTTP-01 renewal |
| `AVD-AWS-0104` unrestricted egress | both servers | Updates, Docker pulls, Tailscale, Let's Encrypt and upstream DNS all need it. Port-restricted egress gets tried in the fire drill, where a wrong rule can't break a live server |
| `CKV_AZURE_119` / `AZU-0076` public IP on the network interface | fire drill VM (`envs/azure-drill`) | The cheapest way out to the internet and the way in for the first login. Nothing is let in after that, and the VM lives for hours |
| `AZU-0047`, `CKV_AZURE_160` ports 80, 443 and 853 open to all; `CKV_AZURE_119` / `AZU-0076` public IP | Ad-Blocker VM (`envs/azure-adblocker`) | Public encrypted DNS is the product (HTTPS, and TLS for Android). Port 80 only answers Let's Encrypt and redirects. The dashboard is on Tailscale only |

| `CKV_AWS_130` / `AWS-0164` public address, `AWS-0104` outbound to any address | Wazuh server (`envs/aws-wazuh`) | The cheapest way out: a NAT gateway costs over $30 a month. Nothing is let in, and outbound is limited to TCP 80 and 443, and UDP |
| `CKV2_AWS_11` / `AWS-0178` flow logs, `CKV_AWS_126` detailed monitoring, `CKV_AWS_297` customer-managed key on the schedules | Wazuh server (`envs/aws-wazuh`) | Each costs money and adds little: nothing is let in, Uptime Kuma watches the server, and a schedule only holds an hour and a server ID |
| Hermes, an AI agent, has full sudo (not a scanner finding) | Wazuh server (`server/hermes`) | It should help fix things, not only report. Alerts hold text that attackers write, so whoever tricks it controls that server. What limits it is in [its README](server/hermes/README.md) |

## 📁 Repository layout

```text
.
├── ☁️ envs/cloudflare/      Root module for the Cloudflare zone (DNS, tunnel, WAF, Access, alerts, Email Routing), state in R2
├── 🔥 envs/azure-drill/     Root module for the fire drill: one throwaway VM on Azure for Students
├── 🚫 envs/azure-adblocker/ Root module for the Ad-Blocker: one small, long-lived VM on Azure for Students, state in R2
├── 🛡️ envs/aws-wazuh/       Root module for the Wazuh server on AWS, state in R2
├── 🧩 modules/cloudflare-zone/  DNS records and Email Routing rules for one zone
├── 🖥️ server/               What runs inside the servers: compose files, host hardening, backups, cloud-init + restore
├── 📖 docs/                 RUNBOOK-migrate.md: the move, step by step
├── 🗄️ archive/aws/          The former AWS stack (bootstrap/, envs/prod/, modules/web-host/), frozen 2026-12-09
├── ⚙️ .github/workflows/    iac.yml: the CI pipeline above
└── 🔍 .tflint.hcl           TFLint config (Terraform, Azure and AWS rulesets)
```

## 🚀 Running it

Plans and applies run **locally from PowerShell**, never in CI. The step-by-step commands live with each root module:

- ☁️ [`envs/cloudflare/README.md`](envs/cloudflare/README.md): the zone, with its R2 backend and two scoped tokens
- 🔥 [`envs/azure-drill/README.md`](envs/azure-drill/README.md): the fire drill server, built and destroyed the same day
- 🚫 [`envs/azure-adblocker/README.md`](envs/azure-adblocker/README.md): the Ad-Blocker, from building it to pointing `dns.` at it
- 🛡️ [`envs/aws-wazuh/README.md`](envs/aws-wazuh/README.md): the Wazuh server, from building it to proving a rebuild
- 🗄️ Archived, for reference: [`archive/aws/bootstrap/README.md`](archive/aws/bootstrap/README.md) (state bucket) and [`archive/aws/envs/prod/README.md`](archive/aws/envs/prod/README.md) (the AWS account)

```powershell
terraform init "-backend-config=backend.hcl"   # backend.hcl and terraform.tfvars are gitignored
terraform plan -out tfplan                     # read every -/+ and destroy line before applying
terraform apply tfplan
```

In the archived AWS code, each server could be built alone with `enable_sandeepcloud` or `enable_adblocker` in `terraform.tfvars`; both were `false` after the teardown.

## 🧭 Roadmap

| Phase | What | Status |
|---|---|---|
| 0 | 🧰 Inventory, tooling, repo, state bucket | ✅ Done |
| 1 | 📥 Import all 58 resources → **`No changes.`**, then the module refactor | ✅ Done |
| 2 | 🔄 CI: fmt, validate, TFLint, Checkov, Trivy, gitleaks → code scanning | ✅ Done |
| 3 | 🩹 Triage findings: 25 → 0 (7 fixed, 18 accepted with reasons); the build now fails on any new one | ✅ Done |
| 4 | 👁️ GuardDuty + AWS Config + alerts | ❌ Dropped 2026-12-09: the AWS account closes 2026-12-27 |
| 5 | 🖥️ Server layer: compose files and host hardening, encrypted backups to R2 + homelab (restore-tested), provider-neutral cloud-init + `restore.sh`, the migration runbook, and the Cloudflare zone in Terraform (17 imported → **`No changes.`**) | ✅ Done: the Azure drill server was the last piece |
| 6 | 🔥 Fire drill: rebuild from zero on Azure for Students, restore, time it, tear it down | ✅ Passed 2026-12-21: restored in 26 minutes from an empty resource group, then tested, rebooted and torn down ([times](docs/RUNBOOK-migrate.md#-the-whole-move-at-a-glance)) |
| 7 | 🚚 The move off AWS | ✅ Done: SandeepCloud on the homelab since 2026-10-28 and staying there (decided 2026-12-07), both AWS servers torn down 2026-10-29, AWS code archived 2026-12-09 |
| 8 | 🚫 The Ad-Blocker back online, on Azure | ✅ Done 2026-12-23: built with Terraform, restored from its R2 backup, with DNS over TLS for Android and a [setup page](https://dns.sandeeppokharel.com.np/) |

---

<div align="center">
<sub>Built by <a href="https://github.com/pokharelsandeep333-commits">Sandeep Pokharel</a> · Terraform · Cloudflare · Azure · GitHub Actions</sub>
</div>
