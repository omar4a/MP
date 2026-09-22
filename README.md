# MindMetric: Edge-Native EEG Wellness App

A Flutter/Android app that connects **directly** to an 8-channel **g.tec Unicorn Hybrid Black** EEG headset over Bluetooth. It runs the full pipeline **on the phone**: artifact cleaning, filtering, feature extraction, and deep-learning emotion recognition. No PC or server is in the loop.

Graduation project, B.Sc. Computer Engineering, Ain Shams University (2026). Grade: **A**.

![screens](docs/screenshots/strip.png)

<p align="center"><img src="docs/screenshots/demo.gif" width="260" alt="live demo"><br><em>Live session on a real headset (sped up 6×)</em></p>

## Architecture
```mermaid
graph TD
    H[Unicorn EEG<br/>8 ch @ 250 Hz] -->|Bluetooth SPP| U[Unicorn.java<br/>g.tec Android API]
    U --> P[BrainFlowPlugin.java]
    P -->|JNI| ASR[asr_native C++/Eigen<br/>Artifact Subspace Reconstruction]
    P -->|BrainFlow DataFilter JNI| F[band-pass / notch]
    P -->|EventChannel stream| D[Dart pipeline]
    D --> Q[Signal-quality engine<br/>RMS · Goertzel 50/100 Hz · drift]
    D --> W[Workload engine<br/>θ/α ratio, z-scored EMA]
    D --> E[Emotion engine<br/>Euclidean alignment → DualStream TSception ONNX]
    E & W & Q --> S[AppState → UI]
    S -->|session summaries| FS[(Firestore)]
```

### Native layer (Android)
- **`BrainFlowPlugin.java`**: platform-channel bridge (`MethodChannel` for commands, `EventChannel` for the sample stream). It uses g.tec's Unicorn Android API for the proprietary Bluetooth protocol and BrainFlow's `DataFilter` (native, via JNI) for filtering.
- **`cpp/asr.cpp`, `native-lib.cpp`**: **Artifact Subspace Reconstruction in C++ with Eigen**, exposed through JNI (`calibrateASR`, `processASR`, `resetASR`). It calibrates on a clean baseline, then reconstructs artifact-contaminated subspaces in each window.

### Dart layer (`lib/`)
- **`model/`**: a pure-Dart DSP and math stack: common-average reference, causal band-pass and notch filters, resampling, z-scoring, Welch PSD + asymmetry features, covariance and **Jacobi eigendecomposition** for the inverse square root, plus an RBF-SVM classifier (per-user) and a TSception classifier that runs **two ONNX models** (valence and arousal) through `flutter_onnxruntime`.
- **`services/`**: signal-quality scoring per electrode, a workload engine (theta/alpha ratio, z-scored against the user's baseline), an emotion engine (Euclidean-alignment calibration and inference), rule-based recommendations, and Firestore telemetry.
- **`screens/`**: Home (stream control, band powers, electrode map), Signal (contact-quality map, epoch accept/reject), a **2-minute eyes-closed / eyes-open calibration**, Mind State (workload gauge + valence/arousal plane), Insights and Settings.

## Testing
- **`test/math_parity_test.dart`**: checks every Dart DSP and ML step against reference outputs exported from the Python training pipeline: matmul, covariance, Jacobi eigen / inverse square root, CAR, causal filters, resampling, z-scoring, Welch features and the SVM decision. The phone computes exactly what the model was trained on.
- **`test/firebase_offline_test.dart`**: checks session-summary serialization for Firestore, and that the Java-side flattening of ASR calibration matrices round-trips correctly.

```bash
flutter test
```

## Build
Large binary dependencies are not committed. Before building:
1. **BrainFlow (Android):** put `brainflow-jar-with-dependencies.jar` in `android/app/libs/`, and put the BrainFlow native libraries (`libBoardController.so`, `libDataHandler.so`, `libMLModule.so` for each ABI) in `android/app/src/main/jniLibs/<abi>/`.
2. **Eigen 3.4** (header-only): extract it into `android/app/src/main/cpp/eigen/`.
3. Add your own `android/app/google-services.json` for Firebase, then run `flutter run`.

Models: `assets/pt_SEED_DEAP_{valence,arousal}_DualStreamTSception.onnx` are pre-trained on SEED + DEAP. Training code is in [eeg-emotion-recognition](https://github.com/omar4a/eeg-emotion-recognition).

## History
The earlier version, built for the Mobile Programming course (Fall 2025), used a Python PC bridge + Firebase RTDB. It is tagged [`v1-course-app`](../../tree/v1-course-app).

## Tech
`Flutter/Dart` · `Java` · `C++14` · `JNI` · `Eigen` · `BrainFlow` · `ONNX Runtime` · `Firebase Auth / Firestore` · `Provider` · `fl_chart`
