output "FortiAIOps" {
  value = var.create_Azure_FortiAIOps == "yes" ? {
    Public_IP        = try(azapi_resource.FortiAIOps_PIP[0].output.properties.ipAddress, null)
    Private_IP       = try(azapi_resource.FortiAIOps_NIC[0].output.properties.ipConfigurations[0].properties.privateIPAddress, null)
    URL              = try("https://${azapi_resource.FortiAIOps_PIP[0].output.properties.ipAddress}/", null)
    Username         = "admin"
    Initial_Password = "blank"
  } : null
}
