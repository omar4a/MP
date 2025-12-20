"""
EEG bridge for Unicorn Hybrid Black -> Firebase RTDB.

This script connects to BrainFlow's UNICORN_BOARD, streams EEG, computes:
- per-channel contact quality (Good/Bad)
- band power averages (delta/theta/alpha/beta/gamma)
- a heuristic mental state label

It publishes results to the Realtime Database under /live.

Configuration (env or appsettings.json):
- EEG_DB_URL (or Firebase.DatabaseUrl)
- EEG_DB_AUTH (or Firebase.AuthToken)
- EEG_SERIAL_PORT
- EEG_BLE_MAC
- EEG_WINDOW_SECONDS (default 1.0)
- EEG_UPLOAD_SECONDS (default 1.0)
- EEG_COMMAND_POLL_SECONDS (default 1.0)
- EEG_STATUS_SECONDS (default max(1.0, upload))
- EEG_MAINS_HZ (default 50)
- EEG_CONTACT_RATIO (default 0.85)
- EEG_FLATLINE_RATIO (default 0.05)
- EEG_BRIDGE_VERBOSE=1 enables logging

Control channel:
- RTDB path /control/session with {command: "start"} or {command: "stop"}
- RTDB path /control/calibration with {stage: "eyes_closed|relaxed|focused", status: "running|complete"}
"""

import json
import logging
import os
import sys
import time
from collections import Counter, deque
from pathlib import Path
from typing import Optional
from urllib.parse import quote
from urllib.request import Request, urlopen

import numpy as np

try:
    from brainflow.board_shim import (
        BoardShim,
        BrainFlowInputParams,
        BoardIds,
        BrainFlowError,
    )
    from brainflow.data_filter import DataFilter
except Exception:
    raise

DEFAULT_DB_URL = "https://eegapp-bc3fa-default-rtdb.firebaseio.com"

logger = logging.getLogger("eeg_bridge")


def _configure_logging() -> None:
    level = logging.INFO if os.environ.get("EEG_BRIDGE_VERBOSE") else logging.WARNING
    logging.basicConfig(level=level, format="%(asctime)s %(levelname)s %(message)s")


def _as_float(value, fallback: float) -> float:
    try:
        return float(value)
    except Exception:
        return fallback


def _as_str(value) -> Optional[str]:
    if isinstance(value, str) and value.strip():
        return value.strip()
    return None


def _load_settings() -> dict:
    settings_path = Path(__file__).resolve().parents[1] / "appsettings.json"
    if not settings_path.exists():
        return {}
    try:
        with settings_path.open("r", encoding="utf-8") as handle:
            return json.load(handle)
    except Exception:
        logger.warning("Failed to read appsettings.json; using defaults.")
        return {}


class RtdbClient:
    def __init__(self, base_url: str, auth_token: Optional[str], timeout: float = 5.0) -> None:
        self.base_url = base_url.rstrip("/")
        self.auth_token = auth_token or None
        self.timeout = timeout

    def _url(self, path: str) -> str:
        url = f"{self.base_url}/{path}.json"
        if self.auth_token:
            return f"{url}?auth={quote(self.auth_token)}"
        return url

    def patch(self, path: str, payload: dict) -> None:
        data = json.dumps(payload).encode("utf-8")
        request = Request(self._url(path), data=data, method="PATCH")
        request.add_header("Content-Type", "application/json")
        with urlopen(request, timeout=self.timeout) as response:
            response.read()

    def get(self, path: str):
        request = Request(self._url(path), method="GET")
        with urlopen(request, timeout=self.timeout) as response:
            data = response.read()
        if not data:
            return None
        return json.loads(data.decode("utf-8"))


