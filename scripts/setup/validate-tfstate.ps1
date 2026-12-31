# Purpose: Azure storage account validation for Terraform state

# Logging for the menu's detail log, and Invoke-Tool
. "$PSScriptRoot\..\lib\lab-log.ps1"

$common = "$PSScriptRoot\..\..\terraform\common.tfvars"
if (-not (Test-Path $common)) { Write-Host "terraform\common.tfvars not found. Run setup-workstation.ps1 first." -ForegroundColor Red; exit 1 }
$prefix = (Select-String -Path $common -Pattern '^\s*name_prefix\s*=\s*"(.+)"').Matches[0].Groups[1].Value

# Default storage account name: the one in backend.hcl, if it exists
$defaultAccount = ""
$backend = "$PSScriptRoot\..\..\terraform\stacks\network\backend.hcl"
if (Test-Path $backend) {
    $m = Select-String -Path $backend -Pattern '^\s*storage_account_name\s*=\s*"(.+)"'
    if ($m) { $defaultAccount = $m.Matches[0].Groups[1].Value }
}

$rg = Read-Host "Resource group [$prefix-rg-tfstate]"
if (-not $rg) { $rg = "$prefix-rg-tfstate" }
$sc_name = Read-Host "Storage Account Name [$defaultAccount]"
if (-not $sc_name) { $sc_name = $defaultAccount }
$container = Read-Host "Container name [tfstate]"
if (-not $container) { $container = "tfstate" }

Invoke-Tool az storage account show -n $sc_name -g $rg --output none
if ($LASTEXITCODE -ne 0) { Write-Host "Storage account $sc_name not found in $rg." -ForegroundColor Red; exit 1 }

Write-Host "`nStorage account settings (expected: TLS1_2, False, False)"
Invoke-Tool az storage account show -n $sc_name -g $rg --query "{tls:minimumTlsVersion, sharedKey:allowSharedKeyAccess, publicBlob:allowBlobPublicAccess}" -o table

Write-Host "`nVersioning and soft delete (expected: True, True, 14)"
Invoke-Tool az storage account blob-service-properties show --account-name $sc_name -g $rg --query "{versioning:isVersioningEnabled, softDelete:deleteRetentionPolicy.enabled, days:deleteRetentionPolicy.days}" -o table

Write-Host "`nContainer (expected: $container in the list)"
Invoke-Tool az storage container list --account-name $sc_name --auth-mode login --query "[].name" -o tsv

Write-Host "`nDelete lock (expected: protect-tfstate, only for storage created by create-tfstate.ps1)"
Invoke-Tool az lock list -g $rg --query "[].name" -o tsv

foreach ($stack in "network", "environments") {
    Write-Host "`nBackend file for $stack (expected: storage_account_name = `"$sc_name`", container_name = `"$container`", key = `"$prefix-$stack.tfstate`")"
    $backendFile = "$PSScriptRoot\..\..\terraform\stacks\$stack\backend.hcl"
    if (Test-Path $backendFile) {
        (Select-String -Path $backendFile -Pattern 'storage_account_name').Line.Trim()
        (Select-String -Path $backendFile -Pattern 'container_name').Line.Trim()
        (Select-String -Path $backendFile -Pattern '^key').Line.Trim()
    }
    else {
        Write-Host "backend.hcl not found for $stack" -ForegroundColor Red
    }
}
