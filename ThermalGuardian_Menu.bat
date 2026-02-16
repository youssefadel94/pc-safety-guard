@echo off
setlocal EnableDelayedExpansion
title Thermal Guardian Manager

:: --- AUDIT START ---
echo [1/3] Environment Check...
set "ScriptDir=%~dp0"
cd /d "%ScriptDir%"
if errorlevel 1 (
    echo CRITICAL ERROR: Could not set working directory to %ScriptDir%
    pause
    exit /b
)
echo Working Directory: %CD%

:: --- ADMIN CHECK ---
echo [2/3] Checking Privileges...
net session >nul 2>&1
if %errorLevel% == 0 (
    echo [SUCCESS] Running as Administrator.
    goto :MainMenu
) else (
    echo [INFO] Administrative privileges required. Elevating...
)

:: --- ELEVATION ---
echo [3/3] Prompting for UAC...
>nul 2>&1 "%SYSTEMROOT%\system32\cacls.exe" "%SYSTEMROOT%\system32\config\system"
if '%errorlevel%' NEQ '0' (
    echo Set UAC = CreateObject^("Shell.Application"^) > "%temp%\getadmin.vbs"
    echo UAC.ShellExecute "cmd.exe", "/c ""%~s0"" %*", "", "runas", 1 >> "%temp%\getadmin.vbs"
    "%temp%\getadmin.vbs"
    del "%temp%\getadmin.vbs"
    exit /b
) else (
    goto :MainMenu
)

:: --- MENU ---
:MainMenu
cls
color 0B

:: Read current protection mode from config
set "CurrentMode=Unknown"
set "ConfigFile=%~dp0System\guardian_config.json"
if exist "%ConfigFile%" (
    for /f "tokens=2 delims=:," %%a in ('findstr /i "ProtectionMode" "%ConfigFile%"') do (
        set "RawMode=%%~a"
    )
    :: Clean up whitespace and quotes
    for /f "tokens=*" %%b in ("!RawMode!") do set "RawMode=%%~b"
    set "RawMode=!RawMode:"=!"
    set "RawMode=!RawMode: =!"
    set "CurrentMode=!RawMode!"
)

if /i "!CurrentMode!"=="Aggressive" (
    set "ModeColor=0C"
    set "ModeLabel=!! AGGRESSIVE - BAG PROTECTION ON !!"
) else (
    set "ModeColor=0B"
    set "ModeLabel=Normal"
)

echo ====================================================
echo           THERMAL GUARDIAN CONTROL PANEL
echo ====================================================
echo.
if /i "!CurrentMode!"=="Aggressive" (
    color 0C
    echo   Mode: [!ModeLabel!]
) else (
    echo   Mode: [!ModeLabel!]
)
echo.
echo  [1] Start Protection (Install / Repair)
echo  [2] View Live Log (Monitor Temp)
echo  [3] Debug Sensors (Use if log empty)
echo  [4] Stop Protection (Uninstall Service)
echo  [5] Toggle Protection Mode (Normal / Aggressive)
echo  [6] Exit
echo.
set /p choice=">>> Select option (1-6): "

if "%choice%"=="1" goto Install
if "%choice%"=="2" goto ViewLog
if "%choice%"=="3" goto Debug
if "%choice%"=="4" goto Uninstall
if "%choice%"=="5" goto ToggleMode
if "%choice%"=="6" exit
goto MainMenu

:Install
cls
echo ====================================================
echo INSTALLATION
echo ====================================================
echo [1/4] Checking file integrity...
if not exist "System\thermal_guardian.ps1" (
    echo [ERROR] Critical file missing: System\thermal_guardian.ps1
    echo Please ensure you extracted all files correctly.
    pause
    goto MainMenu
)

echo [2/4] Stopping old instances...
taskkill /F /IM "OpenHardwareMonitor.exe" >nul 2>&1
taskkill /F /IM "powershell.exe" /FI "WINDOWTITLE eq Thermal Guardian*" >nul 2>&1
echo Done.

