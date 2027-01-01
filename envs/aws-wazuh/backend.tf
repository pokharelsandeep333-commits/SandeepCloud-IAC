# State in Cloudflare R2, in the same bucket as the other long-lived servers. The bucket and the
# endpoint come from backend.hcl (gitignored), the R2 token from AWS_ACCESS_KEY_ID /
# AWS_SECRET_ACCESS_KEY (README.md). Those two are for R2 only: the AWS provider signs in with
# a named profile (providers.tf).
terraform {
  backend "s3" {
    key          = "envs/aws-wazuh/terraform.tfstate"
    region       = "auto"
    use_lockfile = true

    # R2 isn't AWS: no STS, no regions, no AWS account, path-style URLs
    use_path_style              = true
    skip_credentials_validation = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_s3_checksum            = true
  }
}
