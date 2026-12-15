output "resource_group_name" {
  description = "Project resource group"
  value       = azurerm_resource_group.lab.name
}

output "vnet_names" {
  description = "Network name for each region"
  value       = { for key, net in module.network : key => net.vnet_name }
}

output "subnet_ids" {
  description = "Subnet IDs for each region"
  value       = { for key, net in module.network : key => net.subnet_ids }
}

output "nat_public_ips" {
  description = "Outbound internet IP for each region"
  value       = { for key, net in module.network : key => net.nat_public_ip }
}
