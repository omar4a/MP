package com.neurotech.mind_metric;

import android.Manifest;
import android.app.Activity;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.util.Log;

import androidx.annotation.NonNull;
import androidx.core.app.ActivityCompat;
import androidx.core.content.ContextCompat;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

import brainflow.DataFilter;

/**
 * BrainFlowPlugin — Hybrid Flutter Platform Channel for the Unicorn Hybrid Black.
 *
 * Architecture:
 *   CONNECTION:  g.tec UnicornAndroidAPI (Bluetooth Classic SPP)
 *   DSP:         BrainFlow DataFilter (native C++ via JNI)
 *
 * This hybrid approach is needed because:
 * - BrainFlow's BoardShim requires libunicorn.so (desktop-only, not available on Android)
 * - g.tec's UnicornAndroidAPI handles the proprietary BT protocol directly in Java
 * - BrainFlow's DataFilter works standalone for bandpass/bandstop/PSD
 *
 * Includes synthetic clock algorithm ported from P300/data_collection.py:
 *   For each chunk of N samples received from BT:
 *   1. ideal_offsets = (global_sample_count + [0..N)) / 250
 *   2. chunk_anchor  = min(hw_timestamps - ideal_offsets)
 *   3. global_anchor  = min(global_anchor, chunk_anchor)
 *   4. synthetic_ts   = global_anchor + ideal_offsets
 */
public class BrainFlowPlugin {

    static {
        try {
            System.loadLibrary("asr_native");
            Log.i("BrainFlowPlugin", "Loaded asr_native successfully");
        } catch (UnsatisfiedLinkError e) {
            Log.e("BrainFlowPlugin", "Failed to load asr_native", e);
        }
    }

    private native void calibrateASR(double[] flatData, int channels, int samples);
    private native double[] processASR(double[] flatWindow, int channels, int samples);
    private native boolean isASRCalibrated();
    private native void resetASR();

    private static final String TAG = "BrainFlowPlugin";
    private static final String METHOD_CHANNEL = "com.mindmetric/brainflow";
    private static final String EVENT_CHANNEL  = "com.mindmetric/eeg_stream";
    private static final int BT_PERMISSION_REQUEST_CODE = 9001;
    private static final int SAMPLE_RATE = 250;
    private static final int N_EEG = 8;

    // Activity reference for permission requests
    private Activity activity;

    // g.tec Unicorn connection
    private Unicorn unicorn;
    private boolean sessionPrepared = false;
    private boolean streaming = false;

    // Streaming thread
    private HandlerThread streamThread;
    private Handler streamHandler;
    private EventChannel.EventSink eventSink;
    private boolean streamLoopRunning = false;

    // Synthetic clock state (ported from P300/data_collection.py)
    private long globalSampleCount = 0;
    private Double globalTAnchor = null;

    // Rolling EEG buffer for DSP (4 seconds = 1000 samples per channel)
    private double[][] eegBuffer = new double[N_EEG][SAMPLE_RATE * 4];
    private int bufferWriteIndex = 0;
    private int bufferFillCount = 0;

    // Configuration
    private double mainsHz = 50.0;

    // Pending connect call (held while waiting for permissions)
    private MethodCall pendingCall;
    private MethodChannel.Result pendingResult;

