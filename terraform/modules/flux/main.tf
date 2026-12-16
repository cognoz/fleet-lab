# Flux installed as a managed AKS cluster extension (microsoft.flux),
# then pointed at this repo. Azure creates the GitRepository and the
# Flux Kustomizations "<config>-infrastructure" and "<config>-apps".

resource "azurerm_kubernetes_cluster_extension" "flux" {
  name           = "flux"
  cluster_id     = var.cluster_id
  extension_type = "microsoft.flux"

  configuration_settings = {
    "image-automation-controller.enabled" = tostring(var.enable_image_automation)
    "image-reflector-controller.enabled"  = tostring(var.enable_image_automation)
    "multiTenancy.enforce"                = "false"
  }
}

resource "azurerm_kubernetes_flux_configuration" "fleet" {
  name       = "fleet"
  cluster_id = var.cluster_id
  namespace  = "flux-system"
  scope      = "cluster"

  git_repository {
    url                      = var.git_url
    reference_type           = "branch"
    reference_value          = var.git_branch
    sync_interval_in_seconds = 60
  }

  kustomizations {
    name                       = "infrastructure"
    path                       = "./infrastructure/${var.environment}"
    sync_interval_in_seconds   = 120
    garbage_collection_enabled = true
  }

  kustomizations {
    name                       = "apps"
    path                       = "./apps/${var.environment}"
    sync_interval_in_seconds   = 120
    garbage_collection_enabled = true
    depends_on                 = ["infrastructure"] # apps wait for ingress

    # Terraform -> GitOps handoff: values only known after apply (identity
    # client IDs, vault name) replace ${VARS} in the manifests at sync time.
    dynamic "post_build" {
      for_each = length(var.apps_substitute) > 0 ? [1] : []
      content {
        substitute = var.apps_substitute
      }
    }
  }

  depends_on = [azurerm_kubernetes_cluster_extension.flux]
}
