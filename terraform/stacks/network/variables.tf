variable "name_prefix" {
  type        = string
  description = "Short prefix for resource names (set in common.tfvars)"
}

variable "project" {
  type        = string
  description = "Project name, used as the project tag (set in common.tfvars)"
}

variable "env" {
  type        = string
  description = "Environment name, used as the env tag"
}

variable "resource_group_location" {
  type        = string
  description = "Region where the project resource group is created"
}

variable "regions" {
  description = "Regions to build networks in, with their settings"
  type = map(object({
    location            = string
    address_space       = string
    dns_servers         = list(string)
    nat_gateway_enabled = bool
    subnets = map(object({
      address_prefix = string
      inbound_rules = list(object({
        name     = string
        priority = number
        access   = string
        protocol = string
        ports    = list(string)
        source   = string
      }))
    }))
  }))
}

variable "admin_access" {
  description = "Access rule for laptop IP"
  type = object({
    region   = string
    subnet   = string
    ports    = list(string)
    priority = number
  })
}

variable "admin_source_ip" {
  type        = string
  description = "Public IP address for laptop"
}
