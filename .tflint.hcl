config {
  call_module_type = "local"
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# The AWS ruleset (tflint-ruleset-aws 0.50.0) went with the AWS code into
# archive/aws/ on 2026-12-09. Add an azurerm ruleset with the Azure compute module.
