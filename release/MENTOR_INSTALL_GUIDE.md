# PRISTINE – Solar Monitoring Application
## Android APK Mentor Testing Installation Guide

- **Version:** `1.1.0` (`v1.1.0-mentor.2`)
- **APK File:** `PRISTINE-v1.1.0-release.apk` (`54.44 MB` / `57,082,257` bytes)
- **SHA-256 Checksum:** `C0DFBF2E1551B7695A7C6BEBFC00EF474D6AD806992E16B7C1C0B456935255D5`
- **Minimum Android Version:** Android 7.0 (API 24)
- **Direct HTTPS Download URL:**  
  https://github.com/gospatrick/pristine-helio/releases/download/v1.1.0-mentor.2/PRISTINE-v1.1.0-release.apk
- **Release Page:**  
  https://github.com/gospatrick/pristine-helio/releases/tag/v1.1.0-mentor.2
- **QR Code Poster:** [PRISTINE_APK_Download_QR_v1.1.0.png](PRISTINE_APK_Download_QR_v1.1.0.png) (also copied to [PRISTINE_APK_Download_QR.png](PRISTINE_APK_Download_QR.png))

---

### What's New in v1.1.0
- Simplified Overview dashboard with plain-language solar summary cards (`Waiting for device data` until live readings arrive).
- Dedicated **Cloud Coverage** card from Open-Meteo (kept strictly separate from ESP32 hardware sensors).
- Pollutant-only **Air Quality** screen displaying `PM2.5`, `PM10`, `Carbon Monoxide (CO)`, `Nitrogen Dioxide (NO₂)`, `Sulphur Dioxide (SO₂)`, and `Ozone (O₃)` with units (`µg/m³`) and `"Not available"` when missing (removed AQI summary and `Hourly US AQI Trend`).
- **Nominal voltage: 12 V** reference comparison (`Near standard`, `Below standard`, `Above standard`) without overwriting actual live voltage readings.
- Plain-language cleaning recommendations considering cloud cover and physical dust sensor availability (`"Dust information is unavailable."`).
- Lightweight 2D vector walking service-technician banner respecting reduced-motion settings.
- Clean, non-overlapping integer Y-axis labels across charts.

---

### Installation Instructions

1. Scan the QR code.
2. Open the APK download link.
3. Download the APK.
4. Allow installation from that download source if Android requests permission.
5. Install and launch PRISTINE.

---

### Notes for Mentors
- No GitHub or developer account is required to download the APK.
- If Android displays a Play Protect or "Unknown apps" prompt, confirm the download is from `github.com/gospatrick/pristine-helio` and proceed with installation.
- To verify file integrity manually, compare the downloaded APK's SHA-256 hash against the checksum listed above.
