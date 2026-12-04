// FortiAIOps VPC and Internet Gateway

resource "aws_vpc" "FortiAIOps_VPC" {
  count                = var.create_FortiAIOps == "yes" ? 1 : 0
  provider             = aws.FortiAIOps
  cidr_block           = var.FAO_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags = {
    Name            = "${var.username}_TF_FortiAIOps_VPC"
    Resources_Owner = var.username
    Enviroment      = "Terraform FortiAIOps Production"
  }
}

// Available Availability Zones in the selected region

data "aws_availability_zones" "AZs" {
  count    = var.create_FortiAIOps == "yes" ? 1 : 0
  provider = aws.FortiAIOps
  state    = "available"
}


resource "aws_internet_gateway" "prod_vpc_igw" {
  count    = var.create_FortiAIOps == "yes" ? 1 : 0
  provider = aws.FortiAIOps
  vpc_id   = aws_vpc.FortiAIOps_VPC[count.index].id
  tags = {
    Name            = "${var.username}_TF_FortiAIOps_IGW"
    Resources_Owner = var.username
    Enviroment      = "Terraform Testing"
  }
}

// FortiAIOps Subnet and Routing

resource "aws_subnet" "FAO_subnet" {
  count             = var.create_FortiAIOps == "yes" ? 1 : 0
  provider          = aws.FortiAIOps
  vpc_id            = aws_vpc.FortiAIOps_VPC[count.index].id
  cidr_block        = var.FAO_public_subnet_cidr
  availability_zone = data.aws_availability_zones.AZs[0].names[1]
  tags = {
    Name       = "${var.username}_TF_FortiAIOps_Subnet"
    reference  = "FortiAIOps Subnet"
    Owner      = var.username
    Enviroment = "Terraform Testing"
  }
}

resource "aws_default_route_table" "FAO_RT_association" {
  count                  = var.create_FortiAIOps == "yes" ? 1 : 0
  provider               = aws.FortiAIOps
  default_route_table_id = aws_vpc.FortiAIOps_VPC[count.index].default_route_table_id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.prod_vpc_igw[count.index].id
  }

  tags = {
    Name       = "${var.username}_TF_FortiAIOps_RT"
    Owner      = var.username
    Enviroment = "Terraform Testing"
    Region     = "US East 1"
  }
}

// -------------------------- FortiAIOps Subnets Association with RT

resource "aws_route_table_association" "FAO_RT_association" {
  count          = var.create_FortiAIOps == "yes" ? 1 : 0
  provider       = aws.FortiAIOps
  subnet_id      = aws_subnet.FAO_subnet[count.index].id
  route_table_id = aws_default_route_table.FAO_RT_association[count.index].id
}

// FortiAIOps Security Group. Management access is restricted to your source CIDR.

resource "aws_security_group" "FortiAIOps_NSG" {
  count       = var.create_FortiAIOps == "yes" ? 1 : 0
  provider    = aws.FortiAIOps
  name        = "${var.username}_TF_FortiAIOps_NSG"
  description = "FortiAIOps management and telemetry access"
  vpc_id      = aws_vpc.FortiAIOps_VPC[count.index].id

  lifecycle {
    precondition {
      condition     = can(cidrnetmask(var.Management_Source_CIDR)) && try(tonumber(split("/", var.Management_Source_CIDR)[1]) > 0, false)
      error_message = "Management_Source_CIDR must be a valid IPv4 CIDR that restricts SSH and HTTPS to your source network; 0.0.0.0/0 is not allowed."
    }
  }

  tags = {
    Name       = "${var.username}_TF_FortiAIOps_NSG"
    Owner      = var.username
    Enviroment = "Terraform Testing"
  }
}

resource "aws_vpc_security_group_ingress_rule" "FortiAIOps_SSH" {
  count             = var.create_FortiAIOps == "yes" ? 1 : 0
  provider          = aws.FortiAIOps
  security_group_id = aws_security_group.FortiAIOps_NSG[count.index].id
  description       = "SSH from your management source"
  cidr_ipv4         = var.Management_Source_CIDR
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22

  tags = {
    Name = "${var.username}_TF_FortiAIOps_NSG_SSH"
  }
}

resource "aws_vpc_security_group_ingress_rule" "FortiAIOps_HTTPS" {
  count             = var.create_FortiAIOps == "yes" ? 1 : 0
  provider          = aws.FortiAIOps
  security_group_id = aws_security_group.FortiAIOps_NSG[count.index].id
  description       = "HTTPS from your management source"
  cidr_ipv4         = var.Management_Source_CIDR
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443

  tags = {
    Name = "${var.username}_TF_FortiAIOps_NSG_HTTPS"
  }
}

resource "aws_vpc_security_group_ingress_rule" "FortiAIOps_Syslog" {
  count             = var.create_FortiAIOps == "yes" ? 1 : 0
  provider          = aws.FortiAIOps
  security_group_id = aws_security_group.FortiAIOps_NSG[count.index].id
  description       = "FortiAIOps syslog"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "udp"
  from_port         = 514
  to_port           = 514

  tags = {
    Name = "${var.username}_TF_FortiAIOps_NSG_Syslog"
  }
}

resource "aws_vpc_security_group_ingress_rule" "FortiAIOps_Telemetry" {
  count             = var.create_FortiAIOps == "yes" ? 1 : 0
  provider          = aws.FortiAIOps
  security_group_id = aws_security_group.FortiAIOps_NSG[count.index].id
  description       = "FortiAIOps telemetry"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "udp"
  from_port         = 4013
  to_port           = 4013

  tags = {
    Name = "${var.username}_TF_FortiAIOps_NSG_Telemetry"
  }
}

resource "aws_vpc_security_group_egress_rule" "FortiAIOps_Egress" {
  count             = var.create_FortiAIOps == "yes" ? 1 : 0
  provider          = aws.FortiAIOps
  security_group_id = aws_security_group.FortiAIOps_NSG[count.index].id
  description       = "FortiAIOps outbound access"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"

  tags = {
    Name = "${var.username}_TF_FortiAIOps_NSG_Egress"
  }
}

// Keep the default group managed and empty. Do not depend on the ENI here:
// older state records the ENI depending on this group, which would cycle on destroy.
// AWS keeps its actual name default.

resource "aws_default_security_group" "default_SG" {
  count    = var.create_FortiAIOps == "yes" ? 1 : 0
  provider = aws.FortiAIOps
  vpc_id   = aws_vpc.FortiAIOps_VPC[count.index].id

  ingress = []
  egress  = []

  tags = {
    Name       = "${var.username}_TF_FortiAIOps_Default_NSG"
    Owner      = var.username
    Enviroment = "Terraform Testing"
  }
}
