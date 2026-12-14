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

variable "vnet_id" {
  type = string
}

variable "subnet_id" {
  description = "Subnet for the node pool."
  type        = string
}

variable "kubernetes_version" {
  description = "null = AKS default version."
  type        = string
  default     = null
}

variable "sku_tier" {
  description = "Free for labs; Standard gives an uptime SLA."
  type        = string
  default     = "Free"
}

variable "node_vm_size" {
  type    = string
  default = "Standard_B2s"
}

variable "node_count" {
  type    = number
  default = 1
}

variable "pod_cidr" {
  type    = string
  default = "10.244.0.0/16"
}

variable "service_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "admin_object_ids" {
  description = "Entra object ids that get AKS RBAC Cluster Admin."
  type        = list(string)
  default     = []
}

variable "tags" {
  type    = map(string)
  default = {}
}

variable "spot_pool" {
  type = object({
    enabled   = bool
    vm_size   = optional(string, "Standard_D2als_v6")
    max_count = optional(number, 2)
  })
  default = { enabled = false }
}