echo [3/4] Starting Sensor Bridge (OpenHardwareMonitor)...
if exist "OpenHardwareMonitor\OpenHardwareMonitor.exe" (
    start "" /MIN "OpenHardwareMonitor\OpenHardwareMonitor.exe"
    echo Bridge started.
    timeout /t 5 >nul
) else (
    echo [WARNING] OpenHardwareMonitor.exe NOT FOUND in OpenHardwareMonitor\ folder.
    echo Sensors might fail if your hardware requires this bridge.
)

echo [4/4] Registering Service...
echo Running installer script...
PowerShell -NoProfile -ExecutionPolicy Bypass -Command "& '%~dp0System\install.ps1'"
if %errorlevel% NEQ 0 (
    echo [ERROR] Installation script failed with code %errorlevel%.
    pause
    goto MainMenu
)

echo.
echo ====================================================
echo SUCCESS! Thermal Guardian is protecting your PC.
echo ====================================================
echo.
pause
goto MainMenu

:ViewLog
cls
if not exist "System\view_live_log.ps1" (
    echo [ERROR] Missing System\view_live_log.ps1
    pause
    goto MainMenu
)
PowerShell -NoProfile -ExecutionPolicy Bypass -File "%~dp0System\view_live_log.ps1"
echo.
pause
goto MainMenu

:Debug
cls
if not exist "System\DEBUG_MY_SENSORS.ps1" (
    echo [ERROR] Missing System\DEBUG_MY_SENSORS.ps1
    pause
    goto MainMenu
)
PowerShell -NoProfile -ExecutionPolicy Bypass -File "%~dp0System\DEBUG_MY_SENSORS.ps1"
echo.
pause
goto MainMenu

:ToggleMode
cls
echo ====================================================
echo        PROTECTION MODE CONFIGURATION
echo ====================================================
echo.
echo  Current Mode: !CurrentMode!
echo.
echo  [N] Normal Mode
echo      - Threshold: 90C, Check every 10s
echo      - Bag detection at 75C on battery
echo      - Sleep on overheat
echo.
echo  [A] Aggressive Mode (RECOMMENDED for laptops)
echo      - Threshold: 80C, Check every 5s
echo      - Bag detection at 60C on battery
echo      - Lid-close detection + temp spike detection
echo      - HIBERNATE on bag detection (prevents wake from bumps)
echo      - Designed for your exact scenario: close lid, bag, cook
echo.
set /p modeChoice=">>> Select mode (N/A): "

if /i "%modeChoice%"=="N" (
    set "NewMode=Normal"
) else if /i "%modeChoice%"=="A" (
    set "NewMode=Aggressive"
) else (
    echo Invalid choice.
    timeout /t 2 >nul
    goto MainMenu
)

echo.
echo Applying %NewMode% mode...

:: Write updated config using PowerShell (cleanest JSON handling)
PowerShell -NoProfile -ExecutionPolicy Bypass -Command ^
    "$cfg = Get-Content '%ConfigFile%' -Raw | ConvertFrom-Json; $cfg.ProtectionMode = '%NewMode%'; $cfg | ConvertTo-Json | Set-Content '%ConfigFile%' -Encoding UTF8"

if %errorlevel% NEQ 0 (
    echo [ERROR] Failed to update config file.
    pause
    goto MainMenu
)

echo.
echo [SUCCESS] Protection mode set to: %NewMode%
echo.
echo NOTE: Restart protection (option 1) for changes to take effect.
echo.
pause
goto MainMenu

:Uninstall
cls
if not exist "System\uninstall.ps1" (
    echo [ERROR] Missing System\uninstall.ps1
    pause
    goto MainMenu
)
PowerShell -NoProfile -ExecutionPolicy Bypass -File "%~dp0System\uninstall.ps1"
echo.
pause
goto MainMenu
