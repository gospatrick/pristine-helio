# Pristine Helio — Secure ESP32-S3 Provisioning & Authentication Guide (Phase 6)

> **Status:** Preparation only. **Do not reflash existing ESP32-S3 firmware** until physical device integration is explicitly approved and tested. The existing local HTTP `/api/sensors` firmware in `firmware/pristine_helio_esp32s3/` remains untouched and operational as fallback.

## 1. Security Model for 6–20 ESP32-S3 Boards

1. **No Customer Credentials on Hardware**: Never embed a customer's email/password, Firebase Admin SDK private key, or Firebase database secret on any ESP32-S3.
2. **Per-Device Credential & Identity**: Each ESP32-S3 board (`SOLAR_001`..`SOLAR_020`) is provisioned individually during factory setup via the admin-only `provisionEsp32Device` Cloud Function:
   - Assigns an immutable `deviceId` (e.g., `SOLAR_001`).
   - Generates a high-entropy 24-byte `deviceSecret` stored in ESP32 NVS (`Preferences`) and stored **only as a SHA-256 hash** under `/device_acl/{deviceId}/secretHash`.
   - Generates a random, 15-minute single-use `pairingCode` (printed as QR/label for the customer) stored **only as a SHA-256 hash** under `/pairing_codes/{codeHash}`.
3. **Never Identify Devices Solely by IP Address**: DHCP router IPs change dynamically; `deviceId` is the canonical key across RTDB paths (`/devices/{deviceId}`, `/history/{deviceId}`).

## 2. Runtime Authentication & Publishing Flow on ESP32-S3

1. Connect to the customer's 2.4 GHz Wi-Fi router in `WIFI_STA` mode with non-blocking reconnect backoff.
2. Call `POST https://<region>-<project>.cloudfunctions.net/authenticateEsp32Device` with `{ "deviceId": "SOLAR_001", "deviceSecret": "<nvs_secret>" }` over TLS.
3. Exchange the returned short-lived custom token at Firebase Identity Toolkit `accounts:signInWithCustomToken?key=<WEB_API_KEY>` to obtain an `idToken` (claims: `is_device: true`, `device_id: "SOLAR_001"`, expires in 1 hour) and `refreshToken`.
4. Publish telemetry and heartbeat status strictly to authorized paths:
   - `PUT /devices/SOLAR_001/telemetry.json?auth=<idToken>` (`voltage_v`, `current_a`, `power_w`, `temperature`, `humidity`, `status`, `timestamp`)
   - `PUT /devices/SOLAR_001/status.json?auth=<idToken>` (`state: "online"`, `last_seen`, `ip_address`, `rssi_dbm`)
   - `POST /history/SOLAR_001.json?auth=<idToken>` (`received_at`, sensor fields)
5. On HTTP 401/403 token expiration, refresh via `securetoken.googleapis.com/v1/token` or re-call `authenticateEsp32Device`.

## 3. Verifying Security Rules Locally with Firebase Emulator Suite

Once Node.js (`>= 20`) and `firebase-tools` are installed:

```powershell
cd g:\pristine_helio\firebase\functions
npm install
firebase emulators:exec --only database,auth "npm test"
```
