# Pristine Helio Cloud Run Production Telemetry Backend

Managed Google Cloud Run backend (`pristine-helio-api` + `pristine-helio-worker`) for **Pristine Helio**, supporting 20–100+ ESP32-S3 solar monitoring units publishing at 10-second intervals over HTTPS/TLS.

## Architecture

`ESP32-S3 (HTTPS/TLS POST) -> Cloud Run API -> Cloud Pub/Sub (with retry & DLQ) -> Cloud Run Worker -> [Firebase RTDB (latest) + Firestore (registry) + BigQuery Storage Write API (shared partitioned table)] -> Flutter (Android & Windows)`

## Structure

- `app/config.py`: `BackendSettings.from_env()` for Pub/Sub, Firestore, BigQuery, rate limits, UTC skew bounds, and Secret Manager pepper.
- `app/logging_utils.py`: Redacted structured JSON logger for Cloud Logging.
- `app/security.py`: Key-versioned credential hashing (`salt + sha256(pepper:salt:secret)`), revocation validation, token-bucket rate limiter, monotonic `seq` + UTC timestamp validation, nullable unconnected channels, and typed exceptions.
- `app/repository.py`: Storage, Pub/Sub, and BigQuery Storage Write API abstractions (`ManagedGcpRepository`, `GoogleCloudPubSubPublisher`, `BigQueryStorageWriteWarehouse`, plus `InMemory*` adapters for unit tests).
- `app/service.py`: `PristineHelioBackendService` (API ingress, auth, pairing, revocation, transfer, BigQuery history/analytics) and `PristineHelioWorkerService` (idempotent `(device_id, seq)` consumer with batched RTDB/Firestore/BigQuery writes and DLQ handling).
- `app/main.py`: FastAPI entrypoint for `pristine-helio-api`.
- `app/worker_main.py`: FastAPI entrypoint for `pristine-helio-worker` (`/internal/pubsub/telemetry` OIDC push handler).
- `tests/test_backend_security.py`: Python `unittest` security, replay, revocation, idempotency, batching, and log-redaction suite.

## Run Security & Reliability Unit Tests Locally

From `G:\pristine_helio`:

```bash
python -m unittest discover -s backend/tests -v
```
