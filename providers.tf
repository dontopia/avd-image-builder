# -----------------------------------------------------------------------------
# STEP 0 - Terraform & provider configuration
# - azurerm : manages standard Azure resources (RG, identity, gallery, RBAC).
# - azapi   : manages Microsoft.VirtualMachineImages/imageTemplates, which has
#             no native azurerm resource. Also used to trigger the build.
# -----------------------------------------------------------------------------
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    azapi = {
      source  = "Azure/azapi"
      version = "~> 2.0"
    }
  }

  # Recommended: store state remotely. Uncomment and fill in for team use.
  # backend "azurerm" {
  #   resource_group_name  = "rg-tfstate"
  #   storage_account_name = "sttfstate12345"
  #   container_name       = "tfstate"
  #   key                  = "avd-image-builder.tfstate"
  # }
}

provider "azurerm" {
  features {}
  subscription_id = var.subscription_id

  # We register the required resource providers ourselves (see main.tf STEP 1).
  resource_provider_registrations = "none"
}

provider "azapi" {
  subscription_id = var.subscription_id
}
