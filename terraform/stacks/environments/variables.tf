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
  description = "Laptop SSH public key path"
}

variable "ansible_public_key_path" {
  type        = string
  default     = null
  description = "Pipeline VM's Ansible public key path on the laptop; null when building the Pipeline VM itself"
}

variable "admin_username" {
  type        = string
  description = "Admin login user for Linux and Windows VMs"
}

variable "image" {
  type = object({
    publisher = string
    offer     = string
    sku       = string
    version   = string
  })
  description = "Operating system image for Linux VMs"
}

variable "os_disk" {
  type = object({
    size_gb              = number
    storage_account_type = string
  })
  description = "Root disk size and type for Linux VMs"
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
    role       = string
    data_disks = map(object({
      lun     = number
      size_gb = number
      caching = string
    }))
  }))
  description = "Linux VMs to build in this workspace; role is passed to ubuntu-baseline.sh"
}

variable "windows_vms" {
  type = map(object({
    region     = string
    subnet     = string
    zone       = string
    size       = string
    private_ip = string
    public_ip  = bool
    image = object({
      publisher = string
      offer     = string
      sku       = string
      version   = string
    })
    os_disk = object({
      size_gb              = number
      storage_account_type = string
    })
    data_disks = map(object({
      lun     = number
      size_gb = number
      caching = string
    }))
  }))
  description = "Windows VMs to build in this workspace; empty map when there are none"
}

variable "windows_admin_password" {
  type        = string
  sensitive   = true
  default     = null
  description = "Windows administrator password, from lab-deploy.ps1; null when the workspace has no Windows VMs"
}

variable "load_balancers" {
  type = map(object({
    region     = string
    subnet     = string
    private_ip = string
    zones      = list(string)
    port       = number
    probe_port = number
    probe_path = string
    backends   = list(string)
  }))
  description = "Internal load balancers; backends are keys from vms; empty map when there are none"
}
