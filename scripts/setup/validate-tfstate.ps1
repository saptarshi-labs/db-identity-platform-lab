# Purpose: Azure storage account validation for Terraform state

$common = "$PSScriptRoot\..\..\terraform\common.tfvars"
if (-not (Test-Path $common)) { Write-Host "terraform\common.tfvars not found. Run setup-workstation.ps1 first." -ForegroundColor Red; exit 1 }
$prefix = (Select-String -Path $common -Pattern '^\s*name_prefix\s*=\s*"(.+)"').Matches[0].Groups[1].Value

$rg = Read-Host "Resource group [dipl-rg-tfstate]"
if (-not $rg) { $rg = "dipl-rg-tfstate" }
$sc_name = Read-Host "Storage Account Name"
$container = Read-Host "Container name [tfstate]"
if (-not $container) { $container = "tfstate" }

Write-Host "`nStorage account settings (expected: TLS1_2, False, False)"
az storage account show -n $sc_name -g $rg --query "{tls:minimumTlsVersion, sharedKey:allowSharedKeyAccess, publicBlob:allowBlobPublicAccess}" -o table

Write-Host "`nVersioning and soft delete (expected: True, True, 14)"
az storage account blob-service-properties show --account-name $sc_name -g $rg --query "{versioning:isVersioningEnabled, softDelete:deleteRetentionPolicy.enabled, days:deleteRetentionPolicy.days}" -o table

Write-Host "`nContainer (expected: $container in the list)"
az storage container list --account-name $sc_name --auth-mode login --query "[].name" -o tsv

Write-Host "`nDelete lock (expected: protect-tfstate, only for storage created by create-tfstate.ps1)"
az lock list -g $rg --query "[].name" -o tsv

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
