# Purpose: delete the Terraform state. Deletes the whole group only if create-tfstate.ps1 created it;

$common = "$PSScriptRoot\..\..\terraform\common.tfvars"
if (-not (Test-Path $common)) { Write-Host "terraform\common.tfvars not found. Run setup-workstation.ps1 first." -ForegroundColor Red; exit 1 }
$prefix = (Select-String -Path $common -Pattern '^\s*name_prefix\s*=\s*"(.+)"').Matches[0].Groups[1].Value

$rg = Read-Host "Resource group [dipl-rg-tfstate]"
if (-not $rg) { $rg = "dipl-rg-tfstate" }

$lock = az lock list -g $rg --query "[?name=='protect-tfstate'].name" -o tsv

if ($lock) {
    # Storage created by create-tfstate.ps1: delete the whole group
    $answer = Read-Host "This deletes $rg and all Terraform state in it. Type delete to continue"
    if ($answer -ne "delete") {
        Write-Host "Cancelled. Nothing was deleted."
        exit
    }

    # Remove the delete lock first, otherwise Azure refuses to delete the group
    az lock delete -n protect-tfstate -g $rg

    # Delete the resource group, which also deletes the storage account and container
    az group delete -n $rg --yes

    # Should print false
    az group exists -n $rg
}
else {
    # Storage you already had: delete only this lab's state files
    Write-Host "$rg was not created by create-tfstate.ps1, so only this lab's state files will be deleted."
    $account   = Read-Host "Storage account name"
    $container = Read-Host "Container name [tfstate]"
    if (-not $container) { $container = "tfstate" }

    $files = @(az storage blob list -c $container --account-name $account --auth-mode login --query "[?starts_with(name, '$prefix-')].name" -o tsv)
    if ($files.Count -eq 0) {
        Write-Host "No state files starting with $prefix- found. Nothing to delete."
        exit
    }

    Write-Host "State files for this lab:"
    $files | ForEach-Object { Write-Host "  $_" }
    $answer = Read-Host "Type delete to remove these files"
    if ($answer -ne "delete") {
        Write-Host "Cancelled. Nothing was deleted."
        exit
    }

    foreach ($f in $files) {
        az storage blob delete -c $container -n $f --account-name $account --auth-mode login --output none
        Write-Host "Deleted $f"
    }
}
