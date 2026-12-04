// FortiAIOps Network Interface and Instance
// Lab sizing is retained. Review FAO_VM_Size and the data disk size before deployment.

resource "aws_network_interface" "FortiAIOps_eth0" {
  count           = var.create_FortiAIOps == "yes" ? 1 : 0
  provider        = aws.FortiAIOps
  description     = "FortiAIOps"
  subnet_id       = aws_subnet.FAO_subnet[count.index].id
  private_ips     = var.FAO_wan_pvt_ip
  security_groups = [aws_security_group.FortiAIOps_NSG[count.index].id]

  depends_on = [
    aws_vpc_security_group_ingress_rule.FortiAIOps_SSH,
    aws_vpc_security_group_ingress_rule.FortiAIOps_HTTPS,
    aws_vpc_security_group_ingress_rule.FortiAIOps_Syslog,
    aws_vpc_security_group_ingress_rule.FortiAIOps_Telemetry,
    aws_vpc_security_group_egress_rule.FortiAIOps_Egress,
  ]

  tags = {
    Name       = "${var.username}_TF_FortiAIOps_NIC"
    Owner      = var.username
    Enviroment = var.username
  }
}


resource "aws_instance" "FortiAIOps" {
  count             = var.create_FortiAIOps == "yes" ? 1 : 0
  provider          = aws.FortiAIOps
  ami               = lookup(var.FAO_VM_AMI, var.virginia_region, null)
  instance_type     = var.FAO_VM_Size
  availability_zone = data.aws_availability_zones.AZs[0].names[1]
  key_name          = var.keyname

  lifecycle {
    precondition {
      condition     = can(regex("^ami-([0-9a-f]{8}|[0-9a-f]{17})$", var.FAO_VM_AMI[var.virginia_region]))
      error_message = "Set FAO_VM_AMI for virginia_region to a FortiAIOps AMI accessible to your AWS account before enabling create_FortiAIOps."
    }

    precondition {
      condition     = var.keyname == null ? false : trimspace(var.keyname) != ""
      error_message = "Set keyname to an existing AWS EC2 key pair in virginia_region before enabling create_FortiAIOps."
    }
  }


  root_block_device {
    volume_type           = var.FAO_Disk_Type
    delete_on_termination = true
    volume_size           = "17"
    tags = {
      Name = "${var.username}_TF_FortiAIOps_OS_Disk"
    }
  }

  ebs_block_device {
    device_name           = "/dev/sdb"
    delete_on_termination = true
    volume_size           = "100"
    volume_type           = var.FAO_Disk_Type
  }

  primary_network_interface {
    network_interface_id = aws_network_interface.FortiAIOps_eth0[count.index].id
  }


  tags = {
    Name     = "${var.username}_TF_FortiAIOps_VM"
    hostname = "FortiAIOps"
  }
}

// Inline data-disk tags cannot be updated by this AWS provider version.
// Own only its Name here so renaming does not replace the disk or instance.
resource "aws_ec2_tag" "FortiAIOps_Data_Disk_Name" {
  count       = var.create_FortiAIOps == "yes" ? 1 : 0
  provider    = aws.FortiAIOps
  resource_id = one(aws_instance.FortiAIOps[count.index].ebs_block_device).volume_id
  key         = "Name"
  value       = "${var.username}_TF_FortiAIOps_Data_Disk"
}
