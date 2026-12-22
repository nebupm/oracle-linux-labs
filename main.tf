# Note: the terraform{} and required_providers blocks cannot reference variables
# (Terraform restriction), so the provider source/version are the only literals.
terraform {
  required_version = ">= 1.5"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

locals {
  # Tags for every resource: var.tags plus the AwsNuke tag (kept out of var.tags so a
  # tfvars override of the tags map cannot drop it).
  tags = merge(var.tags, { AwsNuke = var.aws_nuke })

  # Prefixed names: <name_prefix>-<names.x>; no dash when the prefix is empty.
  name = {
    for k, v in var.names : k => var.name_prefix == "" ? v : "${var.name_prefix}-${v}"
  }
}

provider "aws" {
  region  = var.region
  profile = var.aws_profile

  default_tags {
    tags = local.tags
  }
}

# Oracle Linux 9 (official Oracle AMIs; version set by var.ol9_ami_name_pattern)
data "aws_ami" "oracle_linux_ol9" {
  most_recent        = var.ami_most_recent
  include_deprecated = var.ami_include_deprecated
  owners             = [var.ami_owner_id]

  filter {
    name   = "name"
    values = [var.ol9_ami_name_pattern]
  }
  filter {
    name   = "architecture"
    values = [var.ami_architecture]
  }
  filter {
    name   = "virtualization-type"
    values = [var.ami_virtualization_type]
  }
}

# Oracle Linux 8 for the second instance (same owner and filters, different name pattern)
data "aws_ami" "oracle_linux_ol8" {
  most_recent        = var.ami_most_recent
  include_deprecated = var.ami_include_deprecated
  owners             = [var.ami_owner_id]

  filter {
    name   = "name"
    values = [var.ol8_ami_name_pattern]
  }
  filter {
    name   = "architecture"
    values = [var.ami_architecture]
  }
  filter {
    name   = "virtualization-type"
    values = [var.ami_virtualization_type]
  }
}

# --- Minimal networking ---
resource "aws_vpc" "lab" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = var.enable_dns_hostnames
  tags                 = { Name = local.name.vpc }
}

resource "aws_internet_gateway" "lab" {
  vpc_id = aws_vpc.lab.id
  tags   = { Name = local.name.internet_gw }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.lab.id
  cidr_block              = var.subnet_cidr
  availability_zone       = var.availability_zone
  map_public_ip_on_launch = var.map_public_ip_on_launch
  tags                    = { Name = local.name.subnet }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.lab.id

  route {
    cidr_block = var.internet_cidr
    gateway_id = aws_internet_gateway.lab.id
  }
  tags = { Name = local.name.route_table }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# --- VPC Block Public Access exclusion ---
# The account blocks internet-gateway traffic in this region (block-ingress), which also
# stops outbound traffic from public subnets. This exempts ONLY this subnet, egress only.
resource "aws_vpc_block_public_access_exclusion" "lab" {
  subnet_id                       = aws_subnet.public.id
  internet_gateway_exclusion_mode = var.bpa_exclusion_mode
  tags                            = { Name = local.name.bpa_exclusion }
}

# --- Access: no inbound from outside (use SSM Session Manager); SSH only between the lab instances; all outbound allowed ---
resource "aws_security_group" "ssh" {
  name        = local.name.security_group
  description = var.descriptions.security_group
  vpc_id      = aws_vpc.lab.id

  # Only members of this security group (the lab instances) may reach SSH on each other.
  # Nothing from the internet is allowed in.
  ingress {
    description = var.descriptions.intra_ssh_ingress
    from_port   = var.intra_ssh_port
    to_port     = var.intra_ssh_port
    protocol    = var.intra_ssh_protocol
    self        = true
  }

  egress {
    description = var.descriptions.all_egress
    from_port   = var.egress_from_port
    to_port     = var.egress_to_port
    protocol    = var.egress_protocol
    cidr_blocks = [var.internet_cidr]
  }

  tags = { Name = local.name.security_group }
}

resource "aws_key_pair" "lab" {
  key_name   = local.name.key_pair
  public_key = file("${path.module}/${var.public_key_path}")
}

# --- SSM Session Manager access (no inbound port needed) ---
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = [var.ec2_service_principal]
    }
  }
}

resource "aws_iam_role" "ssm" {
  name               = local.name.iam_role
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ssm.name
  policy_arn = var.ssm_policy_arn
}

resource "aws_iam_instance_profile" "ssm" {
  name = local.name.iam_profile
  role = aws_iam_role.ssm.name
}

# Renamed from aws_instance.lab; keeps the existing VM (state address change only).
moved {
  from = aws_instance.lab
  to   = aws_instance.lab_ol9
}

# Existing instances move to their indexed addresses (count); no replacement.
moved {
  from = aws_instance.lab_ol9
  to   = aws_instance.lab_ol9[0]
}

moved {
  from = aws_instance.lab_ol8
  to   = aws_instance.lab_ol8[0]
}

resource "aws_instance" "lab_ol9" {
  count                       = var.ol9_enabled ? 1 : 0
  ami                         = data.aws_ami.oracle_linux_ol9.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.ssh.id]
  key_name                    = aws_key_pair.lab.key_name
  associate_public_ip_address = var.associate_public_ip_address
  ebs_optimized               = var.ebs_optimized
  iam_instance_profile        = aws_iam_instance_profile.ssm.name
  depends_on                  = [aws_vpc_block_public_access_exclusion.lab]
  user_data = templatefile("${path.module}/${var.ol9_user_data_path}", {
    region = var.region
  })
  user_data_replace_on_change = true

  metadata_options {
    http_tokens = var.imds_http_tokens
  }

  root_block_device {
    volume_size = var.root_volume_size
    volume_type = var.root_volume_type
    encrypted   = var.root_volume_encrypted
  }

  volume_tags = local.tags

  # A stopped instance has no public IP; without this, a plan run while it is stopped
  # would try to REPLACE it.
  lifecycle {
    ignore_changes = [associate_public_ip_address]
  }

  tags = { Name = local.name.ol9_instance }
}

# --- Second instance: Oracle Linux 8, same shape, subnet, security group and profile ---
resource "aws_instance" "lab_ol8" {
  count                       = var.ol8_enabled ? 1 : 0
  ami                         = data.aws_ami.oracle_linux_ol8.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.ssh.id]
  key_name                    = aws_key_pair.lab.key_name
  associate_public_ip_address = var.associate_public_ip_address
  ebs_optimized               = var.ebs_optimized
  iam_instance_profile        = aws_iam_instance_profile.ssm.name
  depends_on                  = [aws_vpc_block_public_access_exclusion.lab]
  user_data = templatefile("${path.module}/${var.ol8_user_data_path}", {
    region = var.region
  })
  user_data_replace_on_change = true

  metadata_options {
    http_tokens = var.imds_http_tokens
  }

  root_block_device {
    volume_size = var.root_volume_size
    volume_type = var.root_volume_type
    encrypted   = var.root_volume_encrypted
  }

  volume_tags = local.tags

  lifecycle {
    ignore_changes = [associate_public_ip_address]
  }

  tags = { Name = local.name.ol8_instance }
}
