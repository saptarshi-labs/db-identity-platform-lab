# Purpose: create the Terraform state storage, or use storage you already have, and write backend.hcl for each stack.

# Logging for the menu's detail log, and Invoke-Tool
. "$PSScriptRoot\..\lib\lab-log.ps1"

$common = "$PSScriptRoot\..\..\terraform\common.tfvars"
if (-not (Test-Path $common)) { Write-Host "terraform\common.tfvars not found. Run setup-workstation.ps1 first." -ForegroundColor Red; exit 1 }
$prefix = (Select-String -Path $common -Pattern '^\s*name_prefix\s*=\s*"(.+)"').Matches[0].Groups[1].Value

$choice = Read-Host "1 = Create new storage, 2 = Use existing storage"

if ($choice -eq "1") {
    # Default account name: the one in backend.hcl if it exists, otherwise prefix + tfstate + 4 random digits
    $oldBackend = "$PSScriptRoot\..\..\terraform\stacks\network\backend.hcl"
    $defaultAccount = "${prefix}tfstate$(Get-Random -Minimum 1000 -Maximum 9999)"
    if (Test-Path $oldBackend) {
        $m = Select-String -Path $oldBackend -Pattern '^\s*storage_account_name\s*=\s*"(.+)"'
        if ($m) { $defaultAccount = $m.Matches[0].Groups[1].Value }
    }

    $location = Read-Host "Azure region (press Enter to keep centralindia)"
    if (-not $location) { $location = "centralindia" }
    $account = Read-Host "Storage account name, unique across Azure (press Enter to keep $defaultAccount)"
    if (-not $account) { $account = $defaultAccount }
    $rg = Read-Host "Resource group (press Enter to keep $prefix-rg-tfstate)"
    if (-not $rg) { $rg = "$prefix-rg-tfstate" }
    $container = "tfstate"

    Write-Host "Creating resource group..."
    Invoke-Tool az group create --name $rg --location $location --output none
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: create resource group" -ForegroundColor Red; exit 1 }

    Write-Host "Creating storage account..."
    Invoke-Tool az storage account create --name $account --resource-group $rg --location $location --sku Standard_LRS --kind StorageV2 --min-tls-version TLS1_2 --https-only true --allow-blob-public-access false --allow-shared-key-access false --output none
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: create storage account" -ForegroundColor Red; exit 1 }

    Write-Host "Turning on versioning and delete retention..."
    Invoke-Tool az storage account blob-service-properties update --account-name $account --resource-group $rg --enable-versioning true --enable-delete-retention true --delete-retention-days 14 --output none
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: versioning and delete retention" -ForegroundColor Red; exit 1 }

    Write-Host "Giving your user access to the storage..."
    $userId = az ad signed-in-user show --query id --output tsv
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: read signed-in user" -ForegroundColor Red; exit 1 }
    $scope = az storage account show --name $account --resource-group $rg --query id --output tsv
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: read storage account id" -ForegroundColor Red; exit 1 }

    # Skip if a re-run finds the role already there
    $hasRole = az role assignment list --assignee $userId --role "Storage Blob Data Contributor" --scope $scope --query "[0].id" --output tsv
    if ($hasRole) {
        Write-Host "Access already given."
    }
    else {
        Invoke-Tool az role assignment create --assignee-object-id $userId --assignee-principal-type User --role "Storage Blob Data Contributor" --scope $scope --output none
        if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: role assignment" -ForegroundColor Red; exit 1 }
    }

    Write-Host "Creating container..."
    Invoke-Tool az storage container create --name $container --account-name $account --auth-mode login --output none
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: create container" -ForegroundColor Red; exit 1 }

    Write-Host "Adding delete lock..."
    Invoke-Tool az lock create --name protect-tfstate --resource-group $rg --lock-type CanNotDelete --output none
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: delete lock" -ForegroundColor Red; exit 1 }
}
elseif ($choice -eq "2") {
    $rg        = Read-Host "Resource group of the storage account"
    $account   = Read-Host "Storage account name"
    $container = Read-Host "Container name [tfstate]"
    if (-not $container) { $container = "tfstate" }

    Write-Host "Checking the storage account..."
    Invoke-Tool az storage account show --name $account --resource-group $rg --output none
    if ($LASTEXITCODE -ne 0) { Write-Host "Storage account $account not found in $rg." -ForegroundColor Red; exit 1 }

    Write-Host "Checking the container and your access..."
    $exists = az storage container exists --name $container --account-name $account --auth-mode login --query exists --output tsv
    if ($LASTEXITCODE -ne 0) { Write-Host "Cannot read the storage. Ask for the Storage Blob Data Contributor role on $account." -ForegroundColor Red; exit 1 }
    if ($exists -ne "true") { Write-Host "Container $container not found in $account." -ForegroundColor Red; exit 1 }

    $versioning = az storage account blob-service-properties show --account-name $account --resource-group $rg --query isVersioningEnabled --output tsv
    if ($versioning -ne "true") { Write-Host "Warning: versioning is off on $account, so state files have no backup copies." -ForegroundColor Yellow }
}
else {
    Write-Host "Type 1 or 2." -ForegroundColor Red
    exit 1
}

Write-Host ""
Write-Host "Terraform backend settings:"
Write-Host "  resource_group_name  = `"$rg`""
Write-Host "  storage_account_name = `"$account`""
Write-Host "  container_name       = `"$container`""
Write-Host "  use_azuread_auth     = true"

foreach ($stack in "network", "environments") {
    $backendFile = "$PSScriptRoot\..\..\terraform\stacks\$stack\backend.hcl"
    @"
resource_group_name  = "$rg"
storage_account_name = "$account"
container_name       = "$container"
key                  = "$prefix-$stack.tfstate"
use_azuread_auth     = true
"@ | Set-Content -Path $backendFile
    Write-Host "Written to: $backendFile (key = $prefix-$stack.tfstate)"
}
