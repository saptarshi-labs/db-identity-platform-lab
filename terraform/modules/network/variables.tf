variable "name_prefix" {
  type        = string
  description = "Short prefix for resource names"
}

variable "region_code" {
  type        = string
  description = "Short region code used in name"
}

variable "location" {
  type        = string
  description = "Azure region; where to provision the infra"
}

variable "resource_group_name" {
  type        = string
  description = "Resource group for the network resources"
}

variable "address_space" {
  type        = string
  description = "Address range of the VNet"
}

variable "dns_servers" {
  type        = list(string)
  description = "DNS servers for the VNet; empty list uses Azure DNS"
}

variable "subnets" {
  description = "Subnet name with NSG rules"
  type = map(object({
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
}

variable "nat_gateway_enabled" {
  type        = bool
  description = "Create a NAT Gateway for outbound internet"
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Tags applied to every resource"
}
