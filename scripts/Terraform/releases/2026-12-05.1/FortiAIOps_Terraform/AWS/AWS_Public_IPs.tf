// FortiAIOps Public IP

resource "aws_eip" "FortiAIOps_EIP" {
  count             = var.create_FortiAIOps == "yes" ? 1 : 0
  provider          = aws.FortiAIOps
  depends_on        = [aws_instance.FortiAIOps]
  domain            = "vpc"
  network_interface = aws_network_interface.FortiAIOps_eth0[count.index].id

  tags = {
    Name       = "${var.username}_TF_FortiAIOps_PIP"
    Owner      = var.username
    Enviroment = "Terraform Testing"
  }
}
