param username string
param tags object
@secure()
param adminPassword string
param managementIPv4 string
param imageVersion string
param vnetCidr string
param subnetCidr string
param privateIP string
@allowed([100, 500])
param dataDiskGiB int
param location string = resourceGroup().location

var prefix = '${username}_FortiAIOps'
var managementSource = '${managementIPv4}/32'
var publisher = 'fortinet'
var offer = 'fortinet-fortiaiops'
var sku = 'fortinet_fortiaiops-vm'

resource vnet 'Microsoft.Network/virtualNetworks@2023-11-01' = {
  name: '${prefix}_VNET'
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [vnetCidr]
    }
  }
}

resource subnet 'Microsoft.Network/virtualNetworks/subnets@2023-11-01' = {
  parent: vnet
  name: '${prefix}_Subnet'
  properties: {
    addressPrefix: subnetCidr
  }
}

var ruleDefaults = {
  direction: 'Inbound'
  access: 'Allow'
  sourcePortRange: '*'
  destinationAddressPrefix: '*'
}
var rules = [
  { suffix: 'SSH', priority: 100, protocol: 'Tcp', source: managementSource, port: '22' }
  { suffix: 'HTTPS', priority: 120, protocol: 'Tcp', source: managementSource, port: '443' }
  { suffix: 'Syslog', priority: 130, protocol: 'Udp', source: '0.0.0.0/0', port: '514' }
  { suffix: 'Telemetry', priority: 131, protocol: 'Udp', source: '0.0.0.0/0', port: '4013' }
]
var inbound = [for r in rules: {
  name: '${prefix}_NSG_${r.suffix}'
  properties: union(ruleDefaults, {
    priority: r.priority
    protocol: r.protocol
    sourceAddressPrefix: r.source
    destinationPortRange: r.port
  })
}]

resource nsg 'Microsoft.Network/networkSecurityGroups@2023-11-01' = {
  name: '${prefix}_NSG'
  location: location
  tags: tags
  properties: {
    securityRules: concat(inbound, [
      {
        name: '${prefix}_NSG_Deny_Management'
        properties: union(ruleDefaults, {
          access: 'Deny'
          priority: 125
          protocol: 'Tcp'
          sourceAddressPrefix: '*'
          destinationPortRanges: ['22', '443']
        })
      }
      {
        name: '${prefix}_NSG_Egress'
        properties: union(ruleDefaults, {
          direction: 'Outbound'
          priority: 105
          protocol: '*'
          sourceAddressPrefix: '*'
          destinationPortRange: '*'
        })
      }
    ])
  }
}

resource pip 'Microsoft.Network/publicIPAddresses@2023-11-01' = {
  name: '${prefix}_PIP'
  location: location
  tags: tags
  sku: { name: 'Standard' }
  properties: {
    publicIPAllocationMethod: 'Static'
    publicIPAddressVersion: 'IPv4'
  }
}

resource nic 'Microsoft.Network/networkInterfaces@2023-11-01' = {
  name: '${prefix}_NIC'
  location: location
  tags: tags
  properties: {
    enableIPForwarding: false
    networkSecurityGroup: { id: nsg.id }
    ipConfigurations: [
      {
        name: '${prefix}_NIC_IPConfig'
        properties: {
          primary: true
          privateIPAllocationMethod: 'Static'
          privateIPAddress: privateIP
          subnet: { id: subnet.id }
          publicIPAddress: { id: pip.id }
        }
      }
    ]
  }
}

resource vm 'Microsoft.Compute/virtualMachines@2023-09-01' = {
  name: '${prefix}_VM'
  location: location
  tags: tags
  plan: {
    publisher: publisher
    product: offer
    name: sku
  }
  properties: {
    diagnosticsProfile: { bootDiagnostics: { enabled: true } }
    hardwareProfile: { vmSize: 'Standard_F8s_v2' }
    osProfile: {
      computerName: '${username}-FortiAIOps-VM'
      adminUsername: username
      adminPassword: adminPassword
      linuxConfiguration: { disablePasswordAuthentication: false }
    }
    storageProfile: {
      imageReference: {
        publisher: publisher
        offer: offer
        sku: sku
        version: imageVersion
      }
      osDisk: {
        name: '${prefix}_OS_Disk'
        caching: 'ReadWrite'
        createOption: 'FromImage'
        deleteOption: 'Delete'
        managedDisk: { storageAccountType: 'StandardSSD_LRS' }
      }
      dataDisks: [
        {
          name: '${prefix}_Data_Disk'
          caching: 'ReadWrite'
          createOption: 'Empty'
          deleteOption: 'Delete'
          lun: 0
          diskSizeGB: dataDiskGiB
          managedDisk: { storageAccountType: 'StandardSSD_LRS' }
        }
      ]
    }
    networkProfile: {
      networkInterfaces: [
        { id: nic.id, properties: { primary: true } }
      ]
    }
  }
}

output consoleURL string = 'https://${pip.properties.ipAddress}/'
output publicIP string = pip.properties.ipAddress!
output privateIPAddress string = nic.properties.ipConfigurations[0].properties.privateIPAddress!
output vmResourceId string = vm.id
output vmId string = vm.properties.vmId!
