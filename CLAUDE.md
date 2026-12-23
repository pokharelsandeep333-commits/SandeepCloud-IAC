# SandeepCloud-IAC

SandeepCloud as code: the server layer the VM runs (`server/`: compose files, provisioning, backups, restore), the Cloudflare zone in Terraform (`envs/cloudflare`, state in R2), and the former AWS stack in Terraform (archived 2026-12-09 in `archive/aws/`), all scanned in GitHub Actions with Checkov and Trivy. The goal: the whole stack can be rebuilt somewhere else in about an hour.

**Since 2026-10-28, SandeepCloud runs on a Hyper-V VM on the homelab laptop** behind a Cloudflare Tunnel (`server/homelab/hyperv/`, Tailscale name `sandeepcloud`). **It stays there** (decided 2026-12-07): no cloud provider for SandeepCloud. Azure for Students runs the Ad-Blocker, was used for the fire drill, and probably gets Uptime Kuma later. **Both AWS servers were torn down on 2026-10-29**, and on **2026-12-09 the CloudTrail trail, both S3 buckets (trail logs and the AWS Terraform state) and the Wazuh reader user/stack were deleted**; the account closes 2026-12-27. **The AWS Terraform (`bootstrap/`, `envs/prod`, `modules/web-host`) was archived the same day in `archive/aws/`** (Sandeep's call): frozen reference code, out of validate/TFLint/Checkov/Trivy in CI. Don't edit it or bump its pins. **The Ad-Blocker is live on Azure since 2026-12-23** (`envs/azure-adblocker`): public encrypted DNS and the setup page on `dns.`, dashboard on Tailscale only. Changes on it are recorded like changes on the VM (below).

## Context lives in the vault, not here

This folder holds the code. The project's memory (state, decisions, inventory, logs and tasks) lives in the Obsidian vault at **`../Obsidian Vault/LLM-Wiki/Projects/Homelab projects/SandeepCloud IaC/`** (path relative to this folder; both sit in the same OneDrive root; moved there from `Projects/SandeepCloud IaC/` on 2026-12-09). The project's short name there is `IaC`.

**Session routine:** follow the "Project memory" section of the vault's `CLAUDE.md` (`../Obsidian Vault/LLM-Wiki/CLAUDE.md`). For this project:

- Hub: `Projects/Homelab projects/SandeepCloud IaC/00 IaC - Project Hub.md`
- Task board: `Projects/Homelab projects/SandeepCloud IaC/05 IaC - Task Board.md`
- The hub's status box is **rewritten** each session, never stacked: move the text it replaces to `IaC - Hub History.md` first.

What this project adds to that routine:

- Its 01 note is `01 IaC - Current AWS Inventory.md` (every live resource with its ID and import plan). If it's more than about two weeks old, re-verify the parts you're about to touch.
- Check `02 IaC - Design and Decisions.md` before changing a design choice.
- Only edit files in the `Homelab projects/SandeepCloud IaC` folder of the vault, and never put secrets or machine-local paths in vault notes.

**The homelab laptop's notes, for context.** SandeepCloud's VM runs on the homelab laptop, whose notes sit next to this project's, in **`../Obsidian Vault/LLM-Wiki/Projects/Homelab projects/`** (start at `00 Homelab - Project Hub`; reorganized 2026-11-08). Read a note there when a task touches the laptop. They're read-only from here (see the rule above).

| Note | Read it for |
|---|---|
| **Homelab Laptop/00 Homelab Laptop - Project Hub** and **05 … Task Board** | The laptop's current state and open tasks |
| Homelab Laptop/03 Homelab Laptop - Build Log, Problems and Solutions | The old "doc 08" (same Part numbers): WSL/Docker, the Wazuh manager, the watcher and Uptime Kuma (§10.6), CIS hardening |
| Wazuh/07 Wazuh - Triage Playbook | Handling a Wazuh alert |
| 05 Wazuh - Build Log, Problems and Solutions / 06 Wazuh - What It Does | Wazuh history and custom rules / a plain-language overview |
| 03 Wazuh - AWS CloudTrail Integration | History: how Wazuh read this account's trail bucket (reader turned off and trail deleted 2026-12-09) |
| Tailscale/ 01 / 04 | The tailnet design and the access policy (`tag:server`, ports 1514 and 8000) |

## Changes on the sandeepcloud VM

The VM runs this repo's `server/` files and is kept matching `main`. **Any change on the VM** (packages, containers and images, compose or config files, timers, users and keys, Tailscale, the tunnel, backups) is recorded in **both** places, in the same session:

- **The repo:** the change lands in `server/` (branch + PR; commit and push only when Sandeep asks). If something was changed live on the VM first, bring the repo back in line before the session ends, or note the drift on the task board.
- **The vault** (`Projects/Homelab projects/SandeepCloud IaC/`): an entry in **03**, the task board **05**, the hub's status box; **01** when something appears or disappears, **02** when a design choice changes. If the change also touches the homelab laptop (Hyper-V, firewall, Wazuh, Beszel, Serve), add a Part to `Homelab Laptop/03` too (from a Homelab-folder session).

Production changes on the VM are still Sandeep's to run or approve.

## Hard dates

- **The AWS account is on the Free plan and closes on 2026-12-27 19:46 UTC** (decided: let it close; $53.96 credit left on 2026-12-09). Nothing of SandeepCloud is left in it since 2026-12-09.
- **No other AWS account exists.** The SRI study used this same account and is finished there (checked 2026-12-21). Sandeep has left AWS: no new AWS work unless he asks.

## Who does what

- **Sandeep makes every AWS change.** He runs `terraform plan` / `apply` with `--profile sandeep-admin` and pastes plans here for review.
- **Claude is read-only in AWS.** Use profile `claude-readonly` (or the aws-mcp server, which uses it). It denies secrets, SSM parameters, KMS decrypt and **S3 GetObject**, so Claude can't read Terraform state, and that is intended.
- Claude may run, without asking: `terraform fmt`, `terraform validate`, `terraform init -backend=false`, `tflint`, `checkov`, `trivy config`, `gitleaks`, and read-only `aws ... describe/list/get` calls.
- Claude never runs: `terraform apply`, `destroy`, `import`, `state rm/mv`, or `init` against the real backend. Never call AWS write APIs either.
- **Commit and push only when Sandeep asks.** Branch first if on `main`.

## Rules for the code

1. **Import first, change later.** Phase 1 only describes what exists, using `import` blocks, until `terraform plan` says **"No changes."** Every improvement after that is a separate, reviewed change.
2. **Protect the live servers:** `prevent_destroy = true` and `ignore_changes = [ami, user_data]` on both `aws_instance` resources. Read every plan line marked `-/+` or `destroy` out loud before it goes anywhere near apply.
3. **No secrets in Terraform.** That covers `.tf`, tfvars, outputs and state. App `.env` files, DB passwords, API keys, the Wazuh reader's access key, the Tailscale auth key and the Cloudflare token all stay out. Pass the Cloudflare token via the `CLOUDFLARE_API_TOKEN` env var, read from a file outside this folder.
4. **Personal values go in `terraform.tfvars` (gitignored):** IPs, the account ID, email. Keep `terraform.tfvars.example` committed. Write `<ACCOUNT_ID>` in docs.
5. **Leave the CloudFormation stack `claude-readonly-role` alone.** (`wazuh-cloudtrail-reader` was deleted 2026-12-09.)
6. **CloudTrail:** the trail and its bucket were deleted 2026-12-09 and Wazuh's reader is off. If a trail is ever needed again on a new account, keep to one trail (the first copy of management events is free; a second is billed).
7. **Scanner findings:** fix what's free. Skip what costs money inline, with a reason (`#checkov:skip=ID:reason`), and record it in the README's accepted-risk table.
8. **GitHub Actions:** pin every third-party action to a full commit SHA (version in a comment), set `permissions:` per job, never use `pull_request_target`, and never run `apply` in CI.
9. Pin versions: `required_version` for Terraform, providers in `.terraform.lock.hcl` (commit it).
10. **Dependabot** (since 2026-12-10, `.github/dependabot.yml`) opens the version-bump PRs for Actions, `envs/cloudflare` and `envs/azure-drill` providers and the `server/` compose images; don't hand-bump what it covers. Before Sandeep merges one: a Terraform PR needs his `terraform plan` → `No changes.`; a Docker PR means a deploy on the VM in the same session (pull + `up -d`, his go) and a vault entry, so the VM keeps matching `main`.

## Layout

```
envs/cloudflare/  root module for the Cloudflare zone (state in R2)
envs/azure-drill/ root module for the fire drill VM on Azure for Students (local state; built and destroyed the same day)
envs/azure-adblocker/ root module for the Ad-Blocker VM on Azure for Students (state in R2; live since 2026-12-23)
modules/          cloudflare-zone/
server/           cloud-init, compose files, restore scripts (no secrets)
docs/             RUNBOOK-migrate.md
archive/aws/      former AWS stack: bootstrap/, envs/prod/, modules/web-host/ (frozen 2026-12-09)
.github/workflows/iac.yml
```

## Windows and OneDrive gotchas

- The path has spaces, so quote it in every shell command. Use `python`, not `python3`.
- Prefix AWS CLI calls in Git Bash with `PYTHONIOENCODING=utf-8 PYTHONUTF8=1`, or piped output crashes with a `charmap` error.
- **`.terraform/` is huge** (the AWS provider alone is several hundred MB per root module) and this folder syncs to OneDrive. Before the first `init`, set `TF_PLUGIN_CACHE_DIR` to a folder **outside** OneDrive (for example `%LOCALAPPDATA%\terraform-plugin-cache`). Check after the first init how much OneDrive actually syncs.
- Cost Explorer API calls cost $0.01 each. For the credit balance use `aws freetier get-account-plan-state` (free).
- SSH to the VM is **Tailscale SSH only** (`ssh sandeepcloud`); there is no break-glass OpenSSH key. The Ad-Blocker works the same way (`ssh adblocker`).
