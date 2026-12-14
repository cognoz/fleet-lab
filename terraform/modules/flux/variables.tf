variable "cluster_id" {
  type = string
}

variable "environment" {
  description = "Selects ./infrastructure/<env> and ./apps/<env>."
  type        = string
}

variable "git_url" {
  description = "HTTPS URL of a public repo (private repos need https_user/https_key_base64)."
  type        = string
}

variable "git_branch" {
  type    = string
  default = "main"
}

variable "enable_image_automation" {
  type    = bool
  default = false
}
