# VNet for this region
resource "azurerm_virtual_network" "this" {
  name                = "${var.name_prefix}-${var.region_code}-vnet"
  location            = var.location
  resource_group_name = var.resource_group_name
  address_space       = [var.address_space]
  dns_servers         = var.dns_servers
  tags                = var.tags
}

# Private subnet per entry in var.subnets
resource "azurerm_subnet" "this" {
  for_each = var.subnets

  name                            = "${var.name_prefix}-${var.region_code}-snet-${each.key}"
  resource_group_name             = var.resource_group_name
  virtual_network_name            = azurerm_virtual_network.this.name
  address_prefixes                = [each.value.address_prefix]
  default_outbound_access_enabled = false
}

# One NSG per subnet
resource "azurerm_network_security_group" "this" {
  for_each = var.subnets

  name                = "${var.name_prefix}-${var.region_code}-nsg-${each.key}"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_subnet_network_security_group_association" "this" {
  for_each = var.subnets

  subnet_id                 = azurerm_subnet.this[each.key].id
  network_security_group_id = azurerm_network_security_group.this[each.key].id
}

# Inbound rules creation in it's subnet NSG
locals {
  inbound_rules = {
    for item in flatten([
      for subnet_key, subnet in var.subnets : [
        for rule in subnet.inbound_rules : {
          key        = "${subnet_key}-${rule.name}"
          subnet_key = subnet_key
          rule       = rule
        }
      ]
    ]) : item.key => item
  }
}

resource "azurerm_network_security_rule" "inbound" {
  for_each = local.inbound_rules

  name                        = each.value.rule.name
  priority                    = each.value.rule.priority
  direction                   = "Inbound"
  access                      = each.value.rule.access
  protocol                    = each.value.rule.protocol
  source_port_range           = "*"
  destination_port_ranges     = each.value.rule.ports
  source_address_prefix       = each.value.rule.source
  destination_address_prefix  = "*"
  resource_group_name         = var.resource_group_name
  network_security_group_name = azurerm_network_security_group.this[each.value.subnet_key].name
}

# NAT Gateway for outbound internet
resource "azurerm_public_ip" "nat" {
  count = var.nat_gateway_enabled ? 1 : 0

  name                = "${var.name_prefix}-${var.region_code}-pip-natgw"
  location            = var.location
  resource_group_name = var.resource_group_name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = var.tags
}

resource "azurerm_nat_gateway" "this" {
  count = var.nat_gateway_enabled ? 1 : 0

  name                = "${var.name_prefix}-${var.region_code}-natgw"
  location            = var.location
  resource_group_name = var.resource_group_name
  sku_name            = "Standard"
  tags                = var.tags
}

resource "azurerm_nat_gateway_public_ip_association" "this" {
  count = var.nat_gateway_enabled ? 1 : 0

  nat_gateway_id       = azurerm_nat_gateway.this[0].id
  public_ip_address_id = azurerm_public_ip.nat[0].id
}

resource "azurerm_subnet_nat_gateway_association" "this" {
  for_each = var.nat_gateway_enabled ? var.subnets : {}

  subnet_id      = azurerm_subnet.this[each.key].id
  nat_gateway_id = azurerm_nat_gateway.this[0].id
}
