$location  = Read-Host "Azure Region Name"
$account   = Read-Host "Unique Storage Account Name"
$rg        = "dipl-rg-tfstate"
$container = "tfstate"

Write-Host "Creating resource group..."
az group create --name $rg --location $location --output none
if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: create resource group" -ForegroundColor Red; exit 1 }

Write-Host "Creating storage account..."
az storage account create --name $account --resource-group $rg --location $location --sku Standard_LRS --kind StorageV2 --min-tls-version TLS1_2 --https-only true --allow-blob-public-access false --allow-shared-key-access false --output none
if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: create storage account" -ForegroundColor Red; exit 1 }

Write-Host "Turning on versioning and delete retention..."
az storage account blob-service-properties update --account-name $account --resource-group $rg --enable-versioning true --enable-delete-retention true --delete-retention-days 14 --output none
if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: versioning and delete retention" -ForegroundColor Red; exit 1 }

Write-Host "Giving your user access to the storage..."
$userId = az ad signed-in-user show --query id --output tsv
if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: read signed-in user" -ForegroundColor Red; exit 1 }
$scope = az storage account show --name $account --resource-group $rg --query id --output tsv
if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: read storage account id" -ForegroundColor Red; exit 1 }
az role assignment create --assignee-object-id $userId --assignee-principal-type User --role "Storage Blob Data Contributor" --scope $scope --output none
if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: role assignment" -ForegroundColor Red; exit 1 }

Write-Host "Creating container..."
az storage container create --name $container --account-name $account --auth-mode login --output none
if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: create container" -ForegroundColor Red; exit 1 }

Write-Host "Adding delete lock..."
az lock create --name protect-tfstate --resource-group $rg --lock-type CanNotDelete --output none
if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: delete lock" -ForegroundColor Red; exit 1 }

$backendFile = "$PSScriptRoot\..\..\terraform\stacks\network\backend.hcl"
@"
resource_group_name  = "$rg"
storage_account_name = "$account"
container_name       = "$container"
key                  = "network.tfstate"
use_azuread_auth     = true
"@ | Set-Content -Path $backendFile

Write-Host ""
Write-Host "Terraform backend settings:"
Write-Host "  resource_group_name  = `"$rg`""
Write-Host "  storage_account_name = `"$account`""
Write-Host "  container_name       = `"$container`""
Write-Host "  use_azuread_auth     = true"
Write-Host "Written to: $backendFile"
