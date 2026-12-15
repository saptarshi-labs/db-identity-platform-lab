# Purpose: Azure storage account creation for Terraform state

$location = Read-Host "Azure Region Name: "
$sc_name = Read-Host "Unique Storage Account Name: "
$rg = "dipl-rg-tfstate"
$container = "tfstate"

# Resource Group creation
az group create -n $rg -l $location -o none

# Storage Account creation:
az storage account create -n $sc_name -g $rg -l $location `
  --sku Standard_LRS --kind StorageV2 --min-tls-version TLS1_2 `
  --https-only true --allow-blob-public-access false --allow-shared-key-access false -o none

# State file retaintion for last 14 days
az storage account blob-service-properties update --account-name $sc_name -g $rg `
  --enable-versioning true --enable-delete-retention true --delete-retention-days 14 -o none

# Access to the blobs
$accountId = az storage account show -n $sc_name -g $rg --query id -o tsv
$userId    = az ad signed-in-user show --query id -o tsv
az role assignment create --assignee-object-id $userId --assignee-principal-type User `
  --role "Storage Blob Data Contributor" --scope $accountId -o none

# Container creation for state file
az storage container create -n $container --account-name $sc_name --auth-mode login -o none

# Enable Lock
az lock create -n protect-tfstate -g $rg --lock-type CanNotDelete -o none

# Display the values for Terraform block
Write-Host ""
Write-Host "Terraform backend settings:"
Write-Host "  resource_group_name  = `"$rg`""
Write-Host "  storage_account_name = `"$sc_name`""
Write-Host "  container_name       = `"$container`""
Write-Host "  use_azuread_auth     = true"

# Write the backend settings for the network stack
$backendFile = "$PSScriptRoot\..\..\terraform\stacks\network\backend.hcl"
@"
resource_group_name  = "$rg"
storage_account_name = "$account"
container_name       = "$container"
key                  = "network.tfstate"
use_azuread_auth     = true
"@ | Set-Content -Path $backendFile

Write-Host ""
Write-Host "Backend settings written to terraform\stacks\network\backend.hcl"
