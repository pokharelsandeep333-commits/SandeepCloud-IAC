# Wazuh (manager, indexer, dashboard) on one EC2 server. Nothing can connect to it from the
# internet: agents and the dashboard come in over Tailscale, the first login over Session
# Manager. Steps, costs and choices: README.md.

locals {
  name     = "wazuh"
  region   = "us-east-2" # the account's only Region
  timezone = "America/Chicago"
}

# --- Network: its own small VPC with one public subnet ------------------------------------------

#trivy:ignore:AWS-0178 reason: flow logs cost money, and nothing is let in
resource "aws_vpc" "wazuh" {
  #checkov:skip=CKV2_AWS_11:Flow logs cost money, and nothing is let in. Wazuh itself logs what happens on the server
  cidr_block           = "10.92.0.0/24" # next to Azure's 10.90 and 10.91, clear of Docker's pools
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = local.name }
}

# The VPC's built-in group would allow traffic between its members. Empty it, so it's useless
resource "aws_default_security_group" "wazuh" {
  vpc_id = aws_vpc.wazuh.id
}

resource "aws_internet_gateway" "wazuh" {
  vpc_id = aws_vpc.wazuh.id

  tags = { Name = local.name }
}

# The public address is the cheapest way out ($3.65 a month; a NAT gateway is over $30). It's set
# here and not on the server: a stopped server has no public address, and Terraform would read
# that as a change that needs a new server.
#trivy:ignore:AWS-0164 reason: outbound only; the security group lets nothing in
resource "aws_subnet" "wazuh" {
  #checkov:skip=CKV_AWS_130:Outbound only. The security group lets nothing in, and a NAT gateway costs more than the server's disk and address together
  vpc_id                  = aws_vpc.wazuh.id
  cidr_block              = "10.92.0.0/26"
  availability_zone       = "${local.region}a"
  map_public_ip_on_launch = true

  tags = { Name = local.name }
}

resource "aws_route_table" "wazuh" {
  vpc_id = aws_vpc.wazuh.id

  tags = { Name = local.name }
}

resource "aws_route" "internet" {
  route_table_id         = aws_route_table.wazuh.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.wazuh.id
}

resource "aws_route_table_association" "wazuh" {
  subnet_id      = aws_subnet.wazuh.id
  route_table_id = aws_route_table.wazuh.id
}

# No ingress rules at all, on purpose. Tailscale needs none.
resource "aws_security_group" "wazuh" {
  name        = local.name
  description = "Wazuh server - nothing in, updates and Tailscale out"
  vpc_id      = aws_vpc.wazuh.id

  tags = { Name = local.name }

  lifecycle {
    create_before_destroy = true
  }
}

#trivy:ignore:AWS-0104 reason: updates, image pulls, R2 and Tailscale have no fixed addresses; limited by port instead
resource "aws_vpc_security_group_egress_rule" "out" {
  for_each = {
    http  = { protocol = "tcp", from = 80, to = 80, why = "Ubuntu package mirrors" }
    https = { protocol = "tcp", from = 443, to = 443, why = "Updates, images, vulnerability feed, backups, Tailscale, Session Manager" }
    udp   = { protocol = "udp", from = 1, to = 65535, why = "Tailscale direct connections, which use any UDP port" }
  }

  security_group_id = aws_security_group.wazuh.id
  description       = each.value.why
  ip_protocol       = each.value.protocol
  from_port         = each.value.from
  to_port           = each.value.to
  cidr_ipv4         = "0.0.0.0/0"
}

# --- The server's role: Session Manager only, no access to anything else in the account -----------

data "aws_iam_policy_document" "ec2_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "server" {
  name               = "${local.name}-server"
  description        = "Wazuh server - lets Session Manager open a terminal on it"
  assume_role_policy = data.aws_iam_policy_document.ec2_trust.json
}

resource "aws_iam_role_policy_attachment" "session_manager" {
  role       = aws_iam_role.server.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "server" {
  name = "${local.name}-server"
  role = aws_iam_role.server.name
}

# --- The server ---------------------------------------------------------------------------------

# Canonical's newest Ubuntu 24.04, which has the Session Manager agent built in
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
}

