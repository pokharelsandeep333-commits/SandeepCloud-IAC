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

variable "location" {
  description = "Azure region. The student subscription's policy allows only these five."
  type        = string
  default     = "northcentralus"

  validation {
    condition     = contains(["northcentralus", "canadacentral", "mexicocentral", "francecentral", "denmarkeast"], var.location)
    error_message = "The subscription's policy allows northcentralus, canadacentral, mexicocentral, francecentral and denmarkeast."
  }
}

variable "vm_size" {
  description = "VM size. The default matches the live VM (2 vCPU, 4 GiB, x64) and is the only 4 GiB x64 B-series size this subscription can use in North Central US (checked 2026-12-21); Standard_B2as_v2 has 8 GiB."
  type        = string
  default     = "Standard_B2als_v2"
}

variable "ubuntu_image_version" {
  description = "Version of Canonical's ubuntu-24_04-lts server image. latest, or a fixed one to repeat a drill exactly."
  type        = string
  default     = "latest"
}
