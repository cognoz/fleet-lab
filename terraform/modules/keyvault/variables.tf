variable "name" {
  description = "Globally unique, 3-24 chars, letters, digits and single hyphens."
  type        = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "admin_object_ids" {
  description = "Entra object IDs that get Key Vault Secrets Officer on the vault."
  type        = list(string)
  default     = []
}

variable "tags" {
  type    = map(string)
  default = {}
}
