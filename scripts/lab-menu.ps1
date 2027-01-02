# Lab menu: pick a step, it runs the right script, logs everything and shows the fix when it fails

$root = Split-Path $PSScriptRoot -Parent
Set-Location $root

# Summary log, one per day; each run also gets its own detail log
$logDir = Join-Path $root "logs"
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$logFile = Join-Path $logDir ("lab-menu-" + (Get-Date -Format "yyyy-MM-dd") + ".log")

function Write-Log($text) {
    Add-Content -Path $logFile -Value ((Get-Date -Format "yyyy-MM-dd HH:mm:ss") + "  " + $text)
}

# Scripts
$deploy = "scripts\ops\lab-deploy.ps1"
$vm     = "scripts\ops\lab-vm.ps1"
$check  = "scripts\ops\validate-apply.ps1"
$gone   = "scripts\ops\validate-destroy.ps1"

# Steps: number, group, name, script, values passed to it, answers to give
$steps = @(
    [pscustomobject]@{ Key = "1"; Group = "Setup"; Name = "Set up the workstation"; Script = "scripts\setup\setup-workstation.ps1"; Args = @()
        Answers = @("SSH key: 1 for a new key or 2 for an existing one, then the key number",
                    "Name prefix: Enter to keep it, or 3 to 6 small letters, for example dipl",
                    "Project name: Enter",
                    "Subscription name: Enter to keep the current one") }
    [pscustomobject]@{ Key = "2"; Group = "Setup"; Name = "Create the Terraform state storage"; Script = "scripts\setup\create-tfstate.ps1"; Args = @()
        Answers = @("New or existing storage: 1", "Azure region: Enter",
                    "Storage account name: Enter to keep the suggested one. Note it down, option 3 asks for it",
                    "Resource group: Enter") }
    [pscustomobject]@{ Key = "3"; Group = "Setup"; Name = "Check the state storage"; Script = "scripts\setup\validate-tfstate.ps1"; Args = @()
        Answers = @("Resource group: Enter", "Storage account name: Enter (the one from option 2)", "Container name: Enter",
                    "Then compare each value with the expected one shown above it") }

    [pscustomobject]@{ Key = "4"; Group = "Build"; Name = "Build the network"; Script = $deploy; Args = @("-Action", "1", "-Stack", "network")
        Answers = @("network.tfvars exists: Enter to keep it",
                    "First time, or if you typed new: Enter for each setting, Include the DR region?: n (y only if you use DR)",
                    "DNS servers: Enter (after option 9, type 10.20.3.10 here instead)",
                    "Apply this plan?: y") }
    [pscustomobject]@{ Key = "5"; Group = "Build"; Name = "Build the Pipeline VM"; Script = $deploy; Args = @("-Action", "1", "-Stack", "environments", "-Workspace", "pipeline")
        Answers = @("Settings: Enter", "Apply this plan?: y") }
    [pscustomobject]@{ Key = "6"; Group = "Build"; Name = "Build the domain controller"; Script = $deploy; Args = @("-Action", "1", "-Stack", "environments", "-Workspace", "identity")
        Answers = @("Settings: Enter", "Windows admin password (twice): same as vault_ad_admin_password", "Apply this plan?: y") }
    [pscustomobject]@{ Key = "7"; Group = "Build"; Name = "Build the Dev server"; Script = $deploy; Args = @("-Action", "1", "-Stack", "environments", "-Workspace", "dev")
        Answers = @("Settings: Enter", "Apply this plan?: y") }
    [pscustomobject]@{ Key = "8"; Group = "Build"; Name = "Build UAT"; Script = $deploy; Args = @("-Action", "1", "-Stack", "environments", "-Workspace", "uat")
        Answers = @("Settings: Enter", "Include the DR database nodes?: n (y only if the network has the DR region)", "Apply this plan?: y") }
    [pscustomobject]@{ Key = "9"; Group = "Build"; Name = "Point DNS to the domain controller"; Script = $deploy; Args = @("-Action", "1", "-Stack", "network")
        Answers = @("network.tfvars exists: new", "Network settings: Enter for each",
                    "Include the DR region?: the same answer as when you built the network, or the DR region is removed",
                    "DNS servers: 10.20.3.10",
                    "Apply this plan?: y, after checking the plan only changes DNS servers") }

    [pscustomobject]@{ Key = "10"; Group = "Day to day"; Name = "Start VMs"; Script = $vm; Args = @("-Choice", "1")
        Answers = @("Resource group: its number", "VMs: numbers from the list, or all", "Start the domain controller first") }
    [pscustomobject]@{ Key = "11"; Group = "Day to day"; Name = "Stop VMs"; Script = $vm; Args = @("-Choice", "0")
        Answers = @("Resource group: its number", "VMs: numbers from the list, or all") }
    [pscustomobject]@{ Key = "12"; Group = "Day to day"; Name = "Fix my IP"; Script = $vm; Args = @("-Choice", "2")
        Answers = @("Apply this plan?: y") }
    [pscustomobject]@{ Key = "13"; Group = "Day to day"; Name = "Check a build"; Script = $check; Args = @()
        Answers = @("Stack: 1 = network, 2 = environments", "Workspace: 1 = pipeline, 2 = identity, 3 = dev, 4 = uat") }

    [pscustomobject]@{ Key = "14"; Group = "Remove"; Name = "Remove an environment"; Script = $deploy; Args = @("-Action", "2", "-Stack", "environments")
        Answers = @("Workspace: 1 = pipeline, 2 = identity, 3 = dev, 4 = uat. Remove in order: 4, 3, 2, 1",
                    "Windows admin password (identity only): same as when built",
                    "Type yes to delete these: yes", "Leftovers found: delete") }
    [pscustomobject]@{ Key = "15"; Group = "Remove"; Name = "Remove the network"; Script = $deploy; Args = @("-Action", "2", "-Stack", "network")
        Answers = @("Type yes to delete these: yes", "Leftovers found: delete", "Delete NetworkWatcherRG?: 0 keep or 1 delete") }
    [pscustomobject]@{ Key = "16"; Group = "Remove"; Name = "Check a removal"; Script = $gone; Args = @()
        Answers = @("Stack: 1 = network, 2 = environments", "Workspace: 1 = pipeline, 2 = identity, 3 = dev, 4 = uat (the one you removed)",
                    "Leftovers found: delete, then choose 16 again to confirm") }
    [pscustomobject]@{ Key = "17"; Group = "Remove"; Name = "Remove the state storage"; Script = "scripts\setup\delete-tfstate.ps1"; Args = @()
        Answers = @("Resource group: Enter", "Type delete to continue: delete") }
)

