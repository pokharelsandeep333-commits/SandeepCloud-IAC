# Signs in with your own `az login`. The subscription is named explicitly, so a plan can't land
# in whichever subscription the CLI happens to have selected.
provider "azurerm" {
  subscription_id = var.subscription_id

  # Compute and Network are already registered. Without this the provider registers dozens of
  # services in the subscription on its first run.
  resource_provider_registrations = "none"

  features {
    virtual_machine {
      delete_os_disk_on_deletion = true # terraform destroy leaves no disk behind to pay for
    }
  }
}
