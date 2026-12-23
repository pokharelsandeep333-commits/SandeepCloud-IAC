variable "subscription_id" {
  description = "Azure for Students subscription ID (az account show --query id -o tsv)."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$", var.subscription_id))
    error_message = "subscription_id must be a lowercase GUID."
  }
}

variable "repo_ref" {
  description = "Commit of this repo the server sets itself up from: a full SHA that is on GitHub (git rev-parse origin/main). Read on the first boot only."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{40}$", var.repo_ref))
    error_message = "repo_ref must be a full 40-character commit SHA, so a rebuild is repeatable."
  }
}

variable "ssh_public_key" {
  description = "Public half of the key for the first login, before Tailscale is up (ssh-ed25519, comment optional)."
  type        = string

  validation {
    # The comment goes into YAML, so only plain characters
    condition     = can(regex("^ssh-ed25519 [A-Za-z0-9+/=]+( [A-Za-z0-9@._-]+)?$", var.ssh_public_key))
    error_message = "ssh_public_key must be one ssh-ed25519 public key line; leave the comment out if it has spaces or symbols."
  }
}

variable "ssh_source_ip" {
  description = "Your own public IPv4 address, for the first login only. null closes port 22; set it back to null once Tailscale is up."
  type        = string
  default     = null

  validation {
    condition = var.ssh_source_ip == null || (
      can(cidrnetmask("${var.ssh_source_ip}/32")) && var.ssh_source_ip != "0.0.0.0"
    )
    error_message = "ssh_source_ip must be a single IPv4 address without a /mask, or null."
  }
}

variable "alert_email" {
  description = "Where the budget alert goes. Set in terraform.tfvars (gitignored)."
  type        = string

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.alert_email))
    error_message = "alert_email must be an email address."
  }
}

variable "monthly_budget" {
  description = "Budget for this server in USD a month. It normally costs about 6.50. Azure only sends an email; it doesn't stop anything."
  type        = number
  default     = 10
}

variable "budget_start" {
  description = "First month the budget counts, as YYYY-MM-01. Azure refuses a month that is already over when the budget is created, and changing this later recreates the budget."
  type        = string
  default     = "2027-01-01"

  validation {
    condition     = can(regex("^20[0-9]{2}-(0[1-9]|1[0-2])-01$", var.budget_start))
    error_message = "budget_start must be the first day of a month, like 2027-01-01."
  }
}
