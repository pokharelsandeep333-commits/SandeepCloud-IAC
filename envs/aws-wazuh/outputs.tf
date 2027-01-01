output "instance_id" {
  description = "The server's ID in EC2."
  value       = aws_instance.wazuh.id
}

output "first_login" {
  description = "Opens a terminal on the server in the browser (Session Manager), before Tailscale is up. Sign in to AWS first."
  value       = "https://${local.region}.console.aws.amazon.com/systems-manager/session-manager/${aws_instance.wazuh.id}?region=${local.region}"
}

output "running_hours" {
  description = "When the server runs."
  value       = var.run_hours == null ? "day and night" : "${var.run_hours.start}:00 to ${var.run_hours.stop}:00, ${local.timezone}"
}
