variable "name" {
  type        = string
  description = "Load balancer name"
}

variable "resource_group_name" {
  type        = string
  description = "Resource group name"
}

variable "location" {
  type        = string
  description = "Azure location"
}

variable "subnet_id" {
  type        = string
  description = "Subnet for the load balancer's private IP"
}

variable "private_ip_address" {
  type        = string
  description = "Fixed private IP of the load balancer"
}

variable "zones" {
  type        = list(string)
  description = "Availability zones for the private IP"
}

variable "port" {
  type        = number
  description = "Port clients connect to, forwarded to the same port on the servers"
}

variable "probe_port" {
  type        = number
  description = "Health check port on the servers"
}

variable "probe_path" {
  type        = string
  description = "Health check web path; only the server that answers OK gets traffic"
}

variable "backend_nic_ids" {
  type        = map(string)
  description = "Network card ID of each server in the pool, by VM name"
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Tags for the resources"
}
