"""Security primitives, credential revocation, rate limiting, and telemetry validation."""

from __future__ import annotations

from datetime import datetime, timezone
import hashlib
import hmac
import math
import re
import secrets
import threading
import time
from typing import Any, Callable


USERNAME_REGEX = re.compile(r"^[a-z0-9_]{3,24}$")
DEVICE_ID_REGEX = re.compile(r"^[A-Za-z0-9_-]{3,48}$")
KEY_ID_REGEX = re.compile(r"^[A-Za-z0-9_-]{1,24}$")

NUMERIC_SENSOR_BOUNDS: dict[str, tuple[float, float]] = {
    "voltage_v": (0.0, 2000.0),
    "current_a": (0.0, 500.0),
    "power_w": (0.0, 1000000.0),
    "temperature": (-50.0, 100.0),
    "ambient_temperature": (-50.0, 100.0),
    "humidity": (0.0, 100.0),
    "panel_temperature": (-50.0, 150.0),
    "battery_voltage": (0.0, 200.0),
    "battery_current": (-500.0, 500.0),
    "battery_percentage": (0.0, 100.0),
    "daily_energy": (0.0, 100000.0),
}

ALLOWED_TELEMETRY_FIELDS = frozenset(
    {
        "schema_version",
        "device_id",
        "key_id",
        "device_secret",
        "seq",
        "timestamp_ms",
        "utc_timestamp",
        "timestamp",
        "rssi_dbm",
        "status",
        *NUMERIC_SENSOR_BOUNDS.keys(),
    }
)


class BackendError(Exception):
    """Base domain exception mapped deterministically to HTTP status codes."""

    status_code: int = 400
    error_code: str = "bad_request"

    def __init__(self, message: str, error_code: str | None = None) -> None:
        super().__init__(message)
        if error_code is not None:
            self.error_code = error_code


class AuthError(BackendError):
    status_code = 401
    error_code = "unauthenticated"


class ForbiddenError(BackendError):
    status_code = 403
    error_code = "forbidden"


class NotFoundError(BackendError):
    status_code = 404
    error_code = "not_found"


class ConflictError(BackendError):
    status_code = 409
    error_code = "conflict"


class ReplayError(ConflictError):
    status_code = 409
    error_code = "replay_detected"


class ExpiredError(BackendError):
    status_code = 410
    error_code = "expired"


class ValidationError(BackendError):
    status_code = 422
    error_code = "validation_error"


class RateLimitError(BackendError):
    status_code = 429
    error_code = "rate_limited"


def sha256_hex(raw: str) -> str:
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


def constant_time_equals(a: str, b: str) -> bool:
    return hmac.compare_digest(a.encode("utf-8"), b.encode("utf-8"))


def generate_device_secret() -> str:
    return secrets.token_urlsafe(32)


def generate_pairing_code() -> str:
    return f"PH-{secrets.token_hex(4).upper()}-{secrets.token_hex(4).upper()}"


def hash_device_secret(
    secret: str,
    salt: str | None = None,
    *,
    pepper: str = "",
) -> tuple[str, str]:
    clean_secret = secret.strip()
    if len(clean_secret) < 12:
        raise ValidationError("Device secret must be at least 12 characters.")
    chosen_salt = salt or secrets.token_hex(16)
    material = (
        f"{pepper}:{chosen_salt}:{clean_secret}"
        if pepper
        else f"{chosen_salt}:{clean_secret}"
    )
    return chosen_salt, sha256_hex(material)


def verify_device_secret(
    secret: str,
    salt: str,
    expected_hash: str,
    *,
    pepper: str = "",
) -> bool:
    if not secret or not salt or not expected_hash:
        return False
    _, candidate_hash = hash_device_secret(secret, salt=salt, pepper=pepper)
    return constant_time_equals(candidate_hash, expected_hash)


def hash_pairing_code(pairing_code: str) -> str:
    clean = pairing_code.strip().upper()
    if not clean:
        raise ValidationError("Pairing code cannot be empty.")
    return sha256_hex(clean)


