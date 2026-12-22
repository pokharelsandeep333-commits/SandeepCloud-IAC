output "public_ip" {
  description = "The server's public address. Only the first login uses it."
  value       = azurerm_public_ip.drill.ip_address
}

output "first_login" {
  description = "SSH command for the first login, before Tailscale is up."
  value       = "ssh -o IdentitiesOnly=yes -i ~/.ssh/homelab_ed25519 ubuntu@${azurerm_public_ip.drill.ip_address}"
}
