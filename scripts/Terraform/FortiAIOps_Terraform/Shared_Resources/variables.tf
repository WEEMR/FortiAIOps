// Required inputs forwarded from the project root. Defaults are maintained in ../variables.tf.

// User Variables

variable "username" {
  description = "Your naming/tag prefix and Azure administrator username."
  type        = string
}

variable "keyname" {
  type = string
}

variable "password" {
  description = "Azure VM administrator password; supply through TF_VAR_password or a private tfvars file."
  type        = string
  sensitive   = true
}

variable "Management_Source_CIDR" {
  description = "Optional shared SSH/HTTPS source; null enables public IPv4 detection."
  type        = string
}

variable "virginia_region" {
  type = string
}

variable "Azure_Region" {
  type = string
}

// Deployable Resources - only "yes" or "no"

variable "create_FortiAIOps" {
  description = "Deploy FortiAIOps in AWS."
  type        = string

  validation {
    condition     = contains(["yes", "no"], var.create_FortiAIOps)
    error_message = "create_FortiAIOps must be yes or no."
  }
}

variable "create_Azure_FortiAIOps" {
  description = "Deploy FortiAIOps in Azure; AWS may also be enabled."
  type        = string

  validation {
    condition     = contains(["yes", "no"], var.create_Azure_FortiAIOps)
    error_message = "create_Azure_FortiAIOps must be yes or no."
  }
}

// FortiAIOps - AWS

variable "AWS_Use_Credentials" {
  description = "Use normal AWS credentials even with create_FortiAIOps=no, for refreshing or removing existing AWS resources."
  type        = string

  validation {
    condition     = contains(["yes", "no"], var.AWS_Use_Credentials)
    error_message = "AWS_Use_Credentials must be yes or no."
  }
}

variable "FAO_vpc_cidr" {
  type = string
}

variable "FAO_public_subnet_cidr" {
  type = string
}

variable "FAO_wan_pvt_ip" {
  type = list(string)
}

variable "FAO_Disk_Type" {
  description = "AWS EBS type for the OS and data disks."
  type        = string
  default     = "gp2"
}

variable "FAO_VM_Size" {
  description = "AWS EC2 instance type. The new lab starter selects t3.2xlarge."
  type        = string
}

variable "FAO_VM_AMI" {
  description = "FortiAIOps AMI IDs keyed by AWS region; the selected image must be accessible to your account."
  type        = map(string)
}

// FortiAIOps - Azure

variable "AZ_FAO_VNET_Cidr" {
  type = string
}

variable "AZ_FAO_Public_Subnet" {
  type = string
}

variable "AZ_FAO_wan_pvt_ip" {
  type = string
}

variable "AZ_FAO_VM_Size" {
  description = "East US lab size with 8 vCPUs and 16 GiB RAM."
  type        = string
}

variable "AZ_FAO_Data_Disk_Size" {
  description = "Lab data disk size in GiB; matches the AWS lab's 100 GiB data disk."
  type        = number
}

variable "FAO_publisher" {
  type = string
}

variable "FAO_ProductID" {
  type = string
}

variable "FAO_PlanID" {
  type = string
}

variable "FAO_Version" {
  type = string
}

// Azure Authentication - ARM_* Environment Variables or Azure CLI Are Also Supported

variable "subscription_id" {
  type = string
}

variable "client_id" {
  type = string
}

variable "client_secret" {
  type      = string
  sensitive = true
}

variable "tenant_id" {
  type = string
}
