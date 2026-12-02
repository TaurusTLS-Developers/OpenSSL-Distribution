<#
.SYNOPSIS
    Executes an external command with configurable retries, equal delay, and per-attempt timeout.
.DESCRIPTION
    Reads defaults from environment variables (workflow env: or repository variables):
      - RETRY_MAX_ATTEMPTS    (default: 4)
      - RETRY_DELAY_SECONDS   (default: 15)
      - RETRY_TIMEOUT_SECONDS (default: 120)
.EXAMPLE
    pwsh ./scripts/common/invoke_with_retry.ps1 -Description "Install JOM via Chocolatey" -FilePath "choco" -ArgumentList @("install", "jom", "--no-progress", "-y")
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory = $true)]
    [string]$Description,

    [Parameter(Mandatory = $true)]
    [string]$FilePath,

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ArgumentList = @(),

    [int]$MaxAttempts = $(if ($env:RETRY_MAX_ATTEMPTS -match '^\d+$' -and [int]$env:RETRY_MAX_ATTEMPTS -gt 0) { [int]$env:RETRY_MAX_ATTEMPTS } else { 4 }),

    [int]$DelaySeconds = $(if ($env:RETRY_DELAY_SECONDS -match '^\d+$' -and [int]$env:RETRY_DELAY_SECONDS -ge 0) { [int]$env:RETRY_DELAY_SECONDS } else { 15 }),

    [int]$TimeoutSeconds = $(if ($env:RETRY_TIMEOUT_SECONDS -match '^\d+$' -and [int]$env:RETRY_TIMEOUT_SECONDS -gt 0) { [int]$env:RETRY_TIMEOUT_SECONDS } else { 120 })
)

$ErrorActionPreference = 'Stop'

# Resolve executable path via PATH so Start-Process works reliably with shims (.cmd, .bat, .exe)
$resolvedCmd = Get-Command $FilePath -ErrorAction SilentlyContinue | Select-Object -First 1
$effectiveFilePath = if ($resolvedCmd) { $resolvedCmd.Source } else { $FilePath }

$lastExitCode = 1

for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
    Write-Host "[RETRY] Attempt $attempt/$MaxAttempts`: $Description (timeout: ${TimeoutSeconds}s)..."

    $timedOut = $false
    $exitCode = 1

    try {
        $startParams = @{
            FilePath    = $effectiveFilePath
            NoNewWindow = $true
            PassThru    = $true
        }
        if ($ArgumentList.Count -gt 0) {
            $startParams['ArgumentList'] = $ArgumentList
        }

        $proc = Start-Process @startParams
        # Access Handle early so .NET caches ExitCode reliably after exit
        $null = $proc.Handle

        if (-not $proc.WaitForExit($TimeoutSeconds * 1000)) {
            $timedOut = $true
            $exitCode = 124
            Write-Host "[RETRY] ⚠️ Attempt $attempt/$MaxAttempts timed out after ${TimeoutSeconds}s: $Description. Terminating process tree (PID $($proc.Id))..."
            try {
                # Graceful termination of entire process tree (.NET / PowerShell 7+)
                $proc.Kill($true)
            } catch {
                try { & taskkill.exe /PID $proc.Id /T /F 2>$null | Out-Null } catch { }
            }
            try { $proc.WaitForExit(5000) | Out-Null } catch { }
        } else {
            $exitCode = $proc.ExitCode
        }
    } catch {
        $exitCode = 1
        Write-Host "[RETRY] ⚠️ Attempt $attempt/$MaxAttempts raised exception: $($_.Exception.Message)"
    }

    if ($exitCode -eq 0) {
        if ($attempt -eq 1) {
            Write-Host "[RETRY] ✅ Succeeded on attempt 1/$MaxAttempts`: $Description."
        } else {
            Write-Host "[RETRY] ✅ Recovered and succeeded on attempt $attempt/$MaxAttempts`: $Description."
        }
        exit 0
    }

    $lastExitCode = $exitCode
    if (-not $timedOut) {
        Write-Host "[RETRY] ⚠️ Attempt $attempt/$MaxAttempts failed with exit code $exitCode`: $Description."
    }

    if ($attempt -lt $MaxAttempts) {
        Write-Host "[RETRY] ⏳ Waiting ${DelaySeconds}s before attempt $($attempt + 1)/$MaxAttempts..."
        Start-Sleep -Seconds $DelaySeconds
    }
}

[Console]::Error.WriteLine("[RETRY] ❌ FATAL: $Description failed after $MaxAttempts/$MaxAttempts attempts (last exit code: $lastExitCode).")
exit $lastExitCode
