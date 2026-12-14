# Copy these into GitHub: Settings -> Secrets and variables -> Actions -> Variables
# (or run the `gh variable set` commands from the README).

output "AZURE_CLIENT_ID" {
  value = azurerm_user_assigned_identity.github.client_id
}

output "AZURE_TENANT_ID" {
  value = data.azurerm_client_config.current.tenant_id
}

output "AZURE_SUBSCRIPTION_ID" {
  value = data.azurerm_client_config.current.subscription_id
}

output "TFSTATE_STORAGE_ACCOUNT" {
  value = azurerm_storage_account.tfstate.name
}

output "AKS_ADMIN_OBJECT_ID" {
  description = "Your own Entra object id; becomes AKS RBAC cluster admin."
  value       = data.azurerm_client_config.current.object_id
}
