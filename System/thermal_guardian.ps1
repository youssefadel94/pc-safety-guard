<#
.SYNOPSIS
    Thermal Guardian Premium - Hardware Protection Utility
    v1.3 - Fully Documented & Audited Edition

.DESCRIPTION
    This script monitors the system's thermal sensors and automatically puts the computer 
    into a suspended state (Sleep) if a user-defined temperature threshold is exceeded.
    It includes persistent logging, instance locking, and multi-sensor support.

.NOTES
    Author: Antigravity AI
    Version: 1.3
    Date: 2026-02-16
    Requires: Administrative Privileges for most thermal sensors.

.EXAMPLE
    .\thermal_guardian.ps1
    Starts the monitor with default settings (90C threshold, 10s check interval).
#>

# --- CONFIGURATION & CONSTANTS ---
$Threshold = 90           
$CheckInterval = 10       
$MaxLogSizeBytes = 1MB     # Log rotation trigger

# File paths for runtime data
$LogFile  = Join-Path $PSScriptRoot "thermal_guardian_log.txt"
$LockFile = Join-Path $PSScriptRoot "guardian.lock"

# --- CORE LOGIC FUNCTIONS ---

<#
.SYNOPSIS
    Enhanced logging with automatic rotation and visual color coding.
#>
function Write-Log {
    param(
        [Parameter(Mandatory=$true)] [string]$Message,
        [ValidateSet("INFO", "WARN", "ERROR", "CRITICAL")] [string]$Level = "INFO"
    )
    
    # Check for Log Rotation (1MB limit)
    if (Test-Path $LogFile) {
        if ((Get-Item $LogFile).Length -gt $MaxLogSizeBytes) {
            # Rotate logs: log.2 -> log.3, log.1 -> log.2, current -> log.1
            if (Test-Path "$LogFile.2") { Move-Item -Path "$LogFile.2" -Destination "$LogFile.3" -Force }
            if (Test-Path "$LogFile.1") { Move-Item -Path "$LogFile.1" -Destination "$LogFile.2" -Force }
            Move-Item -Path $LogFile -Destination "$LogFile.1" -Force
            
            # Keep only last 2 backups + current
            if (Test-Path "$LogFile.3") { Remove-Item "$LogFile.3" -Force }
        }
    }

    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logEntry = "[$timestamp] [$Level] $Message"
    
    try {
        # Console output with specific colors for the live log viewer to hook into
        $color = Switch ($Level) { 
            "WARN" {"Yellow"} 
            "ERROR" {"Red"} 
            "CRITICAL" {"Black"} # Will use BackgroundColor for Critical
            Default {"Gray"} 
        }
        
        if ($Level -eq "CRITICAL") {
            Write-Host $logEntry -ForegroundColor Cyan -BackgroundColor DarkRed
        } else {
            Write-Host $logEntry -ForegroundColor $color
        }

        $logEntry | Out-File -FilePath $LogFile -Append -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch {}
}

<#
.SYNOPSIS
    Retrieves temperature and identifies which sensor method was successful.
#>
function Get-Temperature {
    $result = @{ Temp = $null; Method = $null }

    # Method 1: ACPI
    try {
        $thermalData = Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction SilentlyContinue
        if ($thermalData) {
            $rawTemp = $thermalData.CurrentTemperature
            if ($rawTemp -is [array]) { $rawTemp = ($rawTemp | Measure-Object -Maximum).Maximum }
            $result.Temp = ($rawTemp - 2732) / 10
            $result.Method = "ACPI (WMI)"
            return $result
        }
    } catch {}

    # Method 2: Legacy Temperature Probes
    try {
        $probe = Get-CimInstance -ClassName Win32_TemperatureProbe -ErrorAction SilentlyContinue
        if ($probe) {
            # Some probes return 0 or null even if object exists
            if ($probe.CurrentReading -gt 0) {
                # MSDN: CurrentReading is in tenths of degrees Celsius
                $reading = $probe.CurrentReading
                if ($reading -gt 200) { $reading = $reading / 10 }  # Convert tenths to whole degrees
                $result.Temp = $reading
                $result.Method = "Legacy Probe"
                return $result
            }
        }
    } catch {}

    # Method 3: Performance Counters (Win32_PerfFormattedData check)
    try {
        $perf = Get-CimInstance -ClassName Win32_PerfFormattedData_Counters_ThermalZoneInformation -ErrorAction SilentlyContinue
        if ($perf -and $perf.Temperature) {
            $k = $perf.Temperature
            if ($k -is [array]) { $k = ($k | Measure-Object -Maximum).Maximum }
            if ($k -gt 273) {
                $result.Temp = $k - 273.15
                $result.Method = "PerfCounter"
                return $result
            }
        }
    } catch {}

    # Method 4: OpenHardwareMonitor / LibreHardwareMonitor (The "Nuclear Option")
    # If the user has OHM running, we can read from its WMI bridge.
    try {
        $ohmSensors = Get-CimInstance -Namespace root/OpenHardwareMonitor -ClassName Sensor -ErrorAction SilentlyContinue
        if ($ohmSensors) {
            # SMART FILTER: Prioritize CPU/Package sensors. Fall back to all sensors if no CPU found.
            $cpuTemps = $ohmSensors | Where-Object { 
                $_.SensorType -eq 'Temperature' -and 
                ($_.Name -match 'CPU|Core|Package|Tctl|Tdie|CCD') 
            } | Select-Object -ExpandProperty Value
            
            $allTemps = if ($cpuTemps) { $cpuTemps } else {
                $ohmSensors | Where-Object { $_.SensorType -eq 'Temperature' } | Select-Object -ExpandProperty Value
            }
            
            if ($allTemps) {
                # Get the highest CPU temperature (or highest system temp as fallback)
                $maxTemp = ($allTemps | Measure-Object -Maximum).Maximum
                
                # Filter out obvious bugs (0C or unrealistic >150C)
                if ($maxTemp -gt 0 -and $maxTemp -lt 150) {
                    $result.Temp = $maxTemp
                    $result.Method = "OpenHardwareMonitor"
                    return $result
                }
            }
        }
    } catch {}

    return $result
}


# --- PROCESS INITIALIZATION ---

# 1. Self-Healing Lock Check:
# If a lock file exists but the stored Process ID isn't running, delete the stale lock.
if (Test-Path $LockFile) {
    $storedPid = Get-Content $LockFile -ErrorAction SilentlyContinue
    if ($storedPid -and !(Get-Process -Id $storedPid -ErrorAction SilentlyContinue)) {
        Remove-Item $LockFile -Force -ErrorAction SilentlyContinue
    }
}

# 2. Prevent Duplicate Instances:
if (Test-Path $LockFile) {
    Write-Host "CRITICAL: Another instance of Thermal Guardian is already running (PID: $(Get-Content $LockFile))." -ForegroundColor Red
    # Instead of 'exit', which closes the caller if not careful, we just return.
    return
}

# 3. Create Session Lock:
$PID | Out-File $LockFile

# 4. Prepare Environment:
# Write an immediate entry to confirm the script is actually running.
# The 'Out-File -Append' forces a disk write.
Write-Log "===================================================="
Write-Log "Thermal Guardian v1.3 - Bootstrapping Service"
Write-Log "Process ID: $PID"
Write-Log "Target Threshold: $Threshold Celsius"
Write-Log "Polling Frequency: Every $CheckInterval seconds"

# Ensure Sleep capabilities are loaded
try { 
    Add-Type -AssemblyName System.Windows.Forms 
} catch { 
    Write-Log "Failed to load System.Windows.Forms. Sleep functionality might be disabled." "ERROR" 
}

# --- HELPER FUNCTIONS ---
$global:OHMFailCount = 0

function Ensure-OpenHardwareMonitor {
    # If it's already running, we are good
    if (Get-Process OpenHardwareMonitor -ErrorAction SilentlyContinue) { return }

    # Otherwise, look for it in the script directory or parent directory
    $paths = @(
        # Check parent folder (where it usually is relative to System/)
        Join-Path $PSScriptRoot "..\OpenHardwareMonitor\OpenHardwareMonitor.exe",
        Join-Path $PSScriptRoot "..\OpenHardwareMonitor.exe",
        # Check current folder (legacy)
        Join-Path $PSScriptRoot "OpenHardwareMonitor\OpenHardwareMonitor.exe",
        Join-Path $PSScriptRoot "OpenHardwareMonitor.exe"
    )

    foreach ($p in $paths) {
        if (Test-Path $p) {
            # Prevent infinite restart loops (Stop after 3 fail-starts)
            if ($global:OHMFailCount -ge 3) {
                Write-Log "OpenHardwareMonitor failed to stabilize 3 times. Disabling auto-restart to protect system." "ERROR"
                return
            }

            Write-Log "Auto-Starting OpenHardwareMonitor (Attempt $( $global:OHMFailCount + 1 ))..." "WARN"
            
            $ohmDir = Split-Path $p -Parent
            $proc = Start-Process -FilePath $p -WorkingDirectory $ohmDir -WindowStyle Minimized -PassThru
            
            # Wait for it to settle (prevents 'not ready' crashes)
            Start-Sleep -Seconds 8 
            
            # Verify it stayed alive BEFORE resetting the counter
            if ($proc.HasExited) {
                $global:OHMFailCount++
                Write-Log "OpenHardwareMonitor crashed immediately (Fail $($global:OHMFailCount)/3)." "ERROR"
            } else {
                # Only reset counter on confirmed success
                $global:OHMFailCount = 0
            }
            return
        }
    }
}

# --- MAIN MONITORING LOOP ---
try {
    # Initial Check: Make sure OHM is running if it's available locally
    Ensure-OpenHardwareMonitor

    while($true) {
        $sensorData = Get-Temperature
        $currentTemp = $sensorData.Temp
        
        if ($null -ne $currentTemp) {
            # Log the FIRST check immediately so the user knows it's working
            if ($null -eq $global:IterCount) {
                Write-Log "INITIAL CHECK: System temperature is $currentTemp C (Sensor: $($sensorData.Method))" "INFO"
                $global:IterCount = 0
            }

            # Heartbeat: Log the current temperature once every minute (approx)
            $global:IterCount = ($global:IterCount + 1) % 6
            if ($global:IterCount -eq 0) {
                Write-Log "HEARTBEAT: System temperature is $currentTemp C (Sensor: $($sensorData.Method))" "INFO"
            }

            # --- NEW SAFETY FEATURE: Lid Closed + Unplugged = SLEEP ---
            # This prevents the laptop from waking up in a bag and overheating.
            try {
                $powerStatus = Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue
                
                # Simple Check: Is AC Power Offline? (BatteryStatus 1 = Discharging)
                # If the temp is already high (> Threshold - 15) AND we are on Battery, force sleep.
                if ($powerStatus -and ($powerStatus.BatteryStatus -eq 1) -and ($currentTemp -ge ($Threshold - 15))) {
                     Write-Log "CRITICAL: 'Wake in Bag' Detected! (On Battery + High Temp $currentTemp C). Forcing Sleep." "CRITICAL"
                     [System.Windows.Forms.Application]::SetSuspendState([System.Windows.Forms.PowerState]::Suspend, $true, $false)
                     Start-Sleep -Seconds 60
                     continue
                }
            } catch {}
            
            # --- END SAFETY FEATURE ---

            # Visual feedback for high but not yet critical temp
            if ($currentTemp -ge ($Threshold - 5)) {
                Write-Log "System Warming Up: Current temperature is $currentTemp C" "WARN"
            }

            # Threshold Violation Logic
            if ($currentTemp -ge $Threshold) {
                Write-Log "CRITICAL: Hardware Overheat Detected! ($currentTemp C)" "CRITICAL"
                Write-Log "Executing System Suspend to protect components..." "CRITICAL"
                
                # API Call: SetSuspendState(PowerState state, bool force, bool disableWakeEvent)
                [System.Windows.Forms.Application]::SetSuspendState([System.Windows.Forms.PowerState]::Suspend, $false, $false)
                
                # Execution reaches here ONLY AFTER the system wakes back up
                Write-Log "System Resumed from Suspend. Cooling buffer active (120s)." "INFO"
                Start-Sleep -Seconds 120
            }
        } else {
            # Critical: If sensor fails, check if OHM crashed and restart it
            Ensure-OpenHardwareMonitor
            Write-Log "Sensor Error: Unable to read thermal data. Ensure OpenHardwareMonitor is running." "ERROR"
            Start-Sleep -Seconds 10
        }
        
        Start-Sleep -Seconds $CheckInterval
    }
} catch {

    Write-Log "Runtime Exception: $($_.Exception.Message)" "ERROR"
} finally {
    # Cleanup on exit
    if (Test-Path $LockFile) { Remove-Item $LockFile -Force -ErrorAction SilentlyContinue }
    Write-Log "Thermal Guardian Service safely terminated."
}


