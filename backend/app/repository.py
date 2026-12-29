"""Storage, Google Cloud Pub/Sub, Firestore, RTDB, and BigQuery Storage Write API adapters."""

from __future__ import annotations

from abc import ABC, abstractmethod
from collections import deque
from copy import deepcopy
from dataclasses import dataclass
import json
from typing import Any

from .security import ConflictError, ForbiddenError, NotFoundError, ReplayError


@dataclass(frozen=True)
class AuthenticatedUser:
    uid: str
    email: str = ""
    email_verified: bool = False
    is_admin: bool = False


class PubSubPublisher(ABC):
    """Pub/Sub publishing & dead-letter abstraction."""

    @abstractmethod
    def publish_telemetry(self, envelope: dict[str, Any]) -> str:
        raise NotImplementedError

    @abstractmethod
    def publish_dlq(self, envelope: dict[str, Any], *, reason: str) -> str:
        raise NotImplementedError


class InMemoryPubSubBroker(PubSubPublisher):
    """In-memory Pub/Sub simulator supporting retries and dead-letter verification."""

    def __init__(self) -> None:
        self.published_messages: list[dict[str, Any]] = []
        self.dlq_messages: list[dict[str, Any]] = []
        self._seq = 0

    def publish_telemetry(self, envelope: dict[str, Any]) -> str:
        self._seq += 1
        msg_id = f"pubsub-msg-{self._seq}"
        self.published_messages.append({"message_id": msg_id, "payload": deepcopy(envelope)})
        return msg_id

    def publish_dlq(self, envelope: dict[str, Any], *, reason: str) -> str:
        self._seq += 1
        msg_id = f"pubsub-dlq-{self._seq}"
        self.dlq_messages.append(
            {"message_id": msg_id, "reason": reason, "payload": deepcopy(envelope)}
        )
        return msg_id


class GoogleCloudPubSubPublisher(PubSubPublisher):
    """Production Google Cloud Pub/Sub publisher."""

    def __init__(self, *, project_id: str, telemetry_topic: str, dlq_topic: str) -> None:
        self._project_id = project_id
        self._telemetry_topic = telemetry_topic
        self._dlq_topic = dlq_topic
        self._client: Any = None

    def _get_client(self) -> Any:
        if self._client is None:
            from google.cloud import pubsub_v1

            self._client = pubsub_v1.PublisherClient()
        return self._client

    def publish_telemetry(self, envelope: dict[str, Any]) -> str:
        client = self._get_client()
        topic_path = client.topic_path(self._project_id, self._telemetry_topic)
        data = json.dumps(envelope, separators=(",", ":")).encode("utf-8")
        future = client.publish(
            topic_path,
            data=data,
            device_id=str(envelope.get("device_id") or ""),
            schema_version=str(envelope.get("schema_version") or "1.0"),
        )
        return str(future.result(timeout=10))

    def publish_dlq(self, envelope: dict[str, Any], *, reason: str) -> str:
        client = self._get_client()
        topic_path = client.topic_path(self._project_id, self._dlq_topic)
        payload = {"reason": reason, "envelope": envelope}
        future = client.publish(
            topic_path,
            data=json.dumps(payload, separators=(",", ":")).encode("utf-8"),
        )
        return str(future.result(timeout=10))


class TelemetryWarehouse(ABC):
    """Append-only BigQuery historical warehouse abstraction."""

    @abstractmethod
    def batch_append(self, rows: list[dict[str, Any]]) -> int:
        raise NotImplementedError

    @abstractmethod
    def query_history(
        self,
        *,
        device_id: str,
        owner_uid: str | None,
        from_ms: int | None = None,
        to_ms: int | None = None,
        limit: int = 200,
    ) -> list[dict[str, Any]]:
        raise NotImplementedError

    @abstractmethod
    def query_analytics(
        self,
        *,
        device_id: str,
        owner_uid: str | None,
        since_ms: int,
    ) -> dict[str, Any]:
        raise NotImplementedError


class InMemoryBigQueryWarehouse(TelemetryWarehouse):
    """Single shared partitioned/clustered BigQuery table simulator for unit tests."""

    def __init__(self) -> None:
        self.rows: list[dict[str, Any]] = []
        self.append_batches: list[list[dict[str, Any]]] = []
        self._event_ids: set[str] = set()
        self.fail_next_write = False

    def batch_append(self, rows: list[dict[str, Any]]) -> int:
        if self.fail_next_write:
            self.fail_next_write = False
            raise RuntimeError("Simulated transient BigQuery Storage Write API error.")
        committed: list[dict[str, Any]] = []
        for row in rows:
            event_id = str(row["event_id"])
            if event_id in self._event_ids:
                continue
            self._event_ids.add(event_id)
            copied = deepcopy(row)
            self.rows.append(copied)
            committed.append(copied)
        if committed:
            self.append_batches.append(committed)
        return len(committed)

    def query_history(
        self,
        *,
        device_id: str,
        owner_uid: str | None,
        from_ms: int | None = None,
        to_ms: int | None = None,
        limit: int = 200,
    ) -> list[dict[str, Any]]:
        matched = [
            deepcopy(r)
            for r in self.rows
            if r.get("device_id") == device_id
            and (owner_uid is None or r.get("owner_uid") == owner_uid)
            and (from_ms is None or int(r.get("event_timestamp_ms", 0)) >= from_ms)
            and (to_ms is None or int(r.get("event_timestamp_ms", 0)) <= to_ms)
        ]
        matched.sort(key=lambda r: int(r.get("event_timestamp_ms", 0)), reverse=True)
        return matched[: max(1, min(limit, 1000))]

    def query_analytics(
        self,
        *,
        device_id: str,
        owner_uid: str | None,
        since_ms: int,
    ) -> dict[str, Any]:
        samples = [
            r
            for r in self.rows
            if r.get("device_id") == device_id
            and (owner_uid is None or r.get("owner_uid") == owner_uid)
            and int(r.get("event_timestamp_ms", 0)) >= since_ms
        ]
        channels = (
            "voltage_v",
            "current_a",
            "power_w",
            "temperature",
            "humidity",
            "panel_temperature",
            "battery_voltage",
            "battery_percentage",
            "daily_energy",
        )
        summary: dict[str, dict[str, float | int | None]] = {}
        for ch in channels:
            vals = [float(r[ch]) for r in samples if r.get(ch) is not None]
            if not vals:
                summary[ch] = {"count": 0, "min": None, "avg": None, "max": None}
            else:
                summary[ch] = {
                    "count": len(vals),
                    "min": min(vals),
                    "avg": sum(vals) / len(vals),
                    "max": max(vals),
                }
        return {
            "device_id": device_id,
            "sample_count": len(samples),
            "channels": summary,
        }


