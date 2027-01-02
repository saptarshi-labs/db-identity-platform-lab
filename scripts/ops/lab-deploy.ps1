# Purpose: Build or remove a Terraform stack (network, or environments with a workspace).

param([string]$Action = "", [string]$Stack = "", [string]$Workspace = "")

# Logging for the menu's detail log, and Invoke-Tool
. "$PSScriptRoot\..\lib\lab-log.ps1"

$root   = "$PSScriptRoot\..\.."
$common = "$root\terraform\common.tfvars"

if (-not (Test-Path $common)) {
    Write-Host "terraform\common.tfvars not found. Run setup-workstation.ps1 first." -ForegroundColor Red
    exit 1
}

if (-not $Action) { $Action = Read-Host "Build = 1, Remove = 2" }
if ($Action -ne "1" -and $Action -ne "2") { Write-Host "Type 1 or 2." -ForegroundColor Red; exit 1 }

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

$stackPath = "$root\terraform\stacks\$Stack"
if (-not (Test-Path $stackPath)) { Write-Host "Stack folder not found: $stackPath" -ForegroundColor Red; exit 1 }

if ($Stack -eq "network") { $varFile = "network.tfvars" } else { $varFile = "$Workspace.tfvars" }
Write-Host "Stack: $Stack  Workspace: $Workspace"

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
if ($Action -eq "1") {
    $part = if ($Stack -eq "network") { "network" } else { $Workspace }
    & "$root\scripts\setup\set-lab-config.ps1" -Part $part
    if (-not (Test-Path "$stackPath\$varFile")) { Write-Host "$varFile not found. Create it first." -ForegroundColor Red; exit 1 }

    Set-WindowsPassword

    Push-Location $stackPath

    Invoke-Tool terraform init -no-color -reconfigure "-backend-config=backend.hcl"
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: init" -ForegroundColor Red; exit 1 }

    if ($Workspace) {
        Invoke-Tool terraform workspace select -or-create $Workspace
        if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: workspace" -ForegroundColor Red; exit 1 }
    }

    Invoke-Tool terraform validate -no-color
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: validate" -ForegroundColor Red; exit 1 }

    # Exit code 0 = no changes, 2 = changes to apply, 1 = error
    Invoke-Tool terraform plan -no-color -detailed-exitcode "-var-file=$common" "-var-file=$varFile" "-out=tfplan"
    $planCode = $LASTEXITCODE
    if ($planCode -eq 1) { Write-Host "Failed at: plan" -ForegroundColor Red; exit 1 }

    if ($planCode -eq 0) {
        Write-Host "No changes to apply. Going on with the remaining steps."
    }
    else {
        $ok = Read-Host "Apply this plan? (y/n)"
        if ($ok -ne "y" -and $ok -ne "yes") { Write-Host "Apply skipped. Nothing changed." -ForegroundColor Yellow; exit 2 }

        Invoke-Tool terraform apply -no-color tfplan
        if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: apply" -ForegroundColor Red; exit 1 }
    }

    # Pipeline VM: wait for first boot, then copy its Ansible public key to the laptop
    if ($Workspace -eq "pipeline") {
        $prefix  = (Select-String -Path $common -Pattern '^\s*name_prefix\s*=\s*"(.+)"').Matches[0].Groups[1].Value
        $pubKey  = (Select-String -Path "terraform.tfvars" -Pattern '^\s*ssh_public_key_path\s*=\s*"(.+)"').Matches[0].Groups[1].Value
        $sshKey  = $pubKey -replace '\.pub$', ''
        $user    = (Select-String -Path $varFile -Pattern '^\s*admin_username\s*=\s*"(.+)"').Matches[0].Groups[1].Value
        $ip      = (terraform output -json public_ips | ConvertFrom-Json).pipeline
        $keyDest = Join-Path $HOME ".ssh\$($prefix)_ansible_lab.pub"
        $sshOpts = @("-i", $sshKey, "-o", "StrictHostKeyChecking=accept-new", "-o", "ConnectTimeout=10", "-o", "BatchMode=yes")

        # Check first boot every 15 seconds; the VM may restart at the end, so a failed connection just means wait
        Write-Host "`nWaiting for the Pipeline VM's first-boot setup to finish..."
        $start = Get-Date
        while ($true) {
            $took = (Get-Date) - $start
            Write-Progress -Activity "Pipeline VM first-boot setup" -Status ("Waiting... {0}m {1:00}s" -f [math]::Floor($took.TotalMinutes), $took.Seconds)
            $state = ssh @sshOpts "$user@$ip" "cloud-init status" 2>&1 | Out-String
            if ($state -match "status: done") { break }
            if ($state -match "status: error") {
                Write-Progress -Activity "Pipeline VM first-boot setup" -Completed
                Write-Host $state
                Write-Host "Failed at: first-boot setup. Check /var/log/cloud-init-output.log on the VM." -ForegroundColor Red
                exit 1
            }
            if ($took.TotalMinutes -gt 20) {
                Write-Progress -Activity "Pipeline VM first-boot setup" -Completed
                Write-Host "Failed at: first-boot setup. Still not done after 20 minutes." -ForegroundColor Red
                exit 1
            }
            Start-Sleep -Seconds 15
        }
        Write-Progress -Activity "Pipeline VM first-boot setup" -Completed
        $took = (Get-Date) - $start
        Write-Host ("First-boot setup finished after {0}m {1:00}s." -f [math]::Floor($took.TotalMinutes), $took.Seconds)

        # Copy the key; retry while the VM restarts
        $copied = $false
        for ($i = 1; $i -le 20; $i++) {
            Write-Progress -Activity "Copy Ansible key" -Status "Try $i of 20 (the VM may be restarting)"
            scp @sshOpts "$($user)@$($ip):.ssh/ansible_lab.pub" $keyDest 2>&1 | Out-Null
            if ($LASTEXITCODE -eq 0) { $copied = $true; break }
            Start-Sleep -Seconds 15
        }
        Write-Progress -Activity "Copy Ansible key" -Completed
        if (-not $copied) { Write-Host "Failed at: copy Ansible key" -ForegroundColor Red; exit 1 }
        Write-Host "Ansible public key saved to $keyDest" -ForegroundColor Green
    }

    Pop-Location

    & "$root\scripts\ops\validate-apply.ps1" -Stack $Stack -Workspace $Workspace
    $checks = $LASTEXITCODE
    Remove-Item Env:TF_VAR_windows_admin_password -ErrorAction SilentlyContinue
    if ($checks -ne 0) { Write-Host "Failed at: checks. The FAIL lines above say which one." -ForegroundColor Red; exit 1 }
}