def compute_channel_quality(
    window,
    eeg_channels,
    baseline_rms=None,
    good_ratio=0.6,
    min_abs_rms=1e-3,
    flatline_ratio=0.05,
):
    """Assess contact quality per channel using RMS + flatline checks.

    Returns (qualities, rms_values)
    - window: channels x samples numpy array
    - baseline_rms: optional list/array of baseline (calibrated) RMS per channel
    - good_ratio: when baseline is provided, a channel is Good if rms >= baseline * good_ratio
    - When baseline is not provided, an adaptive threshold uses median RMS: Good if rms >= median_rms * good_ratio
    - flatline_ratio: if channel stddev < median_std * flatline_ratio -> Bad (likely flat / disconnected)
    """
    if window is None or window.size == 0:
        return (["Bad" for _ in eeg_channels], [0.0 for _ in eeg_channels])

    rms_list = []
    std_list = []
    for ch in eeg_channels:
        try:
            ch_data = window[ch]
            if ch_data.size == 0:
                rms = 0.0
                st = 0.0
            else:
                rms = float(np.sqrt(np.mean(np.square(ch_data))))
                st = float(np.std(ch_data))
        except Exception:
            rms = 0.0
            st = 0.0
        rms_list.append(rms)
        std_list.append(st)

    rms_arr = np.array(rms_list)
    std_arr = np.array(std_list)

    median_rms = float(np.median(rms_arr)) if rms_arr.size > 0 else 0.0
    median_std = float(np.median(std_arr)) if std_arr.size > 0 else 0.0

    qualities = []
    for i, _ in enumerate(eeg_channels):
        rms = rms_list[i]
        st = std_list[i]

        # Rule 1: very low absolute RMS -> Bad
        if rms < min_abs_rms:
            qualities.append("Bad")
            continue

        # Rule 2: flatline / tiny std compared to others -> Bad
        if median_std > 0 and st < (median_std * flatline_ratio):
            qualities.append("Bad")
            continue

        # Rule 3: if calibration baseline present, compare to it
        if baseline_rms is not None:
            base = baseline_rms[i]
            if base <= 0 or base < min_abs_rms:
                thresh = max(min_abs_rms, median_rms * good_ratio)
            else:
                thresh = max(min_abs_rms, base * good_ratio)
        else:
            thresh = max(min_abs_rms, median_rms * good_ratio)

        qualities.append("Good" if rms >= thresh else "Bad")

    return (qualities, rms_list)


def compute_band_powers(window, eeg_channels, sampling_rate, apply_filter=False):
    """Return dictionary of avg band powers across channels for standard bands."""
    bands = [(1.0, 4.0), (4.0, 8.0), (8.0, 13.0), (13.0, 30.0), (30.0, 45.0)]
    avg, std = DataFilter.get_custom_band_powers(
        window,
        bands,
        eeg_channels,
        sampling_rate,
        apply_filter,
    )
    names = ["delta", "theta", "alpha", "beta", "gamma"]
    return {n: float(avg[i]) for i, n in enumerate(names)}, {
        n: float(std[i]) for i, n in enumerate(names)
    }


def infer_mental_state(avg_band_powers):
    """Return a crude mental state label based on relative band power patterns."""
    delta = avg_band_powers.get("delta", 0.0)
    theta = avg_band_powers.get("theta", 0.0)
    alpha = avg_band_powers.get("alpha", 0.0)
    beta = avg_band_powers.get("beta", 0.0)
    gamma = avg_band_powers.get("gamma", 0.0)

    total = delta + theta + alpha + beta + gamma
    eps = 1e-12
    if total <= eps:
        return "Unknown"
    frac = {
        "delta": delta / (total + eps),
        "theta": theta / (total + eps),
        "alpha": alpha / (total + eps),
        "beta": beta / (total + eps),
        "gamma": gamma / (total + eps),
    }

    if frac["gamma"] >= 0.40 and frac["gamma"] > frac["beta"]:
        return "Creative/High Activity"
    if frac["theta"] >= 0.30 and frac["theta"] > frac["alpha"] and frac["theta"] > frac["beta"]:
        return "Drowsy"
    if frac["beta"] >= 0.25 and frac["beta"] > frac["alpha"]:
        return "Focused/Alert"
    if frac["alpha"] >= 0.30 and frac["alpha"] > frac["beta"]:
        return "Relaxed/Meditation"
    return "Neutral"


def _average_band_samples(samples):
    if not samples:
        return None
    totals = {key: 0.0 for key in samples[0].keys()}
    for sample in samples:
        for key, value in sample.items():
            totals[key] += float(value)
    count = float(len(samples))
    return {key: totals[key] / count for key in totals}


def _average_rms_samples(samples):
    if not samples:
        return None
    arr = np.array(samples, dtype=float)
    return [float(v) for v in np.mean(arr, axis=0)]


