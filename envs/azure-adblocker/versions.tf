terraform {
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
      # Pinned to one minor release. Dependabot opens each bump as a PR; this server is
      # long-lived, so merge it only after a plan here says "No changes." (the lock file holds
      # the exact version).
      version = "~> 5.16.0"
    }
  }
}
