# Purpose: Setup the network.tfvars and pipeline.tfvars.

param([string]$Part = "all")

$netFile  = "$PSScriptRoot\..\..\terraform\stacks\network\network.tfvars"
$pipeFile = "$PSScriptRoot\..\..\terraform\stacks\environments\pipeline.tfvars"

# Network settings
if ($Part -eq "network" -or $Part -eq "all") {
    $write = "new"
    if (Test-Path $netFile) {
        $write = Read-Host "network.tfvars already exists. Press Enter to keep it, or type new to change it"
    }

    if ($write -eq "new") {
        Write-Host "`nNetwork settings"
        $mainLoc = Read-Host "Main region [centralindia]"
        if (-not $mainLoc) { $mainLoc = "centralindia" }
        $mainCode = Read-Host "Main region short code [ci]"
        if (-not $mainCode) { $mainCode = "ci" }
        $mainNet = Read-Host "Main region network, first two parts [10.20]"
        if (-not $mainNet) { $mainNet = "10.20" }
        $mainNat = Read-Host "Internet access (NAT) in main region, true or false [true]"
        if (-not $mainNat) { $mainNat = "true" }

        $drLoc = Read-Host "DR region [southindia]"
        if (-not $drLoc) { $drLoc = "southindia" }
        $drCode = Read-Host "DR region short code [si]"
        if (-not $drCode) { $drCode = "si" }
        $drNet = Read-Host "DR region network, first two parts [10.21]"
        if (-not $drNet) { $drNet = "10.21" }
        $drNat = Read-Host "Internet access (NAT) in DR region, true or false [false]"
        if (-not $drNat) { $drNat = "false" }

        $dnsIps = Read-Host "DNS servers for both regions, comma separated. Enter = Azure DNS; after the domain controller is set up, type its IP []"
        $dns = "[]"
        if ($dnsIps) { $dns = "[" + (($dnsIps -split "," | ForEach-Object { '"' + $_.Trim() + '"' }) -join ", ") + "]" }

        @"
resource_group_location = "$mainLoc"
env                     = "network"

admin_access = {
  region   = "$mainCode"
  subnet   = "mgmt"
  ports    = ["22"]
  priority = 100
}

regions = {
  $mainCode = {
    location            = "$mainLoc"
    address_space       = "$mainNet.0.0/16"
    dns_servers         = $dns
    nat_gateway_enabled = $mainNat
    subnets = {
      mgmt     = { address_prefix = "$mainNet.1.0/24", inbound_rules = [] }
      dev      = { address_prefix = "$mainNet.2.0/24", inbound_rules = [] }
      identity = { address_prefix = "$mainNet.3.0/24", inbound_rules = [] }
      uat-app  = { address_prefix = "$mainNet.4.0/24", inbound_rules = [] }
      uat-db   = { address_prefix = "$mainNet.5.0/24", inbound_rules = [] }
    }
  }
  $drCode = {
    location            = "$drLoc"
    address_space       = "$drNet.0.0/16"
    dns_servers         = $dns
    nat_gateway_enabled = $drNat
    subnets = {
      uat-db-dr = { address_prefix = "$drNet.1.0/24", inbound_rules = [] }
    }
  }
}
"@ | Set-Content -Path $netFile
        Write-Host "Saved network.tfvars"
    }
}

# Pipeline VM settings
if ($Part -eq "pipeline" -or $Part -eq "all") {
    $write = "new"
    if (Test-Path $pipeFile) {
        $write = Read-Host "pipeline.tfvars already exists. Press Enter to keep it, or type new to change it"
    }

    if ($write -eq "new") {
        Write-Host "`nPipeline VM settings"
        $user = Read-Host "Login user name, not admin or root [labadmin]"
        if (-not $user) { $user = "labadmin" }
        $region = Read-Host "Region short code [ci]"
        if (-not $region) { $region = "ci" }
        $zone = Read-Host "Zone [1]"
        if (-not $zone) { $zone = "1" }
        $size = Read-Host "VM size [Standard_B2ls_v2]"
        if (-not $size) { $size = "Standard_B2ls_v2" }
        $ip = Read-Host "Private IP in the mgmt subnet [10.20.1.10]"
        if (-not $ip) { $ip = "10.20.1.10" }
        $time = Read-Host "Daily shutdown time, HHMM [0100]"
        if (-not $time) { $time = "0100" }
        $tz = Read-Host "Time zone [India Standard Time]"
        if (-not $tz) { $tz = "India Standard Time" }

        @"
admin_username = "$user"

image = {
  publisher = "Canonical"
  offer     = "0001-com-ubuntu-server-jammy"
  sku       = "22_04-lts-gen2"
  version   = "latest"
}

os_disk = {
  size_gb              = 30
  storage_account_type = "StandardSSD_LRS"
}

data_disk_type = "StandardSSD_LRS"

auto_shutdown = {
  enabled  = true
  time     = "$time"
  timezone = "$tz"
}

vms = {
  pipeline = {
    region     = "$region"
    subnet     = "mgmt"
    zone       = "$zone"
    size       = "$size"
    private_ip = "$ip"
    public_ip  = true
    data_disks = {}
  }
}
"@ | Set-Content -Path $pipeFile
        Write-Host "Saved pipeline.tfvars"
    }
}
