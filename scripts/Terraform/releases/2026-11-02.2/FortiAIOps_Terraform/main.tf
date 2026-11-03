terraform {
  required_version = ">= 1.6.2, < 2.0.0"
}

module "FortiAIOps" {
  source = "./Shared_Resources"

  username                = var.username
  keyname                 = var.keyname
  password                = var.password
  Management_Source_CIDR  = var.Management_Source_CIDR
  virginia_region         = var.virginia_region
  Azure_Region            = var.Azure_Region
  create_FortiAIOps       = var.create_FortiAIOps
  create_Azure_FortiAIOps = var.create_Azure_FortiAIOps
  AWS_Use_Credentials     = var.AWS_Use_Credentials
  FAO_vpc_cidr            = var.FAO_vpc_cidr
  FAO_public_subnet_cidr  = var.FAO_public_subnet_cidr
  FAO_wan_pvt_ip          = var.FAO_wan_pvt_ip
  FAO_VM_Size             = var.FAO_VM_Size
  FAO_VM_AMI              = var.FAO_VM_AMI
  AZ_FAO_VNET_Cidr        = var.AZ_FAO_VNET_Cidr
  AZ_FAO_Public_Subnet    = var.AZ_FAO_Public_Subnet
  AZ_FAO_wan_pvt_ip       = var.AZ_FAO_wan_pvt_ip
  AZ_FAO_VM_Size          = var.AZ_FAO_VM_Size
  AZ_FAO_Data_Disk_Size   = var.AZ_FAO_Data_Disk_Size
  FAO_publisher           = var.FAO_publisher
  FAO_ProductID           = var.FAO_ProductID
  FAO_PlanID              = var.FAO_PlanID
  FAO_Version             = var.FAO_Version
  subscription_id         = var.subscription_id
  client_id               = var.client_id
  client_secret           = var.client_secret
  tenant_id               = var.tenant_id
}

output "AWS_FortiAIOps" {
  value = module.FortiAIOps.AWS_FortiAIOps
}

output "Azure_FortiAIOps" {
  value = module.FortiAIOps.Azure_FortiAIOps
}

output "AWS_FortiAIOps_Initial_Password" {
  description = "Initial FortiAIOps 3.x password; guest password changes and custom image credentials are not tracked."
  value       = module.FortiAIOps.AWS_FortiAIOps_Initial_Password
  sensitive   = true
}

output "Azure_VM_Admin_Password" {
  description = "Configured Azure VM provisioning password, separate from the appliance admin login."
  value       = module.FortiAIOps.Azure_VM_Admin_Password
  sensitive   = true
}

output "Management_Source_CIDR" {
  description = "Source allowed for SSH and HTTPS on both clouds."
  value       = module.FortiAIOps.Management_Source_CIDR
}
