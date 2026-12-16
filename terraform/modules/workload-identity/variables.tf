variable "name" {
  description = "Identity is named id-<name>."
  type        = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "oidc_issuer_url" {
  description = "The AKS cluster's OIDC issuer (module.aks.oidc_issuer_url)."
  type        = string
}

variable "namespace" {
  type = string
}

variable "service_account" {
  type = string
}

variable "key_vault_id" {
  description = "Vault this workload may read secrets from (Key Vault Secrets User)."
  type        = string
}

variable "tags" {
  type    = map(string)
  default = {}
}
