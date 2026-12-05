targetScope = 'subscription'

@minLength(1)
@maxLength(24)
param username string

@secure()
param adminPassword string

@description('Public workstation or VPN IPv4 address without /32. The NSG always appends /32.')
param managementIPv4 string
param imageVersion string = 'latest'
param location string = 'eastus'
param vnetCidr string = '10.250.17.0/24'
param subnetCidr string = '10.250.17.0/24'
param privateIP string = '10.250.17.10'
@allowed([100, 500])
param dataDiskGiB int = 100
param labInstance string = newGuid()

var prefix = '${username}_FortiAIOps'
var tags = {
  Owner: username
  environment: '${prefix}_LAB'
  ManagedBy: 'FortiAIOps-Bicep-v1'
  LabInstance: labInstance
}

resource group 'Microsoft.Resources/resourceGroups@2022-09-01' = {
  name: '${prefix}_RG'
  location: location
  tags: tags
}

module appliance 'FortiAIOps.resources.bicep' = {
  name: '${prefix}_Deployment'
  scope: group
  params: {
    username: username
    tags: tags
    adminPassword: adminPassword
    managementIPv4: managementIPv4
    imageVersion: imageVersion
    vnetCidr: vnetCidr
    subnetCidr: subnetCidr
    privateIP: privateIP
    dataDiskGiB: dataDiskGiB
  }
}

output consoleURL string = appliance.outputs.consoleURL
output publicIP string = appliance.outputs.publicIP
output privateIPAddress string = appliance.outputs.privateIPAddress
output vmResourceId string = appliance.outputs.vmResourceId
output vmId string = appliance.outputs.vmId
