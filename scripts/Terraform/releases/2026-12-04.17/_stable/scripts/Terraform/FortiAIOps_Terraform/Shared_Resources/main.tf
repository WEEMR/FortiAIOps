module "AWS_FortiAIOps" {
  source = "../AWS"

  providers = {
    aws.FortiAIOps = aws.FortiAIOps
  }

  FAO_VM_AMI             = var.FAO_VM_AMI
  FAO_VM_Size            = var.FAO_VM_Size
  FAO_Disk_Type          = var.FAO_Disk_Type
  FAO_public_subnet_cidr = var.FAO_public_subnet_cidr
  FAO_vpc_cidr           = var.FAO_vpc_cidr
  FAO_wan_pvt_ip         = var.FAO_wan_pvt_ip
  create_FortiAIOps      = var.create_FortiAIOps
  keyname                = var.keyname
  Management_Source_CIDR = local.Management_Source_CIDR
  username               = var.username
  virginia_region        = var.virginia_region
}

module "Azure_FortiAIOps" {
  source = "../Azure"

  providers = {
    azapi.FortiAIOps = azapi.FortiAIOps
  }

  AZ_FAO_Data_Disk_Size   = var.AZ_FAO_Data_Disk_Size
  AZ_FAO_Public_Subnet    = var.AZ_FAO_Public_Subnet
  AZ_FAO_VM_Size          = var.AZ_FAO_VM_Size
  AZ_FAO_VNET_Cidr        = var.AZ_FAO_VNET_Cidr
  AZ_FAO_wan_pvt_ip       = var.AZ_FAO_wan_pvt_ip
  Azure_Region            = var.Azure_Region
  FAO_PlanID              = var.FAO_PlanID
  FAO_ProductID           = var.FAO_ProductID
  FAO_Version             = var.FAO_Version
  FAO_publisher           = var.FAO_publisher
  create_Azure_FortiAIOps = var.create_Azure_FortiAIOps
  password                = var.password
  Management_Source_CIDR  = local.Management_Source_CIDR
  username                = var.username
}
