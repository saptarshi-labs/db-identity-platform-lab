# Purpose: This file will verify and validate terraform apply worked properly or not

param([string]$Stack = "", [string]$Workspace = "")

# Logging for the menu's detail log, and Invoke-Tool
. "$PSScriptRoot\..\lib\lab-log.ps1"

$common = "$PSScriptRoot\..\..\terraform\common.tfvars"
if (-not (Test-Path $common)) { Write-Host "Not found: terraform\common.tfvars. Copy common.tfvars.example and fill it in." -ForegroundColor Red; exit 1 }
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

$setPw = $false
if ($stack -eq "network") {
    $varFile = "network.tfvars"
    $envTag  = (Select-String -Path $varFile -Pattern '^\s*env\s*=\s*"(.+)"').Matches[0].Groups[1].Value
} else {
    Invoke-Tool terraform workspace select $workspace
    if ($LASTEXITCODE -ne 0) { Write-Host "Workspace not found: $workspace" -ForegroundColor Red; Pop-Location; exit 1 }
    $varFile = "$workspace.tfvars"
    $envTag  = $workspace

    # Windows VMs: check 1 needs the admin password; asked only when this runs on its own
    $hasWindows = (Select-String -Path $varFile -Pattern '^\s*windows_vms\s*=') -and
                  -not (Select-String -Path $varFile -Pattern '^\s*windows_vms\s*=\s*\{\s*\}')
    if ($hasWindows -and -not $env:TF_VAR_windows_admin_password) {
        Write-Host "This workspace has Windows VMs. Check 1 needs the Windows admin password."
        $p = Read-Host "Password" -AsSecureString
        $env:TF_VAR_windows_admin_password = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($p))
        $setPw = $true
    }
}

# Stop early if the state can't be read or nothing is built
$what  = if ($workspace) { $workspace } else { $stack }
$state = terraform state list 2>&1 | ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } }
if ($LASTEXITCODE -ne 0) {
    Write-Host ($state -join "`n")
    Write-Host "Failed at: init. The Terraform state storage is not reachable." -ForegroundColor Red
    if ($setPw) { Remove-Item Env:TF_VAR_windows_admin_password }
    Pop-Location
    exit 1
}
if (-not ($state | Where-Object { $_ })) {
    Write-Host "Nothing is built in $what yet." -ForegroundColor Red
    if ($setPw) { Remove-Item Env:TF_VAR_windows_admin_password }
    Pop-Location
    exit 1
}

$pass = 0
$fail = 0

Write-Host ""
Write-Host "Check 1: Azure matches the Terraform code"
terraform plan "-var-file=$common" "-var-file=$varFile" -detailed-exitcode -input=false | Out-Null
if ($LASTEXITCODE -eq 0) { Write-Host "  PASS  no differences" -ForegroundColor Green; $pass++ }
elseif ($LASTEXITCODE -eq 2) { Write-Host "  FAIL  differences found, run terraform plan to see them" -ForegroundColor Red; $fail++ }
else { Write-Host "  FAIL  terraform plan returned an error" -ForegroundColor Red; $fail++ }

# Password no longer needed
if ($setPw) { Remove-Item Env:TF_VAR_windows_admin_password }

Write-Host ""
Write-Host "Check 2: nothing in Azure outside Terraform"
$stateJson = terraform show -json | Out-String
$stateIds  = [regex]::Matches($stateJson, '"id":"(/subscriptions/[^"]+)"') | ForEach-Object { $_.Groups[1].Value.ToLower() }
$azureIds  = az resource list --tag env=$envTag --query "[?tags.project=='$project'].id" -o tsv
if (-not $azureIds) {
    Write-Host "  FAIL  no resources found with tags project=$project, env=$envTag" -ForegroundColor Red; $fail++
} else {
    $untracked = $azureIds | Where-Object { $stateIds -notcontains $_.ToLower() }
    if (-not $untracked) { Write-Host "  PASS  all $(@($azureIds).Count) tagged resources are in Terraform" -ForegroundColor Green; $pass++ }
    else {
        foreach ($id in $untracked) { Write-Host "  FAIL  not in Terraform: $id" -ForegroundColor Red }
        $fail++
    }
}

