output "vm_id" {
  description = "VM ID"
  value       = azurerm_windows_virtual_machine.this.id
}

output "vm_name" {
  description = "VM name"
  value       = azurerm_windows_virtual_machine.this.name
}

output "computer_name" {
  description = "Computer name inside Windows"
  value       = azurerm_windows_virtual_machine.this.computer_name
}

output "private_ip" {
  description = "Private IP address"
  value       = azurerm_network_interface.this.private_ip_address
}

output "public_ip" {
  description = "Public IP address"
  value       = var.public_ip_enabled ? azurerm_public_ip.this[0].ip_address : null
}

output "nic_id" {
  description = "Network card ID"
  value       = azurerm_network_interface.this.id
}

output "data_disk_ids" {
  description = "Data disk ID for each data disk name"
  value       = { for k, d in azurerm_managed_disk.data : k => d.id }
}
