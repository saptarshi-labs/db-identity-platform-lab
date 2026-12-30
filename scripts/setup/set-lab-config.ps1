# Purpose: Setup the network.tfvars, pipeline.tfvars, identity.tfvars, dev.tfvars and uat.tfvars.

param([string]$Part = "all")

$netFile      = "$PSScriptRoot\..\..\terraform\stacks\network\network.tfvars"
$pipeFile     = "$PSScriptRoot\..\..\terraform\stacks\environments\pipeline.tfvars"
$identityFile = "$PSScriptRoot\..\..\terraform\stacks\environments\identity.tfvars"
$devFile      = "$PSScriptRoot\..\..\terraform\stacks\environments\dev.tfvars"
$uatFile      = "$PSScriptRoot\..\..\terraform\stacks\environments\uat.tfvars"
$common       = "$PSScriptRoot\..\..\terraform\common.tfvars"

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

        $drOn = Read-Host "Include the DR region? y or n [n]"
        $drNet = "10.21"
        if ($drOn -eq "y") {
            $drLoc = Read-Host "DR region [southindia]"
            if (-not $drLoc) { $drLoc = "southindia" }
            $drCode = Read-Host "DR region short code [si]"
            if (-not $drCode) { $drCode = "si" }
            $drNet = Read-Host "DR region network, first two parts [10.21]"
            if (-not $drNet) { $drNet = "10.21" }
        }

        $dnsIps = Read-Host "DNS servers for both regions, comma separated. Enter = Azure DNS; after the domain controller is set up, type its IP []"
        $dns = "[]"
        if ($dnsIps) { $dns = "[" + (($dnsIps -split "," | ForEach-Object { '"' + $_.Trim() + '"' }) -join ", ") + "]" }

        # Subnet ranges and port lists used by the firewall rules
        $mgmt     = "$mainNet.1.0/24"
        $app      = "$mainNet.4.0/24"
        $db       = "$mainNet.5.0/24"
        $drDb     = "$drNet.1.0/24"
        $appPorts = '"27017", "5432", "7687", "6379", "26379"'
        $admPorts = '"27017", "5432", "7474", "7687", "6379", "26379"'
        $clsPorts = '"27017", "5432", "5000", "6000", "7000", "7687", "7688", "6379", "26379", "8008", "2379-2380"'
        $deny     = '{ name = "deny-vnet", priority = 4000, access = "Deny", protocol = "*", ports = ["0-65535"], source = "VirtualNetwork" }'

        # DR region block, only when DR is included (NAT is always on in DR)
        $drBlock = ""
        if ($drOn -eq "y") {
            $drBlock = @"
  $drCode = {
    location            = "$drLoc"
    address_space       = "$drNet.0.0/16"
    dns_servers         = $dns
    nat_gateway_enabled = true
    subnets = {
      uat-db-dr = {
        address_prefix = "$drDb"
        inbound_rules = [
          { name = "ssh-from-mgmt", priority = 200, access = "Allow", protocol = "Tcp", ports = ["22"], source = "$mgmt" },
          { name = "db-from-app", priority = 210, access = "Allow", protocol = "Tcp", ports = [$appPorts], source = "$app" },
          { name = "db-from-mgmt", priority = 220, access = "Allow", protocol = "Tcp", ports = [$admPorts], source = "$mgmt" },
          { name = "cluster-from-db", priority = 230, access = "Allow", protocol = "Tcp", ports = [$clsPorts], source = "$db" },
          { name = "cluster-from-dr", priority = 240, access = "Allow", protocol = "Tcp", ports = [$clsPorts], source = "$drDb" },
          $deny,
        ]
      }
    }
  }
"@
        }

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
      mgmt = {
        address_prefix = "$mgmt"
        inbound_rules = [
          $deny,
        ]
      }
      dev = {
        address_prefix = "$mainNet.2.0/24"
        inbound_rules = [
          { name = "ssh-from-mgmt", priority = 200, access = "Allow", protocol = "Tcp", ports = ["22"], source = "$mgmt" },
          { name = "db-from-mgmt", priority = 210, access = "Allow", protocol = "Tcp", ports = ["27017", "5432", "7474", "7687", "6379"], source = "$mgmt" },
          $deny,
        ]
      }
      identity = {
        address_prefix = "$mainNet.3.0/24"
        inbound_rules = [
          { name = "ad-tcp", priority = 200, access = "Allow", protocol = "Tcp", ports = ["53", "88", "135", "389", "445", "464", "636", "3268-3269", "49152-65535"], source = "VirtualNetwork" },
          { name = "ad-udp", priority = 210, access = "Allow", protocol = "Udp", ports = ["53", "88", "123", "389", "464"], source = "VirtualNetwork" },
          { name = "ssh-from-mgmt", priority = 220, access = "Allow", protocol = "Tcp", ports = ["22"], source = "$mgmt" },
          $deny,
        ]
      }
      uat-app = {
        address_prefix = "$app"
        inbound_rules = [
          { name = "ssh-from-mgmt", priority = 200, access = "Allow", protocol = "Tcp", ports = ["22"], source = "$mgmt" },
          { name = "web-from-mgmt", priority = 210, access = "Allow", protocol = "Tcp", ports = ["80", "443", "3000"], source = "$mgmt" },
          $deny,
        ]
      }
      uat-db = {
        address_prefix = "$db"
        inbound_rules = [
          { name = "ssh-from-mgmt", priority = 200, access = "Allow", protocol = "Tcp", ports = ["22"], source = "$mgmt" },
          { name = "db-from-app", priority = 210, access = "Allow", protocol = "Tcp", ports = [$appPorts], source = "$app" },
          { name = "db-from-mgmt", priority = 220, access = "Allow", protocol = "Tcp", ports = [$admPorts], source = "$mgmt" },
          { name = "cluster-from-db", priority = 230, access = "Allow", protocol = "Tcp", ports = [$clsPorts], source = "$db" },
          { name = "cluster-from-dr", priority = 240, access = "Allow", protocol = "Tcp", ports = [$clsPorts], source = "$drDb" },
          $deny,
        ]
      }
    }
  }