if ($stack -eq "network") {
    $out     = terraform output -json | ConvertFrom-Json
    $rg      = $out.resource_group_name.value
    $regions = $out.vnet_names.value.PSObject.Properties.Name

    Write-Host ""
    Write-Host "Check 3: peerings connected"
    foreach ($r in $regions) {
        $vnet      = $out.vnet_names.value.$r
        $states    = az network vnet peering list -g $rg --vnet-name $vnet --query "[].peeringState" -o tsv
        $connected = @($states | Where-Object { $_ -eq "Connected" }).Count
        $expected  = $regions.Count - 1
        if ($connected -eq $expected) { Write-Host "  PASS  $vnet $connected of $expected connected" -ForegroundColor Green; $pass++ }
        else { Write-Host "  FAIL  $vnet $connected of $expected connected" -ForegroundColor Red; $fail++ }
    }

    Write-Host ""
    Write-Host "Check 4: admin rule has your current IP"
    $myIp   = Invoke-RestMethod https://api.ipify.org
    $ruleIp = az network nsg list -g $rg --query "[].securityRules[?name=='admin-access'].sourceAddressPrefix[]" -o tsv
    if ($ruleIp -eq "$myIp/32") { Write-Host "  PASS  $ruleIp" -ForegroundColor Green; $pass++ }
    else { Write-Host "  FAIL  rule allows $ruleIp, your IP is $myIp" -ForegroundColor Red; $fail++ }

    Write-Host ""
    Write-Host "Check 5: subnet settings"
    foreach ($r in $regions) {
        $vnet    = $out.vnet_names.value.$r
        $natOn   = $null -ne $out.nat_public_ips.value.$r
        $subnets = az network vnet subnet list -g $rg --vnet-name $vnet --query "[].{name:name, outbound:defaultOutboundAccess, nsg:networkSecurityGroup.id, nat:natGateway.id}" -o json | ConvertFrom-Json
        foreach ($s in $subnets) {
            $ok = ($s.outbound -eq $false) -and ($null -ne $s.nsg) -and (($null -ne $s.nat) -eq $natOn)
            if ($ok) { Write-Host "  PASS  $($s.name)" -ForegroundColor Green; $pass++ }
            else { Write-Host "  FAIL  $($s.name) outbound=$($s.outbound) nsg=$($null -ne $s.nsg) nat=$($null -ne $s.nat), expected nat=$natOn" -ForegroundColor Red; $fail++ }
        }
    }
} else {
    $rg      = "$prefix-rg-lab"
    $out     = terraform output -json | ConvertFrom-Json
    $vms     = $out.vm_names.value.PSObject.Properties
    $winKeys = @($out.computer_names.value.PSObject.Properties.Name)

    Write-Host ""
    Write-Host "Check 3: VMs running"
    foreach ($v in $vms) {
        $state = az vm get-instance-view -g $rg -n $v.Value --query "instanceView.statuses[?starts_with(code, 'PowerState/')].displayStatus | [0]" -o tsv
        if ($state -eq "VM running") { Write-Host "  PASS  $($v.Value)" -ForegroundColor Green; $pass++ }
        else { Write-Host "  FAIL  $($v.Value) is $state" -ForegroundColor Red; $fail++ }
    }

    Write-Host ""
    Write-Host "Check 4: first-boot setup finished (about 30 seconds per Linux VM)"
    foreach ($v in $vms) {
        if ($winKeys -contains $v.Name) {
            $result = az vm run-command show -g $rg --vm-name $v.Value --run-command-name windows-baseline --instance-view --query "instanceView.executionState" -o tsv
            $ok = $result -eq "Succeeded"
        } else {
            $result = az vm run-command invoke -g $rg -n $v.Value --command-id RunShellScript --scripts "cloud-init status" --query "value[0].message" -o tsv
            $ok = $result -match "status: done"
        }
        if ($ok) { Write-Host "  PASS  $($v.Value)" -ForegroundColor Green; $pass++ }
        else { Write-Host "  FAIL  $($v.Value): $result" -ForegroundColor Red; $fail++ }
    }

    $lbs = az network lb list -g $rg --query "[?tags.env=='$envTag'].{name:name, members:length(backendAddressPools[0].backendIPConfigurations)}" -o json | ConvertFrom-Json
    if ($lbs) {
        Write-Host ""
        Write-Host "Check 5: load balancers have members"
        foreach ($lb in $lbs) {
            if ($lb.members -gt 0) { Write-Host "  PASS  $($lb.name) has $($lb.members) member(s)" -ForegroundColor Green; $pass++ }
            else { Write-Host "  FAIL  $($lb.name) has no members" -ForegroundColor Red; $fail++ }
        }
    }

    if ($workspace -eq "pipeline") {
        Write-Host ""
        Write-Host "Check 6: Ansible key copied to the laptop"
        $keyFile = Join-Path $HOME ".ssh\$($prefix)_ansible_lab.pub"
        if (Test-Path $keyFile) { Write-Host "  PASS  $keyFile" -ForegroundColor Green; $pass++ }
        else { Write-Host "  FAIL  $keyFile not found" -ForegroundColor Red; $fail++ }
    }
}

Pop-Location
Write-Host ""
Write-Host "Result: $pass passed, $fail failed"
if ($fail -gt 0) { exit 1 }
