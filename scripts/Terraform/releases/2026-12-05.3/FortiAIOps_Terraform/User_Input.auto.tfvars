# Edit this sanitized starter before running Terraform.
# Enable AWS, Azure, or both using the deployment switches below.
# Keep your completed local file private; never publish real credentials.

#-------------------------------------------------------------------------------------------------------------
#                                             User Variables
#-------------------------------------------------------------------------------------------------------------

username = "fortilab"

# SSH/HTTPS automatically use the public IPv4 of the machine running Terraform.
# Optional override for a VPN, CI runner, or a trusted management network:
# Management_Source_CIDR = "198.51.100.20/32"

# Azure administrator password (12-72 characters, Azure complexity requirements).
# Leave commented to use TF_VAR_password instead.
# password = "YOUR_AZURE_ADMIN_PASSWORD"

#-------------------------------------------------------------------------------------------------------------
#                          Deployable Resources       -          only "yes" or "no"
#-------------------------------------------------------------------------------------------------------------

create_FortiAIOps       = "no" # AWS
create_Azure_FortiAIOps = "no" # Azure

#-------------------------------------------------------------------------------------------------------------
#                                             FortiAIOps - AWS
#-------------------------------------------------------------------------------------------------------------

virginia_region = "us-east-1"

# Existing EC2 SSH key pair NAME in the selected region.
# keyname = "YOUR_EXISTING_AWS_KEYPAIR"

# A default AWS AMI has not been confirmed yet. Supply your FortiAIOps AMI before enabling AWS.
# FAO_VM_AMI = { us-east-1 = "ami-YOUR_FORTIAIOPS_IMAGE" }

FAO_VM_Size   = "t3.2xlarge"
FAO_Disk_Type = "gp3"

FAO_vpc_cidr           = "10.250.17.0/24"
FAO_public_subnet_cidr = "10.250.17.0/24"
FAO_wan_pvt_ip         = ["10.250.17.10"]

# AWS authentication uses your AWS profile or standard AWS environment variables.
# For example, select a profile in your shell with AWS_PROFILE.

#-------------------------------------------------------------------------------------------------------------
#                                             FortiAIOps - Azure
#-------------------------------------------------------------------------------------------------------------

Azure_Region          = "eastus"
AZ_FAO_VM_Size        = "Standard_F8s_v2"
AZ_FAO_Data_Disk_Size = 100

AZ_FAO_VNET_Cidr     = "10.250.17.0/24"
AZ_FAO_Public_Subnet = "10.250.17.0/24"
AZ_FAO_wan_pvt_ip    = "10.250.17.10"

# Marketplace VM image defaults. Change these to select another available version/image.
FAO_publisher = "fortinet"
FAO_ProductID = "fortinet-fortiaiops"
FAO_PlanID    = "fortinet_fortiaiops-vm"
FAO_Version   = "3.4.1"

# Azure authentication: uncomment to enter values here, or use Azure CLI / ARM_* environment variables.
# subscription_id = "YOUR_AZURE_SUBSCRIPTION_ID"
# Directory (tenant) ID associated with the subscription and service principal.
# tenant_id       = "YOUR_AZURE_TENANT_ID"
# App registrations > your application > Overview > Application (client) ID.
# Use the Application (client) ID, not the application's Object ID.
# client_id       = "YOUR_AZURE_CLIENT_ID"
# App registrations > your application > Certificates & secrets > Client secrets > Value.
# Use the secret Value, not its Secret ID. Keep this value in your local input file.
# client_secret   = "YOUR_AZURE_CLIENT_SECRET"

# When disabling an AWS deployment already in this state, keep normal AWS
# credentials available for refresh and deletion. This does not enable resources.
# AWS_Use_Credentials = "yes"
