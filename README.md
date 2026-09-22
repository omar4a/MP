# MindMetric: EEG Wellness Companion (Flutter)

A Flutter/Android app that pairs with an 8-channel **g.tec Unicorn** EEG headset through a Python acquisition bridge. It shows live brain-signal quality, band power and mental state, plus daily analytics, and it alerts the user through push notifications and voice commands.

![screens](docs/screenshots/strip.png)

## Architecture
```mermaid
graph LR
    H[Unicorn EEG] -->|BrainFlow| B[bridge.py<br/>filters · ASR · band powers]
    B -->|REST| DB[(Firebase RTDB)]
    B -->|FCM| N[Push alerts]
    DB <-->|streams| APP[Flutter app]
    APP --> L[(Local SQLite<br/>offline history)]
    APP --> V[Speech-to-text<br/>voice commands]
```

**App (`lib/`)**
- `screens/`: login and registration (Firebase Auth), dashboard, live **EEG monitor** with per-electrode **contact quality**, calibration, control panel (start/stop sessions remotely), analytics, alerts and settings.
- `services/`: `session_commands` (app → bridge commands over RTDB), `contact_quality`, `local_database` (SQLite cache for offline history), `notification_service` / `alert_service` (FCM push alerts, scheduled session start/stop), `speech_service` (hands-free commands; ships a patched fork of `speech_to_text` under `packages/`).
- `providers/`: state management with Provider.

**Bridge (`lib/bridge.py`)**: headset acquisition, ASR artifact cleaning, band powers, mental-state heuristic, RTDB publishing and FCM alerts. The maintained version lives in [eeg-emotion-recognition](https://github.com/omar4a/eeg-emotion-recognition).

## Testing
- Widget and unit tests for the dashboard, calibration, control panel, local database and speech service, using fake Firebase Auth/RTDB doubles (`test/support/`).
- On-device integration tests: register → start session calibration, and scheduling session start/stop times (`integration_test/`).
- `scripts/run_tests.ps1` runs everything on a connected Android device and collects the logs.

```bash
flutter pub get
flutter test                                   # unit + widget
flutter test integration_test -d <device-id>   # on device
```

## Context
Built for the Mobile Programming course (Fall 2025) as the app layer of my graduation project. The graduation-project version adds on-device DSP and ONNX inference. Project hub: [eeg-emotion-recognition](https://github.com/omar4a/eeg-emotion-recognition).

## Tech
`Flutter` · `Dart` · `Provider` · `Firebase Auth / RTDB / FCM` · `SQLite` · `speech_to_text` · `Python` · `BrainFlow`
