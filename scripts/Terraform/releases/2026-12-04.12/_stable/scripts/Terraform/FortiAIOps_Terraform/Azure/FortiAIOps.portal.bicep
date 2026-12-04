targetScope = 'subscription'

@description('Lab owner, case preserved. Use 1–24 letters or digits starting with a letter. Use a new lab username for the portal deployment.')
@minLength(1)
@maxLength(24)
param username string

@description('Your workstation or VPN public IPv4 address, with or without /32.')
param managementIPv4 string

@description('Azure VM provisioning password. Use 12–72 characters with at least three character classes.')
@secure()
@minLength(12)
@maxLength(72)
param adminPassword string

// Generate the ownership token inside the module so it never appears on the portal form.
module lab 'FortiAIOps.stack.bicep' = {
  name: 'FortiAIOps-${uniqueString(deployment().name, username)}'
  params: {
    username: username
    managementIPv4: managementIPv4
    adminPassword: adminPassword
    location: deployment().location
  }
}

output consoleURL string = lab.outputs.consoleURL
output publicIP string = lab.outputs.publicIP
output privateIPAddress string = lab.outputs.privateIPAddress
output vmResourceId string = lab.outputs.vmResourceId
output vmId string = lab.outputs.vmId
