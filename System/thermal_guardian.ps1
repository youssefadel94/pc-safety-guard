<#
.SYNOPSIS
    Thermal Guardian Premium - Hardware Protection Utility
    v2.0 - Aggressive Bag Protection Edition

.DESCRIPTION
    This script monitors the system's thermal sensors and automatically puts the computer 
    into a suspended state (Sleep/Hibernate) if a temperature threshold is exceeded.
    
    TWO PROTECTION MODES:
    - Normal:     90C threshold, 10s polling, sleep on overheat.
    - Aggressive:  80C threshold, 5s polling, lid-close detection,
                   temperature spike detection, hibernate-in-bag (harder to wake).
    
    Aggressive mode is designed for the exact scenario where you close your laptop lid,
    unplug it, throw it in a bag, and it stays awake cooking itself.

.NOTES
    Author: Antigravity AI
    Version: 2.0
    Date: 2026-02-16
    Requires: Administrative Privileges for most thermal sensors.

.EXAMPLE
    .\thermal_guardian.ps1
    Starts the monitor using the mode from guardian_config.json (default: Aggressive).
#>

# --- CONFIGURATION & CONSTANTS ---
$ConfigFile = Join-Path $PSScriptRoot "guardian_config.json"
$MaxLogSizeBytes = 1MB     # Log rotation trigger

# Load config (with safe defaults if file missing/corrupt)
$DefaultConfig = @{
    ProtectionMode            = "Aggressive"
    ThresholdNormal           = 90
    ThresholdAggressive       = 80
    BagDetectionTempNormal    = 75
    BagDetectionTempAggressive = 60
    CheckIntervalNormal       = 10
    CheckIntervalAggressive   = 5
    SpikeDegreesPerMinute     = 8
    ForceHibernateInBag       = $true
}

try {
    if (Test-Path $ConfigFile) {
        $jsonConfig = Get-Content $ConfigFile -Raw | ConvertFrom-Json
        $Config = @{}
        foreach ($key in $DefaultConfig.Keys) {
            $val = $jsonConfig.PSObject.Properties[$key]
            $Config[$key] = if ($val) { $val.Value } else { $DefaultConfig[$key] }
        }
    } else {
        $Config = $DefaultConfig.Clone()
    }
} catch {
    $Config = $DefaultConfig.Clone()
}

# Apply mode-specific settings
$IsAggressive = ($Config.ProtectionMode -eq "Aggressive")
$Threshold    = if ($IsAggressive) { $Config.ThresholdAggressive } else { $Config.ThresholdNormal }
$CheckInterval = if ($IsAggressive) { $Config.CheckIntervalAggressive } else { $Config.CheckIntervalNormal }
$BagDetectionTemp = if ($IsAggressive) { $Config.BagDetectionTempAggressive } else { $Config.BagDetectionTempNormal }
$SpikeThreshold = $Config.SpikeDegreesPerMinute
$ForceHibernateInBag = $Config.ForceHibernateInBag

# File paths for runtime data
$LogFile  = Join-Path $PSScriptRoot "thermal_guardian_log.txt"
$LockFile = Join-Path $PSScriptRoot "guardian.lock"

# Temperature history for spike detection (stores last 6 readings = ~1 min at 10s intervals)
$global:TempHistory = @()

