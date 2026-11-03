output "FortiAIOps" {
  value = var.create_Azure_FortiAIOps == "yes" ? {
    Public_IP        = try(azapi_resource.FortiAIOps_PIP[0].output.properties.ipAddress, null)
    Private_IP       = try(azapi_resource.FortiAIOps_NIC[0].output.properties.ipConfigurations[0].properties.privateIPAddress, null)
    URL              = try("https://${azapi_resource.FortiAIOps_PIP[0].output.properties.ipAddress}/", null)
    Username         = "admin"
    Initial_Password = "Blank on first login; set a new appliance password when prompted. Terraform does not track later guest password changes."
  } : null
}

output "VM_Admin_Password" {
  description = "Password supplied to Azure osProfile, separate from the FortiAIOps appliance's initial admin login."
  value       = var.create_Azure_FortiAIOps == "yes" ? var.password : null
  sensitive   = true
}
