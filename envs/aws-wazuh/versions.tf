terraform {
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # Pinned to one minor release. Dependabot opens each bump as a PR; merge it only after a
      # plan here says "No changes." (the lock file holds the exact version).
      version = "~> 6.75.0"
    }
  }
}