resource "aws_instance" "wazuh" {
  #checkov:skip=CKV_AWS_126:Detailed monitoring costs about $2 a month. Uptime Kuma notices within minutes when the server goes quiet
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "m7i-flex.large" # 2 vCPU, 8 GB: the biggest the Free plan allows
  subnet_id              = aws_subnet.wazuh.id
  vpc_security_group_ids = [aws_security_group.wazuh.id]
  iam_instance_profile   = aws_iam_instance_profile.server.name
  ebs_optimized          = true

  disable_api_termination              = var.termination_protection
  instance_initiated_shutdown_behavior = "stop"

  # IMDSv2 only, one hop: containers can't reach the server's role
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  # 60 GB: the vulnerability feed settles at about 15 GB, but needed over 30 GB free to load the
  # first time (measured on the homelab). gp3 can grow later, never shrink.
  root_block_device {
    volume_type = "gp3"
    volume_size = 60
    encrypted   = true

    tags = { Name = local.name }
  }

  # Same first-boot file as every other server. No secrets in it: setup.sh or restore.sh asks for
  # them later. Git on Windows checks the file out with CRLF line endings, so they go back to LF
  user_data = replace(templatefile("${path.root}/../../server/provision/cloud-init.yaml.tftpl", {
    host           = local.name
    ssh_public_key = var.ssh_public_key
    repo_ref       = var.repo_ref
  }), "\r\n", "\n")

  tags = { Name = local.name }

  # ami and user_data only matter on the first boot. A newer image or commit must not touch a live
  # server. prevent_destroy: on since the rebuild test passed (README.md)
  lifecycle {
    prevent_destroy = true
    ignore_changes  = [ami, user_data]
  }

  # The server needs its way out from the first second
  depends_on = [
    aws_route.internet,
    aws_route_table_association.wazuh,
    aws_vpc_security_group_egress_rule.out,
  ]
}

# --- Running hours: start and stop on a clock, only when run_hours is set --------------------------

locals {
  schedules = var.run_hours == null ? {} : {
    start = { hour = var.run_hours.start, action = "startInstances" }
    stop  = { hour = var.run_hours.stop, action = "stopInstances" }
  }
}

data "aws_iam_policy_document" "scheduler_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }

    # Only schedules from this account's own group may use the role
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.account_id]
    }

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = ["arn:aws:scheduler:${local.region}:${var.account_id}:schedule-group/${local.name}"]
    }
  }
}

data "aws_iam_policy_document" "scheduler" {
  statement {
    actions   = ["ec2:StartInstances", "ec2:StopInstances"]
    resources = [aws_instance.wazuh.arn]
  }
}

resource "aws_iam_role" "scheduler" {
  count = var.run_hours == null ? 0 : 1

  name               = "${local.name}-scheduler"
  description        = "Starts and stops the Wazuh server, nothing else"
  assume_role_policy = data.aws_iam_policy_document.scheduler_trust.json
}

resource "aws_iam_role_policy" "scheduler" {
  count = var.run_hours == null ? 0 : 1

  name   = "start-stop"
  role   = aws_iam_role.scheduler[0].id
  policy = data.aws_iam_policy_document.scheduler.json
}

resource "aws_scheduler_schedule_group" "wazuh" {
  count = var.run_hours == null ? 0 : 1

  name = local.name
}

resource "aws_scheduler_schedule" "power" {
  #checkov:skip=CKV_AWS_297:The schedule holds an hour and a server ID, nothing secret. AWS's own key is free, one of our own is $1 a month
  for_each = local.schedules

  name                         = "${local.name}-${each.key}"
  group_name                   = aws_scheduler_schedule_group.wazuh[0].name
  schedule_expression          = "cron(0 ${each.value.hour} * * ? *)"
  schedule_expression_timezone = local.timezone # follows summer time by itself

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = "arn:aws:scheduler:::aws-sdk:ec2:${each.value.action}"
    role_arn = aws_iam_role.scheduler[0].arn
    input    = jsonencode({ InstanceIds = [aws_instance.wazuh.id] })

    retry_policy {
      maximum_event_age_in_seconds = 3600
      maximum_retry_attempts       = 10
    }
  }

  depends_on = [aws_iam_role_policy.scheduler]
}
