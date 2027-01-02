# Shared logging for the lab scripts: dot-source it at the top of a script

# Only when the menu asked for a detail log
if ($env:LAB_DETAIL_LOG) {
    if (-not $global:labLogOn) {
        Start-Transcript -Path $env:LAB_DETAIL_LOG -Append | Out-Null
        $global:labLogOn = $true
    }

    # Same as Read-Host, but also writes the question and answer so the log has them
    function Read-Host {
        param([Parameter(Position = 0)][string]$Prompt, [switch]$AsSecureString)
        if ($AsSecureString) {
            $answer = Microsoft.PowerShell.Utility\Read-Host -Prompt $Prompt -AsSecureString
            Write-Host "  > $Prompt : (hidden)" -ForegroundColor DarkGray
        }
        else {
            $answer = Microsoft.PowerShell.Utility\Read-Host -Prompt $Prompt
            $shown  = if ($answer) { $answer } else { "(Enter)" }
            Write-Host "  > $Prompt : $shown" -ForegroundColor DarkGray
        }
        return $answer
    }
}

# Run a tool through PowerShell, so its output also lands in the log
function Invoke-Tool {
    $exe, $rest = $args
    # Read the tool's output as UTF-8, so line characters show properly
    $oldEncoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    & $exe @rest 2>&1 | ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } } | Out-Host
    $code = $LASTEXITCODE
    [Console]::OutputEncoding = $oldEncoding
    $global:LASTEXITCODE = $code
}
