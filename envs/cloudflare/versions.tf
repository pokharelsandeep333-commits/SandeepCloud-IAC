terraform {
  # 1.7+ for for_each in import blocks; 1.10+ for S3-native locking (here on R2).
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    cloudflare = {
      source = "cloudflare/cloudflare"
      # Pinned to one minor release. Dependabot opens each bump as a PR; merge it only after
      # a `terraform plan` on that branch says "No changes." (the lock file holds the exact version).
      version = "~> 5.30.0"
    }
  }
}
