# Pristine Helio — Managed GCP Production Telemetry Architecture (20 → 100+ ESP32-S3)

> **Status**: Local application, backend API/worker, unit/security tests, and deployment specifications are implemented in the repository. **Live GCP provisioning, Firebase security rule deployment, and ESP32 firmware reflashing remain gated on explicit approval.**

---

## 1. Architecture Review & Target Topology

### Existing Project Observations (`G:\pristine_helio`)
- **Flutter Application (`lib/`)**: Uses `provider`, `shared_preferences`, `fl_chart`, and `google_fonts` (`pubspec.yaml`) with the Deep Burgundy (`#590907`), Warm Cream Beige (`#E8D2B5`), and Muted Sage Grey (`#A5A79B`) design system (`lib/core/theme.dart`). Preserves all 7 screens in `HomeShell`, `CustomerAuthGate`, per-device `SensorHistoryStore`, and local `GET /api/sensors` fallback.
- **Stage 1 Firmware (`firmware/`)**: Untouched Arduino sketch (`firmware/pristine_helio_esp32s3/pristine_helio_esp32s3.ino`) serving DHT11 (`GPIO 4`) telemetry via HTTP port `80` (`GET /health`, `GET /api/sensors`).
- **Existing Firebase Config (`firebase/`)**: Contains `firebase/database.rules.json` (strict default-deny + `$other: { .validate: false }`) and Node Cloud Functions (`firebase/functions/index.js`).

### Missing Firebase Configuration & Cloud Resources
1. No `.firebaserc` project alias file exists on disk.
2. `android/app/google-services.json` and `lib/firebase_options.dart` are not generated (Flutter currently uses REST/SSE + `--dart-define` / in-app `FirebaseProjectConfig` for full Android + Windows desktop parity).
3. `firebase/firebase.json` lacks a `firestore` section (`firestore.rules` and `firestore.indexes.json` — supplied under `infra/` for review).
4. `firebase/database.rules.json` rejects extra fields under `/devices/$device_id/telemetry` via `$other: { .validate: false }`, so adding `seq` and `schema_version` requires a reviewed deployment of `infra/database.rules.proposed.json`.
5. Live Google Cloud APIs (`run`, `pubsub`, `firestore`, `bigquery`, `bigquerystorage`, `secretmanager`, `monitoring`), Secret Manager secrets, BigQuery table, Pub/Sub topics/DLQ, and Cloud Run services are not provisioned yet.

### Target Managed Architecture (10s Interval, Zero Self-Managed Brokers)

```
ESP32-S3 Devices (20 -> 100+ @ 10s interval)
  │
  │ Shared 2.4 GHz Wi-Fi -> HTTPS/TLS 1.2+
  │ POST /api/v1/ingest/telemetry (device_id, key_id, secret/HMAC, seq, utc_ts)
  ▼
Cloud Run API Service: `pristine-helio-api` (FastAPI)
  ├── Verifies Firebase ID Tokens (+ email_verified) & App Check
  ├── Authenticates device_id + key_id + checks revocation in Firestore
  ├── Enforces per-device rate limits, UTC timestamp window & monotonic seq replay check
  └── Publishes validated envelope -> Google Cloud Pub/Sub (`pristine-telemetry-v1`)
                                          │
                                          │ Push (OIDC) / Retry (5x) / DLQ (`...-dlq`)
                                          ▼
Cloud Run Worker Service: `pristine-helio-worker` (FastAPI)
  ├── Idempotent claim via `(device_id, seq)`
  └── Batched sink updates:
        ├── 1. Firebase Realtime Database -> Latest telemetry & online/offline status
        ├── 2. Cloud Firestore            -> Device registry & throttled heartbeat
        └── 3. BigQuery Storage Write API -> `pristine_helio.sensor_telemetry` (Partitioned/Clustered)
```

---

## 2. Schemas & Rules Overview

- **Firestore (`infra/firestore.rules`)**:
  - `customers/{uid}`, `usernames/{username_lower}`, `devices/{device_id}`, `device_credentials/{device_id}` (versioned keys + revocation flags), `pairing_codes/{code_hash}`, `device_ingest_state/{device_id}` (`last_seq`, dedup cache), `ownership_audit/{event_id}`.
- **Firebase Realtime Database (`infra/database.rules.proposed.json`)**:
  - Keeps existing deny-by-default isolation (`/user_devices/{uid}`, `/devices/{device_id}/ownerUid`) and adds `seq` and `schema_version` validation on `/devices/$device_id/telemetry`.
- **BigQuery (`infra/bigquery_schema.sql`)**:
  - Single shared table `pristine_helio.sensor_telemetry` partitioned daily by `DATE(event_timestamp)` and clustered by `(owner_uid, device_id)`. Unconnected channels remain `NULL`.

---

## 3. Cloud Deployment Plan & Monitoring

1. Provision `infra/bigquery_schema.sql`, Firestore Native mode + rules (`infra/firestore.rules`), Pub/Sub topic `pristine-telemetry-v1` + DLQ `pristine-telemetry-v1-dlq`, and Secret Manager `INGEST_HMAC_PEPPER`.
2. Deploy `pristine-helio-api` (`infra/cloudrun_api.yaml`) with least-privilege `pristine-helio-api-sa`.
3. Deploy private `pristine-helio-worker` (`infra/cloudrun_worker.yaml`) with `pristine-helio-worker-sa` and OIDC-authenticated Pub/Sub push subscription (`pubsub-push-sa`).
4. Configure Cloud Monitoring alerts (`infra/pubsub_monitoring_setup.md`) for:
   - DLQ messages > 0
   - Pub/Sub oldest unacked message age > 60s
   - Ingest API p95 latency / 5xx rate / auth & replay spike anomalies
   - Device heartbeat staleness.
