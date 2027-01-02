# Purpose: stop or start lab VMs (Linux or Windows), and update the laptop IP in the access rule.

param([string]$Choice = "")

# Logging for the menu's detail log, and Invoke-Tool
. "$PSScriptRoot\..\lib\lab-log.ps1"

$stackPath = "$PSScriptRoot\..\..\terraform\stacks\network"
$common    = "$PSScriptRoot\..\..\terraform\common.tfvars"

if (-not (Test-Path $common)) {
    Write-Host "terraform\common.tfvars not found. Run setup-workstation.ps1 first." -ForegroundColor Red
    exit 1
}
$project = (Select-String -Path $common -Pattern '^\s*project\s*=\s*"(.+)"').Matches[0].Groups[1].Value

# From the menu: run the given choice once, then exit
$once    = $Choice -ne ""
$failed  = $false
$skipped = $false

while ($true) {
    if ($once) { $action = $Choice }
    else {
        Write-Host ""
        Write-Host "Stop VM = 0; Start VM = 1; Source IP update = 2; Exit = 3"
        $action = Read-Host "Enter your choice"
    }

    if ($action -eq "3") {
        Write-Host "Exiting."
        break
    }

    if ($action -eq "0" -or $action -eq "1") {
        # Pick a resource group
        $groups = @(az group list --query "[?tags.project=='$project'].name" -o tsv)
        if ($groups.Count -eq 0) {
            Write-Host "No resource groups found for project $project." -ForegroundColor Yellow
            $failed = $true
        }
        else {
            Write-Host ""
            Write-Host "Resource groups:"
            for ($i = 0; $i -lt $groups.Count; $i++) { Write-Host "  $($i + 1). $($groups[$i])" }
            $g  = Read-Host "Select a resource group"
            $rg = $null
            if ($g -match '^\d+$' -and [int]$g -ge 1 -and [int]$g -le $groups.Count) { $rg = $groups[[int]$g - 1] }

            if (-not $rg) {
                Write-Host "Not a valid number: $g" -ForegroundColor Red
                $failed = $true
            }
            else {
                # Pick the VMs (convert first, then make the list, so each VM is its own entry)
                $json   = az vm list -g $rg -d --query "[].{name:name, state:powerState}" -o json | Out-String
                $parsed = ConvertFrom-Json $json
                $vmList = @($parsed)
                if ($vmList.Count -eq 0) {
                    Write-Host "No VMs found in $rg." -ForegroundColor Yellow
                    $failed = $true
                }
                else {
                    Write-Host ""
                    Write-Host "VMs in ${rg}:"
                    for ($i = 0; $i -lt $vmList.Count; $i++) { Write-Host "  $($i + 1). $($vmList[$i].name)   ($($vmList[$i].state))" }
                    $pick = Read-Host "Select VMs (numbers separated by commas, or all)"

                    if ($pick -eq "all") {
                        $vms = $vmList | ForEach-Object { $_.name }
                    }
                    else {
                        $vms = foreach ($n in ($pick -split ",")) {
                            $n = $n.Trim()
                            if ($n -match '^\d+$' -and [int]$n -ge 1 -and [int]$n -le $vmList.Count) { $vmList[[int]$n - 1].name }
                            else { Write-Host "Skipping $n, not in the list." -ForegroundColor Yellow }
                        }
                    }

                    if (-not $vms) {
                        Write-Host "No VMs selected." -ForegroundColor Red
                        $failed = $true
                    }

                    foreach ($vm in $vms) {
                        if ($action -eq "0") {
                            Write-Host "Stopping $vm ..."
                            Invoke-Tool az vm deallocate -g $rg -n $vm --output none
                            if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: stop $vm" -ForegroundColor Red; $failed = $true }
                        }
                        else {
                            Write-Host "Starting $vm ..."
                            Invoke-Tool az vm start -g $rg -n $vm --output none
                            if ($LASTEXITCODE -ne 0) { Write-Host "Failed at: start $vm" -ForegroundColor Red; $failed = $true }
                        }
                        $status = az vm show -g $rg -n $vm -d --query powerState -o tsv
                        Write-Host "$vm : $status"
                    }
                }
            }
        }
    }
    elseif ($action -eq "2") {
        $tfvars = "$stackPath\terraform.tfvars"
        $newIp  = Invoke-RestMethod https://api.ipify.org -ErrorAction SilentlyContinue

        if (-not $newIp) {
            Write-Host "Failed at: get public IP. Check the internet connection." -ForegroundColor Red
            $failed = $true
        }
        else {
            Push-Location $stackPath

            # Keep Terraform's error text, to tell "storage unreachable" from "network not built"
            $out = terraform output -raw resource_group_name 2>&1 | ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } }
            $rg  = if ($LASTEXITCODE -eq 0) { "$out".Trim() } else { "" }

            if (-not $rg) {
                if ("$out" -match 'Failed to load state|no such host') {
                    Write-Host ($out -join "`n")
                    Write-Host "Failed at: init. The Terraform state storage is not reachable." -ForegroundColor Red
                }
                else {
                    Write-Host "Network is not built yet. Nothing to update." -ForegroundColor Yellow
                }
                $failed = $true
            }
            else {
                $ruleIp = az network nsg list -g $rg --query "[].securityRules[?name=='admin-access'].sourceAddressPrefix[]" -o tsv
                $ruleIp = "$ruleIp" -replace "/32", ""

                if ($newIp -eq $ruleIp) {
                    Set-Content -Path $tfvars -Value "admin_source_ip = `"$newIp`""
                    Write-Host "Public IP unchanged ($newIp). Nothing to update."
                }
                else {
                    Write-Host "Public IP changed from $ruleIp to $newIp. Updating the access rule."
                    Invoke-Tool terraform plan -no-color "-var-file=$common" "-var-file=network.tfvars" "-var=admin_source_ip=$newIp" "-out=tfplan"
                    if ($LASTEXITCODE -ne 0) {
                        Write-Host "Failed at: plan. Nothing changed." -ForegroundColor Red
                        $failed = $true
                    }
                    else {
                        $ok = Read-Host "Apply this plan? (y/n)"
                        if ($ok -eq "y" -or $ok -eq "yes") {
                            Invoke-Tool terraform apply -no-color tfplan
                            if ($LASTEXITCODE -eq 0) {
                                Set-Content -Path $tfvars -Value "admin_source_ip = `"$newIp`""
                                Write-Host "Access rule and terraform.tfvars updated to $newIp." -ForegroundColor Green
                            }
                            else {
                                Write-Host "Failed at: apply. terraform.tfvars not changed." -ForegroundColor Red
                                $failed = $true
                            }
                        }
                        else {
                            Write-Host "Apply skipped. Nothing changed." -ForegroundColor Yellow
                            $skipped = $true
                        }
                    }
                }
            }
            Pop-Location
        }
    }
    else {
        Write-Host "Invalid choice. Enter 0, 1, 2 or 3."
        if ($once) { $failed = $true }
    }

    if ($once) { break }
}

# 1 = something failed, 2 = you answered no, nothing changed
if ($failed) { exit 1 }
if ($skipped) { exit 2 }
