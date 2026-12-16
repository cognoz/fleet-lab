output "client_id" {
  description = "Goes into the ServiceAccount annotation and the SecretProviderClass."
  value       = azurerm_user_assigned_identity.this.client_id
}

output "principal_id" {
  value = azurerm_user_assigned_identity.this.principal_id
}