$drBlock}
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
    role       = "control"
    data_disks = {}
  }
}

windows_vms = {}

load_balancers = {}
"@ | Set-Content -Path $pipeFile
        Write-Host "Saved pipeline.tfvars"
    }
}

# Identity settings (domain controller)
if ($Part -eq "identity" -or $Part -eq "all") {
    $write = "new"
    if (Test-Path $identityFile) {
        $write = Read-Host "identity.tfvars already exists. Press Enter to keep it, or type new to change it"
    }

    if ($write -eq "new") {
        $prefix = (Select-String -Path $common -Pattern '^\s*name_prefix\s*=\s*"(.+)"').Matches[0].Groups[1].Value
        $keyDefault = (Join-Path $HOME ".ssh\$($prefix)_ansible_lab.pub") -replace '\\', '/'

        Write-Host "`nIdentity settings (domain controller)"
        $user = Read-Host "Login user name, not admin or root [labadmin]"
        if (-not $user) { $user = "labadmin" }
        $keyPath = Read-Host "Ansible public key on this laptop [$keyDefault]"
        if (-not $keyPath) { $keyPath = $keyDefault }
        $keyPath = $keyPath -replace '\\', '/'
        $region = Read-Host "Region short code [ci]"
        if (-not $region) { $region = "ci" }
        $zone = Read-Host "Zone [1]"
        if (-not $zone) { $zone = "1" }
        $size = Read-Host "VM size [Standard_B2s_v2]"
        if (-not $size) { $size = "Standard_B2s_v2" }
        $ip = Read-Host "Private IP in the identity subnet [10.20.3.10]"
        if (-not $ip) { $ip = "10.20.3.10" }
        $time = Read-Host "Daily shutdown time, HHMM [0100]"
        if (-not $time) { $time = "0100" }
        $tz = Read-Host "Time zone [India Standard Time]"
        if (-not $tz) { $tz = "India Standard Time" }

        if (-not (Test-Path $keyPath)) {
            Write-Host "Note: $keyPath does not exist yet. Build the Pipeline VM first; lab-deploy.ps1 copies the key there." -ForegroundColor Yellow
        }

        @"
admin_username = "$user"

ansible_public_key_path = "$keyPath"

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

vms = {}

windows_vms = {
  dc = {
    region     = "$region"
    subnet     = "identity"
    zone       = "$zone"
    size       = "$size"
    private_ip = "$ip"
    public_ip  = false
    image = {
      publisher = "MicrosoftWindowsServer"
      offer     = "WindowsServer"
      sku       = "2025-datacenter-smalldisk-g2"
      version   = "latest"
    }
    os_disk = {
      size_gb              = 64
      storage_account_type = "StandardSSD_LRS"
    }
    data_disks = {}
  }
}

load_balancers = {}
"@ | Set-Content -Path $identityFile
        Write-Host "Saved identity.tfvars"
    }
}

