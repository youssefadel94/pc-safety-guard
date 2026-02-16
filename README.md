# Thermal Guardian v2.0

> **Zero-Config Overheat Protection**. Runs silently. Hibernate on Overheat.

## 🚀 Quick Start

1. **Right-click `ThermalGuardian_Menu.bat`** -> **Run as Administrator**.
2. Select **[5] Toggle Protection Mode** -> Choose **Aggressive** (recommended for laptops).
3. Select **[1] Start Protection**.
4. Done! Select **[2] View Live Log** to confirm.

## 📂 Project Structure

### Core Logic

- **`thermal_guardian.ps1`**: The main monitoring engine (v2.0). Dual-mode protection with bag detection.
- **`start_silent.vbs`**: Launcher script to run the guardian invisibly in the background.

### Utilities & Monitoring

- **`view_live_log.ps1`**: **(Recommended)** Launches a real-time, color-coded dashboard of your PC's thermal health.
- **`thermal_guardian_log.txt`**: Detailed activity history with automatic 1MB rotation.

### Automation

- **`install.ps1`**: One-click installation. Automatically sets up the Windows Task Scheduler with "Highest Privileges".

## 📂 Project Structure

- **`ThermalGuardian_Menu.bat`**: The MAIN Control Panel (Run As Administrator).
- **`System/`**: Contains core logic (Do not touch).
- **`OpenHardwareMonitor/`**: Embedded Sensor Bridge.

## ⚙️ How It Works

1. When you click **Install**, the script registers a scheduled task called `ThermalGuardian` in Windows.
2. This task starts `thermal_guardian.ps1` silently in the background every time you log in.
3. The script continuously monitors your CPU temp.
4. **Normal Mode**: If CPU temp exceeds **90°C**, it forces the PC to **Sleep**.
5. **Aggressive Mode**: If CPU temp exceeds **80°C**, it **Hibernates** the PC. Also triggers at **60°C on battery** (bag detection).

## 🛡️ Bag Protection (Aggressive Mode)

Designed for the exact scenario: *you close the lid, unplug, throw the laptop in a bag, and it stays awake cooking itself.*

| Detection Method | What It Catches |
|---|---|
| **Battery + Warm** | On battery + temp >= 60°C = bag emergency |
| **Lid Closed + Battery** | Display off + on battery + temp >= 50°C |
| **Temperature Spike** | Temp rising >= 8°C/min on battery = trapped in enclosed space |
| **Hibernate (not Sleep)** | Hibernate writes RAM to disk and fully powers off. Sleep can be woken by a bump in the bag — Hibernate cannot. |

---

_Created by Antigravity AI - v2.0_

## ✨ Advanced Features

- **Aggressive Mode**: Lid-close detection, temp spike detection, hibernate-in-bag.
- **Config File**: `System/guardian_config.json` — all thresholds are tunable.
- **Self-Healing:** Automatically identifies and recovers from crashed sessions or stale lock files.
- **Buffer Logic**: 2-minute cool-down after wake-up.
- **Log Rotation**: Auto-cleans old logs.
- **Multi-Sensor**: Uses Native + OpenHardwareMonitor bridge.
- **Smart Sensor Filter**: Prioritizes CPU/Package temps, ignores GPU temps that would cause false triggers.

---

_Completed & Audited to Perfection - 2026-02-16_
