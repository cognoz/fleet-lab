variable "name" {
  description = "Base name, e.g. fleetlab-dev."
  type        = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "address_space" {
  description = "VNet CIDR. Must not overlap the AKS service or pod CIDRs."
  type        = string
}

variable "aks_subnet_prefix" {
  description = "Node subnet CIDR (pods use an overlay range, so this can be small)."
  type        = string
}

variable "tags" {
  type    = map(string)
  default = {}
}
