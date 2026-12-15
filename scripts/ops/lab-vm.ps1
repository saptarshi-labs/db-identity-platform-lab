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
        $oldIp  = (Select-String -Path $tfvars -Pattern '"(.+)"').Matches[0].Groups[1].Value

        if ($newIp -eq $oldIp) {
            Write-Host "Public IP unchanged ($newIp). Nothing to update."
            continue
        }

        Write-Host "Public IP changed from $oldIp to $newIp. Updating the access rule."
        Set-Content -Path $tfvars -Value "admin_source_ip = `"$newIp`""

        $env:ARM_SUBSCRIPTION_ID = (az account show --query id -o tsv)
        Push-Location $stackPath
        terraform plan -var-file=network.tfvars -out=tfplan
        $ok = Read-Host "Apply this plan? (y/n)"
        if ($ok -eq "y") { terraform apply tfplan }
        Pop-Location
        continue
    }

    Write-Host "Invalid choice. Enter 0, 1, 2 or 3."
}
