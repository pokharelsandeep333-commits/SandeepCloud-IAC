# envs/azure-drill/

The **fire drill** server: one throwaway VM on Azure for Students that rebuilds SandeepCloud from its backup while the live one keeps running, gets timed, and is deleted the same day. The order of the whole drill is in [`docs/RUNBOOK-migrate.md`](../../docs/RUNBOOK-migrate.md#-the-azure-fire-drill-start-to-finish); this page has the Terraform part.

| What | Choice | Why |
|---|---|---|
| Region | North Central US | The subscription's policy allows five regions; this is the closest |
| Size | `Standard_B2als_v2`: 2 vCPU, 4 GiB, x64 | Same as the live VM. The only x64 4 GiB B-series size open to this subscription there (checked 2026-12-21) |
| Disk | 64 GiB Standard SSD, deleted with the VM | The live VM has 60 GB and uses 14 |
| Image | Canonical Ubuntu 24.04 LTS | Same as the live VM |
| Inbound | Nothing. Port 22 from one IP while `ssh_source_ip` is set | First login only; Tailscale SSH takes over. The sites are tested over the tailnet |
| Outbound | Through the VM's own public IP | New Azure networks have no internet access without an explicit way out |
| State | A local file, gitignored | It lives for hours. If it's lost, delete the resource group `rg-sandeepcloud-drill` instead |

**Cost** (Azure retail prices, North Central US, 2026-12-21): VM $0.0376/h, public IP $0.005/h, disk $4.80/month. About **$1.20 for a full day**, taken from the student credit. A stopped VM still pays for its disk and IP, so destroy it.

Everything is in one resource group with no `prevent_destroy`, on purpose. The first-boot file is the shared [`cloud-init.yaml.tftpl`](../../server/provision/cloud-init.yaml.tftpl). No secrets go into Terraform: `restore.sh` asks for them on the server.

## Build (Sandeep, PowerShell)

`repo_ref` has to be a commit that is on GitHub, because the server clones the repo at that commit. Be on that same commit locally too, since the first-boot file is read from your working copy.

```powershell
cd "C:\Users\DSU\OneDrive - Dakota State University\SandeepCloud-IAC\envs\azure-drill"
$env:TF_DATA_DIR = "$env:LOCALAPPDATA\terraform-data\azure-drill"   # keeps the provider out of OneDrive
az account show --query "{name:name, state:state}"                  # Azure for Students, Enabled
Copy-Item terraform.tfvars.example terraform.tfvars                 # then fill it in
terraform init
terraform plan -out tfplan
```

**Expected:** `Plan: 10 to add, 0 to change, 0 to destroy.` Paste the plan for review, then:

```powershell
terraform apply tfplan
terraform output -raw first_login
```

## Close port 22 (once Tailscale SSH works)

Set `ssh_source_ip = null` in `terraform.tfvars`, then `terraform plan -out tfplan`. **Expected:** `0 to add, 0 to change, 1 to destroy`, and the one is `azurerm_network_security_rule.first_login`. Stop if the VM is anywhere in that plan. Then `terraform apply tfplan`.

## Start again on a clean server

`restore.sh` refuses a server that already has data. To repeat the restore, for example from the weekly copy, rebuild only the VM (keep the quotes, or PowerShell splits the argument at the dot):

```powershell
terraform plan "-replace=azurerm_linux_virtual_machine.drill" -out tfplan
```

**Expected:** `1 to add, 0 to change, 1 to destroy`, and both are the VM. If you closed port 22, set `ssh_source_ip` again first, which adds the rule (`2 to add`).

Before the first login: `ssh-keygen -R <public IP>` (the new VM has new host keys), delete the old `sandeepcloud-drill` node in the Tailscale admin console, and make a new auth key. The old key worked once.

## Destroy

```powershell
terraform plan -destroy -out tfplan      # only rg-sandeepcloud-drill and what's in it
terraform apply tfplan
az group exists --name rg-sandeepcloud-drill      # false
Remove-Item tfplan, terraform.tfstate, terraform.tfstate.backup -ErrorAction SilentlyContinue
```

## Accepted findings

| Check | Why it's accepted |
|---|---|
| `CKV_AZURE_119` / `AZU-0076` public IP on the network interface | It's the cheapest way out to the internet and the way in for the first login. The security group lets nothing in after that, and the VM lives for hours |