# Last-known-good temperature cache (handles OHM WMI flakiness)
$global:LastGoodTemp = $null
$global:LastGoodTime = [datetime]::MinValue
$global:LastGoodMethod = $null
$global:SensorErrorCount = 0
$CacheMaxAgeSec = 120  # Trust cached temp for up to 2 minutes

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
    # OHM's WMI provider is known to be flaky — retry once on failure.
    for ($ohmAttempt = 1; $ohmAttempt -le 2; $ohmAttempt++) {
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
        # Brief pause before retry — gives OHM's WMI provider time to respond
        if ($ohmAttempt -lt 2) { Start-Sleep -Milliseconds 500 }
    }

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
Write-Log "Thermal Guardian v2.0 - Bootstrapping Service"
Write-Log "Process ID: $PID"
$modeLabel = if ($IsAggressive) { "AGGRESSIVE (Bag Protection ON)" } else { "Normal" }
Write-Log "Protection Mode: $modeLabel"
Write-Log "Target Threshold: $Threshold Celsius"
Write-Log "Bag Detection Temp: $BagDetectionTemp Celsius (on battery)"
Write-Log "Polling Frequency: Every $CheckInterval seconds"
if ($IsAggressive) {
    Write-Log "Spike Detection: Enabled (trigger at +$($SpikeThreshold)C/min)"
    Write-Log "Hibernate in Bag: $(if ($ForceHibernateInBag) { 'YES (harder to accidentally wake)' } else { 'No (using Sleep)' })"
}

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
        
        # --- TEMPERATURE CACHE LOGIC ---
        # OHM's WMI bridge is flaky and drops out intermittently.
        # If we just read 46C and 8 seconds later get nothing, the temp didn't vanish.
        # Use the last-known-good reading within a 2-minute staleness window.
        if ($null -ne $currentTemp) {
            # Fresh reading — update cache
            $global:LastGoodTemp = $currentTemp
            $global:LastGoodTime = Get-Date
            $global:LastGoodMethod = $sensorData.Method
            $global:SensorErrorCount = 0
        } else {
            # Sensor failed — try to use cached value
            $cacheAge = ((Get-Date) - $global:LastGoodTime).TotalSeconds
            if ($global:LastGoodTemp -and $cacheAge -lt $CacheMaxAgeSec) {
                $currentTemp = $global:LastGoodTemp
                $sensorData = @{ Temp = $currentTemp; Method = "$($global:LastGoodMethod) [cached $([math]::Round($cacheAge))s ago]" }
                
                # Log cache usage sparingly (first time, then every 30s)
                $global:SensorErrorCount++
                if ($global:SensorErrorCount -eq 1) {
                    Write-Log "Sensor hiccup: Using cached temp $currentTemp C ($([math]::Round($cacheAge))s old). OHM WMI bridge may be busy." "WARN"
                } elseif ($global:SensorErrorCount % [math]::Ceiling(30 / $CheckInterval) -eq 0) {
                    Write-Log "Sensor still unavailable ($([math]::Round($cacheAge))s). Using cached temp $currentTemp C." "WARN"
                }
            } else {
                # Cache is stale or doesn't exist — this is a real error
                $global:SensorErrorCount++
                # Only log every 30 seconds instead of every cycle
                if ($global:SensorErrorCount -eq 1 -or $global:SensorErrorCount % [math]::Ceiling(30 / $CheckInterval) -eq 0) {
                    Ensure-OpenHardwareMonitor
                    Write-Log "Sensor Error: Unable to read thermal data for $([math]::Round($cacheAge))s. Ensure OpenHardwareMonitor is running." "ERROR"
                }
                Start-Sleep -Seconds $CheckInterval
                continue
            }
        }
        # --- END CACHE LOGIC ---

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

        # --- BAG PROTECTION SYSTEM ---
        # Detects: lid closed + on battery + warm = laptop trapped in bag
        # Your exact scenario: close lid, unplug, toss in bag, laptop stays awake & cooks
        try {
            $powerStatus = Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue
            $isOnBattery = ($powerStatus -and $powerStatus.BatteryStatus -eq 1)
            
            # Detect lid state via power settings (works on most laptops)
            $lidClosed = $false
            try {
                $lidSwitch = Get-CimInstance -Namespace root/wmi -ClassName MSPower_DeviceWakeEnable -ErrorAction SilentlyContinue
                # Alternative: check if no monitors are active (strong lid-closed signal)
                $activeDisplays = @(Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorBasicDisplayParams -ErrorAction SilentlyContinue)
                if ($activeDisplays.Count -eq 0) { $lidClosed = $true }
            } catch {}
            # Fallback lid detection: if display is off, lid is likely closed
            if (-not $lidClosed) {
                try {
                    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class DisplayHelper {
    [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(POINT pt, uint dwFlags);
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X; public int Y; }
    public static bool IsDisplayOff() {
        // MONITOR_DEFAULTTONULL = 0: returns null if no monitor at point
        IntPtr hMon = MonitorFromPoint(new POINT { X = 0, Y = 0 }, 0);
        return hMon == IntPtr.Zero;
    }
}
"@ -ErrorAction SilentlyContinue
                    $lidClosed = [DisplayHelper]::IsDisplayOff()
                } catch {}
            }

            # SPIKE DETECTION: Temperature rising too fast = trapped in enclosed space
            $isSpiking = $false
            if ($global:TempHistory.Count -ge 2) {
                $oldestTemp = $global:TempHistory[0]
                $elapsedReadings = $global:TempHistory.Count
                $elapsedSeconds = $elapsedReadings * $CheckInterval
                $degPerMin = (($currentTemp - $oldestTemp) / $elapsedSeconds) * 60
                if ($degPerMin -ge $SpikeThreshold) {
                    $isSpiking = $true
                    Write-Log "SPIKE DETECTED: Temperature rising at $([math]::Round($degPerMin, 1)) C/min" "WARN"
                }
            }

            # --- DECISION MATRIX ---
            $bagDetected = $false
            $reason = ""

            # Scenario 1 (YOUR SCENARIO): On battery + hot enough
            if ($isOnBattery -and ($currentTemp -ge $BagDetectionTemp)) {
                $bagDetected = $true
                $reason = "On Battery + Temp $currentTemp C >= $BagDetectionTemp C"
            }
            # Scenario 2: Lid closed + on battery (aggressive mode only)
            if ($IsAggressive -and $lidClosed -and $isOnBattery -and ($currentTemp -ge ($BagDetectionTemp - 10))) {
                $bagDetected = $true
                $reason = "Lid Closed + On Battery + Temp $currentTemp C"
            }
            # Scenario 3: Rapid temperature spike on battery (something is very wrong)
            if ($isOnBattery -and $isSpiking) {
                $bagDetected = $true
                $reason = "Rapid Temp Spike on Battery (+$([math]::Round($degPerMin, 1)) C/min)"
            }

            if ($bagDetected) {
                Write-Log "CRITICAL: BAG OVERHEAT DETECTED! ($reason). Emergency shutdown!" "CRITICAL"
                
                if ($ForceHibernateInBag) {
                    Write-Log "Using HIBERNATE (prevents accidental wake in bag)." "CRITICAL"
                    & powercfg /hibernate on 2>$null
                    [System.Windows.Forms.Application]::SetSuspendState(
                        [System.Windows.Forms.PowerState]::Hibernate, $true, $false
                    )
                } else {
                    Write-Log "Forcing SLEEP (force=true to override apps)." "CRITICAL"
                    [System.Windows.Forms.Application]::SetSuspendState(
                        [System.Windows.Forms.PowerState]::Suspend, $true, $false
                    )
                }
                Start-Sleep -Seconds 120
                $global:TempHistory = @()
                continue
            }
        } catch {}
        
        # Track temperature history for spike detection (rolling window ~1 minute)
        $maxHistorySize = [math]::Ceiling(60 / $CheckInterval)
        $global:TempHistory += $currentTemp
        if ($global:TempHistory.Count -gt $maxHistorySize) {
            $global:TempHistory = $global:TempHistory[($global:TempHistory.Count - $maxHistorySize)..($global:TempHistory.Count - 1)]
        }
        
        # --- END BAG PROTECTION SYSTEM ---

        # Visual feedback for high but not yet critical temp
        if ($currentTemp -ge ($Threshold - 5)) {
            Write-Log "System Warming Up: Current temperature is $currentTemp C" "WARN"
        }

        # Threshold Violation Logic
        if ($currentTemp -ge $Threshold) {
            Write-Log "CRITICAL: Hardware Overheat Detected! ($currentTemp C)" "CRITICAL"
            Write-Log "Executing System Suspend to protect components..." "CRITICAL"
            [System.Windows.Forms.Application]::SetSuspendState([System.Windows.Forms.PowerState]::Suspend, $false, $false)
            Write-Log "System Resumed from Suspend. Cooling buffer active (120s)." "INFO"
            Start-Sleep -Seconds 120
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


