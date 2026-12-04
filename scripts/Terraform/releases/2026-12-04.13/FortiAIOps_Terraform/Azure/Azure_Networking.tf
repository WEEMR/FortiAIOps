// Azure client metadata is read only when Azure deployment is enabled.

data "azapi_client_config" "FortiAIOps" {
  count    = var.create_Azure_FortiAIOps == "yes" ? 1 : 0
  provider = azapi.FortiAIOps
}

// FortiAIOps Resource Group and Virtual Network

resource "azapi_resource" "FAO_RG" {
  count     = var.create_Azure_FortiAIOps == "yes" ? 1 : 0
  provider  = azapi.FortiAIOps
  type      = "Microsoft.Resources/resourceGroups@2022-09-01"
  parent_id = data.azapi_client_config.FortiAIOps[count.index].subscription_resource_id
  name      = "${var.username}_TF_FortiAIOps_RG"
  location  = var.Azure_Region

  tags = {
    Owner       = var.username
    environment = "${var.username}_FortiAIOps_LAB"
  }
}

resource "azapi_resource" "FAO_VNET" {
  count     = var.create_Azure_FortiAIOps == "yes" ? 1 : 0
  provider  = azapi.FortiAIOps
  type      = "Microsoft.Network/virtualNetworks@2023-11-01"
  parent_id = azapi_resource.FAO_RG[count.index].id
  name      = "${var.username}_TF_FortiAIOps_VNET"
  location  = var.Azure_Region

  body = {
    properties = {
      addressSpace = {
        addressPrefixes = [var.AZ_FAO_VNET_Cidr]
      }
    }
  }

  tags = {
    Owner       = var.username
    environment = "${var.username}_FortiAIOps_LAB"
  }
}

resource "azapi_resource" "FAO_subnet" {
  count     = var.create_Azure_FortiAIOps == "yes" ? 1 : 0
  provider  = azapi.FortiAIOps
  type      = "Microsoft.Network/virtualNetworks/subnets@2023-11-01"
  parent_id = azapi_resource.FAO_VNET[count.index].id
  name      = "${var.username}_TF_FortiAIOps_Subnet"

  body = {
    properties = {
      addressPrefix = var.AZ_FAO_Public_Subnet
    }
  }
}

// FortiAIOps Network Security Group
// Management ports accept only your source CIDR; telemetry remains public.

resource "azapi_resource" "FortiAIOps_NSG" {
  count     = var.create_Azure_FortiAIOps == "yes" ? 1 : 0
  provider  = azapi.FortiAIOps
  type      = "Microsoft.Network/networkSecurityGroups@2023-11-01"
  parent_id = azapi_resource.FAO_RG[count.index].id
  name      = "${var.username}_TF_FortiAIOps_NSG"
  location  = var.Azure_Region

  lifecycle {
    precondition {
      condition     = can(cidrnetmask(var.Management_Source_CIDR)) && try(tonumber(split("/", var.Management_Source_CIDR)[1]) > 0, false)
      error_message = "Management_Source_CIDR must be a valid IPv4 CIDR that restricts SSH and HTTPS to your source network; 0.0.0.0/0 is not allowed."
    }
  }

  body = {
    properties = {
      securityRules = [
        {
          name = "${var.username}_TF_FortiAIOps_NSG_SSH"
          properties = {
            priority                 = 100
            direction                = "Inbound"
            access                   = "Allow"
            protocol                 = "Tcp"
            sourcePortRange          = "*"
            destinationPortRange     = "22"
            sourceAddressPrefix      = var.Management_Source_CIDR
            destinationAddressPrefix = "*"
          }
        },
        {
          name = "${var.username}_TF_FortiAIOps_NSG_HTTPS"
          properties = {
            priority                 = 120
            direction                = "Inbound"
            access                   = "Allow"
            protocol                 = "Tcp"
            sourcePortRange          = "*"
            destinationPortRange     = "443"
            sourceAddressPrefix      = var.Management_Source_CIDR
            destinationAddressPrefix = "*"
          }
        },
        {
          // Override Azure's default virtual-network allow rule for these ports.
          name = "${var.username}_TF_FortiAIOps_NSG_Deny_Management"
          properties = {
            priority                 = 125
            direction                = "Inbound"
            access                   = "Deny"
            protocol                 = "Tcp"
            sourcePortRange          = "*"
            destinationPortRanges    = ["22", "443"]
            sourceAddressPrefix      = "*"
            destinationAddressPrefix = "*"
          }
        },
        {
          name = "${var.username}_TF_FortiAIOps_NSG_Syslog"
          properties = {
            priority                 = 130
            direction                = "Inbound"
            access                   = "Allow"
            protocol                 = "Udp"
            sourcePortRange          = "*"
            destinationPortRange     = "514"
            sourceAddressPrefix      = "0.0.0.0/0"
            destinationAddressPrefix = "*"
          }
        },
        {
          name = "${var.username}_TF_FortiAIOps_NSG_Telemetry"
          properties = {
            priority                 = 131
            direction                = "Inbound"
            access                   = "Allow"
            protocol                 = "Udp"
            sourcePortRange          = "*"
            destinationPortRange     = "4013"
            sourceAddressPrefix      = "0.0.0.0/0"
            destinationAddressPrefix = "*"
          }
        },
        {
          name = "${var.username}_TF_FortiAIOps_NSG_Egress"
          properties = {
            priority                 = 105
            direction                = "Outbound"
            access                   = "Allow"
            protocol                 = "*"
            sourcePortRange          = "*"
            destinationPortRange     = "*"
            sourceAddressPrefix      = "*"
            destinationAddressPrefix = "*"
          }
        }
      ]
    }
  }

  tags = {
    Owner       = var.username
    environment = "${var.username}_FortiAIOps_LAB"
  }
}
