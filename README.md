# AVD Image Builder (Terraform)

Deploys the Azure infrastructure needed to build a custom Azure Virtual Desktop (AVD) golden image with Azure Image Builder (AIB), and publishes the result to an Azure Compute Gallery.

## What gets created

| Order | Resource | Defined in |
|-------|----------|------------|
| 1 | Resource provider registrations (`Microsoft.VirtualMachineImages`, `Compute`, `Storage`, `Network`, `KeyVault`, `ContainerInstance`) | `main.tf` STEP 1 |
| 2 | Resource group | `main.tf` STEP 2 |
| 3 | User-assigned managed identity `id-avd-image-builder` | `main.tf` STEP 3 |
| 4 | Azure Compute Gallery | `main.tf` STEP 4 |
| 5 | Image definition (Windows, Gen2, Trusted Launch) | `main.tf` STEP 5 |
| 6 | Custom RBAC role `AVD Image Builder Contributor` | `main.tf` STEP 6 |
| 7 | Role assignment(s) for the managed identity | `main.tf` STEP 7 |
| 8 | Image Builder template (source image, customisations, distribution) | `main.tf` STEP 8 |
| 9 | Image build trigger (only if `run_build_on_apply = true`) | `main.tf` STEP 9 |

Terraform works out the creation order automatically. You do not need to apply files or resources individually.

The default image is Windows 11 24H2 multi-session with Microsoft 365 apps. Customisations: AVD registry tweaks, FSLogix install, Windows Update, restarts, cleanup.

## Prerequisites

Complete every item before running any Terraform command.

1. **Terraform 1.5.0 or later.** Check with `terraform version`.
2. **Azure CLI.** Check with `az version`.
3. **An Azure subscription** and an account with one of the following on that subscription:
   - `Owner`, or
   - `Contributor` **and** `User Access Administrator`.

   This is required because Terraform creates a custom role and role assignments.
