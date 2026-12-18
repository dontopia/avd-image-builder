locals {
  # Name of the temporary resource group Image Builder creates for the build VM.
  # It is created and deleted by the service - Terraform does not manage it.
  staging_rg_name = "IT_${var.resource_group_name}_${var.image_template_name}"

  # Resource providers that must be registered before Image Builder works.
  resource_providers = [
    "Microsoft.VirtualMachineImages",
    "Microsoft.Compute",
    "Microsoft.Storage",
    "Microsoft.Network",
    "Microsoft.KeyVault",
    "Microsoft.ContainerInstance", # used by Image Builder for the build proxy
  ]
}

data "azurerm_subscription" "current" {}

# -----------------------------------------------------------------------------
# STEP 1 - Register required resource providers
# Image Builder will fail with "provider not registered" errors otherwise.
# -----------------------------------------------------------------------------
resource "azapi_resource_action" "register_providers" {
  for_each    = toset(local.resource_providers)
  type        = "Microsoft.Resources/providers@2021-04-01"
  resource_id = "/subscriptions/${var.subscription_id}/providers/${each.value}"
  action      = "register"
  method      = "POST"
}

# -----------------------------------------------------------------------------
# STEP 2 - Resource group
# Holds the gallery, managed identity and image template.
# -----------------------------------------------------------------------------
resource "azurerm_resource_group" "this" {
  name     = var.resource_group_name
  location = var.location
  tags     = var.tags
}

# -----------------------------------------------------------------------------
# STEP 3 - User-assigned managed identity
# Image Builder uses this identity to read/write the gallery and (optionally)
# to join the build VM to a subnet. Required for the template to work.
# -----------------------------------------------------------------------------
resource "azurerm_user_assigned_identity" "builder" {
  name                = "id-avd-image-builder"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  tags                = var.tags
}

# -----------------------------------------------------------------------------
# STEP 4 - Azure Compute Gallery
# The shared repository that stores and replicates custom image versions.
# -----------------------------------------------------------------------------
resource "azurerm_shared_image_gallery" "this" {
  name                = var.gallery_name
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  description         = "Custom AVD images built with Azure Image Builder"
  tags                = var.tags
}

# -----------------------------------------------------------------------------
# STEP 5 - Image definition
# Logical grouping of image versions. Settings here must match what the
# build produces: Windows, Gen2 (required for Win11 / Trusted Launch).
# -----------------------------------------------------------------------------
resource "azurerm_shared_image" "avd" {
  name                = var.image_definition_name
  gallery_name        = azurerm_shared_image_gallery.this.name
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  os_type             = "Windows"
  hyper_v_generation  = "V2"

  # Allows session hosts to be deployed with Trusted Launch.
  trusted_launch_enabled = true

  identifier {
    publisher = var.image_publisher
    offer     = var.image_offer
    sku       = var.image_sku
  }

  tags = var.tags
}

# -----------------------------------------------------------------------------
# STEP 6 - Custom RBAC role for Image Builder
# Least-privilege role letting the identity write images into the gallery and
# create the build VM resources in the staging RG.
# -----------------------------------------------------------------------------
resource "azurerm_role_definition" "image_builder" {
  name        = "AVD Image Builder Contributor"
  scope       = azurerm_resource_group.this.id
  description = "Allows Azure Image Builder to distribute images to the Compute Gallery."

  permissions {
    actions = [
      "Microsoft.Compute/galleries/read",
      "Microsoft.Compute/galleries/images/read",
      "Microsoft.Compute/galleries/images/versions/read",
      "Microsoft.Compute/galleries/images/versions/write",
      "Microsoft.Compute/images/read",
      "Microsoft.Compute/images/write",
      "Microsoft.Compute/images/delete",
    ]
    not_actions = []
  }

  assignable_scopes = [azurerm_resource_group.this.id]
}

# -----------------------------------------------------------------------------
# STEP 7 - Role assignment
# Grant the managed identity the custom role on the resource group.
# -----------------------------------------------------------------------------
resource "azurerm_role_assignment" "builder_gallery" {
  scope              = azurerm_resource_group.this.id
  role_definition_id = azurerm_role_definition.image_builder.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.builder.principal_id

  # Avoids replication-lag errors when the identity was just created.
  skip_service_principal_aad_check = true
}

# Only needed when building inside your own VNet: allows the identity to attach
# the build VM's NIC to the subnet.
resource "azurerm_role_assignment" "builder_network" {
  count                = var.build_subnet_id != "" ? 1 : 0
  scope                = var.build_subnet_id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.builder.principal_id

  skip_service_principal_aad_check = true
}

