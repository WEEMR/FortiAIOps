output "FortiAIOps" {
  value = var.create_FortiAIOps == "yes" ? {
    Public_IP  = try(aws_eip.FortiAIOps_EIP[0].public_ip, null)
    Private_IP = try(aws_network_interface.FortiAIOps_eth0[0].private_ip, null)
    URL        = try("https://${aws_eip.FortiAIOps_EIP[0].public_ip}/", null)
    Username   = "admin"
    Password   = try(aws_instance.FortiAIOps[0].id, null)
  } : null
}

output "Initial_Password" {
  description = "Initial FortiAIOps 3.x image password (instance ID), before the guest password is changed. Custom AMIs may use different credentials."
  value       = var.create_FortiAIOps == "yes" ? try(aws_instance.FortiAIOps[0].id, null) : null
  sensitive   = true
}
