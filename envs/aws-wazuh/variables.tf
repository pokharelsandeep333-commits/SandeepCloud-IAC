variable "account_id" {
  description = "AWS account ID the server belongs in. Set in terraform.tfvars (gitignored)."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be 12 digits."
  }
}

variable "aws_profile" {
  description = "AWS CLI profile to sign in with (aws login --profile ...)."
  type        = string
  default     = "sandeep-main"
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
  description = "Public half of the admin's SSH key (ssh-ed25519, comment optional). A spare only: no rule opens port 22, and logins go over Session Manager, then Tailscale SSH."
  type        = string

  validation {
    # The comment goes into YAML, so only plain characters
    condition     = can(regex("^ssh-ed25519 [A-Za-z0-9+/=]+( [A-Za-z0-9@._-]+)?$", var.ssh_public_key))
    error_message = "ssh_public_key must be one ssh-ed25519 public key line; leave the comment out if it has spaces or symbols."
  }
}

variable "run_hours" {
  description = "Hours (0-23, South Dakota time) to start and stop the server every day, like { start = 12, stop = 22 }. null keeps it on day and night."
  type = object({
    start = number
    stop  = number
  })
  default = null

  validation {
    condition = var.run_hours == null || try(
      var.run_hours.start != var.run_hours.stop && alltrue([
        for h in [var.run_hours.start, var.run_hours.stop] : h >= 0 && h <= 23 && floor(h) == h
      ]), false
    )
    error_message = "run_hours needs two different whole hours from 0 to 23, or null."
  }
}

variable "termination_protection" {
  description = "AWS refuses to delete the server while this is true. Set it to false (and apply) only to rebuild or remove the server on purpose."
  type        = bool
  default     = true
}
