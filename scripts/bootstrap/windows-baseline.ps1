# Sets up a Windows Server VM for the lab
param(
    [Parameter(Mandatory = $true)]
    [string]$AuthorizedKeys
)
$ErrorActionPreference = 'Stop'

# OpenSSH server
$capability = Get-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0
if ($capability.State -ne 'Installed') {
    Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0 | Out-Null
}
Set-Service -Name sshd -StartupType Automatic
Start-Service -Name sshd

# Firewall rule for SSH
if (Get-NetFirewallRule -Name OpenSSH-Server-In-TCP -ErrorAction SilentlyContinue) {
    Enable-NetFirewallRule -Name OpenSSH-Server-In-TCP
}
else {
    New-NetFirewallRule -Name OpenSSH-Server-In-TCP -DisplayName 'OpenSSH Server' -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 | Out-Null
}

# Keys allowed to log in as an administrator
$keyFile = 'C:\ProgramData\ssh\administrators_authorized_keys'
$keys = $AuthorizedKeys -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
Set-Content -Path $keyFile -Value $keys -Encoding ascii
icacls $keyFile /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null

# PowerShell as the default shell for SSH
New-ItemProperty -Path HKLM:\SOFTWARE\OpenSSH -Name DefaultShell -Value 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -PropertyType String -Force | Out-Null

# Time zone
Set-TimeZone -Id 'UTC'

Write-Output "Windows baseline done: OpenSSH running, $($keys.Count) key(s) allowed, time zone UTC"
