"""Core business logic, ingestion API, Pub/Sub worker, and BigQuery analytics."""

from __future__ import annotations

from collections import Counter
import hashlib
import json
import time
from typing import Any, Callable

from .config import BackendSettings
from .logging_utils import StructuredLogger
from .repository import (
    AuthenticatedUser,
    BackendRepository,
    PubSubPublisher,
    TelemetryWarehouse,
)
from .security import (
    AuthError,
    ConflictError,
    ExpiredError,
    ForbiddenError,
    NotFoundError,
    ReplayError,
    TokenBucketRateLimiter,
    ValidationError,
    epoch_ms_to_utc_iso,
    generate_device_secret,
    generate_pairing_code,
    hash_device_secret,
    hash_pairing_code,
    validate_device_id,
    validate_key_id,
    validate_telemetry_payload,
    validate_username,
    verify_device_secret,
)


def _payload_digest(device_id: str, seq: int, event_ts_ms: int, metrics: dict[str, Any]) -> str:
    canonical = json.dumps(
        {
            "device_id": device_id,
            "seq": seq,
            "event_timestamp_ms": event_ts_ms,
            "metrics": metrics,
        },
        sort_keys=True,
        separators=(",", ":"),
    )
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


class PristineHelioBackendService:
    """API-layer security, provisioning, ingestion, and customer analytics."""

    def __init__(
        self,
        repository: BackendRepository,
        pubsub: PubSubPublisher,
        warehouse: TelemetryWarehouse,
        settings: BackendSettings | None = None,
        logger: StructuredLogger | None = None,
        clock_ms: Callable[[], int] | None = None,
        rate_limiter: TokenBucketRateLimiter | None = None,
    ) -> None:
        self._repo = repository
        self._pubsub = pubsub
        self._warehouse = warehouse
        self._settings = settings or BackendSettings()
        self._logger = logger or StructuredLogger()
        self._clock_ms = clock_ms or (lambda: int(time.time() * 1000))
        self._rate_limiter = rate_limiter or TokenBucketRateLimiter(
            capacity=self._settings.ingest_rate_limit_max_tokens,
            refill_per_second=self._settings.ingest_rate_limit_refill_per_second,
            clock_seconds=lambda: self._clock_ms() / 1000.0,
        )
        self._metrics: Counter[str] = Counter()

    def authenticate_request(
        self,
        *,
        authorization_header: str | None,
        app_check_header: str | None = None,
        require_verified_email: bool = True,
    ) -> AuthenticatedUser:
        if self._settings.require_app_check:
            if not app_check_header or not app_check_header.strip():
                self._metrics["app_check_denied"] += 1
                raise ForbiddenError(
                    "Missing Firebase App Check token.",
                    error_code="app_check_missing",
                )
            self._repo.verify_app_check_token(app_check_header.strip())

        if not authorization_header or not authorization_header.strip().lower().startswith("bearer "):
            self._metrics["auth_denied"] += 1
            raise AuthError("Authorization Bearer token is required.")

        token = authorization_header.strip()[7:].strip()
        if not token:
            self._metrics["auth_denied"] += 1
            raise AuthError("Authorization Bearer token is empty.")

        try:
            user = self._repo.verify_id_token(token)
        except Exception as exc:
            self._metrics["auth_denied"] += 1
            self._logger.warning("auth.token_rejected", reason=str(exc))
            raise AuthError("Invalid or expired Firebase ID token.") from exc

        if (
            require_verified_email
            and self._settings.require_email_verified
            and not user.email_verified
        ):
            self._metrics["email_unverified_denied"] += 1
            raise ForbiddenError(
                "Email address must be verified before accessing solar devices.",
                error_code="email_not_verified",
            )

        return user

    def reserve_username_and_create_profile(
        self,
        *,
        user: AuthenticatedUser,
        full_name: str,
        username: str,
    ) -> dict[str, Any]:
        clean_name = full_name.strip()
        if len(clean_name) < 2 or len(clean_name) > 80:
            raise ValidationError("Full name must be between 2 and 80 characters.")
        clean_username = validate_username(username)
        profile = self._repo.reserve_username_and_profile(
            uid=user.uid,
            email=user.email,
            full_name=clean_name,
            username=clean_username,
            email_verified=user.email_verified,
            now_ms=self._clock_ms(),
        )
        self._metrics["profiles_reserved"] += 1
        self._logger.info("customer.profile_reserved", uid=user.uid, username=clean_username)
        return profile

    def get_customer_profile(self, *, user: AuthenticatedUser) -> dict[str, Any]:
        profile = self._repo.get_customer_profile(user.uid)
        if profile is None:
            raise NotFoundError("Customer profile not found.")
        return profile

    def _require_device_ownership(self, *, user: AuthenticatedUser, device_id: str) -> dict[str, Any]:
        clean_id = validate_device_id(device_id)
        record = self._repo.get_device_record(clean_id)
        if record is None:
            raise NotFoundError(f"Device '{clean_id}' not found.")
        owner_uid = record.get("owner_uid")
        if not user.is_admin and owner_uid != user.uid:
            self._metrics["ownership_denied"] += 1
            self._logger.warning("device.access_denied", uid=user.uid, device_id=clean_id)
            raise ForbiddenError("You do not own this device.", error_code="not_device_owner")
        return record

    def list_customer_devices(self, *, user: AuthenticatedUser) -> list[dict[str, Any]]:
        self._metrics["device_lists_served"] += 1
        return self._repo.list_devices_for_owner(user.uid)

    def get_device_for_user(self, *, user: AuthenticatedUser, device_id: str) -> dict[str, Any]:
        return self._require_device_ownership(user=user, device_id=device_id)

    def update_device_metadata(
        self,
        *,
        user: AuthenticatedUser,
        device_id: str,
        updates: dict[str, Any],
    ) -> dict[str, Any]:
        clean_id = validate_device_id(device_id)
        if "owner_uid" in updates or "ownerUid" in updates:
            self._metrics["ownership_tamper_blocked"] += 1
            self._logger.warning("device.ownership_tamper_blocked", uid=user.uid, device_id=clean_id)
            raise ForbiddenError(
                "Direct ownership modification is forbidden; use admin ownership transfer.",
                error_code="ownership_change_forbidden",
            )

        self._require_device_ownership(user=user, device_id=clean_id)
        extra = sorted(set(updates.keys()) - {"display_name", "array_zone"})
        if extra:
            raise ValidationError(f"Unsupported metadata fields: {', '.join(extra)}")

        allowed: dict[str, Any] = {"updated_at_ms": self._clock_ms()}
        if updates.get("display_name") is not None:
            name = str(updates["display_name"]).strip()
            if not name or len(name) > 64:
                raise ValidationError("display_name must be 1-64 characters.")
            allowed["display_name"] = name
        if updates.get("array_zone") is not None:
            zone = str(updates["array_zone"]).strip()
            if len(zone) > 64:
                raise ValidationError("array_zone must be <= 64 characters.")
            allowed["array_zone"] = zone

        return self._repo.update_device_metadata(clean_id, allowed)

    def provision_device(
        self,
        *,
        admin_user: AuthenticatedUser,
        device_id: str,
        device_model: str = "ESP32-S3",
        firmware_version: str | None = None,
        key_id: str = "k1",
        pairing_ttl_seconds: int | None = None,
    ) -> dict[str, Any]:
        if not admin_user.is_admin:
            self._metrics["admin_denied"] += 1
            raise ForbiddenError("Administrator privileges required.", error_code="admin_required")

        clean_id = validate_device_id(device_id)
        clean_key_id = validate_key_id(key_id)
        ttl = pairing_ttl_seconds or self._settings.pairing_code_ttl_seconds
        if ttl < 60 or ttl > 86400:
            raise ValidationError("pairing_ttl_seconds must be between 60 and 86400.")

        now_ms = self._clock_ms()
        raw_secret = generate_device_secret()
        salt, secret_hash = hash_device_secret(
            raw_secret, pepper=self._settings.ingest_hmac_pepper
        )
        raw_pairing = generate_pairing_code()
        pairing_hash = hash_pairing_code(raw_pairing)

        self._repo.save_provisioned_device(
            device_id=clean_id,
            device_model=device_model.strip()[:32] or "ESP32-S3",
            firmware_version=firmware_version,
            key_id=clean_key_id,
            secret_salt=salt,
            secret_hash=secret_hash,
            pairing_code_hash=pairing_hash,
            created_at_ms=now_ms,
            expires_at_ms=now_ms + (ttl * 1000),
        )
        self._metrics["devices_provisioned"] += 1
        self._logger.info(
            "device.provisioned",
            admin_uid=admin_user.uid,
            device_id=clean_id,
            key_id=clean_key_id,
            device_secret=raw_secret,
            pairing_code=raw_pairing,
        )
        return {
            "device_id": clean_id,
            "key_id": clean_key_id,
            "device_secret": raw_secret,
            "pairing_code": raw_pairing,
            "expires_at_ms": now_ms + (ttl * 1000),
            "ingest_endpoint": "/api/v1/ingest/telemetry",
            "publishing_interval_seconds": self._settings.publishing_interval_seconds,
        }

    def rotate_device_key(
        self,
        *,
        admin_user: AuthenticatedUser,
        device_id: str,
        new_key_id: str,
    ) -> dict[str, Any]:
        if not admin_user.is_admin:
            self._metrics["admin_denied"] += 1
            raise ForbiddenError("Administrator privileges required.", error_code="admin_required")
        clean_id = validate_device_id(device_id)
        clean_key_id = validate_key_id(new_key_id)
        raw_secret = generate_device_secret()
        salt, secret_hash = hash_device_secret(
            raw_secret, pepper=self._settings.ingest_hmac_pepper
        )
        self._repo.rotate_device_key(
            device_id=clean_id,
            key_id=clean_key_id,
            secret_salt=salt,
            secret_hash=secret_hash,
            created_at_ms=self._clock_ms(),
        )
        self._logger.info("device.key_rotated", device_id=clean_id, key_id=clean_key_id, device_secret=raw_secret)
        return {"device_id": clean_id, "key_id": clean_key_id, "device_secret": raw_secret}

    def revoke_device_credentials(
        self,
        *,
        admin_user: AuthenticatedUser,
        device_id: str,
        key_id: str | None = None,
        reason: str = "operator_revoked",
    ) -> dict[str, Any]:
        if not admin_user.is_admin:
            self._metrics["admin_denied"] += 1
            raise ForbiddenError("Administrator privileges required.", error_code="admin_required")
        clean_id = validate_device_id(device_id)
        clean_key = validate_key_id(key_id) if key_id is not None else None
        result = self._repo.revoke_device_credentials(
            device_id=clean_id,
            key_id=clean_key,
            actor_uid=admin_user.uid,
            reason=reason.strip()[:120] or "operator_revoked",
            revoked_at_ms=self._clock_ms(),
        )
        self._metrics["credentials_revoked"] += 1
        self._logger.warning("device.credentials_revoked", device_id=clean_id, key_id=clean_key)
        return {"device_id": clean_id, "revoked": True, "key_id": clean_key, "status": result.get("revoked")}

    def pair_device_with_code(
        self,
        *,
        user: AuthenticatedUser,
        pairing_code: str,
        display_name: str | None = None,
        array_zone: str | None = None,
    ) -> dict[str, Any]:
        pairing_hash = hash_pairing_code(pairing_code)
        rec = self._repo.get_pairing_code_record(pairing_hash)
        if rec is None:
            self._metrics["pairing_invalid"] += 1
            raise NotFoundError("Invalid pairing code.", error_code="pairing_invalid")
        if rec.get("used"):
            self._metrics["pairing_reused"] += 1
            raise ConflictError("Pairing code has already been used.", error_code="pairing_reused")

        now_ms = self._clock_ms()
        if now_ms > int(rec.get("expires_at_ms") or 0):
            self._metrics["pairing_expired"] += 1
            raise ExpiredError("Pairing code has expired.", error_code="pairing_expired")

        device_id = str(rec["device_id"])
        dev = self._repo.claim_pairing_code(
            pairing_code_hash=pairing_hash,
            device_id=device_id,
            owner_uid=user.uid,
            display_name=display_name.strip() if display_name else None,
            array_zone=array_zone.strip() if array_zone is not None else None,
            claimed_at_ms=now_ms,
        )
        self._metrics["devices_paired"] += 1
        self._logger.info("device.paired", uid=user.uid, device_id=device_id)
        return {
            "device_id": device_id,
            "metadata": dev,
            "device": {
                "id": device_id,
                "name": dev.get("display_name") or device_id,
                "ownerUid": dev.get("owner_uid"),
                "deviceModel": dev.get("device_model", "ESP32-S3"),
                "registeredAt": dev.get("registered_at_ms"),
                "arrayZone": dev.get("array_zone", ""),
            },
        }

    def transfer_device_ownership(
        self,
        *,
        admin_user: AuthenticatedUser,
        device_id: str,
        new_owner_uid: str,
    ) -> dict[str, Any]:
        if not admin_user.is_admin:
            self._metrics["admin_denied"] += 1
            raise ForbiddenError("Administrator privileges required.", error_code="admin_required")
        clean_id = validate_device_id(device_id)
        clean_uid = new_owner_uid.strip()
        if not clean_uid:
            raise ValidationError("new_owner_uid is required.")
        dev = self._repo.transfer_device_ownership(
            device_id=clean_id,
            new_owner_uid=clean_uid,
            actor_uid=admin_user.uid,
            transferred_at_ms=self._clock_ms(),
        )
        self._metrics["ownership_transfers"] += 1
        self._logger.info("device.ownership_transferred", device_id=clean_id, new_owner_uid=clean_uid)
        return {"device_id": clean_id, "ownerUid": dev.get("owner_uid"), "device": dev}

    def _authenticate_device(
        self,
        *,
        device_id: str,
        key_id: str | None,
        device_secret: str | None,
    ) -> str:
        clean_id = validate_device_id(device_id)
        creds = self._repo.get_device_credentials(clean_id)
        if creds is None:
            self._metrics["device_auth_failed"] += 1
            self._logger.warning("device.auth_unprovisioned", device_id=clean_id)
            raise AuthError("Device is not provisioned.", error_code="device_unprovisioned")

        if creds.get("revoked", False):
            self._metrics["device_auth_revoked"] += 1
            self._logger.warning("device.auth_revoked", device_id=clean_id)
            raise ForbiddenError("Device credentials have been revoked.", error_code="device_revoked")

        resolved_key_id = validate_key_id(key_id or "k1")
        key_rec = creds.get("keys", {}).get(resolved_key_id)
        if key_rec is None:
            self._metrics["device_auth_failed"] += 1
            raise AuthError("Unknown device key_id.", error_code="invalid_key_id")
        if key_rec.get("revoked", False):
            self._metrics["device_auth_revoked"] += 1
            self._logger.warning("device.key_revoked", device_id=clean_id, key_id=resolved_key_id)
            raise ForbiddenError("Device key has been revoked.", error_code="key_revoked")

        if not device_secret or not verify_device_secret(
            device_secret,
            str(key_rec.get("salt") or ""),
            str(key_rec.get("secret_hash") or ""),
            pepper=self._settings.ingest_hmac_pepper,
        ):
            self._metrics["device_auth_failed"] += 1
            self._logger.warning(
                "device.auth_failed",
                device_id=clean_id,
                key_id=resolved_key_id,
                device_secret=device_secret or "",
            )
            raise AuthError("Invalid device credentials.", error_code="invalid_device_secret")
        return clean_id

    def ingest_telemetry_https(
        self,
        *,
        device_id: str,
        key_id: str | None,
        device_secret: str | None,
        payload: dict[str, Any],
    ) -> tuple[int, dict[str, Any]]:
        clean_id = self._authenticate_device(
            device_id=device_id,
            key_id=key_id,
            device_secret=device_secret,
        )
        if isinstance(payload, dict) and payload.get("device_id") is not None:
            if str(payload["device_id"]).strip() != clean_id:
                raise ValidationError("Payload device_id mismatches authenticated device_id.")

        self._rate_limiter.check(clean_id)

        now_ms = self._clock_ms()
        try:
            validated = validate_telemetry_payload(
                payload,
                expected_schema_version=self._settings.schema_version,
                now_ms=now_ms,
                max_past_skew_ms=self._settings.ingest_max_past_skew_seconds * 1000,
                max_future_skew_ms=self._settings.ingest_max_future_skew_seconds * 1000,
                source="https_ingest",
            )
        except ValidationError:
            self._metrics["telemetry_rejected"] += 1
            raise

        seq = int(validated["seq"])
        event_ts_ms = int(validated["event_timestamp_ms"])
        digest = _payload_digest(clean_id, seq, event_ts_ms, validated["metrics"])

        try:
            seq_status = self._repo.check_and_advance_ingest_sequence(
                device_id=clean_id,
                seq=seq,
                event_timestamp_ms=event_ts_ms,
                payload_digest=digest,
                now_ms=now_ms,
            )
        except ReplayError:
            self._metrics["telemetry.replay_detected"] += 1
            self._logger.warning("telemetry.replay_detected", device_id=clean_id, seq=seq)
            raise

        event_id = f"{clean_id}:{seq}"
        if seq_status == "duplicate":
            self._metrics["telemetry_duplicates_ignored"] += 1
            return 200, {
                "status": "duplicate_ignored",
                "device_id": clean_id,
                "seq": seq,
                "event_id": event_id,
            }

        dev = self._repo.get_device_record(clean_id) or {}
        envelope = {
            "event_id": event_id,
            "device_id": clean_id,
            "owner_uid": dev.get("owner_uid"),
            "seq": seq,
            "schema_version": validated["schema_version"],
            "event_timestamp_ms": event_ts_ms,
            "event_timestamp_utc": validated["event_timestamp_utc"],
            "metrics": validated["metrics"],
            "status": validated["status"],
            "rssi_dbm": validated["rssi_dbm"],
            "source": validated["source"],
        }
        msg_id = self._pubsub.publish_telemetry(envelope)
        self._metrics["telemetry.ingested"] += 1
        self._logger.info("telemetry.accepted", device_id=clean_id, seq=seq, message_id=msg_id)
        return 202, {
            "status": "accepted",
            "device_id": clean_id,
            "seq": seq,
            "event_id": event_id,
            "pubsub_message_id": msg_id,
        }

    def get_device_history(
        self,
        *,
        user: AuthenticatedUser,
        device_id: str,
        from_ms: int | None = None,
        to_ms: int | None = None,
        limit: int = 200,
    ) -> list[dict[str, Any]]:
        clean_id = validate_device_id(device_id)
        self._require_device_ownership(user=user, device_id=clean_id)
        self._metrics["history_queries"] += 1
        return self._warehouse.query_history(
            device_id=clean_id,
            owner_uid=None if user.is_admin else user.uid,
            from_ms=from_ms,
            to_ms=to_ms,
            limit=limit,
        )

    def get_device_analytics(
        self,
        *,
        user: AuthenticatedUser,
        device_id: str,
        days: int = 7,
    ) -> dict[str, Any]:
        clean_id = validate_device_id(device_id)
        self._require_device_ownership(user=user, device_id=clean_id)
        clamped_days = max(1, min(days, 90))
        since_ms = self._clock_ms() - (clamped_days * 86_400_000)
        self._metrics["analytics_queries"] += 1
        return self._warehouse.query_analytics(
            device_id=clean_id,
            owner_uid=None if user.is_admin else user.uid,
            since_ms=since_ms,
        )

    def get_metrics(self) -> dict[str, int]:
        return dict(self._metrics)


