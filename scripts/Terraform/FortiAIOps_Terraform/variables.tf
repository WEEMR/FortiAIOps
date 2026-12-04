// User Variables

variable "username" {
  description = "Your naming/tag prefix and Azure administrator username."
  type        = string
  default     = "fortilab"
}

variable "keyname" {
  type    = string
  default = null
}

variable "password" {
  description = "Azure VM administrator password; supply through TF_VAR_password or a private tfvars file."
  type        = string
  default     = null
  sensitive   = true
}

variable "Management_Source_CIDR" {
  description = "Optional IPv4 CIDR allowed for SSH/HTTPS on both clouds. Leave null to detect the Terraform runner's public IPv4 address."
  type        = string
  default     = null

  validation {
    condition     = var.Management_Source_CIDR == null ? true : can(cidrnetmask(var.Management_Source_CIDR)) && try(tonumber(split("/", var.Management_Source_CIDR)[1]) > 0, false)
    error_message = "Management_Source_CIDR must be null or a valid IPv4 CIDR; 0.0.0.0/0 is not allowed for SSH/HTTPS."
  }
}

variable "virginia_region" {
  type    = string
  default = "us-east-1"
}

variable "Azure_Region" {
  type    = string
  default = "eastus"
}

// Deployable Resources - only "yes" or "no"

variable "create_FortiAIOps" {
  description = "Deploy FortiAIOps in AWS."
  type        = string
  default     = "no"

  validation {
    condition     = contains(["yes", "no"], var.create_FortiAIOps)
    error_message = "create_FortiAIOps must be yes or no."
  }
}

variable "create_Azure_FortiAIOps" {
  description = "Deploy FortiAIOps in Azure; AWS may also be enabled."
  type        = string
  default     = "no"

  validation {
    condition     = contains(["yes", "no"], var.create_Azure_FortiAIOps)
    error_message = "create_Azure_FortiAIOps must be yes or no."
  }
}

// FortiAIOps - AWS

variable "AWS_Use_Credentials" {
  description = "Use normal AWS credentials even with create_FortiAIOps=no, for refreshing or removing existing AWS resources."
  type        = string
  default     = "no"

  validation {
    condition     = contains(["yes", "no"], var.AWS_Use_Credentials)
    error_message = "AWS_Use_Credentials must be yes or no."
  }
}

variable "FAO_vpc_cidr" {
  type    = string
  default = "10.250.17.0/24"
}

variable "FAO_public_subnet_cidr" {
  type    = string
  default = "10.250.17.0/24"
}

variable "FAO_wan_pvt_ip" {
  type    = list(string)
  default = ["10.250.17.10"]
}

variable "FAO_Disk_Type" {
  description = "AWS EBS type for the OS and data disks."
  type        = string
  # Earlier operator files omit this setting. Changing inline data disks can replace the instance.
  default = "gp2"

  validation {
    condition     = contains(["gp2", "gp3"], var.FAO_Disk_Type)
    error_message = "FAO_Disk_Type must be gp2 or gp3."
  }
}

variable "FAO_VM_Size" {
  description = "AWS EC2 instance type. The new lab starter selects t3.2xlarge."
  type        = string
  default     = "c6a.2xlarge"
}

variable "FAO_VM_AMI" {
  description = "FortiAIOps AMI IDs keyed by AWS region; the selected image must be accessible to your account."
  type        = map(string)
  default     = {}
}

// FortiAIOps - Azure

variable "AZ_FAO_VNET_Cidr" {
  type    = string
  default = "10.250.17.0/24"
}

variable "AZ_FAO_Public_Subnet" {
  type    = string
  default = "10.250.17.0/24"
}

variable "AZ_FAO_wan_pvt_ip" {
  type    = string
  default = "10.250.17.10"
}

variable "AZ_FAO_VM_Size" {
  description = "East US lab size with 8 vCPUs and 16 GiB RAM."
  type        = string
  default     = "Standard_F8s_v2"
}

variable "AZ_FAO_Data_Disk_Size" {
  description = "Lab data disk size in GiB; matches the AWS lab's 100 GiB data disk."
  type        = number
  default     = 100
}

variable "FAO_publisher" {
  type    = string
  default = "fortinet"
}

variable "FAO_ProductID" {
  type    = string
  default = "fortinet-fortiaiops"
}

variable "FAO_PlanID" {
  type    = string
  default = "fortinet_fortiaiops-vm"
}

variable "FAO_Version" {
  type    = string
  default = "3.4.1"
}

// Azure Authentication - ARM_* Environment Variables or Azure CLI Are Also Supported

variable "subscription_id" {
  type    = string
  default = null
}

variable "client_id" {
  type    = string
  default = null
}

variable "client_secret" {
  type      = string
  default   = null
  sensitive = true
}

variable "tenant_id" {
  type    = string
  default = null
}
