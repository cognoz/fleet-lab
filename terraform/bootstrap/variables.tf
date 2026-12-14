variable "prefix" {
  description = "Short lowercase name used in every resource name."
  type        = string
  default     = "fleetlab"

  validation {
    condition     = can(regex("^[a-z0-9]{3,10}$", var.prefix))
    error_message = "prefix must be 3-10 lowercase letters/digits (storage account naming rules)."
  }
}

variable "location" {
  description = "Azure region."
  type        = string
  default     = "swedencentral"
}

variable "environments" {
  description = "Environments that get a resource group and CI permissions."
  type        = list(string)
  default     = ["dev"]
}

variable "github_repo" {
  description = "GitHub repository allowed to deploy, as owner/name."
  type        = string
}

variable "github_oidc_subject_repo" {
  type    = string
  default = null
}