class PristineHelioWorkerService:
    """Idempotent Pub/Sub push/batch consumer committing to RTDB, Firestore, and BigQuery."""

    def __init__(
        self,
        repository: BackendRepository,
        pubsub: PubSubPublisher,
        warehouse: TelemetryWarehouse,
        settings: BackendSettings | None = None,
        logger: StructuredLogger | None = None,
        clock_ms: Callable[[], int] | None = None,
    ) -> None:
        self._repo = repository
        self._pubsub = pubsub
        self._warehouse = warehouse
        self._settings = settings or BackendSettings()
        self._logger = logger or StructuredLogger()
        self._clock_ms = clock_ms or (lambda: int(time.time() * 1000))
        self._metrics: Counter[str] = Counter()

    def process_batch(
        self,
        envelopes: list[dict[str, Any]],
        *,
        delivery_attempt: int = 1,
    ) -> dict[str, int]:
        now_ms = self._clock_ms()
        now_iso = epoch_ms_to_utc_iso(now_ms)
        to_commit: list[dict[str, Any]] = []
        bq_rows: list[dict[str, Any]] = []
        skipped_duplicates = 0

        for env in envelopes:
            device_id = str(env["device_id"])
            seq = int(env["seq"])
            event_id = str(env.get("event_id") or f"{device_id}:{seq}")
            if not self._repo.claim_worker_event_processing(
                device_id=device_id,
                seq=seq,
                event_id=event_id,
            ):
                skipped_duplicates += 1
                self._metrics["worker_duplicates_skipped"] += 1
                continue

            to_commit.append(env)
            metrics = env.get("metrics") or {}
            bq_rows.append(
                {
                    "event_id": event_id,
                    "device_id": device_id,
                    "owner_uid": env.get("owner_uid"),
                    "seq": seq,
                    "schema_version": str(env.get("schema_version") or "1.0"),
                    "event_timestamp": env.get("event_timestamp_utc")
                    or epoch_ms_to_utc_iso(int(env["event_timestamp_ms"])),
                    "event_timestamp_ms": int(env["event_timestamp_ms"]),
                    "ingested_at": now_iso,
                    "voltage_v": metrics.get("voltage_v"),
                    "current_a": metrics.get("current_a"),
                    "power_w": metrics.get("power_w"),
                    "temperature": metrics.get("temperature"),
                    "humidity": metrics.get("humidity"),
                    "panel_temperature": metrics.get("panel_temperature"),
                    "battery_voltage": metrics.get("battery_voltage"),
                    "battery_current": metrics.get("battery_current"),
                    "battery_percentage": metrics.get("battery_percentage"),
                    "daily_energy": metrics.get("daily_energy"),
                    "status": env.get("status"),
                    "rssi_dbm": env.get("rssi_dbm"),
                    "source": str(env.get("source") or "https_ingest"),
                }
            )

        if not to_commit:
            return {
                "processed": 0,
                "duplicates_skipped": skipped_duplicates,
                "rtdb_updates": 0,
                "firestore_heartbeats": 0,
                "bq_rows_written": 0,
            }

        try:
            sink_counts = self._repo.batch_update_realtime_and_registry(
                to_commit,
                now_ms=now_ms,
                heartbeat_interval_ms=self._settings.firestore_heartbeat_interval_seconds * 1000,
            )
            bq_written = self._warehouse.batch_append(bq_rows)
        except Exception as exc:
            self._metrics["worker_failures"] += 1
            if delivery_attempt >= self._settings.pubsub_max_delivery_attempts:
                for env in to_commit:
                    self._pubsub.publish_dlq(env, reason=str(exc))
                    self._metrics["worker_dlq_routed"] += 1
                self._logger.error(
                    "worker.dlq_routed",
                    count=len(to_commit),
                    delivery_attempt=delivery_attempt,
                    reason=str(exc),
                )
                return {
                    "processed": 0,
                    "duplicates_skipped": skipped_duplicates,
                    "dlq_routed": len(to_commit),
                }
            self._logger.warning(
                "worker.transient_failure",
                count=len(to_commit),
                delivery_attempt=delivery_attempt,
                reason=str(exc),
            )
            raise

        self._metrics["worker_batches_committed"] += 1
        self._metrics["worker_events_processed"] += len(to_commit)
        self._metrics["bq_rows_written"] += bq_written
        return {
            "processed": len(to_commit),
            "duplicates_skipped": skipped_duplicates,
            "rtdb_updates": sink_counts["rtdb_updates"],
            "firestore_heartbeats": sink_counts["firestore_heartbeats"],
            "bq_rows_written": bq_written,
        }

    def get_metrics(self) -> dict[str, int]:
        return dict(self._metrics)
