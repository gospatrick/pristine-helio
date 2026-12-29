# Pristine Helio — Production Cloud Architecture for 20+ ESP32-S3 Devices

## 1. Architecture Diagram

```
+----------------------------+
|   20+ ESP32-S3 Units       |
|   (SOLAR_001 .. SOLAR_020+)|
|   - Unique device_id       |
|   - Per-device secret      |
|   - DHT11/Power sensors    |
|   - Local HTTP fallback    |
+-------------+--------------+
              | Shared 2.4 GHz Wi-Fi
              | MQTT over TLS (Port 8883, TLS 1.2+, CA verify)
              v
+-------------------------------------------------------------+
| Managed MQTT Broker (HiveMQ Cloud / EMQX Cloud / Cloud Run) |
| - TLS termination & broker-level ACL per device_id          |
| - Topics:                                                   |
|     pristine_helio/v1/devices/{device_id}/telemetry         |
|     pristine_helio/v1/devices/{device_id}/status            |
+-------------+-----------------------------------------------+
              | MQTTS Subscription (or TLS Webhook / HTTPS Fallback)
              v
+-------------------------------------------------------------+
| Google Cloud Run: Pristine Helio Backend (Python FastAPI)   |
| - MQTT-over-TLS background ingestor (paho-mqtt + TLS)       |
| - REST API (/api/v1/*, /health, /metrics)                   |
| - Firebase ID Token + App Check verification                |
| - Constant-time device credential & pairing code checks     |
| - Telemetry range & schema validation                       |
| - Ownership checks (owner_uid == decoded_token.uid)         |
| - Structured JSON logs (sensitive fields redacted)          |
+------+----------------------------------------+-------------+
       | Firebase Admin SDK (HTTPS)             ^ HTTPS + Bearer ID Token
       v                                        | (+ X-Firebase-AppCheck)
+------------------------------------+          |
| Firebase Platform                  |          |
| - Firebase Auth (Email/Password +  |          |
|   email_verified enforcement)      |          |
| - Firebase App Check               |          |
| - Firebase Realtime Database       |<---------+ (User-scoped RTDB SSE/REST)
|   (Strict default-deny rules)      |
+------------------------------------+
       ^
       | Auth + Scoped RTDB Reads + Cloud Run HTTPS Calls
+------+------------------------------------+
| Flutter Client Apps (Android & Windows)   |
| - Customer registration, login, verification|
| - One-time pairing flow                   |
| - Live telemetry dashboard & history      |
| - Preserved Deep Burgundy (#590907) UI    |
| - Preserved local HTTP /api/sensors fallback|
+-------------------------------------------+
```

---

## 2. Firebase Realtime Database Multi-Customer & Multi-Device Schema

```json
{
  "users": {
    "{uid}": {
      "uid": "{uid}",
      "fullName": "Jane Doe",
      "username": "jane_solar",
      "email": "jane@example.com",
      "createdAt": 1735689600000,
      "updatedAt": 1735689600000
    }
  },
  "usernames": {
    "jane_solar": "{uid}"
  },
  "user_devices": {
    "{uid}": {
      "SOLAR_001": true,
      "SOLAR_002": true
    }
  },
  "devices": {
    "SOLAR_001": {
      "ownerUid": "{uid}",
      "deviceModel": "ESP32-S3",
      "registeredAt": 1735689000000,
      "metadata": {
        "device_id": "SOLAR_001",
        "display_name": "North Roof Array",
        "array_zone": "Roof West",
        "firmware_version": "1.2.0",
        "paired_at": 1735689650000,
        "updated_at": 1735689650000
      },
      "telemetry": {
        "temperature": 31.4,
        "humidity": 54.0,
        "voltage_v": 24.3,
        "current_a": 4.2,
        "power_w": 102.06,
        "status": "normal",
        "timestamp": 1735689700000,
        "received_at": 1735689700000,
        "source": "mqtt_tls"
      },
      "status": {
        "online": true,
        "last_seen": 1735689700000,
        "rssi_dbm": -58,
        "state": "online",
        "updated_at": 1735689700000
      }
    }
  },
  "history": {
    "SOLAR_001": {
      "1735689700000": {
        "temperature": 31.4,
        "humidity": 54.0,
        "voltage_v": 24.3,
        "current_a": 4.2,
        "power_w": 102.06,
        "status": "normal",
        "timestamp": 1735689700000,
        "received_at": 1735689700000
      }
    }
  },
  "device_credentials": {
    "SOLAR_001": {
      "device_id": "SOLAR_001",
      "secret_salt": "random_hex_salt",
      "secret_hash": "sha256(salt:secret)",
      "active": true,
      "provisioned_at": 1735689000000
    }
  },
  "pairing_codes": {
    "sha256(pairing_code)": {
      "device_id": "SOLAR_001",
      "created_at": 1735689600000,
      "expires_at": 1735690500000,
      "used": false,
      "claimed_by_uid": null,
      "claimed_at": null
    }
  },
  "device_acl": {
    "SOLAR_001": {
      "ownerUid": "{uid}",
      "active": true
    }
  },
  "ownership_audit": {
    "1735689800000_SOLAR_001": {
      "deviceId": "SOLAR_001",
      "fromUid": "{uid}",
      "toUid": "{new_owner_uid}",
      "transferredAt": 1735689800000
    }
  },
  "system": {
    "admins": {
      "{admin_uid}": true
    }
  }
}
```

