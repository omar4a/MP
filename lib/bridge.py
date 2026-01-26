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
- EEG_FCM_SERVICE_ACCOUNT (or Firebase.FcmServiceAccountPath)
- EEG_FCM_SERVER_KEY (or Firebase.FcmServerKey) [legacy fallback]
- EEG_SERIAL_PORT
- EEG_BLE_MAC
- EEG_WINDOW_SECONDS (default 1.0)
- EEG_UPLOAD_SECONDS (default 1.0)
- EEG_COMMAND_POLL_SECONDS (default 1.0)
- EEG_STATUS_SECONDS (default max(1.0, upload))
- EEG_HISTORY_SECONDS (default 5.0)
- EEG_HISTORY_DAYS (default 90)
- EEG_MAINS_HZ (default 50)
- EEG_CONTACT_RATIO (default 0.85)
- EEG_FLATLINE_RATIO (default 0.05)
- EEG_WS_HOST (default 0.0.0.0)
- EEG_WS_PORT (default 8765)
- EEG_WS_DOWNSAMPLE (default 4)
- EEG_WS_ENABLED=0 disables websocket streaming
- EEG_BRIDGE_VERBOSE=1 enables logging

Control channel:
- RTDB path /control/session with {command: "start" | "stop" | "calibrate"}
- RTDB path /control/calibration with {stage: "eyes_closed|relaxed|focused", status: "running|complete"}
- RTDB path /control/schedule with {startAt, stopAt, startBy, stopBy} epoch ms timestamps
"""

import asyncio
import json
import logging
import os
import re
import sys
import threading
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

# Import EEG processing module
try:
    from eeg_processing import EEGProcessor
    EEG_PROCESSOR_AVAILABLE = True
except ImportError:
    EEGProcessor = None
    EEG_PROCESSOR_AVAILABLE = False

try:
    import websockets
    WEBSOCKETS_AVAILABLE = True
    WEBSOCKETS_ERROR = None
except Exception as exc:
    websockets = None
    WEBSOCKETS_AVAILABLE = False
    WEBSOCKETS_ERROR = exc

GOOGLE_AUTH_TRANSPORT = None
try:
    from google.oauth2 import service_account
    try:
        from google.auth.transport.requests import Request as GoogleAuthRequest
        GOOGLE_AUTH_TRANSPORT = "requests"
    except Exception as exc:
        try:
            from google.auth.transport.urllib3 import Request as GoogleAuthRequest
            GOOGLE_AUTH_TRANSPORT = "urllib3"
        except Exception as exc2:
            raise RuntimeError(
                "google-auth transport import failed "
                f"(requests error: {exc}; urllib3 error: {exc2})"
            )
    GOOGLE_AUTH_AVAILABLE = True
    GOOGLE_AUTH_ERROR = None
except Exception as exc:
    service_account = None
    GoogleAuthRequest = None
    GOOGLE_AUTH_AVAILABLE = False
    GOOGLE_AUTH_ERROR = exc

DEFAULT_DB_URL = "https://eegapp-bc3fa-default-rtdb.firebaseio.com"
FCM_LEGACY_ENDPOINT = "https://fcm.googleapis.com/fcm/send"
FCM_V1_SCOPE = "https://www.googleapis.com/auth/firebase.messaging"
FCM_V1_ENDPOINT = "https://fcm.googleapis.com/v1/projects/{project_id}/messages:send"

logger = logging.getLogger("eeg_bridge")
BAND_KEYS = ("delta", "theta", "alpha", "beta", "gamma")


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

    def delete(self, path: str) -> None:
        request = Request(self._url(path), method="DELETE")
        with urlopen(request, timeout=self.timeout) as response:
            response.read()


class WsBroadcaster:
    def __init__(self, host: str, port: int) -> None:
        self.host = host
        self.port = port
        self._loop = None
        self._thread = None
        self._ready = threading.Event()
        self._clients = set()

    async def _handler(self, websocket, _path=None) -> None:
        self._clients.add(websocket)
        try:
            async for _ in websocket:
                pass
        except Exception:
            pass
        finally:
            self._clients.discard(websocket)

    async def _serve(self) -> None:
        async with websockets.serve(
            self._handler,
            self.host,
            self.port,
            ping_interval=20,
            ping_timeout=20,
            max_size=2**20,
        ):
            self._ready.set()
            await asyncio.Future()

    def start(self) -> None:
        if self._thread is not None:
            return
        self._thread = threading.Thread(
            target=self._run_loop,
            name="eeg_ws",
            daemon=True,
        )
        self._thread.start()
        self._ready.wait(timeout=2.0)

    def _run_loop(self) -> None:
        self._loop = asyncio.new_event_loop()
        asyncio.set_event_loop(self._loop)
        try:
            self._loop.run_until_complete(self._serve())
        finally:
            self._loop.close()

    def broadcast(self, payload: dict) -> None:
        if self._loop is None:
            return
        try:
            message = json.dumps(payload)
        except Exception:
            return
        asyncio.run_coroutine_threadsafe(self._broadcast(message), self._loop)

    async def _broadcast(self, message: str) -> None:
        if not self._clients:
            return
        stale = []
        for client in list(self._clients):
            try:
                await client.send(message)
            except Exception:
                stale.append(client)
        for client in stale:
            self._clients.discard(client)


def _downsample_values(values, factor: int):
    if factor <= 1:
        return values
    return values[::factor]


def _build_ws_samples(window, eeg_channels, downsample: int):
    samples = []
    for ch in eeg_channels:
        try:
            series = window[ch]
        except Exception:
            series = []
        series = _downsample_values(series, downsample)
        samples.append([round(float(val), 6) for val in series])
    return samples


def _load_fcm_service_account_path(firebase_cfg: dict) -> Optional[str]:
    path = (
        os.environ.get("EEG_FCM_SERVICE_ACCOUNT")
        or os.environ.get("EEG_FCM_SERVICE_ACCOUNT_PATH")
        or os.environ.get("GOOGLE_APPLICATION_CREDENTIALS")
    )
    if not path and isinstance(firebase_cfg, dict):
        path = (
            firebase_cfg.get("FcmServiceAccountPath")
            or firebase_cfg.get("FcmServiceAccount")
            or firebase_cfg.get("ServiceAccountPath")
        )
    if not path:
        return None
    return str(Path(path).expanduser())


def _load_fcm_server_key(firebase_cfg: dict) -> Optional[str]:
    key = os.environ.get("EEG_FCM_SERVER_KEY") or os.environ.get("FCM_SERVER_KEY")
    if key:
        return _as_str(key)
    if isinstance(firebase_cfg, dict):
        key = firebase_cfg.get("FcmServerKey") or firebase_cfg.get("FCMServerKey")
    return _as_str(key)


def _day_key_for_ms(ts_ms: int) -> str:
    return time.strftime("%Y%m%d", time.gmtime(ts_ms / 1000.0))


def _sanitize_key(value: str) -> str:
    cleaned = re.sub(r"[^A-Za-z0-9_-]+", "_", value).strip("_")
    return cleaned or "Unknown"


def _default_summary() -> dict:
    return {
        "count": 0,
        "bandSums": {key: 0.0 for key in BAND_KEYS},
        "stateCounts": {},
        "stateLabels": {},
        "firstAt": None,
        "lastAt": None,
        "updatedAt": None,
    }


def _load_day_summary(client: RtdbClient, uid: str, day_key: str) -> dict:
    summary = _default_summary()
    try:
        payload = client.get(f"history/{uid}/days/{day_key}/summary")
    except Exception as exc:
        logger.warning("RTDB summary read failed: %s", exc)
        return summary
    if not isinstance(payload, dict):
        return summary
    count = payload.get("count")
    if isinstance(count, (int, float)):
        summary["count"] = int(count)
    band_sums = payload.get("bandSums")
    if isinstance(band_sums, dict):
        for key in BAND_KEYS:
            value = band_sums.get(key)
            if isinstance(value, (int, float)):
                summary["bandSums"][key] = float(value)
    state_counts = payload.get("stateCounts")
    if isinstance(state_counts, dict):
        summary["stateCounts"] = {
            str(k): int(v)
            for k, v in state_counts.items()
            if isinstance(v, (int, float))
        }
    state_labels = payload.get("stateLabels")
    if isinstance(state_labels, dict):
        summary["stateLabels"] = {
            str(k): str(v)
            for k, v in state_labels.items()
            if isinstance(v, str)
        }
    for key in ("firstAt", "lastAt", "updatedAt"):
        value = payload.get(key)
        if isinstance(value, (int, float)):
            summary[key] = int(value)
    return summary


def _update_summary(summary: dict, bands: dict, state_label: str, ts_ms: int) -> dict:
    summary["count"] = int(summary.get("count", 0)) + 1
    band_sums = summary.get("bandSums") or {key: 0.0 for key in BAND_KEYS}
    for key in BAND_KEYS:
        band_sums[key] = float(band_sums.get(key, 0.0)) + float(bands.get(key, 0.0))
    summary["bandSums"] = band_sums

    state_key = _sanitize_key(state_label)
    state_counts = summary.get("stateCounts") or {}
    state_counts[state_key] = int(state_counts.get(state_key, 0)) + 1
    summary["stateCounts"] = state_counts

    state_labels = summary.get("stateLabels") or {}
    state_labels[state_key] = state_label
    summary["stateLabels"] = state_labels

    if summary.get("firstAt") is None:
        summary["firstAt"] = ts_ms
    summary["lastAt"] = ts_ms
    summary["updatedAt"] = ts_ms
    return summary

class FcmV1Client:
    def __init__(self, service_account_path: str, project_id: Optional[str] = None) -> None:
        if not GOOGLE_AUTH_AVAILABLE:
            raise RuntimeError("google-auth is required for FCM v1.")
        self._credentials = service_account.Credentials.from_service_account_file(
            service_account_path,
            scopes=[FCM_V1_SCOPE],
        )
        self.project_id = project_id or self._credentials.project_id
        if not self.project_id:
            raise ValueError("FCM v1 requires project_id from service account.")
        self._auth_request = GoogleAuthRequest()

    def _access_token(self) -> Optional[str]:
        if not self._credentials.valid:
            self._credentials.refresh(self._auth_request)
        return self._credentials.token

    def send(self, tokens, title: str, body: str, data: dict) -> None:
        if not tokens:
            return
        access_token = self._access_token()
        if not access_token:
            return
        url = FCM_V1_ENDPOINT.format(project_id=self.project_id)
        payload_data = {str(key): str(value) for key, value in data.items()}
        for token in tokens:
            message = {
                "token": token,
                "notification": {"title": title, "body": body},
                "data": payload_data,
                "android": {"priority": "HIGH"},
            }
            request = Request(
                url,
                data=json.dumps({"message": message}).encode("utf-8"),
                method="POST",
            )
            request.add_header("Authorization", f"Bearer {access_token}")
            request.add_header("Content-Type", "application/json; charset=utf-8")
            try:
                with urlopen(request, timeout=5) as response:
                    response.read()
            except Exception as exc:
                logger.warning("FCM v1 send failed: %s", exc)


def _chunk_tokens(tokens, size=500):
    for idx in range(0, len(tokens), size):
        yield tokens[idx : idx + size]


def _fetch_user_tokens(client: RtdbClient, uid: Optional[str]):
    if not uid:
        return []
    try:
        payload = client.get(f"users/{uid}/notificationTokens")
    except Exception as exc:
        logger.warning("RTDB token read failed: %s", exc)
        return []
    if not isinstance(payload, dict):
        return []
    tokens = []
    for entry in payload.values():
        if isinstance(entry, dict):
            token = entry.get("token")
            if isinstance(token, str) and token.strip():
                tokens.append(token.strip())
    return list(dict.fromkeys(tokens))


def _send_legacy_fcm_notification(
    server_key: Optional[str], tokens, title: str, body: str, data: dict
):
    if not server_key or not tokens:
        return
    headers = {
        "Authorization": f"key={server_key}",
        "Content-Type": "application/json",
    }
    payload_data = {str(key): str(value) for key, value in data.items()}
    for batch in _chunk_tokens(tokens):
        payload = {
            "registration_ids": batch,
            "priority": "high",
            "notification": {"title": title, "body": body},
            "data": payload_data,
        }
        request = Request(
            FCM_LEGACY_ENDPOINT,
            data=json.dumps(payload).encode("utf-8"),
            method="POST",
            headers=headers,
        )
        try:
            with urlopen(request, timeout=5) as response:
                response.read()
        except Exception as exc:
            logger.warning("FCM legacy send failed: %s", exc)


def _write_alert(client: RtdbClient, uid: Optional[str], alert_type: str, title: str, body: str) -> None:
    if not uid:
        return
    ts_ms = int(time.time() * 1000)
    alert_id = f"{ts_ms}_{int(time.time_ns() % 1000000):06d}"
    payload = {
        alert_id: {
            "type": alert_type,
            "title": title,
            "body": body,
            "source": "bridge",
            "createdAt": ts_ms,
        }
    }
    try:
        client.patch(f"users/{uid}/alerts", payload)
    except Exception as exc:
        logger.warning("RTDB alert write failed: %s", exc)


def _notify_schedule(
    client: RtdbClient,
    fcm_client: Optional[FcmV1Client],
    server_key: Optional[str],
    action: str,
    uid: Optional[str],
    scheduled_at: Optional[int],
):
    if action not in {"calibrate", "stop"}:
        return
    if not uid:
        return
    tokens = _fetch_user_tokens(client, uid)
    if action == "calibrate":
        title = "Scheduled session start"
        body = "Your scheduled session is starting. Calibration is ready."
        data = {
            "action": "schedule_start",
            "scheduledAt": scheduled_at or 0,
            "targetUid": uid or "",
        }
    else:
        title = "Scheduled session stop"
        body = "Your scheduled session has been stopped."
        data = {
            "action": "schedule_stop",
            "scheduledAt": scheduled_at or 0,
            "targetUid": uid or "",
        }
    if tokens:
        if fcm_client is not None:
            fcm_client.send(tokens, title, body, data)
        else:
            _send_legacy_fcm_notification(server_key, tokens, title, body, data)
    _write_alert(client, uid, data["action"], title, body)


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
    ws_cfg = settings.get("WebSocket", {}) if isinstance(settings, dict) else {}

    database_url = (
        os.environ.get("EEG_DB_URL")
        or firebase_cfg.get("DatabaseUrl")
        or DEFAULT_DB_URL
    )
    auth_token = os.environ.get("EEG_DB_AUTH") or firebase_cfg.get("AuthToken")
    fcm_server_key = _load_fcm_server_key(firebase_cfg)
    fcm_service_account_path = _load_fcm_service_account_path(firebase_cfg)
    fcm_project_id = None
    if isinstance(firebase_cfg, dict):
        fcm_project_id = firebase_cfg.get("ProjectId") or firebase_cfg.get("projectId")

    fcm_client = None
    if fcm_service_account_path:
        if not GOOGLE_AUTH_AVAILABLE:
            logger.warning(
                "FCM v1 requires google-auth + requests/urllib3; install with %s -m pip install google-auth[requests] (import error: %s)",
                sys.executable,
                GOOGLE_AUTH_ERROR,
            )
        elif not Path(fcm_service_account_path).exists():
            logger.warning("FCM service account not found: %s", fcm_service_account_path)
        else:
            try:
                fcm_client = FcmV1Client(
                    fcm_service_account_path,
                    project_id=fcm_project_id,
                )
            except Exception as exc:
                logger.warning("Failed to init FCM v1 client: %s", exc)

    history_interval_seconds = _as_float(
        os.environ.get("EEG_HISTORY_SECONDS"),
        session_cfg.get("HistorySeconds", 5.0),
    )
    history_retention_days = int(
        _as_float(os.environ.get("EEG_HISTORY_DAYS"), session_cfg.get("HistoryDays", 90))
    )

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

    channel_labels = None
    raw_labels = session_cfg.get("ChannelLabels") if isinstance(session_cfg, dict) else None
    if isinstance(raw_labels, list):
        labels = []
        for label in raw_labels:
            if isinstance(label, str) and label.strip():
                labels.append(label.strip())
            elif label is not None:
                labels.append(str(label))
        if labels:
            channel_labels = labels

    ws_enabled_raw = os.environ.get("EEG_WS_ENABLED")
    if ws_enabled_raw is None and isinstance(ws_cfg, dict):
        ws_enabled_raw = ws_cfg.get("Enabled")
    ws_enabled = True
    if ws_enabled_raw is not None:
        ws_enabled = str(ws_enabled_raw).strip().lower() not in {
            "0",
            "false",
            "no",
            "off",
        }
    ws_host = _as_str(os.environ.get("EEG_WS_HOST"))
    if not ws_host and isinstance(ws_cfg, dict):
        ws_host = _as_str(ws_cfg.get("Host"))
    ws_host = ws_host or "0.0.0.0"
    ws_port = int(
        _as_float(
            os.environ.get("EEG_WS_PORT"),
            ws_cfg.get("Port", 8765) if isinstance(ws_cfg, dict) else 8765,
        )
    )
    ws_downsample = int(
        _as_float(
            os.environ.get("EEG_WS_DOWNSAMPLE"),
            ws_cfg.get("Downsample", 4) if isinstance(ws_cfg, dict) else 4,
        )
    )
    if ws_downsample < 1:
        ws_downsample = 1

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
    ws_broadcaster = None
    if ws_enabled:
        if WEBSOCKETS_AVAILABLE:
            ws_broadcaster = WsBroadcaster(ws_host, ws_port)
            ws_broadcaster.start()
        else:
            logger.warning("WebSocket disabled (websockets import failed: %s).", WEBSOCKETS_ERROR)

    try:
        board.prepare_session()
        session_prepared = True

        eeg_channels = BoardShim.get_eeg_channels(board_id)
        sample_rate = BoardShim.get_sampling_rate(board_id)
        try:
            resistance_channels = BoardShim.get_resistance_channels(board_id)
        except Exception:
            resistance_channels = []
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

        # Initialize EEG processor for multi-pipeline processing
        eeg_processor = None
        if EEG_PROCESSOR_AVAILABLE:
            try:
                eeg_processor = EEGProcessor(
                    n_channels=len(eeg_channels),
                    sample_rate=float(sample_rate),
                    lowcut=1.0,
                    highcut=45.0,
                    notch_freq=mains_hz if mains_hz else 50.0,
                    gedai_threshold_mode='auto',  # Balanced mode
                )
                logger.info("EEG processor initialized with GEDAI support")
            except Exception as exc:
                logger.warning("Failed to initialize EEG processor: %s", exc)
                eeg_processor = None
        else:
            logger.info("EEG processor not available, using legacy filtering")

        state_history = deque(maxlen=5)
        last_upload = 0.0
        last_status = 0.0
        last_command_check = 0.0
        streaming = False
        desired_command = "stop"
        active_uid = None
        last_history_upload = 0.0
        last_retention_day = {}
        summary_cache = {}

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
                        requested_by = cmd_payload.get("requestedBy")
                        if isinstance(requested_by, str) and requested_by.strip():
                            active_uid = requested_by.strip()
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

                schedule_read_ok = False
                try:
                    schedule_payload = client.get("control/schedule")
                    schedule_read_ok = True
                except Exception as exc:
                    logger.warning("RTDB schedule read failed: %s", exc)
                    schedule_payload = None
                if schedule_read_ok:
                    start_at = None
                    stop_at = None
                    start_by = None
                    stop_by = None
                    start_by_email = None
                    stop_by_email = None
                    if isinstance(schedule_payload, dict):
                        raw_start = schedule_payload.get("startAt")
                        raw_stop = schedule_payload.get("stopAt")
                        if isinstance(raw_start, (int, float)):
                            start_at = int(raw_start)
                        if isinstance(raw_stop, (int, float)):
                            stop_at = int(raw_stop)
                        start_by = _as_str(schedule_payload.get("startBy"))
                        stop_by = _as_str(schedule_payload.get("stopBy"))
                        start_by_email = _as_str(schedule_payload.get("startByEmail"))
                        stop_by_email = _as_str(schedule_payload.get("stopByEmail"))
                    now_ms = int(time.time() * 1000)
                    schedule_action = None
                    schedule_notify_uid = None
                    schedule_notify_time = None
                    schedule_update = {}
                    if stop_at is not None and now_ms >= stop_at:
                        if streaming:
                            schedule_action = "stop"
                            schedule_notify_uid = stop_by
                            schedule_notify_time = stop_at
                        schedule_update["stopAt"] = None
                        schedule_update["stopBy"] = None
                        schedule_update["stopHandledAt"] = now_ms
                        if start_at is not None and now_ms >= start_at:
                            schedule_update["startAt"] = None
                            schedule_update["startBy"] = None
                            schedule_update["startHandledAt"] = now_ms
                    elif start_at is not None and now_ms >= start_at:
                        if not streaming:
                            schedule_action = "calibrate"
                            schedule_notify_uid = start_by
                            schedule_notify_time = start_at
                        schedule_update["startAt"] = None
                        schedule_update["startBy"] = None
                        schedule_update["startHandledAt"] = now_ms

                    if schedule_update:
                        schedule_update["updatedAt"] = now_ms
                        try:
                            client.patch("control/schedule", schedule_update)
                        except Exception as exc:
                            logger.warning("RTDB schedule update failed: %s", exc)

                    if schedule_action:
                        desired_command = schedule_action
                        try:
                            session_patch = {
                                "command": schedule_action,
                                "requestedAt": now_ms,
                                "source": "schedule",
                            }
                            if schedule_notify_uid:
                                session_patch["requestedBy"] = schedule_notify_uid
                                if schedule_action == "calibrate" and start_by_email:
                                    session_patch["requestedByEmail"] = start_by_email
                                elif schedule_action == "stop" and stop_by_email:
                                    session_patch["requestedByEmail"] = stop_by_email
                            client.patch(
                                "control/session",
                                session_patch,
                            )
                        except Exception as exc:
                            logger.warning("RTDB schedule command failed: %s", exc)
                        if schedule_action == "calibrate" and schedule_notify_uid:
                            active_uid = schedule_notify_uid
                        _notify_schedule(
                            client,
                            fcm_client,
                            fcm_server_key,
                            schedule_action,
                            schedule_notify_uid,
                            schedule_notify_time,
                        )
                last_command_check = now

            should_stream = desired_command in {"start", "calibrate"}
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
                    if ws_broadcaster is not None:
                        ws_payload = {
                            "ts": int(time.time() * 1000),
                            "status": "stopped",
                            "sampleRate": sample_rate,
                            "downsample": ws_downsample,
                            "mainsHz": mains_hz or 50,
                            "channels": list(range(1, len(eeg_channels) + 1)),
                            "raw": [],
                            "clean": [],
                            "impedanceKOhm": [],
                        }
                        if channel_labels and len(channel_labels) >= len(eeg_channels):
                            ws_payload["channelLabels"] = channel_labels[: len(eeg_channels)]
                        ws_broadcaster.broadcast(ws_payload)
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

            impedance_values = []
            if resistance_channels:
                for ch in resistance_channels:
                    try:
                        series = data[ch]
                        if series is None or series.size == 0:
                            val = -1.0
                        else:
                            val = float(np.nanmean(series))
                            if not np.isfinite(val):
                                val = -1.0
                    except Exception:
                        val = -1.0
                    impedance_values.append(round(val, 3))

            electrodes_payload = {}
            for idx, (q, rms) in enumerate(zip(qualities, rms_vals), start=1):
                electrodes_payload[f"eeg{idx}"] = {
                    "label": q,
                    "rms": round(float(rms), 4),
                }

            # Extract EEG channels data
            raw_window = np.array(data, copy=True)
            eeg_data = raw_window[eeg_channels, :]

            # Process through all pipelines (raw, standard, gedai)
            if eeg_processor is not None:
                processed = eeg_processor.process(eeg_data)
                raw_eeg = processed['raw']
                standard_eeg = processed['standard']
                gedai_eeg = processed['gedai']
                gedai_info = processed.get('gedai_info', {})
            else:
                # Fallback: manual filtering (original behavior)
                raw_eeg = eeg_data.copy()
                standard_eeg = eeg_data.copy()
                standard_eeg = standard_eeg - np.mean(standard_eeg, axis=1, keepdims=True)
                try:
                    for i, ch in enumerate(eeg_channels):
                        arr = standard_eeg[i].astype(float).copy()
                        DataFilter.perform_bandpass(arr, sample_rate, 1.0, 45.0, 4, 0)
                        if mains_hz:
                            DataFilter.perform_bandstop(arr, sample_rate, mains_hz, 4)
                        standard_eeg[i] = arr
                except Exception:
                    pass
                gedai_eeg = standard_eeg.copy()  # No GEDAI without processor
                gedai_info = {}

            # For band power calculation, use standard filtered data
            clean_window = raw_window.copy()
            for i, ch in enumerate(eeg_channels):
                clean_window[ch] = standard_eeg[i]

            good_chs = [eeg_channels[i] for i, q in enumerate(qualities) if q == "Good"]
            if len(good_chs) >= 2:
                bands_avg, _ = compute_band_powers(
                    clean_window,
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
            session_status = "calibrating" if desired_command == "calibrate" else "running"
            session_payload = {"status": session_status}
            if desired_command:
                session_payload["command"] = desired_command
            payload["session"] = session_payload

            if ws_broadcaster is not None:
                # Build samples for all three processing pipelines
                def _build_processed_samples(processed_data, downsample: int):
                    """Build downsampled samples from processed EEG data."""
                    samples = []
                    for ch_idx in range(processed_data.shape[0]):
                        series = processed_data[ch_idx]
                        series = _downsample_values(series, downsample)
                        samples.append([round(float(val), 6) for val in series])
                    return samples

                ws_payload = {
                    "ts": int(time.time() * 1000),
                    "status": session_status,
                    "sampleRate": sample_rate,
                    "downsample": ws_downsample,
                    "mainsHz": mains_hz or 50,
                    "channels": list(range(1, len(eeg_channels) + 1)),
                    # Three parallel streams for DATA screen
                    "raw": _build_processed_samples(raw_eeg, ws_downsample),
                    "standard": _build_processed_samples(standard_eeg, ws_downsample),
                    "gedai": _build_processed_samples(gedai_eeg, ws_downsample),
                    # Legacy field (keep for backward compatibility)
                    "clean": _build_processed_samples(standard_eeg, ws_downsample),
                    "impedanceKOhm": impedance_values,
                }
                # Add GEDAI processing info
                if gedai_info:
                    ws_payload["gedaiInfo"] = {
                        "nArtifactComponents": gedai_info.get("n_artifact_components", 0),
                        "nBrainComponents": gedai_info.get("n_brain_components", len(eeg_channels)),
                        "threshold": gedai_info.get("threshold", 0.3),
                        "thresholdMode": gedai_info.get("threshold_mode", "auto"),
                        "isCalibrated": gedai_info.get("is_calibrated", False),
                    }
                    sensai = gedai_info.get("sensai")
                    if sensai:
                        ws_payload["gedaiInfo"]["sensai"] = {
                            "signalSimilarity": round(sensai.get("signal_similarity", 0), 2),
                            "noiseSimilarity": round(sensai.get("noise_similarity", 0), 2),
                            "score": round(sensai.get("sensai_score", 0), 2),
                        }
                if channel_labels and len(channel_labels) >= len(eeg_channels):
                    ws_payload["channelLabels"] = channel_labels[: len(eeg_channels)]
                ws_broadcaster.broadcast(ws_payload)

            if (
                active_uid
                and history_interval_seconds > 0
                and now - last_history_upload >= history_interval_seconds
            ):
                ts_ms = int(time.time() * 1000)
                day_key = _day_key_for_ms(ts_ms)
                sample_payload = {
                    "ts": ts_ms,
                    "phase": session_status,
                    "bands": {k: round(float(v), 6) for k, v in bands_avg.items()},
                    "state": state,
                }
                try:
                    client.patch(
                        f"history/{active_uid}/days/{day_key}/samples/{ts_ms}",
                        sample_payload,
                    )
                except Exception as exc:
                    logger.warning("RTDB history write failed: %s", exc)

                cache_key = (active_uid, day_key)
                summary = summary_cache.get(cache_key)
                if summary is None:
                    summary = _load_day_summary(client, active_uid, day_key)
                    summary_cache[cache_key] = summary
                summary = _update_summary(summary, bands_avg, state, ts_ms)
                summary_cache[cache_key] = summary
                try:
                    client.patch(
                        f"history/{active_uid}/days/{day_key}/summary",
                        {
                            "count": summary["count"],
                            "bandSums": summary["bandSums"],
                            "stateCounts": summary["stateCounts"],
                            "stateLabels": summary["stateLabels"],
                            "firstAt": summary["firstAt"],
                            "lastAt": summary["lastAt"],
                            "updatedAt": summary["updatedAt"],
                        },
                    )
                except Exception as exc:
                    logger.warning("RTDB summary write failed: %s", exc)

                last_history_upload = now

                if history_retention_days > 0:
                    cutoff_ms = ts_ms - (history_retention_days * 24 * 60 * 60 * 1000)
                    cutoff_day = _day_key_for_ms(cutoff_ms)
                    last_day = last_retention_day.get(active_uid)
                    if last_day != cutoff_day:
                        try:
                            client.delete(f"history/{active_uid}/days/{cutoff_day}")
                        except Exception as exc:
                            logger.warning("RTDB history cleanup failed: %s", exc)
                        last_retention_day[active_uid] = cutoff_day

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
