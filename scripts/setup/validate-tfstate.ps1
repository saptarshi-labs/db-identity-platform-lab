# Purpose: Azure storage account validation for Terraform state

$sc_name = Read-Host "Storage Account Name"
$rg = "dipl-rg-tfstate"

Write-Host "`nStorage account settings (expected: TLS1_2, False, False)"
az storage account show -n $sc_name -g $rg --query "{tls:minimumTlsVersion, sharedKey:allowSharedKeyAccess, publicBlob:allowBlobPublicAccess}" -o table

Write-Host "`nVersioning and soft delete (expected: True, True, 14)"
az storage account blob-service-properties show --account-name $sc_name -g $rg --query "{versioning:isVersioningEnabled, softDelete:deleteRetentionPolicy.enabled, days:deleteRetentionPolicy.days}" -o table

Write-Host "`nContainer (expected: tfstate)"
az storage container list --account-name $sc_name --auth-mode login --query "[].name" -o tsv

Write-Host "`nDelete lock (expected: protect-tfstate)"
az lock list -g $rg --query "[].name" -o tsv

Write-Host "`nBackend file (expected: storage_account_name = `"$sc_name`")"
$backendFile = "$PSScriptRoot\..\..\terraform\stacks\network\backend.hcl"
if (Test-Path $backendFile) {
    (Select-String -Path $backendFile -Pattern 'storage_account_name').Line.Trim()
}
else {
    Write-Host "backend.hcl not found" -ForegroundColor Red
}
