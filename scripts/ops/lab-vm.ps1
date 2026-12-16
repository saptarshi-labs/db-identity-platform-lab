# Purpose: stop or start lab VMs (Linux or Windows), and update the laptop IP in the access rule.

$stackPath = "$PSScriptRoot\..\..\terraform\stacks\network"

while ($true) {
    Write-Host ""
    Write-Host "Stop VM = 0; Start VM = 1; Source IP update = 2; Exit = 3"
    $choice = Read-Host "Enter your choice"

    if ($choice -eq "3") {
        Write-Host "Exiting."
        break
    }

    if ($choice -eq "0" -or $choice -eq "1") {
        $rg  = Read-Host "Resource group name"
        $vms = (Read-Host "VM name(s), separated by commas") -split "," | ForEach-Object { $_.Trim() }

        foreach ($vm in $vms) {
            if ($choice -eq "0") {
                Write-Host "Stopping $vm ..."
                az vm deallocate -g $rg -n $vm
            }
            else {
                Write-Host "Starting $vm ..."
                az vm start -g $rg -n $vm
            }
            $status = az vm show -g $rg -n $vm -d --query powerState -o tsv
            Write-Host "$vm : $status"
        }
        continue
    }

    if ($choice -eq "2") {
        $tfvars = "$stackPath\terraform.tfvars"
        $newIp  = Invoke-RestMethod https://api.ipify.org

        Push-Location $stackPath
        $rg = terraform output -raw resource_group_name 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $rg) {
            Write-Host "Network is not built yet. Nothing to update." -ForegroundColor Yellow
            Pop-Location
            continue
        }

        $ruleIp = az network nsg list -g $rg --query "[].securityRules[?name=='admin-access'].sourceAddressPrefix[]" -o tsv
        $ruleIp = "$ruleIp" -replace "/32", ""

        if ($newIp -eq $ruleIp) {
            Set-Content -Path $tfvars -Value "admin_source_ip = `"$newIp`""
            Write-Host "Public IP unchanged ($newIp). Nothing to update."
            Pop-Location
            continue
        }

        Write-Host "Public IP changed from $ruleIp to $newIp. Updating the access rule."
        terraform plan "-var-file=network.tfvars" "-var=admin_source_ip=$newIp" "-out=tfplan"
        if ($LASTEXITCODE -ne 0) {
            Write-Host "Plan failed. Nothing changed." -ForegroundColor Red
            Pop-Location
            continue
        }

        $ok = Read-Host "Apply this plan? (y/n)"
        if ($ok -eq "y" -or $ok -eq "yes") {
            terraform apply tfplan
            if ($LASTEXITCODE -eq 0) {
                Set-Content -Path $tfvars -Value "admin_source_ip = `"$newIp`""
                Write-Host "Access rule and terraform.tfvars updated to $newIp." -ForegroundColor Green
            } else {
                Write-Host "Apply failed. terraform.tfvars not changed." -ForegroundColor Red
            }
        } else {
            Write-Host "Apply skipped. Nothing changed."
        }
        Pop-Location
        continue
    }

    Write-Host "Invalid choice. Enter 0, 1, 2 or 3."
}
