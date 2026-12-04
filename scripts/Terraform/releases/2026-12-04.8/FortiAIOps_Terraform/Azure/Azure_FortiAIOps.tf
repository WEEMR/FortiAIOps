// FortiAIOps Network Interface
// NSG association is expressed directly on the NIC instead of a separate resource.

resource "azapi_resource" "FortiAIOps_NIC" {
  count     = var.create_Azure_FortiAIOps == "yes" ? 1 : 0
  provider  = azapi.FortiAIOps
  type      = "Microsoft.Network/networkInterfaces@2023-11-01"
  parent_id = azapi_resource.FAO_RG[count.index].id
  name      = "${var.username}_TF_FortiAIOps_NIC"
  location  = var.Azure_Region

  body = {
    properties = {
      enableIPForwarding = false
      networkSecurityGroup = {
        id = azapi_resource.FortiAIOps_NSG[count.index].id
      }
      ipConfigurations = [
        {
          name = "${var.username}_TF_FortiAIOps_NIC_IPConfig"
          properties = {
            primary                   = true
            privateIPAllocationMethod = "Static"
            privateIPAddress          = var.AZ_FAO_wan_pvt_ip
            subnet = {
              id = azapi_resource.FAO_subnet[count.index].id
            }
            publicIPAddress = {
              id = azapi_resource.FortiAIOps_PIP[count.index].id
            }
          }
        }
      ]
    }
  }

  response_export_values = ["properties.ipConfigurations"]

  tags = {
    Owner       = var.username
    environment = "${var.username}_FortiAIOps_LAB"
  }
}

// FortiAIOps Instance
// Lab sizing is retained. Review AZ_FAO_VM_Size and AZ_FAO_Data_Disk_Size before deployment.

resource "azapi_resource" "FortiAIOps_VM" {
  count     = var.create_Azure_FortiAIOps == "yes" ? 1 : 0
  provider  = azapi.FortiAIOps
  type      = "Microsoft.Compute/virtualMachines@2023-09-01"
  parent_id = azapi_resource.FAO_RG[count.index].id
  name      = "${var.username}_TF_FortiAIOps_VM"
  location  = var.Azure_Region

  // Image and Marketplace plan changes require a VM rebuild, matching the prior AzureRM behavior.
  replace_triggers_external_values = [
    var.FAO_publisher,
    var.FAO_ProductID,
    var.FAO_PlanID,
    var.FAO_Version,
  ]

  lifecycle {
    precondition {
      condition     = var.AZ_FAO_Data_Disk_Size == null ? false : var.AZ_FAO_Data_Disk_Size >= 100 && floor(var.AZ_FAO_Data_Disk_Size) == var.AZ_FAO_Data_Disk_Size
      error_message = "Set AZ_FAO_Data_Disk_Size to a whole number of at least 100 GiB for this lab. The 10 GiB disk was rejected by FortiAIOps during application-storage initialization. Review Fortinet sizing requirements for production."
    }

    precondition {
      condition     = var.password == null ? false : length(var.password) >= 12 && length(var.password) <= 72
      error_message = "Set the Azure administrator password to 12-72 characters before enabling create_Azure_FortiAIOps. Set password in User_Input.auto.tfvars or use TF_VAR_password."
    }
  }

  body = {
    plan = {
      name      = var.FAO_PlanID
      product   = var.FAO_ProductID
      publisher = var.FAO_publisher
    }
    properties = {
      // Serial Console requires boot diagnostics. Omit storageUri to use Azure-managed storage.
      diagnosticsProfile = {
        bootDiagnostics = {
          enabled = true
        }
      }
      hardwareProfile = {
        vmSize = var.AZ_FAO_VM_Size
      }
      osProfile = {
        computerName  = "${replace(var.username, "_", "-")}-TF-FortiAIOps-VM"
        adminUsername = var.username
        adminPassword = var.password
        linuxConfiguration = {
          disablePasswordAuthentication = false
        }
      }
      storageProfile = {
        imageReference = {
          publisher = var.FAO_publisher
          offer     = var.FAO_ProductID
          sku       = var.FAO_PlanID
          version   = var.FAO_Version
        }
        osDisk = {
          name         = "${var.username}_TF_FortiAIOps_OS_Disk"
          caching      = "ReadWrite"
          createOption = "FromImage"
          deleteOption = "Delete"
          managedDisk = {
            storageAccountType = "StandardSSD_LRS"
          }
        }
        dataDisks = [
          {
            name         = "${var.username}_TF_FortiAIOps_Data_Disk"
            caching      = "ReadWrite"
            createOption = "Empty"
            deleteOption = "Delete"
            lun          = 0
            diskSizeGB   = var.AZ_FAO_Data_Disk_Size
            managedDisk = {
              storageAccountType = "StandardSSD_LRS"
            }
          }
        ]
      }
      networkProfile = {
        networkInterfaces = [
          {
            id = azapi_resource.FortiAIOps_NIC[count.index].id
            properties = {
              primary = true
            }
          }
        ]
      }
    }
  }

  response_export_values = ["id"]

  tags = {
    Owner       = var.username
    environment = "${var.username}_FortiAIOps_LAB"
  }
}
