data "azurerm_client_config" "current" {}

# RBAC-mode vault: access is Azure role assignments (data-plane roles like
# "Key Vault Secrets User"), not legacy access policies.
resource "azurerm_key_vault" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  tenant_id           = data.azurerm_client_config.current.tenant_id
  sku_name            = "standard"

  rbac_authorization_enabled = true

  # Lab settings: the vault is destroyed every evening and recreated with the
  # same name, so it must be purgeable. Production: purge protection on,
  # 90 days retention, public access off + private endpoint.
  purge_protection_enabled   = false
  soft_delete_retention_days = 7

  tags = var.tags
}

# Humans can read and write secrets (portal, az keyvault secret ...).
resource "azurerm_role_assignment" "admins" {
  for_each             = toset(var.admin_object_ids)
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = each.value
}