def validate_username(username: str) -> str:
    clean = username.strip().lower()
    if not USERNAME_REGEX.match(clean):
        raise ValidationError(
            "Username must be 3-24 characters using lowercase letters, numbers, or underscores."
        )
    return clean


def validate_device_id(device_id: str) -> str:
    clean = device_id.strip()
    if not DEVICE_ID_REGEX.match(clean):
        raise ValidationError(
            "device_id must be 3-48 characters using letters, numbers, underscores, or hyphens."
        )
    return clean


def validate_key_id(key_id: str) -> str:
    clean = key_id.strip()
    if not KEY_ID_REGEX.match(clean):
        raise ValidationError("key_id must be 1-24 alphanumeric, '_' or '-' characters.")
    return clean


class TokenBucketRateLimiter:
    """In-memory per-device token-bucket limiter protecting Cloud Run ingress."""

    def __init__(
        self,
        *,
        capacity: int = 10,
        refill_per_second: float = 0.2,
        clock_seconds: Callable[[], float] | None = None,
    ) -> None:
        self._capacity = float(max(1, capacity))
        self._refill_rate = max(0.01, refill_per_second)
        self._clock = clock_seconds or time.monotonic
        self._buckets: dict[str, tuple[float, float]] = {}
        self._lock = threading.Lock()

    def check(self, key: str) -> None:
        now = self._clock()
        with self._lock:
            tokens, last_ts = self._buckets.get(key, (self._capacity, now))
            elapsed = max(0.0, now - last_ts)
            tokens = min(self._capacity, tokens + elapsed * self._refill_rate)
            if tokens < 1.0:
                self._buckets[key] = (tokens, now)
                raise RateLimitError(
                    f"Ingestion rate limit exceeded for '{key}'. Retry with backoff."
                )
            self._buckets[key] = (tokens - 1.0, now)


def _coerce_finite_float(
    value: Any,
    field_name: str,
    min_val: float,
    max_val: float,
) -> float | None:
    if value is None:
        return None
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ValidationError(f"Field '{field_name}' must be numeric or null.")
    num = float(value)
    if not math.isfinite(num):
        raise ValidationError(f"Field '{field_name}' must be finite.")
    if num < min_val or num > max_val:
        raise ValidationError(
            f"Field '{field_name}' out of allowed range [{min_val}, {max_val}]."
        )
    return num


def parse_utc_timestamp_ms(
    payload: dict[str, Any],
    *,
    now_ms: int,
    max_past_skew_ms: int,
    max_future_skew_ms: int,
) -> int:
    raw_ms = payload.get("timestamp_ms")
    if raw_ms is None:
        raw_ms = payload.get("timestamp")
    raw_iso = payload.get("utc_timestamp")

    ts_ms: int | None = None
    if raw_ms is not None:
        if isinstance(raw_ms, bool) or not isinstance(raw_ms, (int, float)):
            raise ValidationError("timestamp_ms must be a finite epoch integer.")
        num = float(raw_ms)
        if not math.isfinite(num) or num <= 0:
            raise ValidationError("timestamp_ms must be positive.")
        ts_ms = int(num)
    elif raw_iso is not None:
        if not isinstance(raw_iso, str) or not raw_iso.strip():
            raise ValidationError("utc_timestamp must be an ISO-8601 UTC string.")
        try:
            normalized = raw_iso.strip().replace("Z", "+00:00")
            parsed = datetime.fromisoformat(normalized)
        except ValueError as exc:
            raise ValidationError("utc_timestamp must be valid ISO-8601 UTC.") from exc
        if parsed.tzinfo is None:
            raise ValidationError("utc_timestamp must include a UTC timezone offset.")
        ts_ms = int(parsed.astimezone(timezone.utc).timestamp() * 1000)

    if ts_ms is None:
        raise ValidationError("UTC timestamp ('timestamp_ms' or 'utc_timestamp') is required.")

    if ts_ms < now_ms - max_past_skew_ms:
        raise ValidationError("Telemetry timestamp is outside allowed past skew window.")
    if ts_ms > now_ms + max_future_skew_ms:
        raise ValidationError("Telemetry timestamp is too far in the future.")
    return ts_ms


