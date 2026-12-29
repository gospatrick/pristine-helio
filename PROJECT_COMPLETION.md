# Pristine (`G:\pristine_helio`) — Project Completion Record

**Updated:** 2026-12-29  
**Git Remote:** `origin` → `https://github.com/gospatrick/pristine-helio.git`  
**Firebase Project:** `pristine-helio-retrofit` (`https://pristine-helio-retrofit-default-rtdb.firebaseio.com`)  
**Target Platforms:** Android (primary application), with optional Windows and Flutter Web support  
**App Display Name:** `Pristine` (`#590907` Deep Burgundy, `#E8D2B5` Warm Beige, `#A5A79B` Sage Grey)

---

## 1. Completed Phases

### Phase 1 — Project Audit & Dual Operating Modes
- Completed full audit of screens, providers, models, services, repositories, Firebase rules, firmware, auth, and test suite.
- Implemented strict Dual Operating Modes (`DataSourceMode.realHardware` vs `DataSourceMode.demo`):
  - `lib/models/data_source_mode.dart` — mode enum and labels.
  - `lib/services/demo_data_generator.dart` — deterministic simulated PV irradiance, module/ambient temperature, humidity, V/I/W, battery, 7-day history, and gradual soiling progression (`isSimulated: true`).
  - `lib/providers/demo_data_provider.dart` — timer-driven Demo Mode stream.
  - `lib/models/sensor_reading.dart` & `lib/services/sensor_history_store.dart` — `isSimulated` flag and strict persistence guard preventing Demo Mode data from entering persistent storage or merging with hardware history.
  - `lib/providers/esp32_provider.dart` — isolated `DEMO_001` demo session, safe mode switching, blocked Firebase sync/device writes in Demo Mode, automatic reset to `realHardware` on logout.
  - `lib/widgets/data_source_widgets.dart` — persistent `DataSourceChip` (`HARDWARE` / `DEMO DATA`), `DemoDataBanner`, `DataSourceTag`, `showDataSourceDialog`, and `DataSourceSelectorCard`.
- Preserved animated Pristine solar splash screen, 4-tab navigation (`Overview | Readings | Profile | Services`), and `CustomerAuthGate`.

### Phase 2 — Hardware, Multi-Platform Transport & Firebase Parity
- Replaced direct `dart:io` HTTP/SSE/Process calls across 6 files with conditional IO/Web transport (`dart.library.js_interop`) with zero added dependencies so Android, Windows, and optional Web share identical business logic:
  - `lib/services/platform_http.dart`, `lib/services/platform_http_io.dart`, `lib/services/platform_http_web.dart`
  - Migrated `firebase_realtime_service.dart`, `customer_auth_service.dart`, `cleaning_services_repository.dart`, `esp32_service.dart`, `devices_screen.dart`, and `services_screen.dart`.
- Preserved `SolarMonitoring/` read-only adapter, INA226 unverified-unit protections (`rawPowerValue` / `hasUnverifiedElectricalUnits`), `isFreshnessUnverified` initial-snapshot safeguard, and customer ownership enforcement.
- Left all Firebase rule files (`firebase/database.rules.json` and `infra/database.rules.proposed.json`) completely untouched.

### Phase 3 — Dashboard Completion & Intelligent Monitoring
- Added `lib/widgets/array_auxiliary_section.dart` (`ArrayAuxiliarySection`) displaying Light Intensity, Dust Indication (`Estimated from yield vs irradiance (no dust sensor)` when supported, or `Unavailable`), and Battery Status (`Unavailable` when unattached in Real Hardware mode; simulated in Demo Mode).
- Added `lib/widgets/weekly_performance_summary_card.dart` (`WeeklyPerformanceSummaryCard`) on `OverviewScreen` with working navigation to standalone `AnalyticsScreen` and `MaintenanceScreen`.
- Added `'View Historical Analytics'` entry point from `ReadingsScreen` to `AnalyticsScreen`.
- Guarded `AnalyticsScreen` Voltage, Current, and Power charts against plotting `hasUnverifiedElectricalUnits` samples.
- Upgraded `CleaningRecommendationCard.evaluate` in `lib/widgets/cleaning_recommendation_card.dart` with multi-sample low-yield confirmation (preventing single-sample false positives), thermal (`>= 45 °C`) and humidity (`>= 75%`) factors, and explicit non-fabrication language.
- Updated `DevicesScreen` with `DemoDataBanner`, `DataSourceTag`, `"Freshness unverified"` timestamp display, and mobile-safe responsive headers.

### Phase 4 — Quality Assurance & Responsive Fixes
- Fixed mobile (`390×844`) horizontal `RenderFlex` overflows uncovered during testing in:
  - `lib/screens/overview_screen.dart` (`_DeviceHeaderStrip` responsive stacking below `460px`, `DropdownButton.isExpanded = true`)
  - `lib/screens/analytics_screen.dart` (`_ReadingLogRow` `Wrap` layout)
  - `lib/screens/devices_screen.dart` (`_MiniMetric` `Flexible` text truncation and narrow-width header stacking)
- Verified static analysis (`flutter analyze --no-fatal-infos`), Demo Mode isolation, Phase 3 monitoring widgets/navigation, Auth/Ownership isolation, SolarMonitoring parsing, and both desktop (`1280×800`, `1280×900`) and Android mobile (`390×844`) viewports.

