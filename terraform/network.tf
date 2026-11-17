###############################################################################
# Phase 1 — VPC + networking. Brief: one VPC, public + private subnet, two route
# tables, internet gateway, NAT gateway. All CIDRs come from variables.tf, which
# mirrors the brief's reference table exactly.
###############################################################################

locals {
  az_public  = "${var.region}${element(["a", "b", "c"], var.public_subnet.az_index)}"
  az_private = "${var.region}${element(["a", "b", "c"], var.private_subnet.az_index)}"
  name       = var.project
}

data "aws_availability_zones" "available" {
  state = "available"
}

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${local.name}-vpc"
  }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.public_subnet.cidr
  availability_zone       = local.az_public
  map_public_ip_on_launch = true

  tags = {
    Name = "${local.name}-public-subnet"
    Tier = "public"
  }
}

resource "aws_subnet" "private" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.private_subnet.cidr
  availability_zone       = local.az_private
  map_public_ip_on_launch = false

  tags = {
    Name = "${local.name}-private-subnet"
    Tier = "private"
  }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${local.name}-igw"
  }
}

# NAT needs a public IP of its own, which the brief implies via route table/IGW.
resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "${local.name}-ngw-eip"
  }

  depends_on = [aws_internet_gateway.this]
}

resource "aws_nat_gateway" "this" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public.id

  tags = {
    Name = "${local.name}-ngw"
  }

  depends_on = [aws_internet_gateway.this]
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${local.name}-public-route"
  }
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${local.name}-private-route"
  }
}

resource "aws_route" "private_nat" {
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this.id
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

###############################################################################
# Security groups — brief:
#   public SG : 80 from anywhere, 9100 from monitoring server, 22 from VPC
#   private SG: 22 from VPC
# Bonus (+3%) is enabled by setting allow_ssh_from_vpc = false.
###############################################################################

resource "aws_security_group" "public" {
  name        = "${local.name}-public-sg"
  description = "Public tier: HTTP from internet, node_exporter from monitoring, SSH from VPC"
  vpc_id      = aws_vpc.main.id

  tags = {
    Name = "${local.name}-public-sg"
  }
}

resource "aws_vpc_security_group_ingress_rule" "public_http" {
  security_group_id = aws_security_group.public.id
  description       = "HTTP from anywhere"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_ingress_rule" "public_node_exporter" {
  security_group_id = aws_security_group.public.id
  description       = "node_exporter scrape from the monitoring server only"
  cidr_ipv4         = "${var.monitoring_private_ip}/32"
  ip_protocol       = "tcp"
  from_port         = 9100
  to_port           = 9100
}

resource "aws_vpc_security_group_ingress_rule" "public_ssh" {
  count = var.allow_ssh_from_vpc ? 1 : 0

  security_group_id = aws_security_group.public.id
  description       = "SSH from inside the VPC"
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
}

resource "aws_vpc_security_group_egress_rule" "public_all" {
  security_group_id = aws_security_group.public.id
  description       = "All outbound"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_security_group" "private" {
  name        = "${local.name}-private-sg"
  description = "Private tier: SSH from VPC only, no inbound from internet"
  vpc_id      = aws_vpc.main.id

  tags = {
    Name = "${local.name}-private-sg"
  }
}

resource "aws_vpc_security_group_ingress_rule" "private_ssh" {
  count = var.allow_ssh_from_vpc ? 1 : 0

  security_group_id = aws_security_group.private.id
  description       = "SSH from inside the VPC"
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
}

resource "aws_vpc_security_group_egress_rule" "private_all" {
  security_group_id = aws_security_group.private.id
  description       = "All outbound (needed for OS package installs via NAT)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}
