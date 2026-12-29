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
if ($stack -eq "environments") { $workspace = Read-Host "Workspace (pipeline, identity, dev or uat)" }

$stackPath = "$root\terraform\stacks\$stack"
if (-not (Test-Path $stackPath)) { Write-Host "Stack folder not found: $stackPath" -ForegroundColor Red; exit 1 }

if ($stack -eq "network") { $varFile = "network.tfvars" } else { $varFile = "$workspace.tfvars" }

# Windows admin password, only for workspaces with Windows VMs
function Set-WindowsPassword {
    $hasWindows = (Test-Path "$stackPath\$varFile") -and
                  (Select-String -Path "$stackPath\$varFile" -Pattern '^\s*windows_vms\s*=') -and
                  -not (Select-String -Path "$stackPath\$varFile" -Pattern '^\s*windows_vms\s*=\s*\{\s*\}')
    if (-not $hasWindows) { return }

    Write-Host "This workspace has Windows VMs. Type the Windows admin password (same as vault_ad_admin_password)."
    $p1 = Read-Host "Password" -AsSecureString
    $p2 = Read-Host "Password again" -AsSecureString
    $t1 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($p1))
    $t2 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($p2))
    if ($t1 -ne $t2 -or -not $t1) { Write-Host "Passwords do not match or are empty." -ForegroundColor Red; exit 1 }
    $env:TF_VAR_windows_admin_password = $t1
}

# Build
if ($action -eq "1") {
    $part = if ($stack -eq "network") { "network" } else { $workspace }
    & "$root\scripts\setup\set-lab-config.ps1" -Part $part
    if (-not (Test-Path "$stackPath\$varFile")) { Write-Host "$varFile not found. Create it first." -ForegroundColor Red; exit 1 }

    Set-WindowsPassword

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

    # Pipeline VM: wait for first boot, then copy its Ansible public key to the laptop
    if ($workspace -eq "pipeline") {
        $prefix  = (Select-String -Path $common -Pattern '^\s*name_prefix\s*=\s*"(.+)"').Matches[0].Groups[1].Value
        $pubKey  = (Select-String -Path "terraform.tfvars" -Pattern '^\s*ssh_public_key_path\s*=\s*"(.+)"').Matches[0].Groups[1].Value
        $sshKey  = $pubKey -replace '\.pub$', ''
        $user    = (Select-String -Path $varFile -Pattern '^\s*admin_username\s*=\s*"(.+)"').Matches[0].Groups[1].Value
        $ip      = (terraform output -json public_ips | ConvertFrom-Json).pipeline
        $keyDest = Join-Path $HOME ".ssh\$($prefix)_ansible_lab.pub"

        Write-Host "`nWaiting for the Pipeline VM's first-boot setup to finish (several minutes)..."
        ssh -i $sshKey -o StrictHostKeyChecking=accept-new "$user@$ip" "cloud-init status --wait"
        if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: first-boot setup. Check /var/log/cloud-init-output.log on the VM." -ForegroundColor Red; exit 1 }

        scp -i $sshKey "$($user)@$($ip):.ssh/ansible_lab.pub" $keyDest
        if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: copy Ansible key" -ForegroundColor Red; exit 1 }
        Write-Host "Ansible public key saved to $keyDest" -ForegroundColor Green
    }

    Pop-Location

    & "$root\scripts\ops\validate-apply.ps1" -Stack $stack -Workspace $workspace
    Remove-Item Env:TF_VAR_windows_admin_password -ErrorAction SilentlyContinue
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

    Set-WindowsPassword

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
    Remove-Item Env:TF_VAR_windows_admin_password -ErrorAction SilentlyContinue
}
