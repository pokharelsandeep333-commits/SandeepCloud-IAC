# Signs in with the profile from `aws login`. The profile is named here on purpose: provider
# settings win over environment variables, and AWS_ACCESS_KEY_ID holds the R2 token.
# allowed_account_ids stops the plan if the profile ever points at another account.
provider "aws" {
  region              = local.region
  profile             = var.aws_profile
  allowed_account_ids = [var.account_id]

  default_tags {
    tags = {
      project = "sandeepcloud-iac"
      purpose = local.name
    }
  }
}
