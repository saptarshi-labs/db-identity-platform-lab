variable "name_prefix" {
  type        = string
  description = "Short prefix for resource name"
}

variable "project" {
  type        = string
  description = "Project name"
}

variable "ssh_public_key_path" {
  type        = string
  description = "SSH public key path"
}

variable "admin_username" {
  type        = string
  description = "Linux root login user"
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

variable "data_disk_type" {
  type        = string
  description = "Data disk type"
}

variable "auto_shutdown" {
  type = object({
    enabled  = bool
    time     = string
    timezone = string
  })
  description = "Auto shutdown schedule"
}

variable "vms" {
  type = map(object({
    region     = string
    subnet     = string
    zone       = string
    size       = string
    private_ip = string
    public_ip  = bool
    data_disks = map(object({
      lun     = number
      size_gb = number
      caching = string
    }))
  }))
  description = "VMs to build in this workspace"
}