class BigQueryStorageWriteWarehouse(TelemetryWarehouse):
    """Production BigQuery Storage Write API batch appender & parameterized reader."""

    def __init__(self, *, project_id: str, dataset: str, table: str) -> None:
        self._project_id = project_id
        self._dataset = dataset
        self._table = table
        self._write_client: Any = None
        self._query_client: Any = None

    def _clients(self) -> tuple[Any, Any]:
        if self._write_client is None:
            from google.cloud import bigquery, bigquery_storage_v1

            self._write_client = bigquery_storage_v1.BigQueryWriteClient()
            self._query_client = bigquery.Client(project=self._project_id)
        return self._write_client, self._query_client

    def batch_append(self, rows: list[dict[str, Any]]) -> int:
        if not rows:
            return 0
        from google.cloud import bigquery_storage_v1
        from google.protobuf import descriptor_pb2, descriptor_pool, message_factory

        write_client, _ = self._clients()
        parent = write_client.table_path(self._project_id, self._dataset, self._table)
        default_stream = f"{parent}/_default"

        # Dynamically construct Proto2 descriptor matching pristine_helio.sensor_telemetry.
        file_desc = descriptor_pb2.FileDescriptorProto()
        file_desc.name = "sensor_telemetry.proto"
        file_desc.package = "pristine_helio"
        file_desc.syntax = "proto2"
        msg_type = file_desc.message_type.add()
        msg_type.name = "SensorTelemetryRow"

        schema_fields = [
            ("event_id", descriptor_pb2.FieldDescriptorProto.TYPE_STRING, True),
            ("device_id", descriptor_pb2.FieldDescriptorProto.TYPE_STRING, True),
            ("owner_uid", descriptor_pb2.FieldDescriptorProto.TYPE_STRING, False),
            ("seq", descriptor_pb2.FieldDescriptorProto.TYPE_INT64, True),
            ("schema_version", descriptor_pb2.FieldDescriptorProto.TYPE_STRING, True),
            ("event_timestamp", descriptor_pb2.FieldDescriptorProto.TYPE_STRING, True),
            ("ingested_at", descriptor_pb2.FieldDescriptorProto.TYPE_STRING, True),
            ("voltage_v", descriptor_pb2.FieldDescriptorProto.TYPE_DOUBLE, False),
            ("current_a", descriptor_pb2.FieldDescriptorProto.TYPE_DOUBLE, False),
            ("power_w", descriptor_pb2.FieldDescriptorProto.TYPE_DOUBLE, False),
            ("temperature", descriptor_pb2.FieldDescriptorProto.TYPE_DOUBLE, False),
            ("humidity", descriptor_pb2.FieldDescriptorProto.TYPE_DOUBLE, False),
            ("panel_temperature", descriptor_pb2.FieldDescriptorProto.TYPE_DOUBLE, False),
            ("battery_voltage", descriptor_pb2.FieldDescriptorProto.TYPE_DOUBLE, False),
            ("battery_current", descriptor_pb2.FieldDescriptorProto.TYPE_DOUBLE, False),
            ("battery_percentage", descriptor_pb2.FieldDescriptorProto.TYPE_DOUBLE, False),
            ("daily_energy", descriptor_pb2.FieldDescriptorProto.TYPE_DOUBLE, False),
            ("status", descriptor_pb2.FieldDescriptorProto.TYPE_STRING, False),
            ("rssi_dbm", descriptor_pb2.FieldDescriptorProto.TYPE_INT64, False),
            ("source", descriptor_pb2.FieldDescriptorProto.TYPE_STRING, True),
        ]
        for idx, (fname, ftype, required) in enumerate(schema_fields, start=1):
            f = msg_type.field.add()
            f.name = fname
            f.number = idx
            f.type = ftype
            f.label = (
                descriptor_pb2.FieldDescriptorProto.LABEL_REQUIRED
                if required
                else descriptor_pb2.FieldDescriptorProto.LABEL_OPTIONAL
            )

        pool = descriptor_pool.DescriptorPool()
        pool.AddSerializedFile(file_desc.SerializeToString())
        row_cls = message_factory.GetMessageClass(
            pool.FindMessageTypeByName("pristine_helio.SensorTelemetryRow")
        )

        proto_schema = bigquery_storage_v1.types.ProtoSchema()
        proto_schema.proto_descriptor.CopyFrom(msg_type)

        serialized_rows: list[bytes] = []
        for row in rows:
            msg = row_cls()
            for fname, _, _ in schema_fields:
                val = row.get(fname)
                if val is not None:
                    setattr(msg, fname, val)
            serialized_rows.append(msg.SerializeToString())

        request = bigquery_storage_v1.types.AppendRowsRequest()
        request.write_stream = default_stream
        request.proto_rows.writer_schema.CopyFrom(proto_schema)
        request.proto_rows.rows.serialized_rows.extend(serialized_rows)

        responses = write_client.append_rows(iter([request]))
        for resp in responses:
            if resp.error.code != 0:
                raise RuntimeError(f"BigQuery Storage Write error: {resp.error.message}")
        return len(rows)

    def query_history(
        self,
        *,
        device_id: str,
        owner_uid: str | None,
        from_ms: int | None = None,
        to_ms: int | None = None,
        limit: int = 200,
    ) -> list[dict[str, Any]]:
        from google.cloud import bigquery

        _, query_client = self._clients()
        table_fqn = f"`{self._project_id}.{self._dataset}.{self._table}`"
        sql = f"""
        SELECT
          event_id, device_id, owner_uid, seq, schema_version,
          UNIX_MILLIS(event_timestamp) AS event_timestamp_ms,
          FORMAT_TIMESTAMP('%Y-%m-%dT%H:%M:%E3SZ', event_timestamp) AS event_timestamp,
          voltage_v, current_a, power_w, temperature, humidity,
          panel_temperature, battery_voltage, battery_current,
          battery_percentage, daily_energy, status, rssi_dbm, source
        FROM {table_fqn}
        WHERE device_id = @device_id
          AND (@owner_uid IS NULL OR owner_uid = @owner_uid)
          AND (@from_ms IS NULL OR event_timestamp >= TIMESTAMP_MILLIS(@from_ms))
          AND (@to_ms IS NULL OR event_timestamp <= TIMESTAMP_MILLIS(@to_ms))
        ORDER BY event_timestamp DESC
        LIMIT @limit
        """
        params = [
            bigquery.ScalarQueryParameter("device_id", "STRING", device_id),
            bigquery.ScalarQueryParameter("owner_uid", "STRING", owner_uid),
            bigquery.ScalarQueryParameter("from_ms", "INT64", from_ms),
            bigquery.ScalarQueryParameter("to_ms", "INT64", to_ms),
            bigquery.ScalarQueryParameter("limit", "INT64", max(1, min(limit, 1000))),
        ]
        job = query_client.query(
            sql,
            job_config=bigquery.QueryJobConfig(query_parameters=params),
        )
        return [dict(row.items()) for row in job.result()]

    def query_analytics(
        self,
        *,
        device_id: str,
        owner_uid: str | None,
        since_ms: int,
    ) -> dict[str, Any]:
        from google.cloud import bigquery

        _, query_client = self._clients()
        table_fqn = f"`{self._project_id}.{self._dataset}.{self._table}`"
        sql = f"""
        SELECT
          COUNT(1) AS sample_count,
          MIN(voltage_v) AS min_voltage_v, AVG(voltage_v) AS avg_voltage_v, MAX(voltage_v) AS max_voltage_v,
          MIN(current_a) AS min_current_a, AVG(current_a) AS avg_current_a, MAX(current_a) AS max_current_a,
          MIN(power_w) AS min_power_w, AVG(power_w) AS avg_power_w, MAX(power_w) AS max_power_w,
          MIN(temperature) AS min_temperature, AVG(temperature) AS avg_temperature, MAX(temperature) AS max_temperature,
          MIN(humidity) AS min_humidity, AVG(humidity) AS avg_humidity, MAX(humidity) AS max_humidity
        FROM {table_fqn}
        WHERE device_id = @device_id
          AND (@owner_uid IS NULL OR owner_uid = @owner_uid)
          AND event_timestamp >= TIMESTAMP_MILLIS(@since_ms)
        """
        params = [
            bigquery.ScalarQueryParameter("device_id", "STRING", device_id),
            bigquery.ScalarQueryParameter("owner_uid", "STRING", owner_uid),
            bigquery.ScalarQueryParameter("since_ms", "INT64", since_ms),
        ]
        rows = list(
            query_client.query(
                sql,
                job_config=bigquery.QueryJobConfig(query_parameters=params),
            ).result()
        )
        row = dict(rows[0].items()) if rows else {}
        return {
            "device_id": device_id,
            "sample_count": int(row.get("sample_count") or 0),
            "channels": {
                ch: {
                    "min": row.get(f"min_{ch}"),
                    "avg": row.get(f"avg_{ch}"),
                    "max": row.get(f"max_{ch}"),
                }
                for ch in ("voltage_v", "current_a", "power_w", "temperature", "humidity")
            },
        }