def main() -> None:
    _configure_logging()
    try:
        BoardShim.disable_board_logger()
    except Exception:
        pass

    settings = _load_settings()
    firebase_cfg = settings.get("Firebase", {}) if isinstance(settings, dict) else {}
    session_cfg = settings.get("Session", {}) if isinstance(settings, dict) else {}

    database_url = (
        os.environ.get("EEG_DB_URL")
        or firebase_cfg.get("DatabaseUrl")
        or DEFAULT_DB_URL
    )
    auth_token = os.environ.get("EEG_DB_AUTH") or firebase_cfg.get("AuthToken")

    serial_port = _as_str(os.environ.get("EEG_SERIAL_PORT"))
    mac_address = _as_str(os.environ.get("EEG_BLE_MAC"))

    window_seconds = _as_float(
        os.environ.get("EEG_WINDOW_SECONDS"),
        session_cfg.get("WindowSeconds", 1.0),
    )
    upload_seconds = _as_float(
        os.environ.get("EEG_UPLOAD_SECONDS"),
        window_seconds,
    )
    command_poll_seconds = _as_float(
        os.environ.get("EEG_COMMAND_POLL_SECONDS"),
        1.0,
    )
    status_update_seconds = _as_float(
        os.environ.get("EEG_STATUS_SECONDS"),
        max(1.0, upload_seconds),
    )
    mains_hz = _as_float(
        os.environ.get("EEG_MAINS_HZ"),
        session_cfg.get("MainsHz", 50.0),
    )
    contact_ratio = _as_float(os.environ.get("EEG_CONTACT_RATIO"), 0.85)
    flatline_ratio = _as_float(os.environ.get("EEG_FLATLINE_RATIO"), 0.05)

    params = BrainFlowInputParams()
    if serial_port:
        params.serial_port = serial_port
    if mac_address:
        params.mac_address = mac_address

    board_id = BoardIds.UNICORN_BOARD
    board = BoardShim(board_id, params)
    session_prepared = False
    streaming = False
    client = RtdbClient(database_url, auth_token)

    try:
        board.prepare_session()
        session_prepared = True

        eeg_channels = BoardShim.get_eeg_channels(board_id)
        sample_rate = BoardShim.get_sampling_rate(board_id)
        window_size = max(1, int(sample_rate * max(0.2, window_seconds)))

        baseline_rms = None
        min_abs_rms = 1e-3
        try:
            seed = board.get_current_board_data(window_size * 2)
            if seed is not None and seed.size > 0:
                _, seed_rms = compute_channel_quality(
                    seed,
                    eeg_channels,
                    baseline_rms=None,
                    good_ratio=contact_ratio,
                    min_abs_rms=0.0,
                    flatline_ratio=flatline_ratio,
                )
                if seed_rms:
                    median_seed = sorted(seed_rms)[len(seed_rms) // 2]
                    min_abs_rms = max(1e-3, median_seed * 0.05)
        except Exception:
            pass

        calibration_state = {"stage": None, "status": None}
        last_calibration_state = {"stage": None, "status": None}
        calibration_band_samples = {}
        calibration_rms_samples = {}
        calibration_profiles = {}
        calibration_rms_profiles = {}

        state_history = deque(maxlen=5)
        last_upload = 0.0
        last_status = 0.0
        last_command_check = 0.0
        streaming = False
        desired_command = "stop"

        while True:
            now = time.monotonic()
            if now - last_command_check >= command_poll_seconds:
                command_read_ok = False
                try:
                    cmd_payload = client.get("control/session")
                    command_read_ok = True
                except Exception as exc:
                    logger.warning("RTDB command read failed: %s", exc)
                    cmd_payload = None
                if command_read_ok:
                    if isinstance(cmd_payload, dict):
                        command = cmd_payload.get("command")
                        if isinstance(command, str) and command.strip():
                            desired_command = command.strip().lower()
                        else:
                            desired_command = "stop"
                    else:
                        desired_command = "stop"

                calibration_read_ok = False
                try:
                    calibration_payload = client.get("control/calibration")
                    calibration_read_ok = True
                except Exception as exc:
                    logger.warning("RTDB calibration read failed: %s", exc)
                    calibration_payload = None
                if calibration_read_ok:
                    stage = None
                    status = None
                    if isinstance(calibration_payload, dict):
                        raw_stage = calibration_payload.get("stage")
                        raw_status = calibration_payload.get("status")
                        if isinstance(raw_stage, str) and raw_stage.strip():
                            stage = raw_stage.strip().lower()
                        if isinstance(raw_status, str) and raw_status.strip():
                            status = raw_status.strip().lower()
                    calibration_state = {"stage": stage, "status": status}

                    if (
                        last_calibration_state["status"] == "running"
                        and (
                            calibration_state["status"] != "running"
                            or calibration_state["stage"] != last_calibration_state["stage"]
                        )
                    ):
                        stage_done = last_calibration_state["stage"]
                        if stage_done:
                            band_samples = calibration_band_samples.pop(stage_done, [])
                            rms_samples = calibration_rms_samples.pop(stage_done, [])
                            avg_bands = _average_band_samples(band_samples)
                            avg_rms = _average_rms_samples(rms_samples)
                            if avg_bands:
                                calibration_profiles[stage_done] = avg_bands
                            if avg_rms:
                                calibration_rms_profiles[stage_done] = avg_rms
                                if stage_done == "relaxed":
                                    baseline_rms = avg_rms
                                elif baseline_rms is None:
                                    baseline_rms = avg_rms
                            if calibration_profiles or calibration_rms_profiles:
                                profiles_payload = {
                                    key: {band: round(float(val), 6) for band, val in profile.items()}
                                    for key, profile in calibration_profiles.items()
                                }
                                rms_payload = {
                                    key: [round(float(val), 4) for val in vals]
                                    for key, vals in calibration_rms_profiles.items()
                                }
                                calibration_payload = {
                                    "calibration": {
                                        "updatedAt": int(time.time() * 1000),
                                        "stage": stage_done,
                                        "status": "complete",
                                        "profiles": profiles_payload,
                                        "rmsProfiles": rms_payload,
                                    }
                                }
                                if baseline_rms:
                                    calibration_payload["calibration"]["baselineRms"] = [
                                        round(float(val), 4) for val in baseline_rms
                                    ]
                                try:
                                    client.patch("live", calibration_payload)
                                except Exception as exc:
                                    logger.warning("RTDB calibration update failed: %s", exc)
                    last_calibration_state = calibration_state.copy()
                last_command_check = now

            should_stream = desired_command == "start"
            if should_stream and not streaming:
                try:
                    board.start_stream()
                    streaming = True
                    state_history.clear()
                    baseline_rms = None
                    calibration_state = {"stage": None, "status": None}
                    last_calibration_state = {"stage": None, "status": None}
                    calibration_band_samples.clear()
                    calibration_rms_samples.clear()
                    calibration_profiles.clear()
                    calibration_rms_profiles.clear()
                except BrainFlowError as exc:
                    logger.warning("Failed to start stream: %s", exc)
                    streaming = False
            elif not should_stream and streaming:
                try:
                    board.stop_stream()
                except Exception:
                    pass
                streaming = False
                state_history.clear()

            if not streaming:
                if now - last_status >= status_update_seconds:
                    payload = {
                        "updatedAt": int(time.time() * 1000),
                        "session": {"status": "stopped"},
                        "state": {"label": "Stopped"},
                        "electrodes": {},
                        "bands": {},
                    }
                    try:
                        client.patch("live", payload)
                    except Exception as exc:
                        logger.warning("RTDB update failed: %s", exc)
                    last_status = now
                time.sleep(0.05)
                continue

            if now - last_upload < upload_seconds:
                time.sleep(0.05)
                continue

            data = board.get_current_board_data(window_size)
            if data is None or data.size == 0:
                last_upload = now
                continue

            qualities, rms_vals = compute_channel_quality(
                data,
                eeg_channels,
                baseline_rms=baseline_rms,
                good_ratio=contact_ratio,
                min_abs_rms=min_abs_rms,
                flatline_ratio=flatline_ratio,
            )

            electrodes_payload = {}
            for idx, (q, rms) in enumerate(zip(qualities, rms_vals), start=1):
                electrodes_payload[f"eeg{idx}"] = {
                    "label": q,
                    "rms": round(float(rms), 4),
                }

            good_chs = [eeg_channels[i] for i, q in enumerate(qualities) if q == "Good"]
            if len(good_chs) >= 2:
                window = np.array(data, copy=True)
                window = window - np.mean(window, axis=1, keepdims=True)
                try:
                    for ch in good_chs:
                        arr = window[ch].astype(float).copy()
                        DataFilter.perform_bandpass(arr, sample_rate, 1.0, 45.0, 4, 0)
                        if mains_hz:
                            DataFilter.perform_bandstop(arr, sample_rate, mains_hz, 4)
                        window[ch] = arr
                except Exception:
                    pass
                bands_avg, _ = compute_band_powers(
                    window,
                    good_chs,
                    sample_rate,
                    apply_filter=False,
                )
                state = infer_mental_state(bands_avg)
            else:
                bands_avg = {
                    "delta": 0.0,
                    "theta": 0.0,
                    "alpha": 0.0,
                    "beta": 0.0,
                    "gamma": 0.0,
                }
                state = "Unknown"

            if calibration_state["status"] == "running" and calibration_state["stage"]:
                stage = calibration_state["stage"]
                calibration_band_samples.setdefault(stage, []).append(bands_avg.copy())
                calibration_rms_samples.setdefault(stage, []).append(list(rms_vals))

            state_history.append(state)
            if state_history:
                state = Counter(state_history).most_common(1)[0][0]

            payload = {
                "updatedAt": int(time.time() * 1000),
                "electrodes": electrodes_payload,
                "bands": {k: round(float(v), 6) for k, v in bands_avg.items()},
                "state": {"label": state},
            }
            session_payload = {"status": "running"}
            if desired_command:
                session_payload["command"] = desired_command
            payload["session"] = session_payload

            try:
                client.patch("live", payload)
            except Exception as exc:
                logger.warning("RTDB update failed: %s", exc)

            last_upload = now

    except KeyboardInterrupt:
        pass
    except BrainFlowError as exc:
        logger.error("BrainFlow error: %s", exc)
        sys.exit(1)
    finally:
        if streaming:
            try:
                board.stop_stream()
            except Exception:
                pass
        if session_prepared:
            try:
                board.release_session()
            except Exception:
                pass


if __name__ == "__main__":
    main()
