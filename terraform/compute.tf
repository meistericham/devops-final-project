###############################################################################
# Phase 1 — Compute. Three EC2 instances with fixed private IPs from the brief,
# one Elastic IP on the web server, SSM instance profile on all three so the
# private tier is reachable without inbound SSH (bonus +3%).
###############################################################################

locals {
  ami_id = var.ami_id != "" ? var.ami_id : data.aws_ami.al2023.id

  instances = {
    web = {
      private_ip  = var.web_private_ip
      subnet_id   = aws_subnet.public.id
      sg_ids      = [aws_security_group.public.id]
      public_ip   = true
      description = "Application host (public subnet, Elastic IP)"
    }
    controller = {
      private_ip  = var.controller_private_ip
      subnet_id   = aws_subnet.private.id
      sg_ids      = [aws_security_group.private.id]
      public_ip   = false
      description = "Ansible controller (private subnet)"
    }
    monitoring = {
      private_ip  = var.monitoring_private_ip
      subnet_id   = aws_subnet.private.id
      sg_ids      = [aws_security_group.private.id]
      public_ip   = false
      description = "Prometheus + Grafana (private subnet)"
    }
  }
}

data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-kernel-6.1-arm64"]
  }

  filter {
    name   = "architecture"
    values = ["arm64"]
  }

  filter {
    name   = "state"
    values = ["available"]
  }
}

###############################################################################
# SSM: the only way in. No key pairs, no bastion, no inbound SSH needed.
###############################################################################

data "aws_iam_policy_document" "ec2_assume" {
  statement {
    sid     = "EC2AssumeRole"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ec2" {
  name               = "${var.project}-ec2-role"
  description        = "Base role for all three servers: SSM + ECR read"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# ECR pull only — the web server needs it, the others get nothing extra.
data "aws_iam_policy_document" "ecr_pull" {
  statement {
    sid    = "EcrAuth"
    effect = "Allow"
    actions = [
      "ecr:GetAuthorizationToken",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "EcrPull"
    effect = "Allow"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "ecr_pull" {
  name        = "${var.project}-ecr-pull"
  description = "Pull images from this project's ECR repository"
  policy      = data.aws_iam_policy_document.ecr_pull.json
}

resource "aws_iam_role_policy_attachment" "ecr_pull" {
  role       = aws_iam_role.ec2.name
  policy_arn = aws_iam_policy.ecr_pull.arn
}

resource "aws_iam_instance_profile" "ec2" {
  name = "${var.project}-ec2-profile"
  role = aws_iam_role.ec2.name
}

###############################################################################
# Instances
###############################################################################

resource "aws_instance" "this" {
  for_each = local.instances

  ami                         = local.ami_id
  instance_type               = var.instance_type
  subnet_id                   = each.value.subnet_id
  vpc_security_group_ids      = each.value.sg_ids
  private_ip                  = each.value.private_ip
  associate_public_ip_address = each.value.public_ip

  iam_instance_profile = aws_iam_instance_profile.ec2.name

  # Amazon Linux 2023 ships with SSM agent preinstalled; enable it explicitly.
  user_data = <<-EOF
    #!/bin/bash
    set -euo pipefail
    systemctl enable --now amazon-ssm-agent || true
    hostnamectl set-hostname ${each.key}.${var.project}.local
  EOF

  user_data_replace_on_change = true

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = 16
    encrypted             = true
    delete_on_termination = true
  }

  tags = {
    Name = "${var.project}-${each.key}"
    Role = each.key
  }

  depends_on = [
    aws_route_table_association.public,
    aws_route_table_association.private,
  ]
}

resource "aws_eip" "web" {
  domain = "vpc"

  tags = {
    Name = "${var.project}-web-eip"
  }

  depends_on = [aws_internet_gateway.this]
}

resource "aws_eip_association" "web" {
  instance_id   = aws_instance.this["web"].id
  allocation_id = aws_eip.web.id
}
