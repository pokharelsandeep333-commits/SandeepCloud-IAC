terraform {
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
      # Pinned to one minor release; Dependabot opens each bump as a PR (the lock file holds
      # the exact version). Nothing here is long-lived, so a bump needs no "No changes." plan.
      version = "~> 5.16.0"
    }
  }

  # No backend block, so state is a local file (gitignored). The drill lives for a few hours and
  # everything is in one resource group: if the state is ever lost, delete that group instead.
}
