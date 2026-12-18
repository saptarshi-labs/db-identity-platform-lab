# Purpose: Build or remove a Terraform stack (network, or environments with a workspace).

$root   = "$PSScriptRoot\..\.."
$common = "$root\terraform\common.tfvars"

if (-not (Test-Path $common)) {
    Write-Host "terraform\common.tfvars not found. Run setup-workstation.ps1 first." -ForegroundColor Red
    exit 1
}

$action = Read-Host "Build = 1, Remove = 2"
$stack  = Read-Host "Stack (network or environments)"
$workspace = ""
if ($stack -eq "environments") { $workspace = Read-Host "Workspace (pipeline, dev or uat)" }

$stackPath = "$root\terraform\stacks\$stack"
if (-not (Test-Path $stackPath)) { Write-Host "Stack folder not found: $stackPath" -ForegroundColor Red; exit 1 }

if ($stack -eq "network") { $varFile = "network.tfvars" } else { $varFile = "$workspace.tfvars" }

# Build
if ($action -eq "1") {
    $part = if ($stack -eq "network") { "network" } else { $workspace }
    & "$root\scripts\setup\set-lab-config.ps1" -Part $part
    if (-not (Test-Path "$stackPath\$varFile")) { Write-Host "$varFile not found. Create it first." -ForegroundColor Red; exit 1 }

    Push-Location $stackPath

    terraform init -reconfigure "-backend-config=backend.hcl"
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: init" -ForegroundColor Red; exit 1 }

    if ($workspace) {
        terraform workspace select -or-create $workspace
        if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: workspace" -ForegroundColor Red; exit 1 }
    }

    terraform validate
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: validate" -ForegroundColor Red; exit 1 }

    terraform plan "-var-file=$common" "-var-file=$varFile" "-out=tfplan"
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: plan" -ForegroundColor Red; exit 1 }

    $ok = Read-Host "Apply this plan? (y/n)"
    if ($ok -ne "y" -and $ok -ne "yes") { Write-Host "Apply skipped. Nothing changed."; exit 0 }

    terraform apply tfplan
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: apply" -ForegroundColor Red; exit 1 }

    Pop-Location

    & "$root\scripts\ops\validate-apply.ps1" -Stack $stack -Workspace $workspace
}

# Remove
if ($action -eq "2") {
    if ($stack -eq "network") {
        $project = (Select-String -Path $common -Pattern '^\s*project\s*=\s*"(.+)"').Matches[0].Groups[1].Value
        $others  = az resource list --query "[?tags.project=='$project' && tags.env!='network'].name" -o tsv
        if ($others) {
            Write-Host "These VMs and their parts still exist. Remove the environments first:" -ForegroundColor Yellow
            $others | ForEach-Object { Write-Host "  $_" }
            exit 1
        }
    }

    Push-Location $stackPath

    terraform init -reconfigure "-backend-config=backend.hcl"
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: init" -ForegroundColor Red; exit 1 }

    if ($workspace) {
        terraform workspace select $workspace
        if ($LASTEXITCODE -ne 0) { Write-Host "Workspace not found: $workspace" -ForegroundColor Red; exit 1 }
    }

    terraform destroy "-var-file=$common" "-var-file=$varFile"
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: destroy" -ForegroundColor Red; exit 1 }

    Pop-Location

    & "$root\scripts\ops\validate-destroy.ps1" -Stack $stack -Workspace $workspace
}