# Dev server settings
if ($Part -eq "dev" -or $Part -eq "all") {
    $write = "new"
    if (Test-Path $devFile) {
        $write = Read-Host "dev.tfvars already exists. Press Enter to keep it, or type new to change it"
    }

    if ($write -eq "new") {
        $prefix = (Select-String -Path $common -Pattern '^\s*name_prefix\s*=\s*"(.+)"').Matches[0].Groups[1].Value
        $keyDefault = (Join-Path $HOME ".ssh\$($prefix)_ansible_lab.pub") -replace '\\', '/'

        Write-Host "`nDev server settings"
        $user = Read-Host "Login user name, not admin or root [labadmin]"
        if (-not $user) { $user = "labadmin" }
        $keyPath = Read-Host "Ansible public key on this laptop [$keyDefault]"
        if (-not $keyPath) { $keyPath = $keyDefault }
        $keyPath = $keyPath -replace '\\', '/'
        $region = Read-Host "Region short code [ci]"
        if (-not $region) { $region = "ci" }
        $zone = Read-Host "Zone [1]"
        if (-not $zone) { $zone = "1" }
        $size = Read-Host "VM size [Standard_B2s_v2]"
        if (-not $size) { $size = "Standard_B2s_v2" }
        $ip = Read-Host "Private IP in the dev subnet [10.20.2.10]"
        if (-not $ip) { $ip = "10.20.2.10" }
        $dataGb = Read-Host "Data disk size in GB [64]"
        if (-not $dataGb) { $dataGb = "64" }
        $logsGb = Read-Host "Log disk size in GB [32]"
        if (-not $logsGb) { $logsGb = "32" }
        $time = Read-Host "Daily shutdown time, HHMM [0100]"
        if (-not $time) { $time = "0100" }
        $tz = Read-Host "Time zone [India Standard Time]"
        if (-not $tz) { $tz = "India Standard Time" }

        if (-not (Test-Path $keyPath)) {
            Write-Host "Note: $keyPath does not exist yet. Build the Pipeline VM first; lab-deploy.ps1 copies the key there." -ForegroundColor Yellow
        }

        @"
admin_username = "$user"

ansible_public_key_path = "$keyPath"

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
  dev = {
    region     = "$region"
    subnet     = "dev"
    zone       = "$zone"
    size       = "$size"
    private_ip = "$ip"
    public_ip  = false
    role       = "base"
    data_disks = {
      data = { lun = 0, size_gb = $dataGb, caching = "ReadOnly" }
      logs = { lun = 1, size_gb = $logsGb, caching = "None" }
    }
  }
}

windows_vms = {}

load_balancers = {}
"@ | Set-Content -Path $devFile
        Write-Host "Saved dev.tfvars"
    }
}

