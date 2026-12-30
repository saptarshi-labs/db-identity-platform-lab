output "lb_id" {
  description = "Load balancer ID"
  value       = azurerm_lb.this.id
}

output "private_ip" {
  description = "Private IP clients connect to"
  value       = azurerm_lb.this.frontend_ip_configuration[0].private_ip_address
}
