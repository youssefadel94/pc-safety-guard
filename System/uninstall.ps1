# Thermal Guardian - Uninstaller
# v1.0

$TaskName = "ThermalGuardian"
$LockFile = Join-Path $PSScriptRoot "guardian.lock"

# Check for Admin rights
$currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "CRITICAL: This uninstaller requires Administrative privileges." -ForegroundColor Red
    exit
}

Write-Host "Stopping and Removing Thermal Guardian..." -ForegroundColor Yellow

# Stop the running process if lock file exists
if (Test-Path $LockFile) {
    $pidToKill = Get-Content $LockFile -ErrorAction SilentlyContinue
    if ($pidToKill) {
        Stop-Process -Id $pidToKill -Force -ErrorAction SilentlyContinue
        Remove-Item $LockFile -Force -ErrorAction SilentlyContinue
    }
}

# Remove the scheduled task
Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue

Write-Host "Thermal Guardian has been successfully removed from your system startup." -ForegroundColor Green
Write-Host ""
Read-Host "Uninstall Complete. Press Enter to exit"