# UAT settings
if ($Part -eq "uat" -or $Part -eq "all") {
    $write = "new"
    if (Test-Path $uatFile) {
        $write = Read-Host "uat.tfvars already exists. Press Enter to keep it, or type new to change it"
    }

    if ($write -eq "new") {
        $prefix = (Select-String -Path $common -Pattern '^\s*name_prefix\s*=\s*"(.+)"').Matches[0].Groups[1].Value
        $keyDefault = (Join-Path $HOME ".ssh\$($prefix)_ansible_lab.pub") -replace '\\', '/'

        Write-Host "`nUAT settings"
        $user = Read-Host "Login user name, not admin or root [labadmin]"
        if (-not $user) { $user = "labadmin" }
        $keyPath = Read-Host "Ansible public key on this laptop [$keyDefault]"
        if (-not $keyPath) { $keyPath = $keyDefault }
        $keyPath = $keyPath -replace '\\', '/'
        $appSize = Read-Host "App server size [Standard_D2s_v5]"
        if (-not $appSize) { $appSize = "Standard_D2s_v5" }
        $monSize = Read-Host "Monitoring server size [Standard_B2s_v2]"
        if (-not $monSize) { $monSize = "Standard_B2s_v2" }
        $dbSize = Read-Host "Database node size [Standard_D2s_v5]"
        if (-not $dbSize) { $dbSize = "Standard_D2s_v5" }
        $dataGb = Read-Host "Database data disk size in GB [64]"
        if (-not $dataGb) { $dataGb = "64" }
        $logsGb = Read-Host "Database log disk size in GB [32]"
        if (-not $logsGb) { $logsGb = "32" }
        $drOn = Read-Host "Include the DR database nodes? The network must include the DR region. y or n [n]"
        $time = Read-Host "Daily shutdown time, HHMM [0100]"
        if (-not $time) { $time = "0100" }
        $tz = Read-Host "Time zone [India Standard Time]"
        if (-not $tz) { $tz = "India Standard Time" }

        if (-not (Test-Path $keyPath)) {
            Write-Host "Note: $keyPath does not exist yet. Build the Pipeline VM first; lab-deploy.ps1 copies the key there." -ForegroundColor Yellow
        }

        # Disks for database nodes: LUN 0 = /data, LUN 1 = /logs
        $dbDisks  = "{ data = { lun = 0, size_gb = $dataGb, caching = `"ReadOnly`" }, logs = { lun = 1, size_gb = $logsGb, caching = `"None`" } }"
        $monDisks = '{ data = { lun = 0, size_gb = 64, caching = "ReadOnly" }, logs = { lun = 1, size_gb = 16, caching = "None" } }'

        # DR database nodes, only when included
        $drNodes = ""
        if ($drOn -eq "y") {
            $drNodes = @"
  mongo3 = { region = "si", subnet = "uat-db-dr", zone = null, size = "$dbSize", private_ip = "10.21.1.11", public_ip = false, role = "base", data_disks = $dbDisks }
  pg3    = { region = "si", subnet = "uat-db-dr", zone = null, size = "$dbSize", private_ip = "10.21.1.21", public_ip = false, role = "base", data_disks = $dbDisks }
  neo3   = { region = "si", subnet = "uat-db-dr", zone = null, size = "$dbSize", private_ip = "10.21.1.31", public_ip = false, role = "base", data_disks = $dbDisks }
  redis3 = { region = "si", subnet = "uat-db-dr", zone = null, size = "$dbSize", private_ip = "10.21.1.41", public_ip = false, role = "base", data_disks = $dbDisks }
"@
        }

        @"
admin_username = "$user"

ansible_public_key_path = "$keyPath"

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
  app    = { region = "ci", subnet = "uat-app", zone = "1", size = "$appSize", private_ip = "10.20.4.10", public_ip = false, role = "base", data_disks = {} }
  mon    = { region = "ci", subnet = "uat-app", zone = "2", size = "$monSize", private_ip = "10.20.4.20", public_ip = false, role = "base", data_disks = $monDisks }
  mongo1 = { region = "ci", subnet = "uat-db", zone = "1", size = "$dbSize", private_ip = "10.20.5.11", public_ip = false, role = "base", data_disks = $dbDisks }
  mongo2 = { region = "ci", subnet = "uat-db", zone = "2", size = "$dbSize", private_ip = "10.20.5.12", public_ip = false, role = "base", data_disks = $dbDisks }
  pg1    = { region = "ci", subnet = "uat-db", zone = "1", size = "$dbSize", private_ip = "10.20.5.21", public_ip = false, role = "base", data_disks = $dbDisks }
  pg2    = { region = "ci", subnet = "uat-db", zone = "2", size = "$dbSize", private_ip = "10.20.5.22", public_ip = false, role = "base", data_disks = $dbDisks }
  neo1   = { region = "ci", subnet = "uat-db", zone = "1", size = "$dbSize", private_ip = "10.20.5.31", public_ip = false, role = "base", data_disks = $dbDisks }
  neo2   = { region = "ci", subnet = "uat-db", zone = "2", size = "$dbSize", private_ip = "10.20.5.32", public_ip = false, role = "base", data_disks = $dbDisks }
  redis1 = { region = "ci", subnet = "uat-db", zone = "1", size = "$dbSize", private_ip = "10.20.5.41", public_ip = false, role = "base", data_disks = $dbDisks }
  redis2 = { region = "ci", subnet = "uat-db", zone = "2", size = "$dbSize", private_ip = "10.20.5.42", public_ip = false, role = "base", data_disks = $dbDisks }
$drNodes}

windows_vms = {}

load_balancers = {
  pg = {
    region     = "ci"
    subnet     = "uat-db"
    private_ip = "10.20.5.100"
    zones      = ["1", "2", "3"]
    port       = 5432
    probe_port = 8008
    probe_path = "/primary"
    backends   = ["pg1", "pg2"]
  }
}
"@ | Set-Content -Path $uatFile
        Write-Host "Saved uat.tfvars"
    }
}