# Known errors and their fix, most specific first. {N} = the option that failed
$rules = @(
    @{ P = 'Error acquiring the state lock';                      H = 'A run was cut off and left a lock. In the stack folder run: terraform force-unlock LOCKID (only when nothing else is running), then choose {N} again.' }
    @{ P = 'common\.tfvars not found';                            H = 'The workstation is not set up. Choose 1 first.' }
    @{ P = "Please run 'az login'|AADSTS|InteractionRequired";    H = 'Your Azure sign-in expired. Run az login, then choose {N} again.' }
    @{ P = 'Public key not found|Failed at: create SSH key';      H = 'The SSH key was not found. Choose 1 again and pick a key that exists.' }
    @{ P = 'Failed at: get public IP';                            H = 'Could not get your public IP. Check the internet connection, then choose {N} again.' }
    @{ P = 'subscription not found';                              H = 'That subscription name was not found. Choose 1 again and type it as listed.' }
    @{ P = 'StorageAccountAlreadyTaken|already taken';            H = 'That storage account name is taken. Choose 2 again with another name.' }
    @{ P = 'Failed at: create container';                         H = 'The access role needs a few minutes. Wait 2 minutes, then choose 2 again with the same storage account name.' }
    @{ P = 'Network is not built yet';                            H = 'The network is not built. Choose 4 first.' }
    @{ P = 'Nothing is built in \S+ yet';                         H = 'Nothing is built there yet, so there is nothing to check. Build it first with its option.' }
    @{ P = 'No resource groups found|No VMs found';               H = 'Nothing is built yet, so there are no VMs. Build them first (options 4 to 8).' }
    @{ P = 'Not a valid number|No VMs selected';                  H = 'That number was not in the list. Choose {N} again and pick from the list.' }
    @{ P = 'Failed at: (stop|start) ';                            H = 'Azure could not stop or start a VM. Wait 2 minutes, then choose {N} again.' }
    @{ P = 'Storage account .+ not found in';                     H = 'The state storage does not exist, or the name is wrong. Choose 2 to create it, then 3.' }
    @{ P = 'Resource group [\w-]+ not found\.';                       H = 'That resource group does not exist, so there is nothing to delete.' }
    @{ P = 'Failed at: init';                                     H = 'Terraform could not reach the state storage. Choose 2, then 3, then {N} again.' }
    @{ P = 'Passwords do not match';                              H = 'The two passwords were different. Choose {N} again and type the same password twice.' }
    @{ P = 'PasswordNotComplex|password .*(complex|requirement)'; H = 'Azure rejected the password. Use 12 or more characters with three of: capitals, small letters, numbers, symbols. Choose {N} again.' }
    @{ P = 'QuotaExceeded|exceeding approved|quota';              H = 'Not enough vCPU quota in the region. Ask Azure for more, or choose {N} again, type new at Settings and pick smaller sizes.' }
    @{ P = 'SkuNotAvailable|not available in location';           H = 'That VM size is not available in this region or zone. Choose {N} again, type new at Settings and pick another size.' }
    @{ P = 'These VMs and their parts still exist';               H = 'Environments still exist. Choose 14 for each workspace first, then 15.' }
    @{ P = 'Workspace not found';                                 H = 'Nothing is built in that workspace, or the name is wrong. Check the name and choose {N} again.' }
    @{ P = 'tfvars not found';                                    H = 'The settings file is missing. Choose {N} again and answer the settings questions.' }
    @{ P = 'no file exists at[\s\S]*ansible_lab\.pub';            H = 'The Pipeline VM''s Ansible key is not on the laptop yet. Build the Pipeline VM first (5), it copies the key.' }
    @{ P = 'Invalid index[\s\S]{0,400}uat-db-dr|uat-db-dr[\s\S]{0,200}not found';                                       H = 'DR nodes were chosen, but the network has no DR region. Choose 4, type new, answer y to DR, then {N} again.' }
    @{ P = 'not found[\s\S]*Failed at: plan|ResourceGroupNotFound'; H = 'The network is not built. Choose 4 first, then {N} again.' }
    @{ P = 'already exists - to be managed via Terraform';                                    H = 'Azure has a resource Terraform did not record. Delete it in Azure (its name is in the error), then choose {N} again.' }
    @{ P = 'FAIL\s+rule allows';                                  H = 'Your public IP changed. Choose 12, then 13 to check again.' }
    @{ P = 'Failed at: first-boot setup|Failed at: copy Ansible key|Connection timed out|Permission denied \(publickey\)'; H = 'Could not reach the Pipeline VM over SSH. Your IP may have changed. Choose 12, then {N} again.' }
    @{ P = 'FAIL\s+\S+ is VM (deallocated|stopped)';              H = 'A VM is stopped. Choose 10 to start it, then 13.' }
    @{ P = 'FAIL\s+\S+: .*status: error';                         H = 'First-boot setup failed on a VM. Look at /var/log/cloud-init-output.log on it, fix, then build it again.' }
    @{ P = 'FAIL\s+\S+: ';                                        H = 'First-boot setup is still running. Wait 5 minutes, then choose 13.' }
    @{ P = 'Terraform still tracks';                              H = 'Terraform still tracks resources. Choose the remove option again.' }
    @{ P = 'FAIL\s+still exists';                                 H = 'Some resources were left behind. Choose 16 and type delete to clean them up.' }
    @{ P = 'admin_password,admin_username. must be specified';    H = 'The Windows admin password was not given. Choose {N} again and type it when asked.' }
    @{ P = 'FAIL\s+terraform plan returned an error';             H = 'Terraform plan hit an error during check 1. The red error above it says why.' }
    @{ P = 'FAIL\s+differences found';                           H = 'Azure no longer matches the code. Build it again with its option to bring it back in line.' }
    @{ P = 'Failed at: checks';                                   H = 'The build ran but a check failed. The FAIL line in the detail log says which one.' }
)

