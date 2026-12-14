variable "prefix" {
  type    = string
  default = "fleetlab"
}

variable "git_url" {
  description = "Public HTTPS URL of this repo, e.g. https://github.com/<you>/fleet-lab"
  type        = string
}

variable "admin_object_ids" {
  description = "Entra object ids that become AKS cluster admins."
  type        = list(string)
}

variable "node_vm_size" {
  description = "Standard_B2s is the cheapest size AKS accepts for a system pool; use Standard_D2s_v5 if B-series is unavailable in your region."
  type        = string
  default     = "Standard_B2s"
}