class BackendRepository(ABC):
    """Firestore registry/state + Firebase Auth + RTDB latest-reading boundary."""

    @abstractmethod
    def verify_id_token(self, id_token: str) -> AuthenticatedUser:
        raise NotImplementedError

    @abstractmethod
    def verify_app_check_token(self, app_check_token: str) -> None:
        raise NotImplementedError

    @abstractmethod
    def is_admin(self, uid: str) -> bool:
        raise NotImplementedError

    @abstractmethod
    def reserve_username_and_profile(
        self,
        *,
        uid: str,
        email: str,
        full_name: str,
        username: str,
        email_verified: bool,
        now_ms: int,
    ) -> dict[str, Any]:
        raise NotImplementedError

    @abstractmethod
    def get_customer_profile(self, uid: str) -> dict[str, Any] | None:
        raise NotImplementedError

    @abstractmethod
    def get_device_record(self, device_id: str) -> dict[str, Any] | None:
        raise NotImplementedError

    @abstractmethod
    def list_devices_for_owner(self, owner_uid: str) -> list[dict[str, Any]]:
        raise NotImplementedError

    @abstractmethod
    def update_device_metadata(
        self,
        device_id: str,
        updates: dict[str, Any],
    ) -> dict[str, Any]:
        raise NotImplementedError

    @abstractmethod
    def save_provisioned_device(
        self,
        *,
        device_id: str,
        device_model: str,
        firmware_version: str | None,
        key_id: str,
        secret_salt: str,
        secret_hash: str,
        pairing_code_hash: str,
        created_at_ms: int,
        expires_at_ms: int,
    ) -> None:
        raise NotImplementedError

    @abstractmethod
    def rotate_device_key(
        self,
        *,
        device_id: str,
        key_id: str,
        secret_salt: str,
        secret_hash: str,
        created_at_ms: int,
    ) -> None:
        raise NotImplementedError

    @abstractmethod
    def revoke_device_credentials(
        self,
        *,
        device_id: str,
        key_id: str | None,
        actor_uid: str,
        reason: str,
        revoked_at_ms: int,
    ) -> dict[str, Any]:
        raise NotImplementedError

    @abstractmethod
    def get_device_credentials(self, device_id: str) -> dict[str, Any] | None:
        raise NotImplementedError

    @abstractmethod
    def get_pairing_code_record(self, pairing_code_hash: str) -> dict[str, Any] | None:
        raise NotImplementedError

    @abstractmethod
    def claim_pairing_code(
        self,
        *,
        pairing_code_hash: str,
        device_id: str,
        owner_uid: str,
        display_name: str | None,
        array_zone: str | None,
        claimed_at_ms: int,
    ) -> dict[str, Any]:
        raise NotImplementedError

    @abstractmethod
    def transfer_device_ownership(
        self,
        *,
        device_id: str,
        new_owner_uid: str,
        actor_uid: str,
        transferred_at_ms: int,
    ) -> dict[str, Any]:
        raise NotImplementedError

    @abstractmethod
    def check_and_advance_ingest_sequence(
        self,
        *,
        device_id: str,
        seq: int,
        event_timestamp_ms: int,
        payload_digest: str,
        now_ms: int,
    ) -> str:
        """Returns `'accepted'` or `'duplicate'`, or raises ReplayError on replay."""
        raise NotImplementedError

    @abstractmethod
    def claim_worker_event_processing(self, *, device_id: str, seq: int, event_id: str) -> bool:
        """Returns True if this worker call owns processing; False if already processed."""
        raise NotImplementedError

    @abstractmethod
    def batch_update_realtime_and_registry(
        self,
        events: list[dict[str, Any]],
        *,
        now_ms: int,
        heartbeat_interval_ms: int,
    ) -> dict[str, int]:
        raise NotImplementedError


