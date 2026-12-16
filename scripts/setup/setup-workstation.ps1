# Purpose: prepare the laptop: SSH key, Azure sign-in, and the subscription Terraform uses.

# 1. SSH key: create a new one or use an existing one
$keyChoice = Read-Host "SSH key: 1 = create a new one, 2 = use an existing one"
if ($keyChoice -eq "1") {
    $keyName = Read-Host "Key file name (created in $HOME\.ssh)"
    New-Item -ItemType Directory -Force "$HOME\.ssh" | Out-Null
    $keyFile = "$HOME\.ssh\$keyName"
    ssh-keygen -t ed25519 -f $keyFile -C $keyName
    $pubKey = "$keyFile.pub"
}
else {
    $pubKey = Read-Host "Full path of your existing public key (the .pub file)"
}

if (-not (Test-Path $pubKey)) {
    Write-Host "Public key not found: $pubKey"
    exit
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
$myIp       = Invoke-RestMethod https://api.ipify.org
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

# 3. Azure sign-in
az account show -o none 2>$null
if ($LASTEXITCODE -eq 0) {
    Write-Host "Already signed in to Azure."
}
else {
    az login -o none
}

# 4. Subscription
Write-Host ""
Write-Host "Your subscriptions:"
az account list --query "[].name" -o tsv
$sub = Read-Host "Subscription name to use (press Enter to keep the current one)"
if ($sub) { az account set --subscription "$sub" }
$current = az account show --query name -o tsv
Write-Host "Using subscription: $current"

# 5. Save the subscription for Terraform, for all new PowerShell windows
$subId = az account show --query id -o tsv
[Environment]::SetEnvironmentVariable("ARM_SUBSCRIPTION_ID", $subId, "User")
Write-Host ""
Write-Host "Terraform will use this subscription. Open a new PowerShell window before running Terraform."
