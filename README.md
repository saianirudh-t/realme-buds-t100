# realme Buds T100 Companion (Windows + Android)

A single **Flutter** companion app for **realme TechLife Buds T100**, inspired by **realme Link**, using **direct native Bluetooth RFCOMM** on both **Windows PC** and **Android** — with a **pure Bluetooth PC ⇄ Mobile remote handoff switch** (zero Wi-Fi, zero cloud, zero external servers).

## Screenshots

| Android (Samsung Galaxy S25 FE — Connected) | Windows PC (Linked via Bluetooth) |
| :---: | :---: |
| <img src="screenshots/mobile_connected.png" alt="Android Connected Screenshot" width="300" /> | <img src="screenshots/windows_pc.png" alt="Windows PC Screenshot" width="300" /> |

## Platforms

| Platform | Native Bluetooth Backend |
|---|---|
| **Windows PC** | Built-in C++ Win32 RFCOMM/SPP (`windows/runner/buds_bluetooth_bridge.cpp`), SetupAPI `DEVPKEY_Bluetooth_Battery` & `DEVPKEY_Device_IsConnected`, WinRT Bluetooth auto-enable, `IOCTL_BTH_DISCONNECT_DEVICE`, `waveOut` stereo locating chime, and system tray persistence |
| **Android Mobile** | Built-in Kotlin RFCOMM/SPP + BLE GATT (`BudsBluetoothBridge.kt`), `BudsHandoffService.kt` (`connectedDevice` Foreground Service), A2DP/HFP audio handoff, and stereo `USAGE_MEDIA` Bluetooth-only locating chime |

## Features

- **Pure Bluetooth PC ⇄ Mobile Switch**: Toggle earbuds seamlessly between your **Windows PC** and **Android phone** over a dedicated RFCOMM peer link (`A1B2C3D4-E5F6-4711-8899-001122334455`) — works even when the other app UI is closed/minimized and auto-enables Bluetooth if off.
- **Automatic Real-Time Status**: Detects paired & connected **realme TechLife Buds T100** automatically, hides controls cleanly while disconnected, and clears stale battery values instantly on disconnect.
- **Live Battery Percentage (`L` / `R` / `Case`)**: Polls real-time battery every **3 seconds** via the reverse-engineered `0xAA` (`len-after-2`) Buds protocol (`0x0106` / `0x8106` / `0x0204`), with OS Bluetooth battery fallback.
- **Sound Effects (EQ)**: **Bass Boost+**, **Balanced**, and **Bright** with live frequency-response curve preview.
- **Volume Enhancer** (`97dB → 102dB`) with first-time hearing-safety prompt.
- **Game Mode** (`88ms` low latency).
- **Bluetooth-Only Find My Earbuds**: Plays a repeating stereo-panned chime strictly into the **Left** or **Right** earbud speaker (never mirroring onto your phone or PC speaker).
- **Button Settings (Touch Controls)**, **Firmware Info**, **Protocol Inspector**, and **4 official colorways** (Pop White, Punk Black, Jazz Blue, Rockin' Red).

## Build & Run

### Windows PC
```cmd
flutter run -d windows
```
Or open `build\windows\x64\realme_buds_t100.sln` in Visual Studio and press **F5**. Closing the window minimizes it to the system tray so the Bluetooth switch stays ready.

### Android Mobile
Install Android SDK, pair your earbuds (and your PC for Bluetooth remote switching) in Android Bluetooth settings, then run:
```cmd
flutter run
```

### Tests
```cmd
flutter test
```
