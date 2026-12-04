terraform {
  required_version = ">= 1.6.2, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 6.18.0"
    }
    azapi = {
      source  = "Azure/azapi"
      version = "= 2.13.0"
    }
    http = {
      source  = "hashicorp/http"
      version = "= 3.5.0"
    }
  }
}

locals {
  AWS_Authentication_Required = var.create_FortiAIOps == "yes" || var.AWS_Use_Credentials == "yes"
}

provider "aws" {
  alias  = "FortiAIOps"
  region = var.virginia_region

  # Inactive AWS makes no requests and does not require an AWS credential chain.
  # Set AWS_Use_Credentials=yes to authenticate while disabling existing AWS resources.
  # These placeholders are never used when AWS authentication is required.
  access_key                  = local.AWS_Authentication_Required ? null : "fortiaiops-inactive"
  secret_key                  = local.AWS_Authentication_Required ? null : "fortiaiops-inactive"
  skip_credentials_validation = !local.AWS_Authentication_Required
  skip_requesting_account_id  = !local.AWS_Authentication_Required
  skip_metadata_api_check     = !local.AWS_Authentication_Required
}

provider "azapi" {
  alias                      = "FortiAIOps"
  skip_provider_registration = true
  enable_preflight           = false
  subscription_id            = var.subscription_id
  client_id                  = var.client_id
  client_secret              = var.client_secret
  tenant_id                  = var.tenant_id
}