### Phase 5 — Android Release APK Preparation, Optional Builds & GitHub CI
- **Primary Android APK build**: Built `build/app/outputs/flutter-apk/app-release.apk` (`56,018,657` bytes / `53.4 MB`, SHA-256 `83ce53e3cc8c16d6bcf7eaa9102e9fe7ce72480c365816d4a003310f8696ed6e`).
- **APK signing audit**: Verified `android/app/build.gradle.kts` uses `signingConfigs.getByName("debug")` and confirmed the APK v2/v3 signature block carries the `Android Debug` certificate DN. Must be distributed strictly as a **Debug-Signed Testing APK** (not a production-signed release).
- **Optional Web build & QR asset**: Verified optional `flutter build web --release --base-href=/pristine-helio/` (`build/web`) and generated optional QR asset `docs/pristine_web_qr.png`.
- **CI workflows**: Preserved existing `.github/workflows/dart.yml` (optional Web build) and added `.github/workflows/android-ci.yml` running `flutter analyze --no-fatal-infos`, `flutter test --reporter expanded`, and the primary Android APK build (`flutter build apk --release`).

---

## 2. Modified & Added Files

### Modified Tracked Files (21)
- `lib/models/sensor_reading.dart`
- `lib/providers/esp32_provider.dart`
- `lib/screens/analytics_screen.dart`
- `lib/screens/devices_screen.dart`
- `lib/screens/home_shell.dart`
- `lib/screens/maintenance_screen.dart`
- `lib/screens/overview_screen.dart`
- `lib/screens/profile_screen.dart`
- `lib/screens/readings_screen.dart`
- `lib/screens/services_screen.dart`
- `lib/screens/settings_screen.dart`
- `lib/services/cleaning_services_repository.dart`
- `lib/services/customer_auth_service.dart`
- `lib/services/esp32_service.dart`
- `lib/services/firebase_realtime_service.dart`
- `lib/services/sensor_history_store.dart`
- `lib/widgets/cleaning_recommendation_card.dart`
- `lib/widgets/solar_performance_section.dart`
- `lib/widgets/voltage_performance_chart.dart`
- `lib/widgets/weather_monitoring_section.dart`
- `test/security_auth_ownership_test.dart`

### New Files (14)
- `.github/workflows/android-ci.yml`
- `PROJECT_COMPLETION.md`
- `docs/pristine_web_qr.png`
- `lib/models/data_source_mode.dart`
- `lib/providers/demo_data_provider.dart`
- `lib/services/demo_data_generator.dart`
- `lib/services/platform_http.dart`
- `lib/services/platform_http_io.dart`
- `lib/services/platform_http_web.dart`
- `lib/widgets/array_auxiliary_section.dart`
- `lib/widgets/data_source_widgets.dart`
- `lib/widgets/weekly_performance_summary_card.dart`
- `test/demo_mode_test.dart`
- `test/phase3_monitoring_test.dart`

---

## 3. Latest Verified Check & Build Results
- **`flutter analyze --no-fatal-infos`**: Exited `0` (`0` errors, `0` warnings; `53` Flutter SDK deprecation `info` notices).
- **`flutter test --reporter expanded`**: Exited `0` — **`+64: All tests passed!`** across:
  - `test/demo_mode_test.dart`
  - `test/phase3_monitoring_test.dart`
  - `test/security_auth_ownership_test.dart`
  - `test/solar_monitoring_integration_test.dart`
  - `test/widget_test.dart`
- **`flutter build apk --release`**: Exited `0` (`206.4s`, `build/app/outputs/flutter-apk/app-release.apk`, `56,018,657` bytes, debug-signed testing build).
- **Optional `flutter build web --release --base-href=/pristine-helio/`**: Exited `0` (`34.0s`, Wasm dry run succeeded).

---

## 4. Pending Tasks & Known Limitations
1. **Production Android Keystore & Application ID**: `android/app/build.gradle.kts` currently signs release builds with `signingConfigs.getByName("debug")` and uses `applicationId = "com.example.pristine_helio"`. Before publishing a production store build, generate an upload/release `.jks` keystore, configure `key.properties` (excluded from Git), and assign the final production package ID.
2. **Physical ESP32-S3 Telemetry & INA226 Calibration**: Live hardware firmware for `SolarMonitoring/` is outside this repository. Until firmware timestamps (`last_seen`) and INA226 electrical unit scaling are confirmed on physical hardware, Real Hardware mode displays `"Data available — freshness unverified"` prior to live value deltas and preserves `"Unit verification pending"` on INA226 channels.
3. **Firebase `/SolarMonitoring` Read Permissions**: Production Firebase Realtime Database rules (`firebase/database.rules.json`) were not modified or deployed. Ensure the signed-in customer account owns `SOLAR_001` and has read permission for `/SolarMonitoring` on `pristine-helio-retrofit`.
4. **Unattached Auxiliary Sensors**: Physical irradiance, dust, and battery sensors are not attached to the current ESP32 node and display `Unavailable` in Real Hardware mode (`DEMO DATA` simulates them in Demo Mode).

---

## 5. Exact Next Steps
1. Install and test the published **Android Testing APK** from GitHub Releases on an Android device (enable *Install unknown apps* if prompted due to debug signing).
2. Provision a dedicated Android release keystore (`key.properties`) and production `applicationId` for production-signed APK/AAB builds.
3. Validate live `SolarMonitoring/` updates and `SOLAR_001` customer ownership against the physical ESP32-S3 hardware unit.