### Key Schema Guarantees
- Devices are keyed strictly by immutable `device_id` (`^[A-Za-z0-9_-]{3,48}$`), never by IP address.
- `/device_credentials`, `/pairing_codes`, `/device_acl`, `/ownership_audit`, `/usernames`, and `/system/admins` are **server-only** in `firebase/database.rules.json` (both `.read: false` and `.write: false` for all client SDKs).
- Customers can read only `/users/{uid}`, `/user_devices/{uid}`, `/devices/{device_id}` where `ownerUid == auth.uid` and `auth.token.email_verified === true`, and `/history/{device_id}` for owned devices.
- Customers cannot modify `ownerUid` directly in RTDB; pairing and ownership transfers are executed exclusively via Cloud Run using Firebase Admin SDK.

---

## 3. FastAPI Endpoint Specifications

All authenticated endpoints expect:
- `Authorization: Bearer <firebase_id_token>`
- Optional `X-Firebase-AppCheck: <app_check_token>` (enforced when `REQUIRE_APP_CHECK=true`)

| Method | Path | Caller | Description |
|---|---|---|---|
| `GET` | `/health` | Load balancer / Monitoring | Returns service health, MQTT ingestor status, and TLS configuration flag. |
| `GET` | `/metrics` | Cloud Monitoring / Ops | Returns ingestion counters, validation errors, auth denials, and ownership checks. |
| `POST` | `/api/v1/customers/profile/reserve` | Verified Customer | Atomically reserves lowercase username and writes `/customers/{uid}` profile. |
| `GET` | `/api/v1/customers/me/devices` | Verified Customer | Lists devices owned by `decoded_token.uid` only. |
| `GET` | `/api/v1/devices/{device_id}` | Device Owner / Admin | Fetches device metadata, live telemetry, and connection status after verifying ownership. |
| `PATCH` | `/api/v1/devices/{device_id}/metadata` | Device Owner / Admin | Updates `display_name` and `array_zone` safely without exposing `owner_uid` mutation. |
| `POST` | `/api/v1/devices/pair` | Verified Customer | Claims a factory-provisioned device using a one-time, non-expired pairing code (`15 min` TTL). |
| `POST` | `/api/v1/admin/devices/provision` | Admin (`admin` claim or `/system/admins/{uid}`) | Registers a new `device_id`, stores salted SHA-256 `device_secret`, and issues a hashed pairing code. |
| `POST` | `/api/v1/admin/devices/transfer` | Admin | Atomically reassigns `owner_uid`, `/customer_devices`, and `/device_acl` from Customer A to Customer B. |
| `POST` | `/api/v1/ingest/telemetry` | ESP32-S3 / Broker HTTPS Bridge | Validates `X-Device-Id` + `X-Device-Secret` (or JSON fields), checks telemetry bounds, and updates RTDB. |

---

## 4. Device Identity, Provisioning & One-Time Pairing

1. **Factory / Bench Provisioning**:
   - An administrator calls `POST /api/v1/admin/devices/provision` with `{ "device_id": "SOLAR_001", "device_model": "ESP32-S3", "pairing_ttl_seconds": 900 }`.
   - Backend generates:
     - A cryptographically random 32-byte `device_secret` (returned once to provisioning operator; stored only as `salt + sha256(salt:device_secret)` in `/device_credentials/{device_id}`).
     - A short-lived one-time `pairing_code` (stored only as `sha256(pairing_code)` in `/pairing_codes/{hash}` with `expires_at` and `used=false`).