def epoch_ms_to_utc_iso(ts_ms: int) -> str:
    return datetime.fromtimestamp(ts_ms / 1000.0, tz=timezone.utc).isoformat()


def validate_telemetry_payload(
    payload: dict[str, Any],
    *,
    expected_schema_version: str = "1.0",
    now_ms: int | None = None,
    max_past_skew_ms: int = 300_000,
    max_future_skew_ms: int = 60_000,
    source: str = "https_ingest",
) -> dict[str, Any]:
    """Validates ESP32-S3 telemetry while keeping unconnected sensors explicitly None."""
    if not isinstance(payload, dict):
        raise ValidationError("Telemetry payload must be a JSON object.")

    unknown = sorted(set(payload.keys()) - ALLOWED_TELEMETRY_FIELDS)
    if unknown:
        raise ValidationError(f"Unexpected telemetry fields: {', '.join(unknown)}")

    schema_ver = str(payload.get("schema_version") or "").strip()
    if schema_ver != expected_schema_version:
        raise ValidationError(
            f"Unsupported or missing schema_version '{schema_ver}'; expected '{expected_schema_version}'."
        )

    raw_seq = payload.get("seq")
    if isinstance(raw_seq, bool) or not isinstance(raw_seq, int) or raw_seq < 1:
        raise ValidationError("Field 'seq' must be a positive integer >= 1.")

    effective_now_ms = now_ms if now_ms is not None else int(time.time() * 1000)
    event_ts_ms = parse_utc_timestamp_ms(
        payload,
        now_ms=effective_now_ms,
        max_past_skew_ms=max_past_skew_ms,
        max_future_skew_ms=max_future_skew_ms,
    )

    metrics: dict[str, float | None] = {}
    present_channel_count = 0
    for channel, (min_val, max_val) in NUMERIC_SENSOR_BOUNDS.items():
        coerced = _coerce_finite_float(payload.get(channel), channel, min_val, max_val)
        metrics[channel] = coerced
        if coerced is not None:
            present_channel_count += 1

    # Harmonize temperature / ambient_temperature without fabricating missing sensors.
    if metrics["ambient_temperature"] is None and metrics["temperature"] is not None:
        metrics["ambient_temperature"] = metrics["temperature"]
    if metrics["temperature"] is None and metrics["ambient_temperature"] is not None:
        metrics["temperature"] = metrics["ambient_temperature"]

    status_val: str | None = None
    if payload.get("status") is not None:
        raw_status = payload["status"]
        if not isinstance(raw_status, str) or not raw_status.strip():
            raise ValidationError("Field 'status' must be a non-empty string or null.")
        if len(raw_status.strip()) > 64:
            raise ValidationError("Field 'status' must be at most 64 characters.")
        status_val = raw_status.strip()

    rssi_val: int | None = None
    if payload.get("rssi_dbm") is not None:
        raw_rssi = payload["rssi_dbm"]
        if isinstance(raw_rssi, bool) or not isinstance(raw_rssi, (int, float)):
            raise ValidationError("Field 'rssi_dbm' must be numeric or null.")
        if not math.isfinite(float(raw_rssi)) or raw_rssi < -120 or raw_rssi > 0:
            raise ValidationError("Field 'rssi_dbm' must be in [-120, 0].")
        rssi_val = int(raw_rssi)

    if present_channel_count == 0 and status_val is None:
        raise ValidationError(
            "Telemetry payload must include at least one genuine measurement or device status."
        )

    return {
        "schema_version": schema_ver,
        "seq": raw_seq,
        "event_timestamp_ms": event_ts_ms,
        "event_timestamp_utc": epoch_ms_to_utc_iso(event_ts_ms),
        "metrics": metrics,
        "status": status_val,
        "rssi_dbm": rssi_val,
        "source": source,
    }
