// Detect the public IPv4 of the computer or runner executing Terraform.
// An explicit Management_Source_CIDR avoids this lookup, as do two disabled clouds.

data "http" "User_Public_IP" {
  count = (var.create_FortiAIOps == "yes" || var.create_Azure_FortiAIOps == "yes") && var.Management_Source_CIDR == null ? 1 : 0
  url   = "https://checkip.amazonaws.com"

  request_headers = {
    Accept = "text/plain"
  }
  request_timeout_ms = 10000

  lifecycle {
    postcondition {
      condition     = self.status_code == 200 && can(cidrnetmask("${trimspace(self.response_body)}/32"))
      error_message = "Public IPv4 detection failed. Set Management_Source_CIDR in User_Input.auto.tfvars to your trusted IPv4 CIDR and retry."
    }
  }
}

locals {
  Management_Source_CIDR = var.Management_Source_CIDR != null ? var.Management_Source_CIDR : try("${trimspace(data.http.User_Public_IP[0].response_body)}/32", null)
}
