# Thermal Guardian - Live Log Viewer
# v1.0

$LogFile = Join-Path $PSScriptRoot "thermal_guardian_log.txt"

if (!(Test-Path $LogFile)) {
    Write-Host "Log file not found. Ensure Thermal Guardian has started at least once." -ForegroundColor Red
    Write-Host "Expected path: $LogFile"
    exit
}

Clear-Host
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "   THERMAL GUARDIAN - LIVE ACTIVITY STREAM" -ForegroundColor Cyan
Write-Host "   (Press Ctrl+C to stop viewing)" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host ""

# Tail the log file with -Wait to keep the stream alive
Get-Content $LogFile -Wait -Tail 20 | ForEach-Object {
    if ($_ -match "\[CRITICAL\]") {
        Write-Host $_ -ForegroundColor Black -BackgroundColor Cyan
    } elseif ($_ -match "\[WARN\]") {
        Write-Host $_ -ForegroundColor Yellow
    } elseif ($_ -match "\[ERROR\]") {
        Write-Host $_ -ForegroundColor Red
    } else {
        Write-Host $_ -ForegroundColor Gray
    }
}
