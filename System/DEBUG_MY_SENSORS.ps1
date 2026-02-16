<#
.SYNOPSIS
    Thermal Guardian - Interactive Debugger
    Run this to see EXACTLY what is happening in the engine.
#>

$ScriptDir = $PSScriptRoot
$LogFile = Join-Path $ScriptDir "thermal_guardian_log.txt"
$LockFile = Join-Path $ScriptDir "guardian.lock"

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "       THERMAL GUARDIAN - DEBUG MODE" -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Cyan

# Check for Admin
if (!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "ERROR: Debugger MUST be run as Administrator." -ForegroundColor Red
    pause
    exit
}

# Stop the background service first to avoid lock conflicts
Write-Host "Step 1: Stopping background service..." -ForegroundColor Gray
$TaskName = "ThermalGuardian"
Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue

if (Test-Path $LockFile) {
    $pidToKill = Get-Content $LockFile -ErrorAction SilentlyContinue
    Stop-Process -Id $pidToKill -Force -ErrorAction SilentlyContinue
    Remove-Item $LockFile -Force -ErrorAction SilentlyContinue
}

Write-Host "Step 2: Performing Deep Sensor Scan..." -ForegroundColor Cyan

# Check 1: Standard ACPI (WMI)
$t1 = Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction SilentlyContinue
if ($t1) { Write-Host "[SUCCESS] ACPI (WMI): $(($t1.CurrentTemperature - 2732) / 10) C" -ForegroundColor Green }
else { Write-Host "[FAIL] ACPI (WMI) not found." -ForegroundColor DarkGray }

# Check 2: Legacy Probe
$t2 = Get-CimInstance -ClassName Win32_TemperatureProbe -ErrorAction SilentlyContinue
if ($t2 -and $t2.CurrentReading -gt 0) { Write-Host "[SUCCESS] Legacy Probe: $($t2.CurrentReading) C" -ForegroundColor Green }
else { Write-Host "[FAIL] Legacy Probe invalid or missing." -ForegroundColor DarkGray }

# Check 3: Performance Counter (Native)
# This bypasses WMI and asks Windows PerfMon directly
try {
    $t3 = Get-Counter "\Thermal Zone Information(*)\Temperature" -ErrorAction SilentlyContinue
    if ($t3) {
        $kelvin = $t3.CounterSamples[0].CookedValue
        if ($kelvin -gt 273) {
             Write-Host "[SUCCESS] PerfCounter (Native): $($kelvin - 273.15) C" -ForegroundColor Green 
        } else {
             Write-Host "[FAIL] PerfCounter returned sub-zero value ($($kelvin - 273.15) C). Sensor unreliable." -ForegroundColor Yellow 
        }
    } else {
        Write-Host "[FAIL] PerfCounter (Native) not found." -ForegroundColor DarkGray
    }
} catch { Write-Host "[FAIL] PerfCounter (Native) error accessing." -ForegroundColor DarkGray }

# Check 4: OpenHardwareMonitor
try {
    # It might be running, but we can also check for the file
    $ohmPath = Join-Path $PSScriptRoot "..\OpenHardwareMonitor\OpenHardwareMonitor.exe"
    if (Test-Path $ohmPath) {
        if (!(Get-Process OpenHardwareMonitor -ErrorAction SilentlyContinue)) {
             Write-Host "      > Launching OpenHardwareMonitor Bridge..." -ForegroundColor Yellow
             Start-Process -FilePath $ohmPath -WorkingDirectory (Split-Path $ohmPath) -WindowStyle Minimized
             Start-Sleep -Seconds 5
        }
    }
    
    $ohm = Get-CimInstance -Namespace root/OpenHardwareMonitor -ClassName Sensor -ErrorAction SilentlyContinue | Where-Object { $_.SensorType -eq 'Temperature' }
    if ($ohm) {
         $val = $ohm.Value | Measure-Object -Maximum
         Write-Host "[SUCCESS] OpenHardwareMonitor Bridge: $($val.Maximum) C" -ForegroundColor Green
    } else {
         Write-Host "[FAIL] OpenHardwareMonitor Bridge API not detected." -ForegroundColor DarkGray
    }
} catch { Write-Host "[FAIL] OpenHardwareMonitor error accessing root/OpenHardwareMonitor." -ForegroundColor DarkGray }

# Check 5: Deep WMI Search
Write-Host "      > Searching root/wmi for *Thermal* classes..." -ForegroundColor Gray
try {
    $wmiClasses = Get-CimClass -Namespace root/wmi -ErrorAction SilentlyContinue | Where-Object { $_.CimClassName -like "*Thermal*" }
    foreach ($class in $wmiClasses) {
        $data = Get-CimInstance -Namespace root/wmi -ClassName $class.CimClassName -ErrorAction SilentlyContinue
        if ($data) {
             # Try to find a property that looks like temperature
             $props = $data | Get-Member -MemberType Property | Where-Object { $_.Name -match "Temp" }
             foreach ($p in $props) {
                 $val = $data.$($p.Name)
                 if ($val -gt 2700 -and $val -lt 4000) {
                     Write-Host "[DISCOVERY] Found likely temp in $($class.Name).$($p.Name): $(($val - 2732)/10) C" -ForegroundColor Cyan
                 } elseif ($val -gt 20 -and $val -lt 120) {
                     Write-Host "[DISCOVERY] Found likely temp in $($class.Name).$($p.Name): $val C" -ForegroundColor Cyan
                 }
             }
        }
    }
} catch {}

Write-Host ""
Write-Host "Step 3: Starting Engine in Console Mode..." -ForegroundColor Gray
Write-Host "(Press Ctrl+C to stop)" -ForegroundColor White 
Write-Host "----------------------------------------------------"

try {
    # Run the actual script logic but non-silently
    # Note: We use Invoke-Expression or & to run it in the current scope so we see output
    & "$ScriptDir\thermal_guardian.ps1"
} catch {
    Write-Host "CRITICAL ERROR: The Thermal Guardian script crashed!" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor Yellow
} finally {
    Write-Host ""
    Write-Host "Debugger Session Ended." -ForegroundColor Cyan
    Write-Host ""
    
    # Offer to restart protection since we stopped it at the beginning
    $restart = Read-Host "Restart background protection? (Y/N) [Y]"
    if ($restart -ne 'N') {
        try {
            Start-ScheduledTask -TaskName $TaskName -ErrorAction Stop
            Write-Host "Protection restarted successfully." -ForegroundColor Green
        } catch {
            Write-Host "Could not restart. Use the Menu -> [1] to reinstall." -ForegroundColor Yellow
        }
    }
    Read-Host "Press Enter to close this window..."
}
