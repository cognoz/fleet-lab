terraform {
  required_version = ">= 1.6"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }

  # Partial config: storage_account_name is passed at init time
  # (terraform init -backend-config=storage_account_name=...).
  backend "azurerm" {
    resource_group_name = "rg-fleetlab-tfstate"
    container_name      = "tfstate"
    key                 = "dev.tfstate"
    use_azuread_auth    = true
  }
}

provider "azurerm" {
  features {}
  # CI identity only has rights on its resource groups, so it cannot
  # register providers at subscription scope; do that once by hand.
  resource_provider_registrations = "none"
}

locals {
  environment = "dev"
  name        = "${var.prefix}-${local.environment}"
  tags = {
    project     = var.prefix
    environment = local.environment
    managed_by  = "terraform"
  }
}

# Created by bootstrap, so CI permissions can be scoped to it.
data "azurerm_resource_group" "env" {
  name = "rg-${local.name}"
}

module "network" {
  source = "../../modules/network"

  name                = local.name
  resource_group_name = data.azurerm_resource_group.env.name
  location            = data.azurerm_resource_group.env.location
  address_space       = "10.10.0.0/16"
  aks_subnet_prefix   = "10.10.1.0/24"
  tags                = local.tags
}

module "aks" {
  source = "../../modules/aks"

  name                = local.name
  resource_group_name = data.azurerm_resource_group.env.name
  location            = data.azurerm_resource_group.env.location
  vnet_id             = module.network.vnet_id
  subnet_id           = module.network.aks_subnet_id
  node_vm_size        = var.node_vm_size
  node_count          = 1
  admin_object_ids    = var.admin_object_ids
  tags                = local.tags
}

module "flux" {
  source = "../../modules/flux"

  cluster_id  = module.aks.id
  environment = local.environment
  git_url     = var.git_url
  git_branch  = "main"
}
