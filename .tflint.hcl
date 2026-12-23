config {
  call_module_type = "local"
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# For envs/azure-drill and envs/azure-adblocker (the AWS ruleset went with the AWS code into archive/aws/ on 2026-12-09).
plugin "azurerm" {
  enabled = true
  version = "0.33.0"
  source  = "github.com/terraform-linters/tflint-ruleset-azurerm"
}
