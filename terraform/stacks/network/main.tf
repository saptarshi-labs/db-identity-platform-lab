# Tags for every resource
locals {
  tags = {
    project = var.project
    env     = var.env
  }
}

# Project resource group
resource "azurerm_resource_group" "lab" {
  name     = "${var.name_prefix}-rg-lab"
  location = var.resource_group_location
  tags     = local.tags
}

# One network per region
module "network" {
  source   = "../../modules/network"
  for_each = var.regions

  name_prefix         = var.name_prefix
  region_code         = each.key
  location            = each.value.location
  resource_group_name = azurerm_resource_group.lab.name
  address_space       = each.value.address_space
  dns_servers         = each.value.dns_servers
  subnets             = each.value.subnets
  nat_gateway_enabled = each.value.nat_gateway_enabled
  tags                = local.tags
}

# Access rule for laptop IP
resource "azurerm_network_security_rule" "admin_access" {
  name                        = "admin-access"
  priority                    = var.admin_access.priority
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_ranges     = var.admin_access.ports
  source_address_prefix       = "${var.admin_source_ip}/32"
  destination_address_prefix  = "*"
  resource_group_name         = azurerm_resource_group.lab.name
  network_security_group_name = module.network[var.admin_access.region].nsg_names[var.admin_access.subnet]
}

# Peering between every pair of regions, in both directions
locals {
  peerings = {
    for pair in setproduct(keys(var.regions), keys(var.regions)) :
    "${pair[0]}-to-${pair[1]}" => { from = pair[0], to = pair[1] }
    if pair[0] != pair[1]
  }
}

resource "azurerm_virtual_network_peering" "this" {
  for_each = local.peerings

  name                         = "${var.name_prefix}-peer-${each.key}"
  resource_group_name          = azurerm_resource_group.lab.name
  virtual_network_name         = module.network[each.value.from].vnet_name
  remote_virtual_network_id    = module.network[each.value.to].vnet_id
  allow_virtual_network_access = true
}
