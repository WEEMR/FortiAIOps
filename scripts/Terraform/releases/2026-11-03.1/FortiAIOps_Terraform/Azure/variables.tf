// Inputs supplied by Shared_Resources/main.tf.

variable "Management_Source_CIDR" {
  description = "Your public source IPv4 CIDR allowed to connect over SSH and HTTPS. Shared_Resources detects your public IP unless you set an override."
  type        = string
  default     = null
}

variable "AZ_FAO_Data_Disk_Size" {
  description = "Lab data disk size in GiB; matches the AWS lab's 100 GiB data disk."
  type        = number
}

variable "AZ_FAO_Public_Subnet" {
  type = string
}

variable "AZ_FAO_VM_Size" {
  description = "East US lab size with 8 vCPUs and 16 GiB RAM, matching the AWS c6a.2xlarge lab size."
  type        = string
}

variable "AZ_FAO_VNET_Cidr" {
  type = string
}

variable "AZ_FAO_wan_pvt_ip" {
  type = string
}

variable "Azure_Region" {
  type = string
}

variable "FAO_PlanID" {
  type = string
}

variable "FAO_ProductID" {
  type = string
}

variable "FAO_Version" {
  type = string
}

variable "FAO_publisher" {
  type = string
}

variable "create_Azure_FortiAIOps" {
  description = "Deploy FortiAIOps in Azure; AWS may also be enabled."
  type        = string

  validation {
    condition     = contains(["yes", "no"], var.create_Azure_FortiAIOps)
    error_message = "create_Azure_FortiAIOps must be yes or no."
  }
}

variable "password" {
  description = "Azure VM administrator password; supply through TF_VAR_password or a private tfvars file."
  type        = string
  sensitive   = true
}

variable "username" {
  description = "Your naming/tag prefix and Azure administrator username."
  type        = string
}
