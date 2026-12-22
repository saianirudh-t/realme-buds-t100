# realme Buds T100 Companion (Windows + Android)

A single **Flutter** companion app for **realme TechLife Buds T100**, modeled on **realme Link**, using **direct native Bluetooth** on both **Windows PC** and **Android** — no external bridge server required.

## Platforms

| Platform | Native Bluetooth Backend |
|---|---|
| **Windows PC** | Built-in C++ Win32 RFCOMM/SPP (`windows/runner/buds_bluetooth_bridge.cpp`) + live `DEVPKEY_Bluetooth_Battery` & `DEVPKEY_Device_IsConnected` via SetupAPI |
| **Android Mobile** | Built-in Kotlin RFCOMM/SPP + BLE GATT (`BudsBluetoothBridge.kt`) + HFP battery broadcast |

## Features

- **Automatic Real-Time Status**: Detects paired & currently connected **realme TechLife Buds T100** on startup and polls connection status every 5 seconds — no stuck Demo Mode.
- **Live Battery Percentage (`L` / `R` / `Case`)**: Reads individual earbuds/case telemetry via RFCOMM (`0x0106` / `0x8106` / `0x0204`) and falls back seamlessly to OS Bluetooth battery (`DEVPKEY_Bluetooth_Battery` on Windows / `getBatteryLevel()` on Android).
- **Sound Effects (EQ)**: **Bass Boost+**, **Balanced**, **Bright** with live curve preview.
- **Volume Enhancer** (`97dB → 102dB`) with hearing-safety prompt.
- **Game Mode** (`88ms` low latency).
- **Button Settings (Touch Controls)**, **Find My Earbuds**, **Firmware Info**, and **Protocol Inspector**.
- **Colorways**: Pop White, Punk Black, Jazz Blue, Rockin' Red.

## Build & Run

### Windows PC
```cmd
flutter run -d windows
```
Or open `build\windows\x64\realme_buds_t100.sln` in Visual Studio and press **F5**.

### Android Mobile
Install Android SDK (via Android Studio), pair your earbuds in Android Bluetooth settings, then run:
```cmd
flutter run
```

### Tests
```cmd
flutter test
```
