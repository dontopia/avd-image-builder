variable "subscription_id" {
  description = "Subscription where all resources are created. Caller needs Owner (or Contributor + User Access Administrator) to create role assignments."
  type        = string
}

variable "location" {
  description = "Region for the resource group, gallery and image builder template. Must be a region where Azure Image Builder is supported."
  type        = string
  default     = "uksouth"
}

variable "resource_group_name" {
  description = "Resource group that holds the gallery, identity and image template."
  type        = string
  default     = "rg-avd-image-builder"
}

variable "gallery_name" {
  description = "Azure Compute Gallery name. Letters, numbers, underscores and periods only (no hyphens)."
  type        = string
  default     = "gal_avd_images"
}

variable "image_definition_name" {
  description = "Name of the image definition inside the gallery."
  type        = string
  default     = "avd-win11-multisession"
}

variable "image_publisher" {
  description = "Publisher label on the image definition (your own identifier)."
  type        = string
  default     = "MyOrg"
}

variable "image_offer" {
  description = "Offer label on the image definition."
  type        = string
  default     = "AVD"
}

variable "image_sku" {
  description = "SKU label on the image definition."
  type        = string
  default     = "Win11-24H2-MultiSession"
}

variable "image_template_name" {
  description = "Name of the Azure Image Builder template."
  type        = string
  default     = "it-avd-win11-multisession"
}

variable "source_image" {
  description = "Marketplace base image. Default is Windows 11 24H2 multi-session with Microsoft 365 apps (AVD optimised)."
  type = object({
    publisher = string
    offer     = string
    sku       = string
    version   = string
  })
  default = {
    publisher = "MicrosoftWindowsDesktop"
    offer     = "office-365"
    sku       = "win11-24h2-avd-m365"
    version   = "latest"
  }
}

variable "build_vm_size" {
  description = "Size of the temporary build VM."
  type        = string
  default     = "Standard_D4s_v5"
}

variable "build_os_disk_size_gb" {
  description = "OS disk size of the build VM (and resulting image). 0 = use the source image default."
  type        = number
  default     = 127
}

variable "build_timeout_minutes" {
  description = "Max time for the build. Windows Update runs can be long."
  type        = number
  default     = 120
}

variable "replication_regions" {
  description = "Regions the image version is replicated to. Must include the template location."
  type        = list(string)
  default     = ["uksouth"]
}

variable "build_subnet_id" {
  description = "Optional existing subnet ID for the build VM (needed if public access is restricted). Leave empty to use a Microsoft-managed VNet."
  type        = string
  default     = ""
}

variable "image_version_exclude_from_latest" {
  description = "If true, the produced version is not selected when consumers ask for 'latest'."
  type        = bool
  default     = false
}

variable "run_build_on_apply" {
  description = "If true, Terraform starts the image build after creating the template. The build runs asynchronously (30-90 min)."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default = {
    workload = "avd-image-builder"
  }
}
