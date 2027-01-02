# Purpose: This file will verify and validate terraform destroy worked properly or not

param([string]$Stack = "", [string]$Workspace = "")

# Logging for the menu's detail log, and Invoke-Tool
. "$PSScriptRoot\..\lib\lab-log.ps1"

$common = "$PSScriptRoot\..\..\terraform\common.tfvars"
if (-not (Test-Path $common)) { Write-Host "Not found: terraform\common.tfvars. Run setup-workstation.ps1 first." -ForegroundColor Red; exit 1 }
$project = (Select-String -Path $common -Pattern '^\s*project\s*=\s*"(.+)"').Matches[0].Groups[1].Value
$prefix  = (Select-String -Path $common -Pattern '^\s*name_prefix\s*=\s*"(.+)"').Matches[0].Groups[1].Value

# Pick the stack and workspace by number
if (-not $Stack) {
    $pick  = Read-Host "Stack: 1 = network, 2 = environments"
    $Stack = @{ "1" = "network"; "2" = "environments" }[$pick]
    if (-not $Stack) { Write-Host "Not a valid number: $pick" -ForegroundColor Red; exit 1 }
}
if ($Stack -eq "environments" -and -not $Workspace) {
    $pick      = Read-Host "Workspace: 1 = pipeline, 2 = identity, 3 = dev, 4 = uat"
    $Workspace = @{ "1" = "pipeline"; "2" = "identity"; "3" = "dev"; "4" = "uat" }[$pick]
    if (-not $Workspace) { Write-Host "Not a valid number: $pick" -ForegroundColor Red; exit 1 }
}

$stackPath = "$PSScriptRoot\..\..\terraform\stacks\$stack"
if (-not (Test-Path $stackPath)) { Write-Host "Stack folder not found: $stackPath" -ForegroundColor Red; exit 1 }
Push-Location $stackPath

if ($stack -eq "network") {
    $envTag = (Select-String -Path "network.tfvars" -Pattern '^\s*env\s*=\s*"(.+)"').Matches[0].Groups[1].Value
    $rg     = "$prefix-rg-lab"
} else {
    Invoke-Tool terraform workspace select $workspace
    if ($LASTEXITCODE -ne 0) { Write-Host "Workspace not found: $workspace" -ForegroundColor Red; Pop-Location; exit 1 }
    $envTag = $workspace
}

$pass = 0
$fail = 0

Write-Host ""
Write-Host "Check 1: Terraform state is empty"
$state = terraform state list 2>&1 | ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } }
if ($LASTEXITCODE -ne 0) {
    Write-Host ($state -join "`n")
    Write-Host "Failed at: init. The Terraform state storage is not reachable." -ForegroundColor Red
    Pop-Location
    exit 1
}
$state = @($state | Where-Object { $_ })
if ($state.Count -eq 0) { Write-Host "  PASS  nothing tracked" -ForegroundColor Green; $pass++ }
else {
    Write-Host "  FAIL  Terraform still tracks $($state.Count) resources, run terraform destroy again" -ForegroundColor Red
    Pop-Location
    exit 1
}

Write-Host ""
Write-Host "Check 2: no tagged resources left in Azure"
$leftovers = az resource list --tag env=$envTag --query "[?tags.project=='$project'].id" -o tsv
if (-not $leftovers) { Write-Host "  PASS  none found" -ForegroundColor Green; $pass++ }
else {
    foreach ($id in $leftovers) { Write-Host "  FAIL  still exists: $id" -ForegroundColor Red }
    $fail++
}

if ($stack -eq "network") {
    Write-Host ""
    Write-Host "Check 3: no other stage still has resources"
    $others = az resource list --query "[?tags.project=='$project' && tags.env!='$envTag'].{name:name, env:tags.env}" -o tsv
    if (-not $others) { Write-Host "  PASS  none found" -ForegroundColor Green; $pass++ }
    else {
        foreach ($o in $others) { Write-Host "  FAIL  $o" -ForegroundColor Red }
        $fail++
    }

    Write-Host ""
    Write-Host "Check 4: resource group $rg is deleted"
    $rgExists = az group exists -n $rg
    if ($rgExists -eq "false") { Write-Host "  PASS  deleted" -ForegroundColor Green; $pass++ }
    else { Write-Host "  FAIL  $rg still exists" -ForegroundColor Red; $fail++ }
}

Write-Host ""
Write-Host "Result: $pass passed, $fail failed"

if ($fail -gt 0) {
    Write-Host ""
    if ($stack -eq "network") {
        if ($others) {
            Write-Host "Destroy the other stages first. No cleanup done." -ForegroundColor Yellow
        } elseif ($rgExists -eq "true") {
            Write-Host "Cleanup will delete resource group $rg and everything in it."
            $answer = Read-Host "Type delete to continue"
            if ($answer -eq "delete") {
                Invoke-Tool az group delete -n $rg --yes
                Write-Host "Resource group exists: $(az group exists -n $rg)"
            } else { Write-Host "Cleanup skipped." }
        }
    } else {
        Write-Host "Cleanup will delete the resources listed in check 2."
        $answer = Read-Host "Type delete to continue"
        if ($answer -eq "delete") {
            foreach ($id in $leftovers) {
                Write-Host "Deleting $id"
                Invoke-Tool az resource delete --ids $id
            }
            Write-Host "Done. Run this script again to confirm."
        } else { Write-Host "Cleanup skipped." }
    }
}

if ($stack -eq "network" -and (az group exists -n NetworkWatcherRG) -eq "true") {
    Write-Host ""
    Write-Host "NetworkWatcherRG was not deleted by Terraform."
    Write-Host "Reason: Azure created it, not Terraform, and it is shared by every network in the subscription."
    $vnets = az network vnet list --query "[].{name:name, group:resourceGroup}" -o tsv
    if ($vnets) {
        Write-Host "These networks still exist in the subscription and use it:" -ForegroundColor Yellow
        foreach ($v in $vnets) { Write-Host "  $v" }
        Write-Host "Deleting it removes network diagnostics for them. Azure creates it again when needed."
    } else {
        Write-Host "No networks are left in the subscription, so it is safe to delete."
    }
    do {
        $answer = Read-Host "Delete NetworkWatcherRG? 1 = Yes, 0 = No"
    } until ($answer -eq "1" -or $answer -eq "0")
    if ($answer -eq "1") {
        Write-Host "Deleting NetworkWatcherRG..."
        Invoke-Tool az group delete -n NetworkWatcherRG --yes
        if ((az group exists -n NetworkWatcherRG) -eq "false") { Write-Host "NetworkWatcherRG deleted." -ForegroundColor Green }
        else { Write-Host "NetworkWatcherRG could not be deleted." -ForegroundColor Red }
    } else {
        Write-Host "NetworkWatcherRG kept."
    }
}

Pop-Location
if ($fail -gt 0) { exit 1 }