$lastFail = @{}
Write-Log "Menu started by $env:USERNAME"

while ($true) {
    # Menu
    Write-Host ""
    Write-Host "==== db-identity-platform-lab ====" -ForegroundColor Cyan
    $group = ""
    foreach ($s in $steps) {
        if ($s.Group -ne $group) {
            $group = $s.Group
            Write-Host ""
            Write-Host $group -ForegroundColor Yellow
        }
        Write-Host ("  {0,2}. {1}" -f $s.Key, $s.Name)
    }
    Write-Host ""
    Write-Host "   0. Exit"
    Write-Host ""

    $choice = (Read-Host "Choose an option").Trim()
    Write-Log "Chose: $choice"

    if ($choice -eq "0") {
        Write-Log "Menu closed"
        Write-Host "Log file: $logFile"
        break
    }

    $step = $steps | Where-Object { $_.Key -eq $choice }
    if (-not $step) {
        Write-Host "Not an option, try again." -ForegroundColor Red
        Write-Log "Not an option: $choice"
        continue
    }

    # What to type
    Write-Host ""
    Write-Host $step.Name -ForegroundColor Cyan
    Write-Host "When asked, type:"
    foreach ($a in $step.Answers) { Write-Host "  - $a" }
    Write-Host ""
    $go = Read-Host "Start? y or n [y]"
    if ($go -eq "n") {
        Write-Log "Skipped: $($step.Name)"
        continue
    }

    # Pick up the subscription saved by option 1
    $sub = [Environment]::GetEnvironmentVariable("ARM_SUBSCRIPTION_ID", "User")
    if ($sub) { $env:ARM_SUBSCRIPTION_ID = $sub }

    # Detail log for this run; the script records into it
    $slug   = ($step.Name.ToLower() -replace '[^a-z0-9]+', '-').Trim('-')
    $detail = Join-Path $logDir ((Get-Date -Format "yyyy-MM-dd_HHmmss") + "_" + $slug + ".log")
    $env:LAB_DETAIL_LOG = $detail

    # Run
    Write-Log "Started: $($step.Name)"
    $start = Get-Date
    $runArgs = $step.Args
    try {
        & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root $step.Script) @runArgs
        $code = $LASTEXITCODE
    }
    catch {
        Write-Host $_ -ForegroundColor Red
        $code = 1
    }
    Remove-Item Env:LAB_DETAIL_LOG -ErrorAction SilentlyContinue
    $mins = [math]::Round(((Get-Date) - $start).TotalMinutes, 1)
    $detailNote = if (Test-Path $detail) { " Detail log: $(Split-Path $detail -Leaf)" } else { "" }

    # Result
    Write-Host ""
    if ($code -eq 0) {
        Write-Host "$($step.Name): finished OK." -ForegroundColor Green
        Write-Log "Finished OK: $($step.Name), $mins min.$detailNote"
        $lastFail.Remove($step.Key)
    }
    elseif ($code -eq 2) {
        # Exit code 2: you answered no at a confirm question
        Write-Host "$($step.Name): stopped by you, nothing changed." -ForegroundColor Yellow
        Write-Log "Stopped: $($step.Name), nothing changed, $mins min.$detailNote"
    }
    else {
        Write-Host "$($step.Name): failed (exit code $code)." -ForegroundColor Red

        # Find the one fix that matches the error
        $reason = ""
        if (Test-Path $detail) {
            $text = Get-Content $detail -Raw
            foreach ($r in $rules) {
                if ($text -match $r.P) {
                    $reason = $r.H -replace '\{N\}', $step.Key
                    if ($r.P -like '*state lock*' -and $text -match 'ID:\s+([0-9a-fA-F-]{36})') { $reason = $reason -replace 'LOCKID', $Matches[1] }
                    break
                }
            }
            if (-not $reason -and $text -match 'Failed at: (.+)') { $reason = "Stopped at: $($Matches[1].Trim()). The error just above it in the detail log is the cause." }
            if (-not $reason) { $reason = "No known cause found. Read the red error above, or the detail log." }
        }
        if (-not $reason) { $reason = "Read the red error above. This script does not write a detail log yet." }

        Write-Host ""
        Write-Host "What to do: $reason" -ForegroundColor Yellow
        if ($lastFail[$step.Key] -eq $reason) {
            Write-Host "Same error as last time. Open the detail log and share the error lines." -ForegroundColor Yellow
        }
        $lastFail[$step.Key] = $reason
        Write-Log "Failed: $($step.Name), exit code $code, $mins min. Fix: $reason$detailNote"
    }
    if (Test-Path $detail) { Write-Host "Detail log: $detail" }

    Read-Host "Press Enter to go back to the menu" | Out-Null
}
