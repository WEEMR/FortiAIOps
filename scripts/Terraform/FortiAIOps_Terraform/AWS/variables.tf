// Inputs supplied by Shared_Resources/main.tf.

variable "Management_Source_CIDR" {
  description = "Your public source IPv4 CIDR allowed to connect over SSH and HTTPS. Shared_Resources detects your public IP unless you set an override."
  type        = string
  default     = null
}

variable "FAO_VM_AMI" {
  description = "FortiAIOps AMI IDs keyed by AWS region; the selected image must be accessible to your account."
  type        = map(string)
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

variable "FAO_public_subnet_cidr" {
  type = string
}

variable "FAO_vpc_cidr" {
  type = string
}

variable "FAO_wan_pvt_ip" {
  type = list(string)
}

variable "create_FortiAIOps" {
  description = "Deploy FortiAIOps in AWS."
  type        = string

  validation {
    condition     = contains(["yes", "no"], var.create_FortiAIOps)
    error_message = "create_FortiAIOps must be yes or no."
  }
}

variable "keyname" {
  type = string
}

variable "username" {
  description = "Your naming/tag prefix and Azure administrator username."
  type        = string
}

variable "virginia_region" {
  type = string
}