class InMemoryBackendRepository(BackendRepository):
    """Deterministic Firestore + RTDB repository for Python unit tests."""

    def __init__(self) -> None:
        self.tokens: dict[str, AuthenticatedUser] = {}
        self.valid_app_check_tokens: set[str] = set()
        self.admins: set[str] = set()
        self.customers: dict[str, dict[str, Any]] = {}
        self.usernames: dict[str, dict[str, Any]] = {}
        self.user_devices: dict[str, dict[str, bool]] = {}
        self.firestore_devices: dict[str, dict[str, Any]] = {}
        self.rtdb_devices: dict[str, dict[str, Any]] = {}
        self.device_credentials: dict[str, dict[str, Any]] = {}
        self.pairing_codes: dict[str, dict[str, Any]] = {}
        self.device_ingest_state: dict[str, dict[str, Any]] = {}
        self.worker_processed_events: set[str] = set()
        self.ownership_audit: dict[str, dict[str, Any]] = {}
        self._last_firestore_heartbeat_ms: dict[str, int] = {}

    def verify_id_token(self, id_token: str) -> AuthenticatedUser:
        user = self.tokens.get(id_token)
        if user is None:
            raise ForbiddenError("Invalid Firebase ID token.", error_code="invalid_token")
        return AuthenticatedUser(
            uid=user.uid,
            email=user.email,
            email_verified=user.email_verified,
            is_admin=user.is_admin or (user.uid in self.admins),
        )

    def verify_app_check_token(self, app_check_token: str) -> None:
        if app_check_token not in self.valid_app_check_tokens:
            raise ForbiddenError("Invalid App Check token.", error_code="invalid_app_check")

    def is_admin(self, uid: str) -> bool:
        return uid in self.admins

    def reserve_username_and_profile(
        self,
        *,
        uid: str,
        email: str,
        full_name: str,
        username: str,
        email_verified: bool,
        now_ms: int,
    ) -> dict[str, Any]:
        existing = self.usernames.get(username)
        if existing is not None and existing.get("uid") != uid:
            raise ConflictError("Username is already reserved.", error_code="username_taken")
        self.usernames[username] = {"uid": uid, "reserved_at": now_ms}
        profile = {
            "uid": uid,
            "full_name": full_name,
            "username": username,
            "email": email,
            "email_verified": email_verified,
            "role": "admin" if uid in self.admins else "customer",
            "created_at": self.customers.get(uid, {}).get("created_at", now_ms),
            "updated_at": now_ms,
        }
        self.customers[uid] = profile
        return deepcopy(profile)

    def get_customer_profile(self, uid: str) -> dict[str, Any] | None:
        prof = self.customers.get(uid)
        return deepcopy(prof) if prof is not None else None

    def get_device_record(self, device_id: str) -> dict[str, Any] | None:
        fs_dev = self.firestore_devices.get(device_id)
        if fs_dev is None:
            return None
        combined = deepcopy(fs_dev)
        rtdb_dev = self.rtdb_devices.get(device_id)
        if rtdb_dev:
            combined["telemetry"] = deepcopy(rtdb_dev.get("telemetry"))
            combined["status"] = deepcopy(rtdb_dev.get("status"))
        return combined

    def list_devices_for_owner(self, owner_uid: str) -> list[dict[str, Any]]:
        results: list[dict[str, Any]] = []
        for dev_id in sorted(self.firestore_devices.keys()):
            dev = self.firestore_devices[dev_id]
            if dev.get("owner_uid") == owner_uid:
                rec = self.get_device_record(dev_id)
                if rec is not None:
                    results.append(rec)
        return results

    def update_device_metadata(
        self,
        device_id: str,
        updates: dict[str, Any],
    ) -> dict[str, Any]:
        fs_dev = self.firestore_devices.get(device_id)
        if fs_dev is None:
            raise NotFoundError(f"Device '{device_id}' not found.")
        fs_dev.update(updates)
        rtdb_meta = self.rtdb_devices.setdefault(device_id, {}).setdefault("metadata", {})
        if "display_name" in updates:
            rtdb_meta["display_name"] = updates["display_name"]
        if "array_zone" in updates:
            rtdb_meta["array_zone"] = updates["array_zone"]
        rtdb_meta["updated_at"] = updates.get("updated_at")
        return deepcopy(fs_dev)

    def save_provisioned_device(
        self,
        *,
        device_id: str,
        device_model: str,
        firmware_version: str | None,
        key_id: str,
        secret_salt: str,
        secret_hash: str,
        pairing_code_hash: str,
        created_at_ms: int,
        expires_at_ms: int,
    ) -> None:
        existing_fs = self.firestore_devices.get(device_id, {})
        owner_uid = existing_fs.get("owner_uid")
        self.firestore_devices[device_id] = {
            "device_id": device_id,
            "owner_uid": owner_uid,
            "display_name": existing_fs.get("display_name") or device_id,
            "array_zone": existing_fs.get("array_zone") or "",
            "device_model": device_model,
            "firmware_version": firmware_version or "",
            "online": bool(existing_fs.get("online", False)),
            "last_seen_ms": int(existing_fs.get("last_seen_ms", 0)),
            "last_seq": int(existing_fs.get("last_seq", 0)),
            "registered_at_ms": existing_fs.get("registered_at_ms") or created_at_ms,
            "updated_at_ms": created_at_ms,
        }
        self.rtdb_devices[device_id] = {
            "ownerUid": owner_uid,
            "deviceModel": device_model,
            "registeredAt": existing_fs.get("registered_at_ms") or created_at_ms,
            "metadata": {
                "device_id": device_id,
                "display_name": self.firestore_devices[device_id]["display_name"],
                "array_zone": self.firestore_devices[device_id]["array_zone"],
                "firmware_version": firmware_version or "",
                "updated_at": created_at_ms,
            },
            "status": self.rtdb_devices.get(device_id, {}).get(
                "status",
                {
                    "online": False,
                    "state": "offline",
                    "last_seen": 0,
                    "updated_at": created_at_ms,
                },
            ),
            "telemetry": self.rtdb_devices.get(device_id, {}).get("telemetry"),
        }
        self.device_credentials[device_id] = {
            "device_id": device_id,
            "revoked": False,
            "revoked_at_ms": None,
            "revocation_reason": "",
            "keys": {
                key_id: {
                    "key_id": key_id,
                    "salt": secret_salt,
                    "secret_hash": secret_hash,
                    "revoked": False,
                    "created_at_ms": created_at_ms,
                }
            },
        }
        self.device_ingest_state.setdefault(
            device_id,
            {
                "last_seq": 0,
                "last_timestamp_ms": 0,
                "last_digest": "",
                "recent_digests": {},
            },
        )
        self.pairing_codes[pairing_code_hash] = {
            "device_id": device_id,
            "created_at_ms": created_at_ms,
            "expires_at_ms": expires_at_ms,
            "used": False,
            "claimed_by_uid": None,
            "claimed_at_ms": None,
        }

    def rotate_device_key(
        self,
        *,
        device_id: str,
        key_id: str,
        secret_salt: str,
        secret_hash: str,
        created_at_ms: int,
    ) -> None:
        cred = self.device_credentials.get(device_id)
        if cred is None:
            raise NotFoundError(f"Device credentials for '{device_id}' not found.")
        cred["revoked"] = False
        cred.setdefault("keys", {})[key_id] = {
            "key_id": key_id,
            "salt": secret_salt,
            "secret_hash": secret_hash,
            "revoked": False,
            "created_at_ms": created_at_ms,
        }

    def revoke_device_credentials(
        self,
        *,
        device_id: str,
        key_id: str | None,
        actor_uid: str,
        reason: str,
        revoked_at_ms: int,
    ) -> dict[str, Any]:
        cred = self.device_credentials.get(device_id)
        if cred is None:
            raise NotFoundError(f"Device '{device_id}' not found.")
        if key_id is not None:
            key_rec = cred.get("keys", {}).get(key_id)
            if key_rec is None:
                raise NotFoundError(f"Key '{key_id}' not found for '{device_id}'.")
            key_rec["revoked"] = True
            key_rec["revoked_at_ms"] = revoked_at_ms
        else:
            cred["revoked"] = True
            cred["revoked_at_ms"] = revoked_at_ms
            cred["revocation_reason"] = reason
            for key_rec in cred.get("keys", {}).values():
                key_rec["revoked"] = True
        self.ownership_audit[f"{revoked_at_ms}_{device_id}_revoke"] = {
            "device_id": device_id,
            "actor_uid": actor_uid,
            "action": "revoke",
            "key_id": key_id,
            "reason": reason,
            "created_at_ms": revoked_at_ms,
        }
        return deepcopy(cred)

    def get_device_credentials(self, device_id: str) -> dict[str, Any] | None:
        cred = self.device_credentials.get(device_id)
        return deepcopy(cred) if cred is not None else None

    def get_pairing_code_record(self, pairing_code_hash: str) -> dict[str, Any] | None:
        rec = self.pairing_codes.get(pairing_code_hash)
        return deepcopy(rec) if rec is not None else None

    def claim_pairing_code(
        self,
        *,
        pairing_code_hash: str,
        device_id: str,
        owner_uid: str,
        display_name: str | None,
        array_zone: str | None,
        claimed_at_ms: int,
    ) -> dict[str, Any]:
        pairing = self.pairing_codes.get(pairing_code_hash)
        if pairing is None:
            raise NotFoundError("Pairing code not found.")
        if pairing.get("used"):
            raise ConflictError("Pairing code already used.", error_code="pairing_reused")

        fs_dev = self.firestore_devices.get(device_id)
        if fs_dev is None:
            raise NotFoundError(f"Device '{device_id}' is not provisioned.")

        old_owner = fs_dev.get("owner_uid")
        if old_owner and old_owner in self.user_devices:
            self.user_devices[old_owner].pop(device_id, None)

        pairing["used"] = True
        pairing["claimed_by_uid"] = owner_uid
        pairing["claimed_at_ms"] = claimed_at_ms

        fs_dev["owner_uid"] = owner_uid
        fs_dev["paired_at_ms"] = claimed_at_ms
        fs_dev["updated_at_ms"] = claimed_at_ms
        if display_name:
            fs_dev["display_name"] = display_name
        if array_zone is not None:
            fs_dev["array_zone"] = array_zone

        rtdb_dev = self.rtdb_devices.setdefault(device_id, {})
        rtdb_dev["ownerUid"] = owner_uid
        rtdb_meta = rtdb_dev.setdefault("metadata", {})
        rtdb_meta["device_id"] = device_id
        rtdb_meta["display_name"] = fs_dev["display_name"]
        rtdb_meta["array_zone"] = fs_dev["array_zone"]
        rtdb_meta["updated_at"] = claimed_at_ms

        self.user_devices.setdefault(owner_uid, {})[device_id] = True
        self.ownership_audit[f"{claimed_at_ms}_{device_id}_pair"] = {
            "device_id": device_id,
            "from_uid": old_owner,
            "to_uid": owner_uid,
            "actor_uid": owner_uid,
            "action": "pair",
            "created_at_ms": claimed_at_ms,
        }
        return deepcopy(fs_dev)

    def transfer_device_ownership(
        self,
        *,
        device_id: str,
        new_owner_uid: str,
        actor_uid: str,
        transferred_at_ms: int,
    ) -> dict[str, Any]:
        fs_dev = self.firestore_devices.get(device_id)
        if fs_dev is None:
            raise NotFoundError(f"Device '{device_id}' not found.")

        old_owner = fs_dev.get("owner_uid")
        if old_owner and old_owner in self.user_devices:
            self.user_devices[old_owner].pop(device_id, None)

        fs_dev["owner_uid"] = new_owner_uid
        fs_dev["updated_at_ms"] = transferred_at_ms
        rtdb_dev = self.rtdb_devices.setdefault(device_id, {})
        rtdb_dev["ownerUid"] = new_owner_uid
        rtdb_dev.setdefault("metadata", {})["updated_at"] = transferred_at_ms
        self.user_devices.setdefault(new_owner_uid, {})[device_id] = True
        self.ownership_audit[f"{transferred_at_ms}_{device_id}_transfer"] = {
            "device_id": device_id,
            "from_uid": old_owner,
            "to_uid": new_owner_uid,
            "actor_uid": actor_uid,
            "action": "transfer",
            "created_at_ms": transferred_at_ms,
        }
        return deepcopy(fs_dev)

    def check_and_advance_ingest_sequence(
        self,
        *,
        device_id: str,
        seq: int,
        event_timestamp_ms: int,
        payload_digest: str,
        now_ms: int,
    ) -> str:
        state = self.device_ingest_state.setdefault(
            device_id,
            {"last_seq": 0, "last_timestamp_ms": 0, "recent_digests": {}},
        )
        recent: dict[int, str] = state["recent_digests"]
        last_seq = int(state["last_seq"])

        if seq in recent:
            if recent[seq] == payload_digest:
                return "duplicate"
            raise ReplayError(
                f"Sequence {seq} reused with altered payload for '{device_id}'."
            )

        if seq <= last_seq:
            raise ReplayError(
                f"Stale or replayed sequence {seq} <= last accepted {last_seq} for '{device_id}'."
            )

        state["last_seq"] = seq
        state["last_timestamp_ms"] = event_timestamp_ms
        state["updated_at_ms"] = now_ms
        recent[seq] = payload_digest
        if len(recent) > 256:
            oldest_key = min(recent.keys())
            recent.pop(oldest_key, None)
        return "accepted"

    def claim_worker_event_processing(self, *, device_id: str, seq: int, event_id: str) -> bool:
        if event_id in self.worker_processed_events:
            return False
        self.worker_processed_events.add(event_id)
        return True

    def batch_update_realtime_and_registry(
        self,
        events: list[dict[str, Any]],
        *,
        now_ms: int,
        heartbeat_interval_ms: int,
    ) -> dict[str, int]:
        rtdb_updates = 0
        firestore_heartbeats = 0
        for env in events:
            device_id = str(env["device_id"])
            metrics = env["metrics"]
            rtdb_dev = self.rtdb_devices.setdefault(device_id, {})
            telemetry_node: dict[str, Any] = {
                "seq": env["seq"],
                "schema_version": env["schema_version"],
                "timestamp": env["event_timestamp_ms"],
                "received_at": now_ms,
                "source": env["source"],
            }
            for k, v in metrics.items():
                if v is not None:
                    telemetry_node[k] = v
            if env.get("status") is not None:
                telemetry_node["status"] = env["status"]
            if env.get("rssi_dbm") is not None:
                telemetry_node["rssi_dbm"] = env["rssi_dbm"]

            rtdb_dev["telemetry"] = telemetry_node
            rtdb_dev["status"] = {
                "online": True,
                "state": "online",
                "last_seen": env["event_timestamp_ms"],
                "updated_at": now_ms,
                **(
                    {"rssi_dbm": env["rssi_dbm"]}
                    if env.get("rssi_dbm") is not None
                    else {}
                ),
            }
            rtdb_updates += 1

            fs_dev = self.firestore_devices.get(device_id)
            if fs_dev is not None:
                prev_hb = self._last_firestore_heartbeat_ms.get(device_id, 0)
                was_online = bool(fs_dev.get("online", False))
                if not was_online or (now_ms - prev_hb) >= heartbeat_interval_ms:
                    fs_dev["online"] = True
                    fs_dev["last_seen_ms"] = env["event_timestamp_ms"]
                    fs_dev["last_seq"] = env["seq"]
                    if env.get("rssi_dbm") is not None:
                        fs_dev["rssi_dbm"] = env["rssi_dbm"]
                    fs_dev["updated_at_ms"] = now_ms
                    self._last_firestore_heartbeat_ms[device_id] = now_ms
                    firestore_heartbeats += 1

        return {
            "rtdb_updates": rtdb_updates,
            "firestore_heartbeats": firestore_heartbeats,
        }


