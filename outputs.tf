output "resource_group_name" {
  value = azurerm_resource_group.this.name
}

output "gallery_id" {
  description = "Azure Compute Gallery resource ID."
  value       = azurerm_shared_image_gallery.this.id
}

output "image_definition_id" {
  description = "Use this (with /versions/latest) as the image source for AVD session host deployments."
  value       = azurerm_shared_image.avd.id
}

output "image_template_id" {
  value = azapi_resource.image_template.id
}

output "run_build_command" {
  description = "Command to start the image build manually."
  value       = "az image builder run --resource-group ${azurerm_resource_group.this.name} --name ${var.image_template_name}"
}
