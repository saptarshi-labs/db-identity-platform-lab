output "vnet_id" {
  description = "VNet ID"
  value       = azurerm_virtual_network.this.id
}

output "vnet_name" {
  description = "VNet Name"
  value       = azurerm_virtual_network.this.name
}

output "subnet_ids" {
  description = "Subnet ID for each subnet"
  value       = { for key, subnet in azurerm_subnet.this : key => subnet.id }
}

output "nat_public_ip" {
  description = "Outbound public IP of the NAT Gateway"
  value       = var.nat_gateway_enabled ? azurerm_public_ip.nat[0].ip_address : null
}

output "nsg_names" {
  description = "Firewall name for each subnet"
  value       = { for key, nsg in azurerm_network_security_group.this : key => nsg.name }
}