class ManagedGcpRepository(BackendRepository):
    """Production Firebase Admin Auth/RTDB + Cloud Firestore repository."""

    def __init__(self, *, database_url: str, project_id: str = "") -> None:
        self._database_url = database_url
        self._project_id = project_id
        self._initialized = False
        self._firestore_client: Any = None
        self._last_heartbeat_ms: dict[str, int] = {}

    def _ensure_clients(self) -> tuple[Any, Any, Any, Any]:
        import firebase_admin
        from firebase_admin import app_check, auth, db
        from google.cloud import firestore

        if not self._initialized:
            if not firebase_admin._apps:
                options: dict[str, Any] = {"databaseURL": self._database_url}
                if self._project_id:
                    options["projectId"] = self._project_id
                firebase_admin.initialize_app(options=options)
            self._firestore_client = firestore.Client(project=self._project_id or None)
            self._initialized = True
        return auth, app_check, db, self._firestore_client

    def verify_id_token(self, id_token: str) -> AuthenticatedUser:
        auth, _, _, _ = self._ensure_clients()
        decoded = auth.verify_id_token(id_token, check_revoked=True)
        uid = str(decoded["uid"])
        return AuthenticatedUser(
            uid=uid,
            email=str(decoded.get("email") or ""),
            email_verified=bool(decoded.get("email_verified", False)),
            is_admin=bool(decoded.get("admin", False)) or self.is_admin(uid),
        )

    def verify_app_check_token(self, app_check_token: str) -> None:
        _, app_check, _, _ = self._ensure_clients()
        app_check.verify_token(app_check_token)

    def is_admin(self, uid: str) -> bool:
        _, _, _, fs = self._ensure_clients()
        snap = fs.collection("system").document("admins").collection("uids").document(uid).get()
        return bool(snap.exists)

    def reserve_username_and_profile(
        self,
        *,
        uid: str,
        email: str,
        full_name: str,
        username: str,
        email_verified: bool,
        now_ms: int,
    ) -> dict[str, Any]:
        from google.cloud import firestore

        _, _, db, fs = self._ensure_clients()
        username_ref = fs.collection("usernames").document(username)
        customer_ref = fs.collection("customers").document(uid)

        @firestore.transactional
        def _reserve(tx: Any) -> dict[str, Any]:
            snap = username_ref.get(transaction=tx)
            if snap.exists:
                existing = snap.to_dict() or {}
                if existing.get("uid") != uid:
                    raise ConflictError(
                        "Username is already reserved.", error_code="username_taken"
                    )
            cust_snap = customer_ref.get(transaction=tx)
            existing_cust = cust_snap.to_dict() if cust_snap.exists else {}
            profile = {
                "uid": uid,
                "full_name": full_name,
                "username": username,
                "email": email,
                "email_verified": email_verified,
                "role": "customer",
                "created_at": existing_cust.get("created_at", now_ms),
                "updated_at": now_ms,
            }
            tx.set(username_ref, {"uid": uid, "reserved_at": now_ms})
            tx.set(customer_ref, profile, merge=True)
            return profile

        profile = _reserve(fs.transaction())
        db.reference(f"/users/{uid}").update(
            {
                "uid": uid,
                "fullName": full_name,
                "username": username,
                "email": email,
                "updatedAt": now_ms,
            }
        )
        return profile

    def get_customer_profile(self, uid: str) -> dict[str, Any] | None:
        _, _, _, fs = self._ensure_clients()
        snap = fs.collection("customers").document(uid).get()
        return snap.to_dict() if snap.exists else None

    def get_device_record(self, device_id: str) -> dict[str, Any] | None:
        _, _, db, fs = self._ensure_clients()
        snap = fs.collection("devices").document(device_id).get()
        if not snap.exists:
            return None
        combined = snap.to_dict() or {}
        rtdb_node = db.reference(f"/devices/{device_id}").get()
        if isinstance(rtdb_node, dict):
            combined["telemetry"] = rtdb_node.get("telemetry")
            combined["status"] = rtdb_node.get("status")
        return combined

    def list_devices_for_owner(self, owner_uid: str) -> list[dict[str, Any]]:
        _, _, _, fs = self._ensure_clients()
        query = fs.collection("devices").where("owner_uid", "==", owner_uid)
        devices: list[dict[str, Any]] = []
        for snap in query.stream():
            dev = snap.to_dict() or {}
            dev_id = str(dev.get("device_id") or snap.id)
            rec = self.get_device_record(dev_id)
            if rec is not None:
                devices.append(rec)
        devices.sort(key=lambda d: str(d.get("device_id") or ""))
        return devices

    def update_device_metadata(
        self,
        device_id: str,
        updates: dict[str, Any],
    ) -> dict[str, Any]:
        _, _, db, fs = self._ensure_clients()
        doc_ref = fs.collection("devices").document(device_id)
        snap = doc_ref.get()
        if not snap.exists:
            raise NotFoundError(f"Device '{device_id}' not found.")
        doc_ref.update(updates)
        rtdb_meta = {"updated_at": updates.get("updated_at_ms")}
        if "display_name" in updates:
            rtdb_meta["display_name"] = updates["display_name"]
        if "array_zone" in updates:
            rtdb_meta["array_zone"] = updates["array_zone"]
        db.reference(f"/devices/{device_id}/metadata").update(rtdb_meta)
        return (doc_ref.get().to_dict()) or {}

    def save_provisioned_device(
        self,
        *,
        device_id: str,
        device_model: str,
        firmware_version: str | None,
        key_id: str,
        secret_salt: str,
        secret_hash: str,
        pairing_code_hash: str,
        created_at_ms: int,
        expires_at_ms: int,
    ) -> None:
        _, _, db, fs = self._ensure_clients()
        fs.collection("devices").document(device_id).set(
            {
                "device_id": device_id,
                "display_name": device_id,
                "device_model": device_model,
                "firmware_version": firmware_version or "",
                "online": False,
                "last_seen_ms": 0,
                "last_seq": 0,
                "registered_at_ms": created_at_ms,
                "updated_at_ms": created_at_ms,
            },
            merge=True,
        )
        fs.collection("device_credentials").document(device_id).set(
            {
                "device_id": device_id,
                "revoked": False,
                "revoked_at_ms": None,
                "revocation_reason": "",
                "keys": {
                    key_id: {
                        "key_id": key_id,
                        "salt": secret_salt,
                        "secret_hash": secret_hash,
                        "revoked": False,
                        "created_at_ms": created_at_ms,
                    }
                },
            }
        )
        fs.collection("pairing_codes").document(pairing_code_hash).set(
            {
                "device_id": device_id,
                "created_at_ms": created_at_ms,
                "expires_at_ms": expires_at_ms,
                "used": False,
                "claimed_by_uid": None,
                "claimed_at_ms": None,
            }
        )
        db.reference(f"/devices/{device_id}").update(
            {"deviceModel": device_model, "registeredAt": created_at_ms}
        )
        db.reference(f"/devices/{device_id}/metadata").update(
            {
                "device_id": device_id,
                "display_name": device_id,
                "firmware_version": firmware_version or "",
                "updated_at": created_at_ms,
            }
        )

    def rotate_device_key(
        self,
        *,
        device_id: str,
        key_id: str,
        secret_salt: str,
        secret_hash: str,
        created_at_ms: int,
    ) -> None:
        _, _, _, fs = self._ensure_clients()
        ref = fs.collection("device_credentials").document(device_id)
        if not ref.get().exists:
            raise NotFoundError(f"Device credentials for '{device_id}' not found.")
        ref.update(
            {
                "revoked": False,
                f"keys.{key_id}": {
                    "key_id": key_id,
                    "salt": secret_salt,
                    "secret_hash": secret_hash,
                    "revoked": False,
                    "created_at_ms": created_at_ms,
                },
            }
        )

    def revoke_device_credentials(
        self,
        *,
        device_id: str,
        key_id: str | None,
        actor_uid: str,
        reason: str,
        revoked_at_ms: int,
    ) -> dict[str, Any]:
        _, _, _, fs = self._ensure_clients()
        ref = fs.collection("device_credentials").document(device_id)
        snap = ref.get()
        if not snap.exists:
            raise NotFoundError(f"Device '{device_id}' not found.")
        if key_id is not None:
            ref.update(
                {
                    f"keys.{key_id}.revoked": True,
                    f"keys.{key_id}.revoked_at_ms": revoked_at_ms,
                }
            )
        else:
            ref.update(
                {
                    "revoked": True,
                    "revoked_at_ms": revoked_at_ms,
                    "revocation_reason": reason,
                }
            )
        fs.collection("ownership_audit").document(f"{revoked_at_ms}_{device_id}_revoke").set(
            {
                "device_id": device_id,
                "actor_uid": actor_uid,
                "action": "revoke",
                "key_id": key_id,
                "reason": reason,
                "created_at_ms": revoked_at_ms,
            }
        )
        return (ref.get().to_dict()) or {}

    def get_device_credentials(self, device_id: str) -> dict[str, Any] | None:
        _, _, _, fs = self._ensure_clients()
        snap = fs.collection("device_credentials").document(device_id).get()
        return snap.to_dict() if snap.exists else None

    def get_pairing_code_record(self, pairing_code_hash: str) -> dict[str, Any] | None:
        _, _, _, fs = self._ensure_clients()
        snap = fs.collection("pairing_codes").document(pairing_code_hash).get()
        return snap.to_dict() if snap.exists else None

    def claim_pairing_code(
        self,
        *,
        pairing_code_hash: str,
        device_id: str,
        owner_uid: str,
        display_name: str | None,
        array_zone: str | None,
        claimed_at_ms: int,
    ) -> dict[str, Any]:
        from google.cloud import firestore

        _, _, db, fs = self._ensure_clients()
        pairing_ref = fs.collection("pairing_codes").document(pairing_code_hash)
        dev_ref = fs.collection("devices").document(device_id)

        @firestore.transactional
        def _claim(tx: Any) -> tuple[str | None, dict[str, Any]]:
            p_snap = pairing_ref.get(transaction=tx)
            if not p_snap.exists:
                raise NotFoundError("Pairing code not found.")
            p_data = p_snap.to_dict() or {}
            if p_data.get("used"):
                raise ConflictError("Pairing code already used.", error_code="pairing_reused")
            d_snap = dev_ref.get(transaction=tx)
            if not d_snap.exists:
                raise NotFoundError(f"Device '{device_id}' is not provisioned.")
            d_data = d_snap.to_dict() or {}
            old_owner = d_data.get("owner_uid")
            updates: dict[str, Any] = {
                "owner_uid": owner_uid,
                "paired_at_ms": claimed_at_ms,
                "updated_at_ms": claimed_at_ms,
            }
            if display_name:
                updates["display_name"] = display_name
            if array_zone is not None:
                updates["array_zone"] = array_zone
            tx.update(
                pairing_ref,
                {
                    "used": True,
                    "claimed_by_uid": owner_uid,
                    "claimed_at_ms": claimed_at_ms,
                },
            )
            tx.update(dev_ref, updates)
            d_data.update(updates)
            return old_owner, d_data

        old_owner, updated_dev = _claim(fs.transaction())
        if isinstance(old_owner, str) and old_owner and old_owner != owner_uid:
            db.reference(f"/user_devices/{old_owner}/{device_id}").delete()
        db.reference(f"/devices/{device_id}").update({"ownerUid": owner_uid})
        db.reference(f"/devices/{device_id}/metadata").update(
            {
                "display_name": updated_dev.get("display_name") or device_id,
                "array_zone": updated_dev.get("array_zone") or "",
                "updated_at": claimed_at_ms,
            }
        )
        db.reference(f"/user_devices/{owner_uid}/{device_id}").set(True)
        fs.collection("ownership_audit").document(f"{claimed_at_ms}_{device_id}_pair").set(
            {
                "device_id": device_id,
                "from_uid": old_owner,
                "to_uid": owner_uid,
                "actor_uid": owner_uid,
                "action": "pair",
                "created_at_ms": claimed_at_ms,
            }
        )
        return updated_dev

    def transfer_device_ownership(
        self,
        *,
        device_id: str,
        new_owner_uid: str,
        actor_uid: str,
        transferred_at_ms: int,
    ) -> dict[str, Any]:
        _, _, db, fs = self._ensure_clients()
        dev_ref = fs.collection("devices").document(device_id)
        snap = dev_ref.get()
        if not snap.exists:
            raise NotFoundError(f"Device '{device_id}' not found.")
        dev = snap.to_dict() or {}
        old_owner = dev.get("owner_uid")
        dev_ref.update({"owner_uid": new_owner_uid, "updated_at_ms": transferred_at_ms})
        if isinstance(old_owner, str) and old_owner and old_owner != new_owner_uid:
            db.reference(f"/user_devices/{old_owner}/{device_id}").delete()
        db.reference(f"/devices/{device_id}").update({"ownerUid": new_owner_uid})
        db.reference(f"/user_devices/{new_owner_uid}/{device_id}").set(True)
        fs.collection("ownership_audit").document(f"{transferred_at_ms}_{device_id}_transfer").set(
            {
                "device_id": device_id,
                "from_uid": old_owner,
                "to_uid": new_owner_uid,
                "actor_uid": actor_uid,
                "action": "transfer",
                "created_at_ms": transferred_at_ms,
            }
        )
        dev["owner_uid"] = new_owner_uid
        return dev

    def check_and_advance_ingest_sequence(
        self,
        *,
        device_id: str,
        seq: int,
        event_timestamp_ms: int,
        payload_digest: str,
        now_ms: int,
    ) -> str:
        from google.cloud import firestore

        _, _, _, fs = self._ensure_clients()
        state_ref = fs.collection("device_ingest_state").document(device_id)
        dedup_ref = state_ref.collection("ingress_seq").document(str(seq))

        @firestore.transactional
        def _advance(tx: Any) -> str:
            dedup_snap = dedup_ref.get(transaction=tx)
            if dedup_snap.exists:
                existing = dedup_snap.to_dict() or {}
                if existing.get("digest") == payload_digest:
                    return "duplicate"
                raise ReplayError(f"Sequence {seq} reused with altered payload.")

            state_snap = state_ref.get(transaction=tx)
            last_seq = int((state_snap.to_dict() or {}).get("last_seq", 0)) if state_snap.exists else 0
            if seq <= last_seq:
                raise ReplayError(
                    f"Stale or replayed sequence {seq} <= last accepted {last_seq}."
                )
            tx.set(
                state_ref,
                {
                    "last_seq": seq,
                    "last_timestamp_ms": event_timestamp_ms,
                    "updated_at_ms": now_ms,
                },
                merge=True,
            )
            tx.set(
                dedup_ref,
                {"seq": seq, "digest": payload_digest, "created_at_ms": now_ms},
            )
            return "accepted"

        return _advance(fs.transaction())

    def claim_worker_event_processing(self, *, device_id: str, seq: int, event_id: str) -> bool:
        from google.api_core.exceptions import AlreadyExists

        _, _, _, fs = self._ensure_clients()
        ref = (
            fs.collection("device_ingest_state")
            .document(device_id)
            .collection("worker_dedup")
            .document(str(seq))
        )
        try:
            ref.create({"event_id": event_id, "seq": seq})
            return True
        except AlreadyExists:
            return False

    def batch_update_realtime_and_registry(
        self,
        events: list[dict[str, Any]],
        *,
        now_ms: int,
        heartbeat_interval_ms: int,
    ) -> dict[str, int]:
        _, _, db, fs = self._ensure_clients()
        fs_batch = fs.batch()
        fs_writes = 0
        rtdb_root_patch: dict[str, Any] = {}

        for env in events:
            device_id = str(env["device_id"])
            metrics = env["metrics"]
            telemetry_node: dict[str, Any] = {
                "seq": env["seq"],
                "schema_version": env["schema_version"],
                "timestamp": env["event_timestamp_ms"],
                "received_at": now_ms,
                "source": env["source"],
            }
            for k, v in metrics.items():
                if v is not None:
                    telemetry_node[k] = v
            if env.get("status") is not None:
                telemetry_node["status"] = env["status"]
            if env.get("rssi_dbm") is not None:
                telemetry_node["rssi_dbm"] = env["rssi_dbm"]

            rtdb_root_patch[f"devices/{device_id}/telemetry"] = telemetry_node
            rtdb_root_patch[f"devices/{device_id}/status"] = {
                "online": True,
                "state": "online",
                "last_seen": env["event_timestamp_ms"],
                "updated_at": now_ms,
                **(
                    {"rssi_dbm": env["rssi_dbm"]}
                    if env.get("rssi_dbm") is not None
                    else {}
                ),
            }

            prev_hb = self._last_heartbeat_ms.get(device_id, 0)
            if (now_ms - prev_hb) >= heartbeat_interval_ms:
                fs_batch.update(
                    fs.collection("devices").document(device_id),
                    {
                        "online": True,
                        "last_seen_ms": env["event_timestamp_ms"],
                        "last_seq": env["seq"],
                        "updated_at_ms": now_ms,
                    },
                )
                self._last_heartbeat_ms[device_id] = now_ms
                fs_writes += 1

        if rtdb_root_patch:
            db.reference("/").update(rtdb_root_patch)
        if fs_writes > 0:
            fs_batch.commit()

        return {"rtdb_updates": len(events), "firestore_heartbeats": fs_writes}
