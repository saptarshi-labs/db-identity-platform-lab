# Load balancer with a fixed private IP
resource "azurerm_lb" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  sku                 = "Standard"
  tags                = var.tags

  frontend_ip_configuration {
    name                          = "frontend"
    subnet_id                     = var.subnet_id
    private_ip_address_allocation = "Static"
    private_ip_address            = var.private_ip_address
    zones                         = var.zones
  }
}

# Backend pool and its members
resource "azurerm_lb_backend_address_pool" "this" {
  name            = "${var.name}-pool"
  loadbalancer_id = azurerm_lb.this.id
}

resource "azurerm_network_interface_backend_address_pool_association" "this" {
  for_each                = var.backend_nic_ids
  network_interface_id    = each.value
  ip_configuration_name   = "ipconfig1"
  backend_address_pool_id = azurerm_lb_backend_address_pool.this.id
}

# Health check
resource "azurerm_lb_probe" "this" {
  name                = "${var.name}-probe"
  loadbalancer_id     = azurerm_lb.this.id
  protocol            = "Http"
  port                = var.probe_port
  request_path        = var.probe_path
  interval_in_seconds = 5
  number_of_probes    = 2
}

# Forward the port to the pool
resource "azurerm_lb_rule" "this" {
  name                           = "${var.name}-rule"
  loadbalancer_id                = azurerm_lb.this.id
  protocol                       = "Tcp"
  frontend_port                  = var.port
  backend_port                   = var.port
  frontend_ip_configuration_name = "frontend"
  backend_address_pool_ids       = [azurerm_lb_backend_address_pool.this.id]
  probe_id                       = azurerm_lb_probe.this.id
  disable_outbound_snat          = true
}
