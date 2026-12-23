# The Ad-Blocker: AdGuard Home behind nginx on one small, long-lived VM on Azure for Students.
# DNS over HTTPS is public on dns.sandeeppokharel.com.np; the dashboard opens over Tailscale
# only. Steps: README.md.

locals {
  name     = "adblocker"
  location = "northcentralus" # one of the five regions the student subscription allows
  tags = {
    project = "sandeepcloud-iac"
    purpose = "adblocker"
  }
}

resource "azurerm_resource_group" "adblocker" {
  name     = "rg-${local.name}"
  location = local.location
  tags     = local.tags
}

resource "azurerm_virtual_network" "adblocker" {
  name                = "vnet-${local.name}"
  resource_group_name = azurerm_resource_group.adblocker.name
  location            = azurerm_resource_group.adblocker.location
  address_space       = ["10.91.0.0/24"] # next to the drill's 10.90.0.0/24, clear of Docker's pools
  tags                = local.tags
}

resource "azurerm_subnet" "adblocker" {
  name                            = "snet-${local.name}"
  resource_group_name             = azurerm_resource_group.adblocker.name
  virtual_network_name            = azurerm_virtual_network.adblocker.name
  address_prefixes                = ["10.91.0.0/26"]
  default_outbound_access_enabled = false # outbound goes through the server's own public IP
}

# Azure's built-in rules deny everything else from the internet. The dashboard and SSH go over
# Tailscale, which needs no inbound rule.
resource "azurerm_network_security_group" "adblocker" {
  name                = "nsg-${local.name}"
  resource_group_name = azurerm_resource_group.adblocker.name
  location            = azurerm_resource_group.adblocker.location
  tags                = local.tags
}

#trivy:ignore:AZU-0047 reason: public encrypted DNS is the product; 80 is for Let's Encrypt and the redirect
resource "azurerm_network_security_rule" "public" {
  #checkov:skip=CKV_AZURE_160:Port 80 only answers Let's Encrypt renewals and redirects to HTTPS
  for_each = {
    https = { port = "443", priority = 100 } # DNS over HTTPS
    http  = { port = "80", priority = 110 }  # Let's Encrypt renewal and the redirect to HTTPS
    dot   = { port = "853", priority = 120 } # DNS over TLS, for Android's Private DNS
  }

  name                        = "public-${each.key}"
  resource_group_name         = azurerm_resource_group.adblocker.name
  network_security_group_name = azurerm_network_security_group.adblocker.name
  priority                    = each.value.priority
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = "Internet"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = each.value.port
}

resource "azurerm_network_security_rule" "first_login" {
  count = var.ssh_source_ip == null ? 0 : 1

  name                        = "first-login-ssh"
  resource_group_name         = azurerm_resource_group.adblocker.name
  network_security_group_name = azurerm_network_security_group.adblocker.name
  priority                    = 200
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = "${var.ssh_source_ip}/32"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "22"
}

resource "azurerm_subnet_network_security_group_association" "adblocker" {
  subnet_id                 = azurerm_subnet.adblocker.id
  network_security_group_id = azurerm_network_security_group.adblocker.id
}

# dns. points here, so losing this address breaks every device that uses the Ad-Blocker. Before
# it is ever released on purpose, set enable_adblocker = false in envs/cloudflare: whoever gets
# the address next could otherwise answer for dns.
resource "azurerm_public_ip" "adblocker" {
  name                = "pip-${local.name}"
  resource_group_name = azurerm_resource_group.adblocker.name
  location            = azurerm_resource_group.adblocker.location
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = local.tags

  lifecycle {
    prevent_destroy = true
  }
}

#trivy:ignore:AZU-0076 reason: dns. has to be reachable from the internet; the security group opens only 80, 443 and 853
resource "azurerm_network_interface" "adblocker" {
  #checkov:skip=CKV_AZURE_119:dns. has to be reachable from the internet; the security group opens only 80, 443 and 853
  name                = "nic-${local.name}"
  resource_group_name = azurerm_resource_group.adblocker.name
  location            = azurerm_resource_group.adblocker.location
  tags                = local.tags

  ip_configuration {
    name                          = "primary"
    subnet_id                     = azurerm_subnet.adblocker.id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = azurerm_public_ip.adblocker.id
  }
}

# Also on the server itself, not just its subnet
resource "azurerm_network_interface_security_group_association" "adblocker" {
  network_interface_id      = azurerm_network_interface.adblocker.id
  network_security_group_id = azurerm_network_security_group.adblocker.id
}

resource "azurerm_linux_virtual_machine" "adblocker" {
  name                = "vm-${local.name}"
  computer_name       = local.name # cloud-init sets the same hostname
  resource_group_name = azurerm_resource_group.adblocker.name
  location            = azurerm_resource_group.adblocker.location
  size                = "Standard_B2ats_v2" # 2 vCPU, 1 GiB, x64: 750 free hours a month
  tags                = local.tags

  network_interface_ids = [azurerm_network_interface.adblocker.id]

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
    host           = local.name
    ssh_public_key = var.ssh_public_key
    repo_ref       = var.repo_ref
  }), "\r\n", "\n"))

  secure_boot_enabled = true
  vtpm_enabled        = true

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
    disk_size_gb         = 32
  }

  # 26.04, as on the old server: 24.04's nginx (1.24) is too old for "http2 on;"
  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-26_04-lts"
    sku       = "server"
    version   = "latest"
  }

  boot_diagnostics {} # the boot log, if cloud-init fails before SSH works

  # Changing any of these would rebuild the live server. They only matter on the first boot
  lifecycle {
    prevent_destroy = true
    ignore_changes  = [custom_data, admin_ssh_key, source_image_reference]
  }

  # The firewall has to be in place before the server boots
  depends_on = [
    azurerm_subnet_network_security_group_association.adblocker,
    azurerm_network_interface_security_group_association.adblocker,
  ]
}

# The DNS is open to everyone, so an email says when other people's traffic starts to cost money
resource "azurerm_consumption_budget_resource_group" "adblocker" {
  name              = "budget-${local.name}"
  resource_group_id = azurerm_resource_group.adblocker.id
  amount            = var.monthly_budget
  time_grain        = "Monthly"

  time_period {
    start_date = "${var.budget_start}T00:00:00Z"
  }

  notification {
    threshold      = 80
    threshold_type = "Actual"
    operator       = "GreaterThanOrEqualTo"
    contact_emails = [var.alert_email]
  }

  notification {
    threshold      = 100
    threshold_type = "Forecasted"
    operator       = "GreaterThanOrEqualTo"
    contact_emails = [var.alert_email]
  }
}
