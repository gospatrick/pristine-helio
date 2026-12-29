# ESP32-S3 Stage 2 HTTPS/TLS Firmware Migration Specification

> **Constraint**: Do **NOT** modify or reflash firmware (`firmware/pristine_helio_esp32s3/`) until explicitly approved. Stage 1 local LAN HTTP endpoints (`GET /health`, `GET /api/sensors`) remain intact as a fallback.

## 1. Connectivity & TLS Requirements
- **Wi-Fi Mode**: Shared 2.4 GHz Wi-Fi Station mode (`WIFI_STA`) with automatic reconnect.
- **TLS Client**: Use `WiFiClientSecure` configured with the Google Trust Services / Cloud Run Root CA PEM (`client.setCACert(ROOT_CA_PEM)`). Never call `setInsecure()` in production.
- **Fallback Preservation**: Continue serving local HTTP server on port `80` (`GET /health`, `GET /api/sensors`) on the LAN when cloud connectivity is unavailable or during local diagnostics.

## 2. Provisioned NVS (`Preferences`) Secrets
Each ESP32-S3 stores in non-volatile flash (never hardcoded in shared repos):
- `device_id`: Permanent device ID (`SOLAR_001`, `SOLAR_002`, ..., `SOLAR_100+`).
- `key_id`: Credential version (`k1`).
- `device_secret`: 32-byte high-entropy secret issued during admin provisioning (`POST /api/v1/admin/devices/provision`).
- `seq`: Monotonic `uint64_t` sequence counter persisted periodically in NVS (`seq` advances by `>= 1` on every new sample).

## 3. UTC Time Synchronization
- Sync SNTP on Wi-Fi connect (`configTime(0, 0, "pool.ntp.org", "time.google.com")`) before publishing.
- Reject/defer cloud publish if NTP epoch year < 2024; continue local `/api/sensors` service while waiting for SNTP sync.

## 4. Telemetry HTTPS Contract (10-Second Interval)
- **Method & URL**: `POST https://<CLOUD_RUN_API_HOST>/api/v1/ingest/telemetry`
- **Headers**:
  - `Content-Type: application/json`
  - `X-Device-Id: SOLAR_001`
  - `X-Key-Id: k1`
  - `X-Device-Secret: <per-device-secret>` *(or `X-Device-Signature` HMAC-SHA256)*
- **JSON Payload Rules**:
  - Include `schema_version: "1.0"`, `device_id`, `seq`, and `timestamp_ms` (UTC epoch ms).
  - Include **only physically connected sensors** (`temperature`, `humidity`, `voltage_v`, `current_a`, `power_w`, etc.); send `null` or omit unconnected channels—never send dummy zeros or simulated values.
  ```json
  {
    "schema_version": "1.0",
    "device_id": "SOLAR_001",
    "seq": 1042,
    "timestamp_ms": 1735689700000,
    "temperature": 31.4,
    "humidity": 54.0,
    "rssi_dbm": -58,
    "status": "normal"
  }
  ```

## 5. Retry, Duplicate & Revocation Behavior
- `202 Accepted` or `200 OK (duplicate_ignored)`: Advance to next sample in 10 seconds.
- `429 Too Many Requests` / `5xx` / timeout: Back off exponentially (10s → 20s → 40s, capped at 120s) without advancing `seq` if retrying the exact same payload (`idempotent retry`).
- `401 Unauthorized` / `403 Forbidden`: Stop high-rate retries (exponentially back off to 15 min) — credential has been revoked or rotated by an administrator.
- `409 Conflict (replay_detected)`: Fast-forward NVS `seq` only after checking server `last_seq` via operator intervention or fresh key reprovisioning.
