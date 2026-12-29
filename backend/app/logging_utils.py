"""Structured JSON logging with mandatory sensitive-field redaction."""

from __future__ import annotations

from datetime import datetime, timezone
import json
import logging
from typing import Any


REDACTED = "[REDACTED]"

SENSITIVE_KEYS = frozenset(
    {
        "password",
        "secret",
        "device_secret",
        "secret_hash",
        "secret_salt",
        "token",
        "id_token",
        "refresh_token",
        "app_check_token",
        "x-firebase-appcheck",
        "authorization",
        "pairing_code",
        "api_key",
        "private_key",
    }
)


def _is_sensitive_key(key: str) -> bool:
    normalized = key.strip().lower()
    if normalized in SENSITIVE_KEYS:
        return True
    return any(
        marker in normalized
        for marker in (
            "password",
            "secret",
            "token",
            "pairing_code",
            "api_key",
            "private_key",
            "authorization",
        )
    )


def redact_value(value: Any, parent_key: str | None = None) -> Any:
    if parent_key is not None and _is_sensitive_key(parent_key):
        return REDACTED
    if isinstance(value, dict):
        return {
            str(k): redact_value(v, str(k))
            for k, v in value.items()
        }
    if isinstance(value, list):
        return [redact_value(item) for item in value]
    if isinstance(value, tuple):
        return [redact_value(item) for item in value]
    if isinstance(value, str):
        lowered = value.lower()
        if lowered.startswith("bearer "):
            return "Bearer [REDACTED]"
        return value
    return value


class StructuredLogger:
    """Writes structured JSON records while redacting credentials and tokens."""

    def __init__(
        self,
        name: str = "pristine_helio.backend",
        sink: logging.Logger | None = None,
    ) -> None:
        self._logger = sink or logging.getLogger(name)
        if not self._logger.handlers and sink is None:
            handler = logging.StreamHandler()
            handler.setFormatter(logging.Formatter("%(message)s"))
            self._logger.addHandler(handler)
            self._logger.setLevel(logging.INFO)
            self._logger.propagate = False

    def log(self, level: str, event: str, **fields: Any) -> dict[str, Any]:
        record: dict[str, Any] = {
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "severity": level.upper(),
            "event": event,
        }
        redacted_fields = redact_value(fields)
        if isinstance(redacted_fields, dict):
            record.update(redacted_fields)

        serialized = json.dumps(record, default=str, sort_keys=True)
        level_upper = level.upper()
        if level_upper == "ERROR":
            self._logger.error(serialized)
        elif level_upper == "WARNING":
            self._logger.warning(serialized)
        elif level_upper == "DEBUG":
            self._logger.debug(serialized)
        else:
            self._logger.info(serialized)
        return record

    def info(self, event: str, **fields: Any) -> dict[str, Any]:
        return self.log("INFO", event, **fields)

    def warning(self, event: str, **fields: Any) -> dict[str, Any]:
        return self.log("WARNING", event, **fields)

    def error(self, event: str, **fields: Any) -> dict[str, Any]:
        return self.log("ERROR", event, **fields)
