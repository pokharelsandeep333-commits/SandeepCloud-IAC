# 🗄️ Archived: the AWS stack (2026-10-23 → 2026-12-09)

**Frozen reference code. Nothing here runs anymore, and CI no longer validates, lints or scans it** (only `terraform fmt` and gitleaks still cover it).

| Folder | Was |
|---|---|
| [`bootstrap/`](bootstrap/README.md) | The S3 state bucket, local state, applied once per account |
| [`envs/prod/`](envs/prod/README.md) | Root module for the AWS account: backend, `import` blocks, account baseline (CloudTrail, DLM, budget), both servers |
| [`modules/web-host/`](modules/web-host/README.md) | One web server: instance, EIP, key pair, security group, rules, alarms |

## Why it's archived

- **2026-10-28:** SandeepCloud moved to a Hyper-V VM on the homelab laptop, behind a Cloudflare Tunnel ([`server/homelab/hyperv`](../../server/homelab/hyperv/)).
- **2026-10-29:** both EC2 servers (SandeepCloud and the Ad-Blocker) were destroyed with Terraform ([teardown steps](envs/prod/README.md#teardown-of-both-servers-2026-10)).
- **2026-12-07:** decided that SandeepCloud stays on the homelab VM. No cloud provider; Azure for Students is only for the fire drill and small extras.
- **2026-12-09:** the CloudTrail trail, its log bucket, **the Terraform state bucket** and the Wazuh reader user were deleted. `envs/prod` can no longer `init` its backend, and the state it described is gone.
- **2026-12-27 19:46 UTC:** the AWS account (Free plan) closes.

## What it still shows

How a live stack got adopted into Terraform without replacing anything (58 resources imported until `terraform plan` said `No changes.`, then refactored into a module with `moved` blocks), the security controls in the code, and the accepted-risk skips in the root [README](../../README.md) (Accepted risks).

## Reusing it

The relative module path still works (`envs/prod` → `../../modules/web-host`). To use any of it on a new AWS account, copy it out of `archive/`, make a fresh state bucket with `bootstrap/` first, and put it back into CI. The lock files pin the AWS provider as of the archive date. The provider-neutral rebuild path is `server/provision/` plus a compute module for whichever cloud runs it.
