# Tags for every resource; env is the workspace name (pipeline, identity, dev, uat)
locals {
  tags = {
    project = var.project
    env     = terraform.workspace
  }

  # Regions and region/subnet pairs used by the VMs and load balancers in this workspace
  regions = toset(concat(
    [for v in values(var.vms) : v.region],
    [for v in values(var.windows_vms) : v.region],
    [for l in values(var.load_balancers) : l.region]
  ))
  subnet_keys = toset(concat(
    [for v in values(var.vms) : "${v.region}/${v.subnet}"],
    [for v in values(var.windows_vms) : "${v.region}/${v.subnet}"],
    [for l in values(var.load_balancers) : "${l.region}/${l.subnet}"]
  ))

  # SSH keys for every VM: the laptop key, plus the Pipeline VM's Ansible key once it exists
  ssh_public_keys = concat(
    [trimspace(file(var.ssh_public_key_path))],
    var.ansible_public_key_path == null ? [] : [trimspace(file(var.ansible_public_key_path))]
  )

  # First-boot scripts, from the repo's scripts folder
  ubuntu_baseline  = replace(file("${path.root}/../../../scripts/bootstrap/ubuntu-baseline.sh"), "\r\n", "\n")
  windows_baseline = file("${path.root}/../../../scripts/bootstrap/windows-baseline.ps1")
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
  ssh_public_keys     = local.ssh_public_keys
  baseline_script     = "#!/bin/bash\nexport ROLE=${each.value.role}\n${local.ubuntu_baseline}"
  image               = var.image
  os_disk             = var.os_disk
  data_disks          = each.value.data_disks
  data_disk_type      = var.data_disk_type
  auto_shutdown       = var.auto_shutdown
  tags                = local.tags
}

# One Windows VM per entry in windows_vms
module "windows_vm" {
  source   = "../../modules/windows-vm"
  for_each = var.windows_vms

  name                = "${var.name_prefix}-${each.value.region}-${each.key}-vm"
  computer_name       = "${var.name_prefix}-${each.key}"
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_virtual_network.this[each.value.region].location
  zone                = each.value.zone
  size                = each.value.size
  subnet_id           = data.azurerm_subnet.this["${each.value.region}/${each.value.subnet}"].id
  private_ip_address  = each.value.private_ip
  public_ip_enabled   = each.value.public_ip
  admin_username      = var.admin_username
  admin_password      = var.windows_admin_password
  ssh_public_keys     = local.ssh_public_keys
  baseline_script     = local.windows_baseline
  image               = each.value.image
  os_disk             = each.value.os_disk
  data_disks          = each.value.data_disks
  data_disk_type      = var.data_disk_type
  auto_shutdown       = var.auto_shutdown
  tags                = local.tags
}

# One internal load balancer per entry in load_balancers; backends are VM keys from vms
module "lb" {
  source   = "../../modules/internal-lb"
  for_each = var.load_balancers

  name                = "${var.name_prefix}-${each.value.region}-${each.key}-lb"
  resource_group_name = data.azurerm_resource_group.lab.name
  location            = data.azurerm_virtual_network.this[each.value.region].location
  subnet_id           = data.azurerm_subnet.this["${each.value.region}/${each.value.subnet}"].id
  private_ip_address  = each.value.private_ip
  zones               = each.value.zones
  port                = each.value.port
  probe_port          = each.value.probe_port
  probe_path          = each.value.probe_path
  backend_nic_ids     = { for b in each.value.backends : b => module.vm[b].nic_id }
  tags                = local.tags
}