# Remove
if ($Action -eq "2") {
    if ($Stack -eq "network") {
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

    Invoke-Tool terraform init -no-color -reconfigure "-backend-config=backend.hcl"
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: init" -ForegroundColor Red; exit 1 }

    if ($Workspace) {
        Invoke-Tool terraform workspace select $Workspace
        if ($LASTEXITCODE -ne 0) { Write-Host "Workspace not found: $Workspace" -ForegroundColor Red; exit 1 }
    }

    # Show what will be deleted, then ask
    Invoke-Tool terraform plan -destroy -no-color "-var-file=$common" "-var-file=$varFile"
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: destroy plan" -ForegroundColor Red; exit 1 }

    $sure = Read-Host "Type yes to delete these"
    if ($sure -ne "yes") { Write-Host "Remove skipped. Nothing changed." -ForegroundColor Yellow; exit 2 }

    Invoke-Tool terraform destroy -auto-approve -no-color "-var-file=$common" "-var-file=$varFile"
    if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: destroy" -ForegroundColor Red; exit 1 }

    Pop-Location

    & "$root\scripts\ops\validate-destroy.ps1" -Stack $Stack -Workspace $Workspace
    $checks = $LASTEXITCODE
    Remove-Item Env:TF_VAR_windows_admin_password -ErrorAction SilentlyContinue
    if ($checks -ne 0) { Write-Host "Failed at: checks. The FAIL lines above say which one." -ForegroundColor Red; exit 1 }
}
