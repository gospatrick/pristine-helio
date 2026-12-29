"""Security, replay, revocation, idempotency, and batch ingestion tests."""

from __future__ import annotations

import logging
from pathlib import Path
import sys
import unittest

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.config import BackendSettings
from app.logging_utils import REDACTED, StructuredLogger
from app.repository import (
    AuthenticatedUser,
    InMemoryBackendRepository,
    InMemoryBigQueryWarehouse,
    InMemoryPubSubBroker,
)
from app.security import (
    AuthError,
    ConflictError,
    ExpiredError,
    ForbiddenError,
    RateLimitError,
    ReplayError,
    ValidationError,
)
from app.service import PristineHelioBackendService, PristineHelioWorkerService


class _MemoryLogHandler(logging.Handler):
    def __init__(self) -> None:
        super().__init__()
        self.lines: list[str] = []

    def emit(self, record: logging.LogRecord) -> None:
        self.lines.append(self.format(record))


class ProductionTelemetryBackendTests(unittest.TestCase):
    def setUp(self) -> None:
        self.now_ms = 1_735_689_600_000
        self.repo = InMemoryBackendRepository()
        self.pubsub = InMemoryPubSubBroker()
        self.warehouse = InMemoryBigQueryWarehouse()

        self.log_handler = _MemoryLogHandler()
        raw_logger = logging.getLogger(f"test_prod_logger_{id(self)}")
        raw_logger.handlers.clear()
        raw_logger.addHandler(self.log_handler)
        raw_logger.setLevel(logging.INFO)
        raw_logger.propagate = False
        self.logger = StructuredLogger(sink=raw_logger)

        self.settings = BackendSettings(
            environment="test",
            require_app_check=False,
            require_email_verified=True,
            pairing_code_ttl_seconds=900,
            schema_version="1.0",
            publishing_interval_seconds=10,
            pubsub_max_delivery_attempts=3,
            firestore_heartbeat_interval_seconds=60,
            ingest_hmac_pepper="test-secret-manager-pepper",
            ingest_rate_limit_max_tokens=5,
            ingest_rate_limit_refill_per_second=0.2,
            ingest_max_past_skew_seconds=300,
            ingest_max_future_skew_seconds=60,
        )
        self.api = PristineHelioBackendService(
            repository=self.repo,
            pubsub=self.pubsub,
            warehouse=self.warehouse,
            settings=self.settings,
            logger=self.logger,
            clock_ms=lambda: self.now_ms,
        )
        self.worker = PristineHelioWorkerService(
            repository=self.repo,
            pubsub=self.pubsub,
            warehouse=self.warehouse,
            settings=self.settings,
            logger=self.logger,
            clock_ms=lambda: self.now_ms,
        )

        self.admin = AuthenticatedUser(
            uid="admin_1",
            email="admin@pristinehelio.com",
            email_verified=True,
            is_admin=True,
        )
        self.cust_a = AuthenticatedUser(
            uid="cust_a",
            email="alice@example.com",
            email_verified=True,
        )
        self.cust_b = AuthenticatedUser(
            uid="cust_b",
            email="bob@example.com",
            email_verified=True,
        )
        self.unverified = AuthenticatedUser(
            uid="cust_unverified",
            email="pending@example.com",
            email_verified=False,
        )

        self.repo.admins.add(self.admin.uid)
        self.repo.tokens["tok_admin"] = self.admin
        self.repo.tokens["tok_a"] = self.cust_a
        self.repo.tokens["tok_b"] = self.cust_b
        self.repo.tokens["tok_unverified"] = self.unverified

    def _provision_and_pair_to_a(self, device_id: str = "SOLAR_001") -> tuple[str, str, str]:
        prov = self.api.provision_device(
            admin_user=self.admin,
            device_id=device_id,
            device_model="ESP32-S3",
        )
        self.api.pair_device_with_code(
            user=self.cust_a,
            pairing_code=prov["pairing_code"],
            display_name="South Array 01",
            array_zone="Roof South",
        )
        return prov["key_id"], prov["device_secret"], prov["pairing_code"]

    def test_01_customer_isolation_across_devices_history_and_analytics(self) -> None:
        self.api.reserve_username_and_create_profile(
            user=self.cust_a,
            full_name="Alice Solar",
            username="alice_solar",
        )
        key_id, secret, _ = self._provision_and_pair_to_a("SOLAR_001")

        # Ingest + run Pub/Sub worker so BigQuery history is populated.
        code, _ = self.api.ingest_telemetry_https(
            device_id="SOLAR_001",
            key_id=key_id,
            device_secret=secret,
            payload={
                "schema_version": "1.0",
                "device_id": "SOLAR_001",
                "seq": 1,
                "timestamp_ms": self.now_ms,
                "temperature": 31.5,
                "humidity": 52.0,
            },
        )
        self.assertEqual(code, 202)
        self.worker.process_batch([m["payload"] for m in self.pubsub.published_messages])

        self.assertEqual(len(self.api.list_customer_devices(user=self.cust_a)), 1)
        self.assertEqual(len(self.api.get_device_history(user=self.cust_a, device_id="SOLAR_001")), 1)

        # Customer B is blocked from reading device, BigQuery history, and analytics.
        self.assertEqual(self.api.list_customer_devices(user=self.cust_b), [])
        with self.assertRaises(ForbiddenError):
            self.api.get_device_for_user(user=self.cust_b, device_id="SOLAR_001")
        with self.assertRaises(ForbiddenError):
            self.api.get_device_history(user=self.cust_b, device_id="SOLAR_001")
        with self.assertRaises(ForbiddenError):
            self.api.get_device_analytics(user=self.cust_b, device_id="SOLAR_001")

    def test_02_invalid_and_revoked_device_credentials_rejected(self) -> None:
        key_id, secret, _ = self._provision_and_pair_to_a("SOLAR_002")

        with self.assertRaises(AuthError):
            self.api.ingest_telemetry_https(
                device_id="SOLAR_002",
                key_id=key_id,
                device_secret="wrong-secret-0000",
                payload={
                    "schema_version": "1.0",
                    "seq": 1,
                    "timestamp_ms": self.now_ms,
                    "temperature": 28.0,
                },
            )

        # Rotate key, then revoke k1 and finally revoke whole device.
        rotated = self.api.rotate_device_key(
            admin_user=self.admin, device_id="SOLAR_002", new_key_id="k2"
        )
        self.api.revoke_device_credentials(
            admin_user=self.admin,
            device_id="SOLAR_002",
            key_id="k1",
            reason="key_rotation_complete",
        )
        with self.assertRaises(ForbiddenError):
            self.api.ingest_telemetry_https(
                device_id="SOLAR_002",
                key_id="k1",
                device_secret=secret,
                payload={
                    "schema_version": "1.0",
                    "seq": 1,
                    "timestamp_ms": self.now_ms,
                    "temperature": 28.0,
                },
            )

        # Rotated key k2 works until full device revocation.
        code, _ = self.api.ingest_telemetry_https(
            device_id="SOLAR_002",
            key_id="k2",
            device_secret=rotated["device_secret"],
            payload={
                "schema_version": "1.0",
                "seq": 1,
                "timestamp_ms": self.now_ms,
                "temperature": 29.0,
            },
        )
        self.assertEqual(code, 202)

        self.api.revoke_device_credentials(
            admin_user=self.admin, device_id="SOLAR_002", reason="decommissioned"
        )
        with self.assertRaises(ForbiddenError):
            self.api.ingest_telemetry_https(
                device_id="SOLAR_002",
                key_id="k2",
                device_secret=rotated["device_secret"],
                payload={
                    "schema_version": "1.0",
                    "seq": 2,
                    "timestamp_ms": self.now_ms + 10_000,
                    "temperature": 29.5,
                },
            )

    def test_03_expired_and_reused_pairing_codes_rejected(self) -> None:
        prov_exp = self.api.provision_device(
            admin_user=self.admin, device_id="SOLAR_003", pairing_ttl_seconds=120
        )
        self.now_ms += 121_000
        with self.assertRaises(ExpiredError):
            self.api.pair_device_with_code(
                user=self.cust_a, pairing_code=prov_exp["pairing_code"]
            )

        _, _, active_code = self._provision_and_pair_to_a("SOLAR_004")
        with self.assertRaises(ConflictError):
            self.api.pair_device_with_code(user=self.cust_b, pairing_code=active_code)

    def test_04_replay_duplicate_and_worker_idempotency_with_batching_and_dlq(self) -> None:
        key_id, secret, _ = self._provision_and_pair_to_a("SOLAR_005")

        payload_seq1 = {
            "schema_version": "1.0",
            "seq": 1,
            "timestamp_ms": self.now_ms,
            "temperature": 30.2,
            "humidity": 55.0,
            "voltage_v": None,  # Physically unconnected channel preserved as None
        }
        code, res = self.api.ingest_telemetry_https(
            device_id="SOLAR_005", key_id=key_id, device_secret=secret, payload=payload_seq1
        )
        self.assertEqual(code, 202)
        self.assertEqual(res["event_id"], "SOLAR_005:1")

        # Exact identical retry -> idempotent 200 duplicate_ignored without double Pub/Sub publish.
        dup_code, dup_res = self.api.ingest_telemetry_https(
            device_id="SOLAR_005", key_id=key_id, device_secret=secret, payload=payload_seq1
        )
        self.assertEqual(dup_code, 200)
        self.assertEqual(dup_res["status"], "duplicate_ignored")
        self.assertEqual(len(self.pubsub.published_messages), 1)

        # Tampered same seq -> ReplayError (409).
        with self.assertRaises(ReplayError):
            self.api.ingest_telemetry_https(
                device_id="SOLAR_005",
                key_id=key_id,
                device_secret=secret,
                payload={**payload_seq1, "temperature": 99.0},
            )

        # Advance time & sequence for batching test.
        self.now_ms += 10_000
        self.api.ingest_telemetry_https(
            device_id="SOLAR_005",
            key_id=key_id,
            device_secret=secret,
            payload={
                "schema_version": "1.0",
                "seq": 2,
                "timestamp_ms": self.now_ms,
                "temperature": 30.8,
                "humidity": 54.0,
            },
        )
        # Replaying seq=1 cleanly fails even after seq=2.
        with self.assertRaises(ReplayError):
            self.api.ingest_telemetry_https(
                device_id="SOLAR_005",
                key_id=key_id,
                device_secret=secret,
                payload={
                    "schema_version": "1.0",
                    "seq": 1,
                    "timestamp_ms": self.now_ms,
                    "temperature": 30.5,
                },
            )

        # Worker processes 2 unique events in ONE batch write, preserving NULL voltage_v.
        envelopes = [m["payload"] for m in self.pubsub.published_messages]
        summary = self.worker.process_batch(envelopes)
        self.assertEqual(summary["processed"], 2)
        self.assertEqual(summary["bq_rows_written"], 2)
        self.assertEqual(len(self.warehouse.append_batches), 1)
        self.assertIsNone(self.warehouse.rows[0]["voltage_v"])

        # Pub/Sub redelivery of same messages is idempotently skipped.
        redelivery_summary = self.worker.process_batch(envelopes)
        self.assertEqual(redelivery_summary["processed"], 0)
        self.assertEqual(redelivery_summary["duplicates_skipped"], 2)

        # BigQuery transient failure at max_delivery_attempts routes new message to DLQ.
        self.now_ms += 10_000
        self.api.ingest_telemetry_https(
            device_id="SOLAR_005",
            key_id=key_id,
            device_secret=secret,
            payload={
                "schema_version": "1.0",
                "seq": 3,
                "timestamp_ms": self.now_ms,
                "temperature": 31.0,
            },
        )
        self.warehouse.fail_next_write = True
        dlq_res = self.worker.process_batch(
            [self.pubsub.published_messages[-1]["payload"]],
            delivery_attempt=self.settings.pubsub_max_delivery_attempts,
        )
        self.assertEqual(dlq_res["dlq_routed"], 1)
        self.assertEqual(len(self.pubsub.dlq_messages), 1)

    def test_05_invalid_telemetry_rate_limiting_and_skew_rejected(self) -> None:
        key_id, secret, _ = self._provision_and_pair_to_a("SOLAR_006")
        invalid_cases = [
            {"seq": 1, "timestamp_ms": self.now_ms, "temperature": 30.0},  # missing schema_version
            {"schema_version": "1.0", "seq": 0, "timestamp_ms": self.now_ms, "temperature": 30.0},
            {"schema_version": "1.0", "seq": 1, "timestamp_ms": self.now_ms - 600_000, "temperature": 30.0},
            {"schema_version": "1.0", "seq": 1, "timestamp_ms": self.now_ms + 120_000, "temperature": 30.0},
            {"schema_version": "1.0", "seq": 1, "timestamp_ms": self.now_ms, "temperature": 250.0},
            {"schema_version": "1.0", "seq": 1, "timestamp_ms": self.now_ms, "humidity": -5.0},
            {"schema_version": "1.0", "seq": 1, "timestamp_ms": self.now_ms, "temperature": float("nan")},
            {"schema_version": "1.0", "seq": 1, "timestamp_ms": self.now_ms, "extra_field": 1},
            {"schema_version": "1.0", "seq": 1, "timestamp_ms": self.now_ms},  # zero measurements
        ]
        for bad in invalid_cases:
            with self.subTest(bad=bad):
                with self.assertRaises(ValidationError):
                    self.api.ingest_telemetry_https(
                        device_id="SOLAR_006", key_id=key_id, device_secret=secret, payload=bad
                    )
            self.now_ms += 10_000

        # Refill bucket and verify burst past capacity (5) raises RateLimitError (429).
        self.now_ms += 60_000
        for i in range(1, 6):
            self.api.ingest_telemetry_https(
                device_id="SOLAR_006",
                key_id=key_id,
                device_secret=secret,
                payload={"schema_version": "1.0", "seq": i, "timestamp_ms": self.now_ms, "temperature": 29.0},
            )
        with self.assertRaises(RateLimitError):
            self.api.ingest_telemetry_https(
                device_id="SOLAR_006",
                key_id=key_id,
                device_secret=secret,
                payload={"schema_version": "1.0", "seq": 6, "timestamp_ms": self.now_ms, "temperature": 29.0},
            )

    def test_06_unauthorized_ownership_changes_blocked_and_admin_transfer_audited(self) -> None:
        self._provision_and_pair_to_a("SOLAR_007")
        with self.assertRaises(ForbiddenError):
            self.api.update_device_metadata(
                user=self.cust_a, device_id="SOLAR_007", updates={"owner_uid": self.cust_b.uid}
            )
        with self.assertRaises(ForbiddenError):
            self.api.transfer_device_ownership(
                admin_user=self.cust_a, device_id="SOLAR_007", new_owner_uid=self.cust_b.uid
            )

        self.api.transfer_device_ownership(
            admin_user=self.admin, device_id="SOLAR_007", new_owner_uid=self.cust_b.uid
        )
        self.assertEqual(self.api.list_customer_devices(user=self.cust_a), [])
        self.assertEqual(
            [d["device_id"] for d in self.api.list_customer_devices(user=self.cust_b)],
            ["SOLAR_007"],
        )
        self.assertTrue(
            any(a["action"] == "transfer" for a in self.repo.ownership_audit.values())
        )

    def test_07_auth_enforcement_and_redacted_logging(self) -> None:
        with self.assertRaises(AuthError):
            self.api.authenticate_request(authorization_header=None)
        with self.assertRaises(ForbiddenError):
            self.api.authenticate_request(authorization_header="Bearer tok_unverified")

        self.logger.info(
            "security.check",
            password="SecretPassword123",
            device_secret="device-secret-token-xyz",
            pairing_code="PH-1111-2222",
            authorization="Bearer secret.jwt.val",
            device_id="SOLAR_008",
        )
        joined = "\n".join(self.log_handler.lines)
        self.assertNotIn("SecretPassword123", joined)
        self.assertNotIn("device-secret-token-xyz", joined)
        self.assertNotIn("PH-1111-2222", joined)
        self.assertNotIn("secret.jwt.val", joined)
        self.assertIn(REDACTED, joined)
        self.assertIn("SOLAR_008", joined)


if __name__ == "__main__":
    unittest.main()
