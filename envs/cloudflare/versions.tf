terraform {
  # 1.7+ for for_each in import blocks; 1.10+ for S3-native locking (here on R2).
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    cloudflare = {
      source = "cloudflare/cloudflare"
      # 5.29.x since 2026-12-11 (Dependabot PR #53, plan: No changes.); Dependabot proposes later bumps
      version = "~> 5.29.0"
    }
  }
}
