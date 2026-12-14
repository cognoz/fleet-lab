output "resource_group" {
  value = data.azurerm_resource_group.env.name
}

output "cluster_name" {
  value = module.aks.name
}

output "oidc_issuer_url" {
  value = module.aks.oidc_issuer_url
}

output "get_credentials" {
  value = "az aks get-credentials -g ${data.azurerm_resource_group.env.name} -n ${module.aks.name} && kubelogin convert-kubeconfig -l azurecli"
}
