# Public IP
resource "azurerm_public_ip" "this" {
  count               = var.public_ip_enabled ? 1 : 0
  name                = "${var.name}-pip"
  resource_group_name = var.resource_group_name
  location            = var.location
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = var.zone == null ? null : [var.zone]
  tags                = var.tags
}

# Network card
resource "azurerm_network_interface" "this" {
  name                           = "${var.name}-nic"
  resource_group_name            = var.resource_group_name
  location                       = var.location
  accelerated_networking_enabled = var.accelerated_networking
  tags                           = var.tags

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = var.subnet_id
    private_ip_address_allocation = var.private_ip_address == null ? "Dynamic" : "Static"
    private_ip_address            = var.private_ip_address
    public_ip_address_id          = var.public_ip_enabled ? azurerm_public_ip.this[0].id : null
  }
}

# Virtual machine
resource "azurerm_windows_virtual_machine" "this" {
  name                  = var.name
  computer_name         = var.computer_name
  resource_group_name   = var.resource_group_name
  location              = var.location
  zone                  = var.zone
  size                  = var.size
  admin_username        = var.admin_username
  admin_password        = var.admin_password
  network_interface_ids = [azurerm_network_interface.this.id]
  timezone              = "UTC"
  secure_boot_enabled   = var.trusted_launch_enabled
  vtpm_enabled          = var.trusted_launch_enabled
  tags                  = var.tags

  os_disk {
    name                 = "${var.name}-osdisk"
    caching              = "ReadWrite"
    storage_account_type = var.os_disk.storage_account_type
    disk_size_gb         = var.os_disk.size_gb
  }

  source_image_reference {
    publisher = var.image.publisher
    offer     = var.image.offer
    sku       = var.image.sku
    version   = var.image.version
  }

  boot_diagnostics {}
}

# Data disks: creation
resource "azurerm_managed_disk" "data" {
  for_each             = var.data_disks
  name                 = "${var.name}-disk-${each.key}"
  resource_group_name  = var.resource_group_name
  location             = var.location
  zone                 = var.zone
  storage_account_type = var.data_disk_type
  create_option        = "Empty"
  disk_size_gb         = each.value.size_gb
  tags                 = var.tags
}

# Data disks: attach to the VM
resource "azurerm_virtual_machine_data_disk_attachment" "data" {
  for_each           = var.data_disks
  managed_disk_id    = azurerm_managed_disk.data[each.key].id
  virtual_machine_id = azurerm_windows_virtual_machine.this.id
  lun                = each.value.lun
  caching            = each.value.caching
}

# First boot: run the Windows baseline once (OpenSSH, SSH keys, time zone)
resource "azurerm_virtual_machine_run_command" "baseline" {
  name               = "windows-baseline"
  location           = var.location
  virtual_machine_id = azurerm_windows_virtual_machine.this.id
  tags               = var.tags

  source {
    script = var.baseline_script
  }

  parameter {
    name  = "AuthorizedKeys"
    value = join(";", var.ssh_public_keys)
  }
}

# Daily automatic shutdown
resource "azurerm_dev_test_global_vm_shutdown_schedule" "this" {
  count                 = var.auto_shutdown.enabled ? 1 : 0
  virtual_machine_id    = azurerm_windows_virtual_machine.this.id
  location              = var.location
  enabled               = true
  daily_recurrence_time = var.auto_shutdown.time
  timezone              = var.auto_shutdown.timezone
  tags                  = var.tags

  notification_settings {
    enabled = false
  }
}
