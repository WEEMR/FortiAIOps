// FortiAIOps Public IP

resource "azapi_resource" "FortiAIOps_PIP" {
  count     = var.create_Azure_FortiAIOps == "yes" ? 1 : 0
  provider  = azapi.FortiAIOps
  type      = "Microsoft.Network/publicIPAddresses@2023-11-01"
  parent_id = azapi_resource.FAO_RG[count.index].id
  name      = "${var.username}_TF_FortiAIOps_PIP"
  location  = var.Azure_Region

  body = {
    sku = {
      name = "Standard"
    }
    properties = {
      publicIPAllocationMethod = "Static"
      publicIPAddressVersion   = "IPv4"
    }
  }

  response_export_values = ["properties.ipAddress"]

  tags = {
    Owner       = var.username
    environment = "${var.username}_FortiAIOps_LAB"
  }
}
