output "AWS_FortiAIOps" {
  value = module.AWS_FortiAIOps.FortiAIOps
}

output "Azure_FortiAIOps" {
  value = module.Azure_FortiAIOps.FortiAIOps
}

output "AWS_FortiAIOps_Initial_Password" {
  description = "Initial FortiAIOps 3.x password; guest password changes and custom image credentials are not tracked."
  value       = module.AWS_FortiAIOps.Initial_Password
  sensitive   = true
}

output "Azure_VM_Admin_Password" {
  description = "Configured Azure VM provisioning password, separate from the appliance admin login."
  value       = module.Azure_FortiAIOps.VM_Admin_Password
  sensitive   = true
}

output "Management_Source_CIDR" {
  description = "Detected public IPv4 /32 or your explicit SSH/HTTPS source override."
  value       = local.Management_Source_CIDR
}
