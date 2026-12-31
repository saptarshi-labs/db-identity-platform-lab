# Purpose: prepare the laptop: SSH key, laptop IP, shared settings, Azure sign-in, and the subscription Terraform uses.

# Logging for the menu's detail log, and Invoke-Tool
. "$PSScriptRoot\..\lib\lab-log.ps1"

# 1. SSH key: create a new one or use an existing one
$keyChoice = Read-Host "SSH key: 1 = create a new one, 2 = use an existing one"
if ($keyChoice -eq "1") {
    $keyName = Read-Host "Key file name (created in $HOME\.ssh)"
    New-Item -ItemType Directory -Force "$HOME\.ssh" | Out-Null
    $keyFile = "$HOME\.ssh\$keyName"
    ssh-keygen -t ed25519 -f $keyFile -C $keyName
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: create SSH key" -ForegroundColor Red; exit 1 }
    $pubKey = "$keyFile.pub"
}
else {
    $keys = @(Get-ChildItem "$HOME\.ssh\*.pub" -ErrorAction SilentlyContinue)
    if ($keys.Count -gt 0) {
        Write-Host ""
        Write-Host "Keys found in $HOME\.ssh:"
        for ($i = 0; $i -lt $keys.Count; $i++) { Write-Host "  $($i + 1). $($keys[$i].Name)" }
        $pick = Read-Host "Select a key number, or type the full path of a .pub file stored elsewhere"
        if ($pick -match '^\d+$') { $pubKey = $keys[[int]$pick - 1].FullName } else { $pubKey = $pick }
    }
    else {
        Write-Host "No keys found in $HOME\.ssh."
        $pubKey = Read-Host "Full path of your existing public key (the .pub file)"
    }
}

if (-not $pubKey -or -not (Test-Path $pubKey)) {
    Write-Host "Public key not found: $pubKey" -ForegroundColor Red
    exit 1
}

# Save the public key path for Terraform (environments stack)
$tfvarsDir = "$PSScriptRoot\..\..\terraform\stacks\environments"
$tfvars    = "$tfvarsDir\terraform.tfvars"
$line      = "ssh_public_key_path = `"$($pubKey -replace '\\', '/')`""
New-Item -ItemType Directory -Force $tfvarsDir | Out-Null
if (Test-Path $tfvars) {
    $content = Get-Content $tfvars | Where-Object { $_ -notmatch '^\s*ssh_public_key_path\s*=' }
    Set-Content -Path $tfvars -Value ($content + $line)
}
else {
    Set-Content -Path $tfvars -Value $line
}
Write-Host "Public key path saved to terraform\stacks\environments\terraform.tfvars"

# 2. Laptop public IP: allowed to connect to the lab (network stack)
$myIp = Invoke-RestMethod https://api.ipify.org -ErrorAction SilentlyContinue
if (-not $myIp) { Write-Host "Failed at: get public IP. Check the internet connection." -ForegroundColor Red; exit 1 }
$netTfvars  = "$PSScriptRoot\..\..\terraform\stacks\network\terraform.tfvars"
$ipLine     = "admin_source_ip = `"$myIp`""
if (Test-Path $netTfvars) {
    $content = Get-Content $netTfvars | Where-Object { $_ -notmatch '^\s*admin_source_ip\s*=' }
    Set-Content -Path $netTfvars -Value ($content + $ipLine)
}
else {
    Set-Content -Path $netTfvars -Value $ipLine
}
Write-Host "Public IP $myIp saved to terraform\stacks\network\terraform.tfvars"

# 3. Shared settings for every stack: name prefix and project name
$common     = "$PSScriptRoot\..\..\terraform\common.tfvars"
$oldPrefix  = ""
$oldProject = "db-identity-platform-lab"
if (Test-Path $common) {
    $m = Select-String -Path $common -Pattern '^\s*name_prefix\s*=\s*"(.+)"'
    if ($m) { $oldPrefix = $m.Matches[0].Groups[1].Value }
    $m = Select-String -Path $common -Pattern '^\s*project\s*=\s*"(.+)"'
    if ($m) { $oldProject = $m.Matches[0].Groups[1].Value }
}

Write-Host ""
do {
    if ($oldPrefix) { $prefix = Read-Host "Name prefix, 3 to 6 lowercase letters (press Enter to keep $oldPrefix)" }
    else { $prefix = Read-Host "Name prefix, 3 to 6 lowercase letters" }
    if (-not $prefix) { $prefix = $oldPrefix }
    $valid = $prefix -cmatch '^[a-z]{3,6}$'
    if (-not $valid) { Write-Host "Use 3 to 6 lowercase letters only, for example dipl." -ForegroundColor Yellow }
} until ($valid)

if ($oldPrefix -and $prefix -ne $oldPrefix) {
    Write-Host "Changing the prefix renames every resource, so Terraform will delete and recreate them." -ForegroundColor Yellow
    Write-Host "Only do this when nothing is built (VMs and network removed)." -ForegroundColor Yellow
    $confirm = Read-Host "Type yes to change $oldPrefix to $prefix"
    if ($confirm -ne "yes") {
        $prefix = $oldPrefix
        Write-Host "Keeping $oldPrefix."
    }
}

$project = Read-Host "Project name (press Enter to keep $oldProject)"
if (-not $project) { $project = $oldProject }

Set-Content -Path $common -Value @("name_prefix = `"$prefix`"", "project     = `"$project`"")
Write-Host "Name prefix $prefix and project $project saved to terraform\common.tfvars"

# 4. Azure sign-in (error captured, not shown, so the log stays clean)
$null = az account show -o none 2>&1
if ($LASTEXITCODE -eq 0) {
    Write-Host "Already signed in to Azure."
}
else {
    Invoke-Tool az login -o none
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: Azure sign-in" -ForegroundColor Red; exit 1 }
}

# 5. Subscription
Write-Host ""
Write-Host "Your subscriptions:"
Invoke-Tool az account list --query "[].name" -o tsv
$sub = Read-Host "Subscription name to use (press Enter to keep the current one)"
if ($sub) {
    Invoke-Tool az account set --subscription "$sub"
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: subscription not found: $sub" -ForegroundColor Red; exit 1 }
}
$current = az account show --query name -o tsv
Write-Host "Using subscription: $current"

# 6. Save the subscription for Terraform, for all new PowerShell windows
$subId = az account show --query id -o tsv
[Environment]::SetEnvironmentVariable("ARM_SUBSCRIPTION_ID", $subId, "User")
Write-Host ""
Write-Host "Terraform will use this subscription. Open a new PowerShell window before running Terraform."