    public void register(FlutterEngine flutterEngine, Activity hostActivity) {
        this.activity = hostActivity;

        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), METHOD_CHANNEL)
            .setMethodCallHandler(this::onMethodCall);

        new EventChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), EVENT_CHANNEL)
            .setStreamHandler(new EventChannel.StreamHandler() {
                @Override
                public void onListen(Object arguments, EventChannel.EventSink events) {
                    eventSink = events;
                }
                @Override
                public void onCancel(Object arguments) {
                    eventSink = null;
                }
            });

        Log.i(TAG, "Plugin registered (hybrid: g.tec Unicorn + BrainFlow DataFilter)");
    }

    // ── Bluetooth Permission Handling ──────────────────────────────────────────

    private boolean ensureBluetoothPermissions() {
        if (activity == null) return false;

        List<String> needed = new ArrayList<>();

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            if (ContextCompat.checkSelfPermission(activity, Manifest.permission.BLUETOOTH_CONNECT)
                    != PackageManager.PERMISSION_GRANTED) {
                needed.add(Manifest.permission.BLUETOOTH_CONNECT);
            }
            if (ContextCompat.checkSelfPermission(activity, Manifest.permission.BLUETOOTH_SCAN)
                    != PackageManager.PERMISSION_GRANTED) {
                needed.add(Manifest.permission.BLUETOOTH_SCAN);
            }
        }

        if (ContextCompat.checkSelfPermission(activity, Manifest.permission.ACCESS_FINE_LOCATION)
                != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.ACCESS_FINE_LOCATION);
        }

        if (needed.isEmpty()) {
            Log.i(TAG, "All Bluetooth permissions granted ✓");
            return true;
        }

        Log.i(TAG, "Requesting permissions: " + needed);
        ActivityCompat.requestPermissions(activity,
                needed.toArray(new String[0]),
                BT_PERMISSION_REQUEST_CODE);
        return false;
    }

    public void onPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        if (requestCode != BT_PERMISSION_REQUEST_CODE) return;

        boolean allGranted = true;
        for (int r : grantResults) {
            if (r != PackageManager.PERMISSION_GRANTED) {
                allGranted = false;
                break;
            }
        }

        if (allGranted && pendingCall != null && pendingResult != null) {
            Log.i(TAG, "Permissions granted — retrying prepareSession");
            doPrepareSession(pendingCall, pendingResult);
        } else if (!allGranted && pendingResult != null) {
            new Handler(android.os.Looper.getMainLooper()).post(() ->
                pendingResult.error("PERMISSION_DENIED",
                    "Bluetooth permissions are required. " +
                    "Please grant them in Settings → Apps → MindMetric → Permissions.", null)
            );
        }

        pendingCall = null;
        pendingResult = null;
    }

    // ── MethodChannel Handler ──────────────────────────────────────────────────

    private void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        switch (call.method) {
            case "prepareSession":
                handlePrepare(call, result);
                break;
            case "startStream":
                handleStart(result);
                break;
            case "stopStream":
                handleStop(result);
                break;
            case "releaseSession":
                handleRelease(result);
                break;
            case "getDeviceInfo":
                handleGetDeviceInfo(result);
                break;
            case "getAvailableDevices":
                handleGetAvailableDevices(result);
                break;
            case "calibrateASR":
                handleCalibrateASR(call, result);
                break;
            case "resetASR":
                resetASR();
                result.success(null);
                break;
            case "playBeep":
                handlePlayBeep(result);
                break;
            default:
                result.notImplemented();
        }
    }

    private void handlePrepare(MethodCall call, MethodChannel.Result result) {
        if (sessionPrepared && unicorn != null && unicorn.isConnected()) {
            result.success(deviceInfoMap());
            return;
        }

        if (!ensureBluetoothPermissions()) {
            pendingCall = call;
            pendingResult = result;
            Log.i(TAG, "Waiting for Bluetooth permissions...");
            return;
        }

        doPrepareSession(call, result);
    }

    private void doPrepareSession(MethodCall call, MethodChannel.Result result) {
        new Thread(() -> {
            try {
                // Get the serial number (device name like "UN-2023.02.01")
                String serial = call.argument("serialPort");

                // If no serial specified, auto-detect first available Unicorn
                if (serial == null || serial.isEmpty()) {
                    Log.i(TAG, "No serial specified, scanning for paired Unicorn devices...");
                    List<String> available = Unicorn.GetAvailableDevices();
                    Log.i(TAG, "Found " + available.size() + " paired Unicorn(s): " + available);

                    if (available.isEmpty()) {
                        throw new Exception(
                            "No paired Unicorn devices found. " +
                            "Please pair your headset in Android Bluetooth settings first.");
                    }
                    serial = available.get(0);
                    Log.i(TAG, "Auto-selecting: " + serial);
                }

                Log.i(TAG, "Connecting to Unicorn '" + serial + "'...");
                unicorn = new Unicorn(serial);

                sessionPrepared = true;
                Log.i(TAG, "Session prepared ✓ Connected to: " + serial);

                new Handler(android.os.Looper.getMainLooper()).post(() ->
                    result.success(deviceInfoMap())
                );
            } catch (Exception e) {
                Log.e(TAG, "prepareSession failed: " + e.getMessage(), e);
                new Handler(android.os.Looper.getMainLooper()).post(() ->
                    result.error("CONNECTION_ERROR", e.getMessage(), null)
                );
            }
        }).start();
    }

    private void handleStart(MethodChannel.Result result) {
        if (!sessionPrepared || unicorn == null) {
            result.error("NOT_PREPARED", "Call prepareSession first", null);
            return;
        }
        if (streaming) {
            result.success(null);
            return;
        }

        new Thread(() -> {
            try {
                unicorn.StartAcquisition();
                streaming = true;

                // Reset synthetic clock + buffer
                globalSampleCount = 0;
                globalTAnchor = null;
                bufferWriteIndex = 0;
                bufferFillCount = 0;
                for (int ch = 0; ch < N_EEG; ch++)
                    eegBuffer[ch] = new double[SAMPLE_RATE * 4];

                startStreamLoop();
                Log.i(TAG, "Streaming started ✓");

                new Handler(android.os.Looper.getMainLooper()).post(() ->
                    result.success(null)
                );
            } catch (Exception e) {
                Log.e(TAG, "startStream failed: " + e.getMessage(), e);
                new Handler(android.os.Looper.getMainLooper()).post(() ->
                    result.error("STREAM_ERROR", e.getMessage(), null)
                );
            }
        }).start();
    }

    private void handleStop(MethodChannel.Result result) {
        stopStreamLoop();
        if (streaming && unicorn != null) {
            try {
                unicorn.StopAcquisition();
            } catch (Exception e) {
                Log.w(TAG, "StopAcquisition error: " + e.getMessage());
            }
            streaming = false;
        }
        result.success(null);
    }

    private void handleRelease(MethodChannel.Result result) {
        stopStreamLoop();
        if (streaming && unicorn != null) {
            try { unicorn.StopAcquisition(); } catch (Exception e) { /* ignore */ }
            streaming = false;
        }
        if (unicorn != null) {
            unicorn.close();
            unicorn = null;
        }
        sessionPrepared = false;
        result.success(null);
    }

    private void handleGetDeviceInfo(MethodChannel.Result result) {
        result.success(deviceInfoMap());
    }

    private void handleGetAvailableDevices(MethodChannel.Result result) {
        new Thread(() -> {
            try {
                List<String> devices = Unicorn.GetAvailableDevices();
                new Handler(android.os.Looper.getMainLooper()).post(() ->
                    result.success(devices)
                );
            } catch (Exception e) {
                new Handler(android.os.Looper.getMainLooper()).post(() ->
                    result.error("SCAN_ERROR", e.getMessage(), null)
                );
            }
        }).start();
    }

    private void handlePlayBeep(MethodChannel.Result result) {
        try {
            android.media.ToneGenerator toneGen = new android.media.ToneGenerator(android.media.AudioManager.STREAM_MUSIC, 100);
            toneGen.startTone(android.media.ToneGenerator.TONE_CDMA_PIP, 250);
            result.success(null);
        } catch (Exception e) {
            result.error("PLAY_BEEP_FAILED", e.getMessage(), null);
        }
    }

    private void handleCalibrateASR(MethodCall call, MethodChannel.Result result) {
        new Thread(() -> {
            try {
                List<List<Double>> calibrationData = call.argument("data");
                if (calibrationData == null || calibrationData.isEmpty()) {
                    throw new Exception("No calibration data provided");
                }
                
                int channels = calibrationData.size();
                int samples = calibrationData.get(0).size();
                double[] flatData = new double[channels * samples];
                
                for (int c = 0; c < channels; c++) {
                    for (int s = 0; s < samples; s++) {
                        flatData[c * samples + s] = calibrationData.get(c).get(s);
                    }
                }
                
                calibrateASR(flatData, channels, samples);
                Log.i(TAG, "ASR calibrated successfully");
                
                new Handler(android.os.Looper.getMainLooper()).post(() -> result.success(true));
            } catch (Exception e) {
                Log.e(TAG, "ASR calibration failed: " + e.getMessage());
                new Handler(android.os.Looper.getMainLooper()).post(() -> result.error("ASR_ERROR", e.getMessage(), null));
            }
        }).start();
    }

    // ── Continuous Streaming Loop ──────────────────────────────────────────────

    private void startStreamLoop() {
        if (streamLoopRunning) return;
        streamThread = new HandlerThread("eeg_stream");
        streamThread.start();
        streamHandler = new Handler(streamThread.getLooper());
        streamLoopRunning = true;
        streamHandler.post(this::streamTick);
    }

    private void stopStreamLoop() {
        streamLoopRunning = false;
        if (streamThread != null) {
            streamThread.quitSafely();
            streamThread = null;
        }
        streamHandler = null;
    }

    /**
     * Called at ~10Hz. Reads all available samples from the Unicorn,
     * applies synthetic clock correction, runs DSP, and emits to Flutter.
     */
    private void streamTick() {
        if (!streamLoopRunning || !streaming || eventSink == null || unicorn == null) return;

        try {
            // Collect samples from the Unicorn (each GetData() returns 1 sample = 17 floats)
            int samplesRead = 0;
            double[][] rawChunk = new double[N_EEG][50]; // Max ~25 samples per 100ms tick
            float batteryLevel = 0;

            while (samplesRead < 50) {
                float[] sample;
                try {
                    sample = unicorn.GetData();
                } catch (Exception e) {
                    // Timeout or no more data available right now
                    break;
                }

                // Extract EEG channels (indices 0-7)
                for (int ch = 0; ch < N_EEG; ch++) {
                    rawChunk[ch][samplesRead] = sample[ch];
                }

                batteryLevel = sample[14]; // Battery level
                samplesRead++;
            }

            if (samplesRead == 0) {
                scheduleNextTick();
                return;
            }

            // ── Synthetic Clock ────────────────────────────────────────────
            double now = System.currentTimeMillis() / 1000.0;
            double[] syntheticTimestamps = new double[samplesRead];
            for (int i = 0; i < samplesRead; i++) {
                double idealOffset = (globalSampleCount + i) / (double) SAMPLE_RATE;
                double chunkAnchor = now - idealOffset;

                if (globalTAnchor == null) {
                    globalTAnchor = chunkAnchor;
                } else {
                    globalTAnchor = Math.min(globalTAnchor, chunkAnchor);
                }
                syntheticTimestamps[i] = globalTAnchor + idealOffset;
            }
            globalSampleCount += samplesRead;

            // ── Trim raw chunk to actual size ──────────────────────────────
            double[][] rawEeg = new double[N_EEG][samplesRead];
            for (int ch = 0; ch < N_EEG; ch++) {
                System.arraycopy(rawChunk[ch], 0, rawEeg[ch], 0, samplesRead);
            }

            // ── ASR Artifact Rejection ─────────────────────────────────────
            if (isASRCalibrated()) {
                double[] flatRaw = new double[N_EEG * samplesRead];
                for (int ch = 0; ch < N_EEG; ch++) {
                    System.arraycopy(rawEeg[ch], 0, flatRaw, ch * samplesRead, samplesRead);
                }
                
                double[] flatCleanRaw = processASR(flatRaw, N_EEG, samplesRead);
                
                for (int ch = 0; ch < N_EEG; ch++) {
                    System.arraycopy(flatCleanRaw, ch * samplesRead, rawEeg[ch], 0, samplesRead);
                }
            }

            // ── Write to rolling buffer for DSP (post-ASR if calibrated) ───
            for (int i = 0; i < samplesRead; i++) {
                for (int ch = 0; ch < N_EEG; ch++) {
                    eegBuffer[ch][bufferWriteIndex] = rawEeg[ch][i];
                }
                bufferWriteIndex = (bufferWriteIndex + 1) % (SAMPLE_RATE * 4);
                bufferFillCount = Math.min(bufferFillCount + 1, SAMPLE_RATE * 4);
            }



            // ── Band power computation (from rolling buffer) ───────────────
            Map<String, Double> bands = computeBandPowers();

            // ── Build payload for Flutter ──────────────────────────────────
            Map<String, Object> payload = new HashMap<>();
            payload.put("sampleRate", SAMPLE_RATE);
            payload.put("status", "streaming");
            payload.put("rawFullRate", matrixToList(rawEeg, 1)); // Full 250Hz for quality engine
            payload.put("bands", bands);
            payload.put("ts", System.currentTimeMillis());
            payload.put("nSamples", samplesRead);
            payload.put("battery", (double) batteryLevel);

            // Send to Flutter on main thread
            new Handler(android.os.Looper.getMainLooper()).post(() -> {
                if (eventSink != null) {
                    eventSink.success(payload);
                }
            });

        } catch (Exception e) {
            Log.w(TAG, "streamTick error: " + e.getMessage());
        }

        scheduleNextTick();
    }

    private void scheduleNextTick() {
        if (streamLoopRunning && streamHandler != null) {
            streamHandler.postDelayed(this::streamTick, 100);
        }
    }

    // ── DSP Helpers ────────────────────────────────────────────────────────────

    /**
     * Compute band powers from the rolling 1-second buffer using BrainFlow DataFilter.
     * We compute PSD per-channel then average across channels.
     */
    private Map<String, Double> computeBandPowers() {
        Map<String, Double> result = new HashMap<>();
        String[] names = {"delta", "theta", "alpha", "beta", "gamma"};
        double[][] bandRanges = { {1.0, 4.0}, {4.0, 8.0}, {8.0, 13.0}, {13.0, 30.0}, {30.0, 45.0} };

        if (bufferFillCount < SAMPLE_RATE / 2) {
            // Not enough data yet — return zeros
            for (String name : names) result.put(name, 0.0);
            result.put("frontal_theta", 0.0);
            result.put("parietal_alpha", 0.0);
            return result;
        }

        try {
            double[] bandTotals = new double[names.length];

            for (int ch = 0; ch < N_EEG; ch++) {
                // Get a copy of the rolling buffer in time-order
                double[] data = getOrderedBuffer(ch);

                // Detrend the data to remove massive DC offset and linear drift
                // 2 = DetrendOperations.LINEAR
                try {
                    DataFilter.detrend(data, 2);
                } catch (Exception e) {
                    // Skip detrending if it fails
                }

                // Compute standard bands
                for (int b = 0; b < bandRanges.length; b++) {
                    try {
                        // Compute PSD using Welch method, then get band power
                        org.apache.commons.lang3.tuple.Pair<double[], double[]> psd =
                            DataFilter.get_psd_welch(data, 256, 128, SAMPLE_RATE, 3); // Blackman-Harris
                        double bp = DataFilter.get_band_power(psd, bandRanges[b][0], bandRanges[b][1]);
                        bandTotals[b] += bp;
                    } catch (Exception e) {
                        // Skip
                    }
                }

                // Compute specific channels for TAR
                if (ch == 0) { // Fz for Frontal Theta
                    try {
                        org.apache.commons.lang3.tuple.Pair<double[], double[]> psd =
                            DataFilter.get_psd_welch(data, 256, 128, SAMPLE_RATE, 3); // Blackman-Harris
                        double fTheta = DataFilter.get_band_power(psd, 4.0, 8.0);
                        result.put("frontal_theta", round6(fTheta));
                    } catch (Exception e) {
                        result.put("frontal_theta", 0.0);
                    }
                } else if (ch == 4) { // Pz for Parietal Alpha
                    try {
                        org.apache.commons.lang3.tuple.Pair<double[], double[]> psd =
                            DataFilter.get_psd_welch(data, 256, 128, SAMPLE_RATE, 3); // Blackman-Harris
                        double pAlpha = DataFilter.get_band_power(psd, 8.0, 13.0);
                        result.put("parietal_alpha", round6(pAlpha));
                    } catch (Exception e) {
                        result.put("parietal_alpha", 0.0);
                    }
                }
            }

            // Average across channels for general bands
            for (int b = 0; b < names.length; b++) {
                result.put(names[b], round6(bandTotals[b] / N_EEG));
            }
            
            // Ensure values exist if an error prevented them from being added
            result.putIfAbsent("frontal_theta", 0.0);
            result.putIfAbsent("parietal_alpha", 0.0);

        } catch (Exception e) {
            Log.w(TAG, "Band power computation failed: " + e.getMessage());
            for (String name : names) result.put(name, 0.0);
            result.put("frontal_theta", 0.0);
            result.put("parietal_alpha", 0.0);
        }

        return result;
    }

    /**
     * Get the rolling buffer for a channel in time-order (oldest → newest).
     */
    private double[] getOrderedBuffer(int channel) {
        int len = Math.min(bufferFillCount, SAMPLE_RATE * 4);
        double[] ordered = new double[len];

        if (bufferFillCount >= SAMPLE_RATE * 4) {
            // Buffer is full; read from bufferWriteIndex to end, then from 0 to bufferWriteIndex
            int readIdx = bufferWriteIndex; // oldest sample
            for (int i = 0; i < len; i++) {
                ordered[i] = eegBuffer[channel][readIdx];
                readIdx = (readIdx + 1) % (SAMPLE_RATE * 4);
            }
        } else {
            // Buffer not yet full
            System.arraycopy(eegBuffer[channel], 0, ordered, 0, len);
        }
        return ordered;
    }

    private ArrayList<ArrayList<Double>> matrixToList(double[][] matrix, int downsampleFactor) {
        ArrayList<ArrayList<Double>> result = new ArrayList<>();
        for (double[] row : matrix) {
            ArrayList<Double> channel = new ArrayList<>();
            for (int i = 0; i < row.length; i += downsampleFactor) {
                channel.add(round6(row[i]));
            }
            result.add(channel);
        }
        return result;
    }

    private Map<String, Object> deviceInfoMap() {
        Map<String, Object> info = new HashMap<>();
        info.put("prepared", sessionPrepared);
        info.put("streaming", streaming);
        info.put("sampleRate", SAMPLE_RATE);
        info.put("channelCount", N_EEG);
        info.put("boardId", 8); // Unicorn board ID
        info.put("boardName", "Unicorn Hybrid Black");
        info.put("connected", unicorn != null && unicorn.isConnected());
        return info;
    }

    private static double round6(double val) {
        return Math.round(val * 1e6) / 1e6;
    }
}
