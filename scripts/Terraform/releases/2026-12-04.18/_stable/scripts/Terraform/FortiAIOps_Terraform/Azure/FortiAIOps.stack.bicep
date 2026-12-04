targetScope = 'subscription'

param username string

param managementIPv4 string

@secure()
param adminPassword string

param location string
param instance string = newGuid()

var letters = 'abcdefghijklmnopqrstuvwxyz'
var characters = range(0, length(username))
var invalidCharacters = filter(characters, i => !contains('${letters}0123456789', toLower(substring(username, i, 1))))
var validName = contains(letters, toLower(take(username, 1))) && empty(invalidCharacters)
var reservedNames = split('administrator admin user user1 test user2 test1 user3 admin1 a actuser adm admin2 aspnet backup console david guest john owner root server sql support sys test2 test3 user4 user5 video', ' ')
var owner = validName && !contains(reservedNames, toLower(username)) ? username : fail('Use a non-reserved username starting with a letter and containing only letters and digits.')
var prefix = '${owner}_FortiAIOps'
var address = split(managementIPv4, '/')[0]
var validHost = (managementIPv4 == address || managementIPv4 == '${address}/32') && length(split(address, '.')) == 4
var parsed = validHost ? parseCidr('${address}/32').network : fail('Enter a single management IPv4 address, with or without /32.')
// Exclude private, shared, loopback, documentation, multicast and reserved ranges.
var excluded = split('0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24 192.0.2.0/24 192.168.0.0/16 198.18.0.0/15 198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4', ' ')
var blockedNetworks = filter(excluded, cidr => parseCidr('${parsed}/${last(split(cidr, '/'))}').network == first(split(cidr, '/')))
var globallyRoutable = empty(blockedNetworks) || contains(['192.0.0.9', '192.0.0.10'], parsed)
var ipv4 = globallyRoutable ? parsed : fail('Enter the public IPv4 address of your workstation or VPN.')
var family = 'FortiAIOps-Bicep-v1'
var tags = {
  ManagedBy: family
  Owner: owner
  LabInstance: instance
  environment: '${prefix}_LAB'
}
var labTemplate = 'https://raw.githubusercontent.com/WEEMR/FortiAIOps/terraform-2026-12-04.13/scripts/Terraform/releases/2026-12-04.13/FortiAIOps_Terraform/Azure/FortiAIOps.json'

// Claim a fresh group before handing the linked lab template to the stack.
// An existing group's tags must never be rewritten to acquire ownership.
@onlyIfNotExists()
resource group 'Microsoft.Resources/resourceGroups@2022-09-01' = {
  // Validate the management address before reserving a group for this lab.
  name: !empty(ipv4) ? '${prefix}_RG' : fail('A management IPv4 address is required.')
  location: location
  tags: tags
}

var claimed = group.tags.?LabInstance == instance && group.tags.?ManagedBy == family && group.tags.?Owner == owner && group.location == location

@onlyIfNotExists()
resource stack 'Microsoft.Resources/deploymentStacks@2024-03-01' = {
  // Each creation has its own ownership token, just like the Cloud Shell stack.
  #disable-next-line use-stable-resource-identifiers
  name: '${prefix}-${instance}'
  location: location
  tags: tags
  properties: {
    actionOnUnmanage: {
      resources: 'delete'
      resourceGroups: 'detach'
      managementGroups: 'detach'
    }
    denySettings: {
      mode: 'denyWriteAndDelete'
      applyToChildScopes: true
    }
    templateLink: { uri: labTemplate }
    parameters: {
      username: { value: claimed ? owner : fail('The resource group already exists. Choose another username, or use Cloud Shell to verify or reuse your lab.') }
      managementIPv4: { value: ipv4 }
      adminPassword: { value: adminPassword }
      labInstance: { value: instance }
      location: { value: location }
    }
  }
}

output consoleURL string = stack.properties.outputs.consoleURL.value
output publicIP string = stack.properties.outputs.publicIP.value
output privateIPAddress string = stack.properties.outputs.privateIPAddress.value
output vmResourceId string = stack.properties.outputs.vmResourceId.value
output vmId string = stack.properties.outputs.vmId.value
