data "azurerm_client_config" "current" {}

# Control-plane identity, created before the cluster so it can be granted
# rights on the bring-your-own VNet up front.
resource "azurerm_user_assigned_identity" "control_plane" {
  name                = "id-${var.name}-aks"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_role_assignment" "network" {
  scope                = var.vnet_id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.control_plane.principal_id
}

resource "azurerm_kubernetes_cluster" "this" {
  name                = "aks-${var.name}"
  resource_group_name = var.resource_group_name
  location            = var.location
  dns_prefix          = var.name
  kubernetes_version  = var.kubernetes_version
  sku_tier            = var.sku_tier

  automatic_upgrade_channel = "patch"
  node_os_upgrade_channel   = "NodeImage"

  # Identity: Entra ID login + Azure RBAC for Kubernetes, no local admin.
  local_account_disabled            = true
  role_based_access_control_enabled = true
  azure_active_directory_role_based_access_control {
    tenant_id          = data.azurerm_client_config.current.tenant_id
    azure_rbac_enabled = true
  }

  # Workload identity: pods get Entra tokens via federated credentials.
  oidc_issuer_enabled       = true
  workload_identity_enabled = true

  # Secrets Store CSI driver + Azure Key Vault provider (managed add-on).
  # Pods mount Key Vault secrets as files; rotation re-reads them every 2m.
  # The add-on also creates its own identity, which we don't use: each app
  # authenticates with its own workload identity instead.
  key_vault_secrets_provider {
    secret_rotation_enabled  = true
    secret_rotation_interval = "2m"
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.control_plane.id]
  }

  default_node_pool {
    name                        = "system"
    vm_size                     = var.node_vm_size
    node_count                  = var.node_count
    vnet_subnet_id              = var.subnet_id
    temporary_name_for_rotation = "systemtmp"

    upgrade_settings {
      max_surge = "10%"
    }
  }

  # Azure CNI Overlay powered by Cilium: pods get IPs from pod_cidr,
  # not from the VNet; Cilium enforces NetworkPolicy.
  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_data_plane  = "cilium"
    network_policy      = "cilium"
    pod_cidr            = var.pod_cidr
    service_cidr        = var.service_cidr
    dns_service_ip      = cidrhost(var.service_cidr, 10)
    load_balancer_sku   = "standard"
    outbound_type       = "loadBalancer"
  }

  tags = var.tags

  depends_on = [azurerm_role_assignment.network]
}

# Who may administer the cluster (kubectl via Entra ID).
resource "azurerm_role_assignment" "cluster_admin" {
  for_each             = toset(var.admin_object_ids)
  scope                = azurerm_kubernetes_cluster.this.id
  role_definition_name = "Azure Kubernetes Service RBAC Cluster Admin"
  principal_id         = each.value
}

# Optional node spot pool, disabled by default
resource "azurerm_kubernetes_cluster_node_pool" "spot" {
  count                 = var.spot_pool.enabled ? 1 : 0
  name                  = "spot"
  kubernetes_cluster_id = azurerm_kubernetes_cluster.this.id
  vm_size               = var.spot_pool.vm_size
  vnet_subnet_id        = var.subnet_id
  mode                  = "User"
  priority              = "Spot"
  eviction_policy       = "Delete"
  spot_max_price        = -1 # up to the on-demand price; evicted only on capacity
  auto_scaling_enabled  = true
  min_count             = 0
  max_count             = var.spot_pool.max_count
  node_labels           = { "kubernetes.azure.com/scalesetpriority" = "spot" }
  node_taints           = ["kubernetes.azure.com/scalesetpriority=spot:NoSchedule"]
}