4. **Permission to create custom role definitions** in the subscription. The role name `AVD Image Builder Contributor` must be unique in your tenant. If it already exists, rename it in `main.tf` (STEP 6) before applying.
5. **Internet access from the build VM** to download FSLogix (`https://aka.ms/fslogix_download`) and Windows Updates. If your environment restricts this, set `build_subnet_id` (see [Configuration](#configuration)).

## Step-by-step: first deployment

Run all commands from the repository root (the folder containing `main.tf`), in PowerShell.

### Step 1 - Sign in to Azure

```powershell
az login
```

### Step 2 - Select the target subscription

List subscriptions and copy the `id` of the one you want:

```powershell
az account list --query "[].{Name:name, Id:id}" --output table
```

Select it (replace the placeholder):

```powershell
az account set --subscription "<SUBSCRIPTION_ID>"
```

Confirm:

```powershell
az account show --query "{Name:name, Id:id}" --output table
```

### Step 3 - Set your variable values

If `terraform.tfvars` does not exist, create it from the example:

```powershell
Copy-Item terraform.tfvars.example terraform.tfvars
```

Open `terraform.tfvars` and set at minimum:

| Variable | Required action |
|----------|-----------------|
| `subscription_id` | **Must** be changed from `00000000-0000-0000-0000-000000000000` to the subscription ID from Step 2. |
| `location` | Region for all resources. Must support Azure Image Builder. |
| `replication_regions` | **Must include** the value of `location`. |
| `run_build_on_apply` | Leave `false` for the first deployment (the build is started manually in Step 8). |

All other variables have defaults. See [Configuration](#configuration).

### Step 4 - (Optional) Configure remote state

By default, state is stored locally in `terraform.tfstate`. For team use, create a storage account and container for state first, then uncomment and fill in the `backend "azurerm"` block in `providers.tf` before Step 5.

### Step 5 - Initialise Terraform

```powershell
terraform init
```

Expected: `Terraform has been successfully initialized!`. This downloads the `azurerm` (~> 4.0) and `azapi` (~> 2.0) providers.

### Step 6 - Validate and review the plan

```powershell
terraform validate
terraform plan -out tfplan
```

Review the output. On a first run it should show resources to add and none to change or destroy.

### Step 7 - Apply

```powershell
terraform apply tfplan
```

This takes a few minutes. When it finishes, Terraform prints the outputs (`resource_group_name`, `gallery_id`, `image_definition_id`, `image_template_id`, `run_build_command`).

If the apply fails with a provider registration or role assignment error, wait 2-3 minutes and re-run `terraform plan -out tfplan` followed by `terraform apply tfplan`. Registration and identity replication can lag.

### Step 8 - Start the image build

Run the command printed in the `run_build_command` output, or:

```powershell
az image builder run --resource-group <resource_group_name> --name <image_template_name>
```

Defaults: resource group `rg-avd-image-builder`, template `it-avd-win11-multisession`.

To get the exact command from Terraform:

```powershell
terraform output -raw run_build_command
```

> Alternative: set `run_build_on_apply = true` in `terraform.tfvars` and run `terraform apply` again to start the build from Terraform. Only do this once. Re-applying while a build is running or after one has completed can trigger another build.

### Step 9 - Monitor the build

The build runs in Azure and takes roughly 30-90 minutes (Windows Update is the longest step). Check status:

```powershell
az image builder show --resource-group <resource_group_name> --name <image_template_name> --query "lastRunStatus"
```

Wait until `runState` is `Succeeded`. If it shows `Failed`, see [Troubleshooting](#troubleshooting).

### Step 10 - Verify the image version

```powershell
az sig image-version list --resource-group <resource_group_name> --gallery-name <gallery_name> --gallery-image-definition <image_definition_name> --output table
```

A version (for example `0.24xxx.xxxxx`) should be listed with `ProvisioningState` `Succeeded`.

### Step 11 - Use the image in AVD

Use the `image_definition_id` output as the image source for the session host deployment:

```powershell
terraform output -raw image_definition_id
```

Use the image definition with `/versions/latest` (or a specific version) when creating a host pool or session hosts.

## Configuration

Set values in `terraform.tfvars`. Defaults are in `variables.tf`.

| Variable | Default | Notes |
|----------|---------|-------|
| `subscription_id` | none (required) | Target subscription. |
| `location` | `uksouth` | |
| `resource_group_name` | `rg-avd-image-builder` | |
| `gallery_name` | `gal_avd_images` | Letters, numbers, underscores, periods only. No hyphens. |
| `image_definition_name` | `avd-win11-multisession` | |
| `image_publisher` / `image_offer` / `image_sku` | `MyOrg` / `AVD` / `Win11-24H2-MultiSession` | Your own labels on the image definition. |
| `image_template_name` | `it-avd-win11-multisession` | |
| `source_image` | Win11 24H2 AVD + M365 | Marketplace base image. |
| `build_vm_size` | `Standard_D4s_v5` | |
| `build_os_disk_size_gb` | `127` | |
| `build_timeout_minutes` | `120` | Increase if Windows Update causes timeouts. |
| `replication_regions` | `["uksouth"]` | Must include `location`. |
| `build_subnet_id` | `""` | Set to an existing subnet ID to build inside your own VNet. Also creates a Network Contributor assignment on that subnet. |
| `image_version_exclude_from_latest` | `false` | |
| `run_build_on_apply` | `false` | |
| `tags` | `{ workload = "avd-image-builder" }` | |

## Changing the image (adding software or settings)

1. Edit the `customize` list in `main.tf` (STEP 8c). Steps run in order.
2. Run `terraform plan -out tfplan` and `terraform apply tfplan`.
3. Run the build again (Step 8). Each build creates a new image version in the gallery.

Changing `source_image`, `build_vm_size` or `replication_regions` recreates the template. Image templates cannot be edited after creation for those values.

## Running a new build later

No Terraform change is needed. Run:

```powershell
az image builder run --resource-group <resource_group_name> --name <image_template_name>
```

Then repeat Steps 9 and 10.

## Troubleshooting

| Symptom | Cause / fix |
|---------|-------------|
| `AuthorizationFailed` creating role definition or assignment | Your account lacks Owner / User Access Administrator. Obtain the permission and re-run. |
| Role definition name already exists | Rename `AVD Image Builder Contributor` in `main.tf` STEP 6. |
| `MissingSubscriptionRegistration` | Provider registration has not finished. Wait a few minutes and re-run `terraform apply`. |
| Build fails with a timeout | Increase `build_timeout_minutes` and re-apply. |
| Build fails at `InstallFSLogix` | The build VM cannot reach the internet. Check network restrictions or use `build_subnet_id` with outbound access. |
| Build details | Image Builder creates a temporary resource group named `IT_<resource_group_name>_<image_template_name>`. Its storage account contains `customization.log` under the `packerlogs` container. This group is created and deleted by Azure. Do not manage it with Terraform. |
| `replication_regions` error | The list must contain the `location` value. |

## Cleaning up

1. Delete all image versions in the gallery. Terraform cannot delete a gallery or image definition that still contains versions:

   ```powershell
   az sig image-version delete --resource-group <resource_group_name> --gallery-name <gallery_name> --gallery-image-definition <image_definition_name> --gallery-image-version <version>
   ```

   Repeat for each version listed in Step 10.
2. Destroy the infrastructure:

   ```powershell
   terraform destroy
   ```

   Type `yes` when prompted. This does not delete session hosts that were deployed from the image.
