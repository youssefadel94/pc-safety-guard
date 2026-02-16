# Thermal Guardian - Automatic Installer
# v1.0

$TaskName = "ThermalGuardian"
$ScriptDir = $PSScriptRoot
$LauncherPath = Join-Path $ScriptDir "start_silent.vbs"
$LogFile = Join-Path $ScriptDir "thermal_guardian_log.txt"

# Check for Admin rights
$currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "CRITICAL: This installer requires Administrative privileges." -ForegroundColor Red
    Write-Host "Please right-click this file and 'Run with PowerShell' as Administrator."
    exit
}

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "        THERMAL GUARDIAN INSTALLER" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan

# Define the action (using wscript to run the vbs silently)
$action = New-ScheduledTaskAction -Execute "wscript.exe" -Argument "`"$LauncherPath`""

# Define the trigger (at logon)
$trigger = New-ScheduledTaskTrigger -AtLogOn

# Define settings (dynamically get current user to avoid prompts)
$CurrentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$principal = New-ScheduledTaskPrincipal -UserId $CurrentUser -LogonType Interactive -RunLevel Highest

# Combine into a task object
$task = New-ScheduledTask -Action $action -Trigger $trigger -Principal $principal -Description "Protects hardware from overheating by monitoring CPU temperature."

# Register the task (overwrite if exists)
Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue

# CRITICAL: Force stop any existing instance so the new one can start cleanly
$LockFile = Join-Path $ScriptDir "guardian.lock"
if (Test-Path $LockFile) {
    try {
        $pidToKill = Get-Content $LockFile -ErrorAction SilentlyContinue
        if ($pidToKill -and (Get-Process -Id $pidToKill -ErrorAction SilentlyContinue)) {
            Stop-Process -Id $pidToKill -Force -ErrorAction SilentlyContinue
        }
        Remove-Item $LockFile -Force -ErrorAction SilentlyContinue
    } catch {}
}

Register-ScheduledTask -TaskName $TaskName -InputObject $task

# New: Create log file immediately so viewer doesn't error
if (!(Test-Path $LogFile)) {
    " " | Out-File $LogFile -Encoding UTF8
}

# New: Start the task immediately so it begins protecting and logging
try {
    Start-ScheduledTask -TaskName $TaskName -ErrorAction Stop
} catch {
    Write-Host "WARNING: Failed to start task immediately: $($_.Exception.Message)" -ForegroundColor Yellow
}

Write-Host ""
Write-Host "SUCCESS: Thermal Guardian has been installed and STARTED." -ForegroundColor Green
Write-Host "It is now running in the background." -ForegroundColor Green
Write-Host ""
Write-Host "You can monitor live activity using the Menu -> [2] View Live Log." -ForegroundColor Yellow
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host ""
Read-Host "Installation Complete. Press Enter to exit"
