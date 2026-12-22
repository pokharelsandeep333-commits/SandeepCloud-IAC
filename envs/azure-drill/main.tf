# Fire drill: one throwaway server on Azure for Students that rebuilds SandeepCloud from its
# backup, next to the live one. Everything is in one resource group and nothing here is
# protected from destroy, on purpose. Steps: README.md and docs/RUNBOOK-migrate.md.

locals {
  name = "sandeepcloud-drill"
  tags = {
    project = "sandeepcloud-iac"
    purpose = "fire-drill"
  }
}

resource "azurerm_resource_group" "drill" {
  name     = "rg-${local.name}"
  location = var.location
  tags     = local.tags
}

resource "azurerm_virtual_network" "drill" {
  name                = "vnet-${local.name}"
  resource_group_name = azurerm_resource_group.drill.name
  location            = azurerm_resource_group.drill.location
  address_space       = ["10.90.0.0/24"] # clear of Docker's 10.203/10.204 pools (daemon.json)
  tags                = local.tags
}

resource "azurerm_subnet" "drill" {
  name                            = "snet-${local.name}"
  resource_group_name             = azurerm_resource_group.drill.name
  virtual_network_name            = azurerm_virtual_network.drill.name
  address_prefixes                = ["10.90.0.0/26"]
  default_outbound_access_enabled = false # outbound goes through the server's own public IP
}

# No inbound rule at all once the first login is done: Azure's built-in rules deny everything
# from the internet. The sites are tested over the tailnet, so 80 and 443 stay closed too.
resource "azurerm_network_security_group" "drill" {
  name                = "nsg-${local.name}"
  resource_group_name = azurerm_resource_group.drill.name
  location            = azurerm_resource_group.drill.location
  tags                = local.tags
}

resource "azurerm_network_security_rule" "first_login" {
  count = var.ssh_source_ip == null ? 0 : 1

  name                        = "first-login-ssh"
  resource_group_name         = azurerm_resource_group.drill.name
  network_security_group_name = azurerm_network_security_group.drill.name
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = "${var.ssh_source_ip}/32"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "22"
}

resource "azurerm_subnet_network_security_group_association" "drill" {
  subnet_id                 = azurerm_subnet.drill.id
  network_security_group_id = azurerm_network_security_group.drill.id
}

# Outbound (apt, Docker Hub, R2, Tailscale) needs an explicit path: new Azure networks have no
# default internet access. A public IP is the cheapest one ($0.005 an hour) and also the way in
# for the first login, which a NAT gateway isn't.
resource "azurerm_public_ip" "drill" {
  name                = "pip-${local.name}"
  resource_group_name = azurerm_resource_group.drill.name
  location            = azurerm_resource_group.drill.location
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = local.tags
}

#trivy:ignore:AZU-0076 reason: see azurerm_public_ip above; the security group lets nothing in after the first login
resource "azurerm_network_interface" "drill" {
  #checkov:skip=CKV_AZURE_119:The server's only way out and the first login use this IP; inbound is closed after that and it lives for hours
  name                = "nic-${local.name}"
  resource_group_name = azurerm_resource_group.drill.name
  location            = azurerm_resource_group.drill.location
  tags                = local.tags

  ip_configuration {
    name                          = "primary"
    subnet_id                     = azurerm_subnet.drill.id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = azurerm_public_ip.drill.id
  }
}

# Also on the server itself, not just its subnet
resource "azurerm_network_interface_security_group_association" "drill" {
  network_interface_id      = azurerm_network_interface.drill.id
  network_security_group_id = azurerm_network_security_group.drill.id
}

resource "azurerm_linux_virtual_machine" "drill" {
  name                = "vm-${local.name}"
  computer_name       = "sandeepcloud" # cloud-init sets the same hostname
  resource_group_name = azurerm_resource_group.drill.name
  location            = azurerm_resource_group.drill.location
  size                = var.vm_size
  tags                = local.tags

  network_interface_ids = [azurerm_network_interface.drill.id]

  # The backups restore /home/ubuntu as uid 1000, so the admin has to be ubuntu
  admin_username                  = "ubuntu"
  disable_password_authentication = true
  allow_extension_operations      = false

  admin_ssh_key {
    username   = "ubuntu"
    public_key = var.ssh_public_key
  }

  # Same first-boot file as every other target. No secrets in it: restore.sh asks for them later.
  # Git on Windows checks the file out with CRLF line endings, so they go back to LF here
  custom_data = base64encode(replace(templatefile("${path.root}/../../server/provision/cloud-init.yaml.tftpl", {
    host           = "sandeepcloud"
    ssh_public_key = var.ssh_public_key
    repo_ref       = var.repo_ref
  }), "\r\n", "\n"))

  secure_boot_enabled = true
  vtpm_enabled        = true

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
    disk_size_gb         = 64 # the live VM has 60 GB and uses 14
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = var.ubuntu_image_version
  }

  boot_diagnostics {} # the boot log, if cloud-init fails before SSH works

  # cloud-init reads custom_data on the first boot only, and changing it rebuilds the server. So
  # closing port 22 mid-drill can't wipe it because the repo moved on. To rebuild on purpose:
  # terraform plan "-replace=azurerm_linux_virtual_machine.drill" -out tfplan
  lifecycle {
    ignore_changes = [custom_data]
  }

  # The firewall has to be in place before the server boots
  depends_on = [
    azurerm_subnet_network_security_group_association.drill,
    azurerm_network_interface_security_group_association.drill,
  ]
}