# -----------------------------------------------------------------------------
# STEP 8 - Azure Image Builder template
# Defines: source image -> customisation steps -> distribution to the gallery.
# Uses azapi because azurerm has no native resource for image templates.
# -----------------------------------------------------------------------------
resource "azapi_resource" "image_template" {
  type      = "Microsoft.VirtualMachineImages/imageTemplates@2024-02-01"
  name      = var.image_template_name
  parent_id = azurerm_resource_group.this.id
  location  = azurerm_resource_group.this.location
  tags      = var.tags

  # Attach the user-assigned identity created in STEP 3.
  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.builder.id]
  }

  body = {
    properties = {
      buildTimeoutInMinutes = var.build_timeout_minutes

      # 8a. Build VM: temporary VM Image Builder uses to run customisations.
      vmProfile = merge(
        {
          vmSize       = var.build_vm_size
          osDiskSizeGB = var.build_os_disk_size_gb
        },
        # Optional: build inside your own subnet instead of a Microsoft-managed VNet.
        var.build_subnet_id != "" ? {
          vnetConfig = { subnetId = var.build_subnet_id }
        } : {}
      )

      # 8b. Source: the marketplace image the build starts from.
      source = {
        type      = "PlatformImage"
        publisher = var.source_image.publisher
        offer     = var.source_image.offer
        sku       = var.source_image.sku
        version   = var.source_image.version
      }

      # 8c. Customisation steps, executed in order.
      customize = [
        {
          # Create a scratch folder for installers/logs.
          type        = "PowerShell"
          name        = "CreateBuildDir"
          runElevated = true
          inline = [
            "New-Item -Path 'C:\\BuildArtifacts' -ItemType Directory -Force | Out-Null"
          ]
        },
        {
          # AVD best practice: configure time zone redirection & disable
          # Storage Sense so it does not delete files unexpectedly.
          type        = "PowerShell"
          name        = "AvdTweaks"
          runElevated = true
          inline = [
            "New-Item -Path 'HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows NT\\Terminal Services' -Force | Out-Null",
            "Set-ItemProperty -Path 'HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows NT\\Terminal Services' -Name 'fEnableTimeZoneRedirection' -Value 1 -Type DWord",
            "New-Item -Path 'HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\StorageSense' -Force | Out-Null",
            "Set-ItemProperty -Path 'HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\StorageSense' -Name 'AllowStorageSenseGlobal' -Value 0 -Type DWord"
          ]
        },
        {
          # Install FSLogix (profile containers). Replace/extend with your own apps.
          type        = "PowerShell"
          name        = "InstallFSLogix"
          runElevated = true
          inline = [
            "$ErrorActionPreference = 'Stop'",
            "Invoke-WebRequest -Uri 'https://aka.ms/fslogix_download' -OutFile 'C:\\BuildArtifacts\\fslogix.zip' -UseBasicParsing",
            "Expand-Archive -Path 'C:\\BuildArtifacts\\fslogix.zip' -DestinationPath 'C:\\BuildArtifacts\\fslogix' -Force",
            "$p = Start-Process -FilePath 'C:\\BuildArtifacts\\fslogix\\x64\\Release\\FSLogixAppsSetup.exe' -ArgumentList '/install /quiet /norestart' -Wait -PassThru",
            "if ($p.ExitCode -notin 0,3010) { throw \"FSLogix install failed: $($p.ExitCode)\" }"
          ]
        },
        {
          # Restart so pending installs complete before updating.
          type                = "WindowsRestart"
          restartCheckCommand = "echo Azure-Image-Builder-Restarted-the-VM"
          restartTimeout      = "10m"
        },
        {
          # Apply Windows Updates (can add significant build time).
          type           = "WindowsUpdate"
          searchCriteria = "IsInstalled=0"
          filters = [
            "exclude:$_.Title -like '*Preview*'",
            "include:$true"
          ]
          updateLimit = 40
        },
        {
          type                = "WindowsRestart"
          restartCheckCommand = "echo Azure-Image-Builder-Restarted-the-VM"
          restartTimeout      = "10m"
        },
        {
          # Clean up build files so they are not baked into the image.
          type        = "PowerShell"
          name        = "Cleanup"
          runElevated = true
          inline = [
            "Remove-Item -Path 'C:\\BuildArtifacts' -Recurse -Force -ErrorAction SilentlyContinue"
          ]
        }
      ]

      # 8d. Distribute: publish the result as a new version in the gallery.
      distribute = [
        {
          type               = "SharedImage"
          runOutputName      = "avd-sig-output"
          galleryImageId     = azurerm_shared_image.avd.id
          replicationRegions = var.replication_regions
          storageAccountType = "Standard_LRS"
          excludeFromLatest  = var.image_version_exclude_from_latest
          artifactTags       = var.tags
        }
      ]
    }
  }

  # Providers and RBAC must be ready before the template is validated.
  depends_on = [
    azapi_resource_action.register_providers,
    azurerm_role_assignment.builder_gallery,
    azurerm_role_assignment.builder_network,
  ]

  # Image templates are immutable after a build; recreate instead of patching.
  replace_triggers_external_values = [
    var.source_image,
    var.build_vm_size,
    var.replication_regions,
  ]
}

# -----------------------------------------------------------------------------
# STEP 9 - (Optional) Trigger the image build
# Runs the template. The call returns quickly; the build continues in Azure.
# Monitor with:
#   az image builder show -g <rg> -n <template> --query lastRunStatus
# Or run manually later:
#   az image builder run -g <rg> -n <template>
# -----------------------------------------------------------------------------
resource "azapi_resource_action" "run_build" {
  count       = var.run_build_on_apply ? 1 : 0
  type        = "Microsoft.VirtualMachineImages/imageTemplates@2024-02-01"
  resource_id = azapi_resource.image_template.id
  action      = "run"
  method      = "POST"

  # Do not block Terraform for the full build duration.
  when = "apply"
}
