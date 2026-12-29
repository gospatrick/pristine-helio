"""Environment configuration for Pristine Helio Cloud Run API & Worker."""

from __future__ import annotations

from dataclasses import dataclass
import os


def _parse_bool(raw: str | None, default: bool) -> bool:
    if raw is None:
        return default
    return raw.strip().lower() in {"1", "true", "yes", "on"}


def _parse_int(raw: str | None, default: int) -> int:
    if raw is None or not raw.strip():
        return default
    return int(raw.strip())


def _parse_float(raw: str | None, default: float) -> float:
    if raw is None or not raw.strip():
        return default
    return float(raw.strip())


@dataclass(frozen=True)
class BackendSettings:
    environment: str = "production"
    gcp_project_id: str = ""
    firebase_project_id: str = ""
    firebase_database_url: str = ""
    require_app_check: bool = False
    require_email_verified: bool = True
    pairing_code_ttl_seconds: int = 900
    schema_version: str = "1.0"
    publishing_interval_seconds: int = 10
    pubsub_telemetry_topic: str = "pristine-telemetry-v1"
    pubsub_dlq_topic: str = "pristine-telemetry-v1-dlq"
    pubsub_verify_oidc: bool = True
    pubsub_push_audience: str = ""
    pubsub_max_delivery_attempts: int = 5
    bigquery_dataset: str = "pristine_helio"
    bigquery_table: str = "sensor_telemetry"
    firestore_heartbeat_interval_seconds: int = 60
    ingest_hmac_pepper: str = ""
    ingest_rate_limit_max_tokens: int = 10
    ingest_rate_limit_refill_per_second: float = 0.2
    ingest_max_past_skew_seconds: int = 300
    ingest_max_future_skew_seconds: int = 60

    @property
    def resolved_gcp_project(self) -> str:
        return self.gcp_project_id or self.firebase_project_id

    @classmethod
    def from_env(cls) -> "BackendSettings":
        return cls(
            environment=os.getenv("ENVIRONMENT", "production").strip() or "production",
            gcp_project_id=os.getenv("GCP_PROJECT_ID", "").strip(),
            firebase_project_id=os.getenv("FIREBASE_PROJECT_ID", "").strip(),
            firebase_database_url=os.getenv("FIREBASE_DATABASE_URL", "").strip(),
            require_app_check=_parse_bool(os.getenv("REQUIRE_APP_CHECK"), False),
            require_email_verified=_parse_bool(
                os.getenv("REQUIRE_EMAIL_VERIFIED"), True
            ),
            pairing_code_ttl_seconds=_parse_int(
                os.getenv("PAIRING_CODE_TTL_SECONDS"), 900
            ),
            schema_version=os.getenv("TELEMETRY_SCHEMA_VERSION", "1.0").strip() or "1.0",
            publishing_interval_seconds=max(
                1, _parse_int(os.getenv("PUBLISHING_INTERVAL_SECONDS"), 10)
            ),
            pubsub_telemetry_topic=(
                os.getenv("PUBSUB_TELEMETRY_TOPIC", "pristine-telemetry-v1").strip()
                or "pristine-telemetry-v1"
            ),
            pubsub_dlq_topic=(
                os.getenv("PUBSUB_DLQ_TOPIC", "pristine-telemetry-v1-dlq").strip()
                or "pristine-telemetry-v1-dlq"
            ),
            pubsub_verify_oidc=_parse_bool(os.getenv("PUBSUB_VERIFY_OIDC"), True),
            pubsub_push_audience=os.getenv("PUBSUB_PUSH_AUDIENCE", "").strip(),
            pubsub_max_delivery_attempts=max(
                1, _parse_int(os.getenv("PUBSUB_MAX_DELIVERY_ATTEMPTS"), 5)
            ),
            bigquery_dataset=(
                os.getenv("BIGQUERY_DATASET", "pristine_helio").strip()
                or "pristine_helio"
            ),
            bigquery_table=(
                os.getenv("BIGQUERY_TABLE", "sensor_telemetry").strip()
                or "sensor_telemetry"
            ),
            firestore_heartbeat_interval_seconds=max(
                10, _parse_int(os.getenv("FIRESTORE_HEARTBEAT_INTERVAL_SECONDS"), 60)
            ),
            ingest_hmac_pepper=os.getenv("INGEST_HMAC_PEPPER", ""),
            ingest_rate_limit_max_tokens=max(
                1, _parse_int(os.getenv("INGEST_RATE_LIMIT_MAX_TOKENS"), 10)
            ),
            ingest_rate_limit_refill_per_second=max(
                0.05, _parse_float(os.getenv("INGEST_RATE_LIMIT_REFILL_PER_SEC"), 0.2)
            ),
            ingest_max_past_skew_seconds=max(
                10, _parse_int(os.getenv("INGEST_MAX_PAST_SKEW_SECONDS"), 300)
            ),
            ingest_max_future_skew_seconds=max(
                5, _parse_int(os.getenv("INGEST_MAX_FUTURE_SKEW_SECONDS"), 60)
            ),
        )
