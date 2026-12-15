# Purpose: Azure storage account deletion for Terraform state

$rg = "dipl-rg-tfstate"

$answer = Read-Host "This deletes $rg and all Terraform state in it. Type delete to continue"
if ($answer -ne "DELETE") {
    Write-Host "Cancelled. Nothing was deleted."
    exit
}

# Remove the delete lock first, otherwise Azure refuses to delete the group
az lock delete -n protect-tfstate -g $rg

# Delete the resource group, which also deletes the storage account and container
az group delete -n $rg --yes

# Should print false
az group exists -n $rg
