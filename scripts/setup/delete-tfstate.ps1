# Purpose: delete the Terraform state. Deletes the whole group only if create-tfstate.ps1 created it.

# Logging for the menu's detail log, and Invoke-Tool
. "$PSScriptRoot\..\lib\lab-log.ps1"

$common = "$PSScriptRoot\..\..\terraform\common.tfvars"
if (-not (Test-Path $common)) { Write-Host "terraform\common.tfvars not found. Run setup-workstation.ps1 first." -ForegroundColor Red; exit 1 }
$prefix = (Select-String -Path $common -Pattern '^\s*name_prefix\s*=\s*"(.+)"').Matches[0].Groups[1].Value

$rg = Read-Host "Resource group [$prefix-rg-tfstate]"
if (-not $rg) { $rg = "$prefix-rg-tfstate" }

if ((az group exists -n $rg) -ne "true") {
    Write-Host "Resource group $rg not found." -ForegroundColor Red
    exit 1
}

$lock = az lock list -g $rg --query "[?name=='protect-tfstate'].name" -o tsv

if ($lock) {
    # Storage created by create-tfstate.ps1: delete the whole group
    $answer = Read-Host "This deletes $rg and all Terraform state in it. Type delete to continue"
    if ($answer -ne "delete") {
        Write-Host "Cancelled. Nothing was deleted." -ForegroundColor Yellow
        exit 2
    }

    # Remove the delete lock first, otherwise Azure refuses to delete the group
    Invoke-Tool az lock delete -n protect-tfstate -g $rg
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: remove delete lock" -ForegroundColor Red; exit 1 }

    # Delete the resource group, which also deletes the storage account and container
    Invoke-Tool az group delete -n $rg --yes
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: delete resource group" -ForegroundColor Red; exit 1 }

    if ((az group exists -n $rg) -eq "true") { Write-Host "Failed at: $rg still exists" -ForegroundColor Red; exit 1 }
    Write-Host "$rg deleted." -ForegroundColor Green
}
else {
    # Storage you already had: delete only this lab's state files
    Write-Host "$rg was not created by create-tfstate.ps1, so only this lab's state files will be deleted."
    $account   = Read-Host "Storage account name"
    $container = Read-Host "Container name [tfstate]"
    if (-not $container) { $container = "tfstate" }

    $files = @(az storage blob list -c $container --account-name $account --auth-mode login --query "[?starts_with(name, '$prefix-')].name" -o tsv)
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: read the container. Check the name and your access." -ForegroundColor Red; exit 1 }
    if ($files.Count -eq 0) {
        Write-Host "No state files starting with $prefix- found. Nothing to delete."
        exit
    }

    Write-Host "State files for this lab:"
    $files | ForEach-Object { Write-Host "  $_" }
    $answer = Read-Host "Type delete to remove these files"
    if ($answer -ne "delete") {
        Write-Host "Cancelled. Nothing was deleted." -ForegroundColor Yellow
        exit 2
    }

    foreach ($f in $files) {
        Invoke-Tool az storage blob delete -c $container -n $f --account-name $account --auth-mode login --output none
        if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: delete $f" -ForegroundColor Red; exit 1 }
        Write-Host "Deleted $f"
    }
}
