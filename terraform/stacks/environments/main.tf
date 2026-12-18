# Tags for every resource; env is the workspace name (pipeline, dev, uat)
locals {
  tags = {
    project = var.project
    env     = terraform.workspace
  }

  # Regions and region/subnet pairs used by the VMs in this workspace
  regions     = toset([for v in values(var.vms) : v.region])
  subnet_keys = toset([for v in values(var.vms) : "${v.region}/${v.subnet}"])
}

# Existing resource group, built by the network stack
data "azurerm_resource_group" "lab" {
  name = "${var.name_prefix}-rg-lab"
}

# Existing network in each region the VMs use
data "azurerm_virtual_network" "this" {
  for_each            = local.regions
  name                = "${var.name_prefix}-${each.key}-vnet"
  resource_group_name = data.azurerm_resource_group.lab.name
}

# Existing subnets the VMs use
data "azurerm_subnet" "this" {
  for_each             = local.subnet_keys
  name                 = "${var.name_prefix}-${split("/", each.key)[0]}-snet-${split("/", each.key)[1]}"
  virtual_network_name = data.azurerm_virtual_network.this[split("/", each.key)[0]].name
  resource_group_name  = data.azurerm_resource_group.lab.name
}

# One Linux VM per entry in vms
module "vm" {
  source   = "../../modules/linux-vm"
  for_each = var.vms

  name                = "${var.name_prefix}-${each.value.region}-${each.key}-vm"
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_virtual_network.this[each.value.region].location
  zone                = each.value.zone
  size                = each.value.size
  subnet_id           = data.azurerm_subnet.this["${each.value.region}/${each.value.subnet}"].id
  private_ip_address  = each.value.private_ip
  public_ip_enabled   = each.value.public_ip
  admin_username      = var.admin_username
  ssh_public_key      = file(var.ssh_public_key_path)
  image               = var.image
  os_disk             = var.os_disk
  data_disks          = each.value.data_disks
  data_disk_type      = var.data_disk_type
  auto_shutdown       = var.auto_shutdown
  tags                = local.tags
}
