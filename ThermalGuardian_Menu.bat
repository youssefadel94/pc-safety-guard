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
echo ====================================================
echo           THERMAL GUARDIAN CONTROL PANEL
echo ====================================================
echo.
echo  [1] Start Protection (Install / Repair)
echo  [2] View Live Log (Monitor Temp)
echo  [3] Debug Sensors (Use if log empty)
echo  [4] Stop Protection (Uninstall Service)
echo  [5] Exit
echo.
set /p choice=">>> Select option (1-5): "

if "%choice%"=="1" goto Install
if "%choice%"=="2" goto ViewLog
if "%choice%"=="3" goto Debug
if "%choice%"=="4" goto Uninstall
if "%choice%"=="5" exit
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