2. **MQTT Over TLS Publishing**:
   - ESP32-S3 connects to broker port `8883` over TLS 1.2+ verifying server CA certificate.
   - Publishes JSON payloads to:
     - `pristine_helio/v1/devices/{device_id}/telemetry`
     - `pristine_helio/v1/devices/{device_id}/status`
   - Includes `device_secret` in payload (or broker authenticates device client cert / username+password and forwards authenticated device metadata).
3. **One-Time Customer Pairing**:
   - Customer logs into Flutter app with verified Firebase email/password account and submits `pairing_code` to `POST /api/v1/devices/pair`.
   - Backend verifies `email_verified`, checks `used == false` and `now <= expires_at`, marks `used = true`, sets `owner_uid = uid` in `/devices/{device_id}/metadata`, `/device_acl/{device_id}`, and `/customer_devices/{uid}/{device_id}`.
   - Reused or expired codes return HTTP `409 Conflict` / `410 Gone`.

---

## 5. Security Model

- **Customer Authentication & Verification**: Firebase Authentication ID tokens verified server-side via Firebase Admin SDK (`verify_id_token(..., check_revoked=True)`); `email_verified == true` is mandatory for customer device operations.
- **App Check**: Optional strict mode (`REQUIRE_APP_CHECK=true`) validates `X-Firebase-AppCheck` via Firebase Admin App Check SDK.
- **No Trust in Client Claims**: Clients never write `owner_uid`, `/device_acl`, `/device_credentials`, `/pairing_codes`, or `/devices/{id}/telemetry` directly.
- **Constant-Time Secret Verification**: `hmac.compare_digest` compares SHA-256 digests against salted hashes.
- **Strict Telemetry Validation**:
  - Rejects non-finite (`NaN`/`Inf`) and out-of-range metrics:
    - `temperature`: `-40.0 .. 125.0` °C
    - `humidity`: `0.0 .. 100.0` %
    - `voltage_v`: `0.0 .. 1500.0` V
    - `current_a`: `-200.0 .. 500.0` A
    - `power_w`: `-50000.0 .. 250000.0` W
    - `rssi_dbm`: `-120 .. 0` dBm
  - Rejects unexpected fields to prevent database bloat or injection.
- **Structured Logging Redaction**: Recursive scrubber redacts `password`, `secret`, `device_secret`, `token`, `id_token`, `refresh_token`, `authorization`, `pairing_code`, `api_key`, and `private_key`.

---

## 6. Implementation Phases

1. **Phase 1 — Backend & Cloud Run Packaging (`backend/`)**:
   - FastAPI REST service, MQTT-over-TLS subscriber (`port 8883`), Firebase Admin repository, security validation, redacted structured logger, `Dockerfile`, `cloudrun.yaml`, and unit security tests.
2. **Phase 2 — Flutter Multi-Customer & Cloud Run Integration (`lib/`)**:
   - `FirebaseProjectConfig` routing (`useCloudRunApi`, `/api/v1/*` paths, optional `appCheckToken`), `HttpCustomerAuthService` Cloud Run + `X-Firebase-AppCheck` support, canonical MQTT-over-TLS topic getters on `Esp32Device`, preserved burgundy dashboard & local HTTP `/api/sensors` fallback.
3. **Phase 3 — Verification**:
   - Python security unit tests (`unittest`), `flutter analyze`, `flutter test --reporter expanded`, and release builds for Android APK and Windows desktop.

---

## 7. Cost & Cloud Run Deployment Considerations

- **Always-On MQTT Subscriber vs Webhook Bridge**:
  - Cloud Run scales to zero by default, which stops background threads if no HTTP requests arrive.
  - For a live `paho-mqtt` TLS subscriber inside the Cloud Run container, deploy with `--min-instances=1 --no-cpu-throttling` (always-allocated CPU) so the MQTT loop remains connected continuously.
  - For lower idle cost when using HiveMQ Cloud / EMQX Cloud / IoT Core, configure broker **HTTP Webhook / Rules Engine** to POST incoming device messages directly to Cloud Run `POST /api/v1/ingest/telemetry` over TLS, enabling `--min-instances=0` scale-to-zero.
- **Memory & Concurrency**: 20+ ESP32 devices publishing every 5–10s generate ~2–4 msg/s, easily handled by a single `512Mi` / `1 vCPU` Cloud Run instance with `--concurrency=80`.
- **No Simulated Data**: Backend and Flutter client never fabricate telemetry; genuine `null` fields remain absent/fallback-safe until real hardware publishes valid measurements.
