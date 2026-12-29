variable "name" {
  type        = string
  description = "VM name in Azure"
}

variable "computer_name" {
  type        = string
  description = "Computer name inside Windows, 15 characters or fewer"
}

variable "resource_group_name" {
  type        = string
  description = "Resource group name"
}

variable "location" {
  type        = string
  description = "Azure location"
}

variable "zone" {
  type        = string
  description = "Availability zone"
}

variable "size" {
  type        = string
  description = "VM size"
}

variable "subnet_id" {
  type        = string
  description = "Subnet for the network card"
}

variable "private_ip_address" {
  type        = string
  description = "Private IP"
}

variable "public_ip_enabled" {
  type        = bool
  description = "Need of Public IP"
}

variable "accelerated_networking" {
  type        = bool
  default     = true
  description = "Network card"
}

variable "admin_username" {
  type        = string
  description = "Windows administrator login user"
}

variable "admin_password" {
  type        = string
  sensitive   = true
  description = "Windows administrator password"
}

variable "ssh_public_keys" {
  type        = list(string)
  description = "SSH public keys allowed to log in as the administrator"
}

variable "baseline_script" {
  type        = string
  description = "Content of windows-baseline.ps1, run once after the VM is created"
}

variable "image" {
  type = object({
    publisher = string
    offer     = string
    sku       = string
    version   = string
  })
  description = "Operating system image"
}

variable "os_disk" {
  type = object({
    size_gb              = number
    storage_account_type = string
  })
  description = "Root disk size and type"
}

variable "data_disks" {
  type = map(object({
    lun     = number
    size_gb = number
    caching = string
  }))
  description = "Data disks by name"
}

variable "data_disk_type" {
  type        = string
  description = "Data disk type"
}

variable "trusted_launch_enabled" {
  type        = bool
  default     = true
  description = "Trusted Launch: Secure Boot and virtual TPM together"
}

variable "auto_shutdown" {
  type = object({
    enabled  = bool
    time     = string
    timezone = string
  })
  description = "Auto shutdown schedule"
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Tags for the resources"
}
