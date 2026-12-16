terraform {
  required_version = ">= 1.6"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "azurerm" {
  features {}
  storage_use_azuread = true # state account has shared keys disabled
}

data "azurerm_client_config" "current" {}

resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

# --- Remote state --------------------------------------------------------

resource "azurerm_resource_group" "tfstate" {
  name     = "rg-${var.prefix}-tfstate"
  location = var.location
  tags     = local.tags
}

resource "azurerm_storage_account" "tfstate" {
  name                            = "st${var.prefix}${random_string.suffix.result}"
  resource_group_name             = azurerm_resource_group.tfstate.name
  location                        = azurerm_resource_group.tfstate.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  shared_access_key_enabled       = false # Entra ID auth only
  allow_nested_items_to_be_public = false

  blob_properties {
    versioning_enabled = true # recover from a corrupted state
    delete_retention_policy {
      days = 7
    }
  }

  tags = local.tags
}

resource "azurerm_storage_container" "tfstate" {
  name                  = "tfstate"
  storage_account_id    = azurerm_storage_account.tfstate.id
  container_access_type = "private"
}

resource "azurerm_role_assignment" "me_state" {
  scope                = azurerm_storage_account.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = data.azurerm_client_config.current.object_id
}

# --- Environment resource groups ----------------------------------------

resource "azurerm_resource_group" "env" {
  for_each = toset(var.environments)
  name     = "rg-${var.prefix}-${each.key}"
  location = var.location
  tags     = merge(local.tags, { environment = each.key })
}

# --- GitHub Actions identity (OIDC) -------------------------------------

resource "azurerm_user_assigned_identity" "github" {
  name                = "id-${var.prefix}-github"
  resource_group_name = azurerm_resource_group.tfstate.name
  location            = azurerm_resource_group.tfstate.location
  tags                = local.tags
}

resource "azurerm_federated_identity_credential" "github" {
  for_each = {
    main = "repo:${local.github_subject_repo}:ref:refs/heads/main"
    pr   = "repo:${local.github_subject_repo}:pull_request"
  }
  name                = "github-${each.key}"
  resource_group_name = azurerm_resource_group.tfstate.name
  parent_id           = azurerm_user_assigned_identity.github.id
  audience            = ["api://AzureADTokenExchange"]
  issuer              = "https://token.actions.githubusercontent.com"
  subject             = each.value
}

resource "azurerm_role_assignment" "github_state" {
  scope                = azurerm_storage_account.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.github.principal_id
}

# CI can only touch the environment resource groups.
# "Role Based Access Control Administrator" lets it create role assignments
# (AKS admin, network contributor) inside those groups and nowhere else.
# "Key Vault Secrets Officer" lets it write secrets into vaults in those
# groups (data plane; Contributor only covers the management plane). Granted
# here, long before the vault exists, so there is no RBAC propagation race.
resource "azurerm_role_assignment" "github_env" {
  for_each = {
    for pair in setproduct(var.environments, ["Contributor", "Role Based Access Control Administrator", "Key Vault Secrets Officer"]) :
    "${pair[0]}-${pair[1]}" => { env = pair[0], role = pair[1] }
  }
  scope                = azurerm_resource_group.env[each.value.env].id
  role_definition_name = each.value.role
  principal_id         = azurerm_user_assigned_identity.github.principal_id
}

# Deleted vaults stay soft-deleted (and keep their name) for the retention
# period. Purging one is a subscription-scope action, so the RG-scoped CI
# identity gets a custom role that can do exactly that and nothing else.
# Without it, destroy fails on the purge and the next apply can't reuse
# the vault name.
data "azurerm_subscription" "current" {}

resource "azurerm_role_definition" "kv_purger" {
  name        = "${var.prefix} Key Vault purger"
  scope       = data.azurerm_subscription.current.id
  description = "Read and purge soft-deleted Key Vaults. Used by ${var.prefix} CI."

  permissions {
    actions = [
      "Microsoft.KeyVault/locations/deletedVaults/read",
      "Microsoft.KeyVault/locations/deletedVaults/purge/action",
    ]
  }

  assignable_scopes = [data.azurerm_subscription.current.id]
}

resource "azurerm_role_assignment" "github_kv_purger" {
  scope              = data.azurerm_subscription.current.id
  role_definition_id = azurerm_role_definition.kv_purger.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.github.principal_id
}

locals {
  tags = {
    project    = var.prefix
    managed_by = "terraform"
    stack      = "bootstrap"
  }

  github_subject_repo = coalesce(var.github_oidc_subject_repo, var.github_repo)

}
