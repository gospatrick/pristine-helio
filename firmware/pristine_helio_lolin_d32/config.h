#pragma once

// ============================================================================
// Pristine Helio - WEMOS LOLIN D32 (ESP32-D0WD-V3) Firmware Configuration
// ============================================================================
// Target Hardware:
//   Board           : WEMOS LOLIN D32
//   Chip            : ESP32-D0WD-V3 (Revision 301)
//   Factory MAC Ref : 44:1D:64:BC:A8:B0 (verified at runtime via esp_read_mac)
//
// IMPORTANT: Classic ESP32 reserves GPIO 6-11 for internal SPI flash.
//            Do NOT reuse ESP32-S3 GPIO 8/9 assignments on a LOLIN D32.
//
// Replace Wi-Fi and Firebase credentials below before flashing.
// Never commit personal Wi-Fi passwords or device secrets to public repos.

// 1. Wi-Fi Station Configuration (2.4 GHz router with internet access)
#define WIFI_SSID                  "YOUR_WIFI_SSID"
#define WIFI_PASSWORD              "YOUR_WIFI_PASSWORD"

// 2. Canonical Hardware Identity (Existing SOLAR_001 Registration)
#define DEVICE_ID                  "SOLAR_001"
#define DEVICE_NAME                "Solar Unit 01"
#define BOARD_MODEL                "WEMOS LOLIN D32"
#define CHIP_MODEL_EXPECTED        "ESP32-D0WD-V3"
#define ARRAY_ZONE                 "Primary Solar Array"
#define FIRMWARE_VERSION           "2.2.0-lolin-d32"

// Reference factory Wi-Fi MAC detected by board diagnostic
#define EXPECTED_FACTORY_MAC       "44:1D:64:BC:A8:B0"
// 0 = accept any valid non-zero runtime Wi-Fi station MAC (logs warning if
//     custom MAC differs from EXPECTED_FACTORY_MAC)
// 1 = refuse Firebase publishing unless runtime station MAC == EXPECTED_FACTORY_MAC
#define STRICT_MAC_MATCH           0

// 3. Firebase Realtime Database & Authentication (pristine-helio-retrofit)
#define FIREBASE_PROJECT_ID        "pristine-helio-retrofit"
#define FIREBASE_DATABASE_URL      "https://pristine-helio-retrofit-default-rtdb.firebaseio.com"
#define FIREBASE_WEB_API_KEY       "YOUR_FIREBASE_WEB_API_KEY"

// Option A (Recommended): Dedicated Firebase Auth device account
#define FIREBASE_DEVICE_EMAIL      "YOUR_DEVICE_AUTH_EMAIL"
#define FIREBASE_DEVICE_PASSWORD   "YOUR_DEVICE_AUTH_PASSWORD"

// Option B (Optional Cloud Function custom-token provisioning):
// Leave empty to use FIREBASE_DEVICE_EMAIL / FIREBASE_DEVICE_PASSWORD above.
#define FIREBASE_AUTH_FUNCTION_URL ""
#define FIREBASE_DEVICE_SECRET     ""

// 4. Physical Sensor Selection (1 = physically connected, 0 = not attached)
//    Disconnected sensors are never fabricated or substituted with dummy values.
#define ENABLE_SHT31               1   // I2C Ambient Temp & Humidity (0x44)
#define ENABLE_DS18B20             1   // 1-Wire Solar Panel Surface Probe
#define ENABLE_INA226              1   // I2C Solar Voltage, Current & Power (0x40)
#define ENABLE_VBAT_MONITOR        1   // LOLIN D32 onboard LiPo divider on GPIO 35
#define ENABLE_BH1750              0   // Optional I2C Lux Light Sensor (0x23)
#define ENABLE_DHT11               0   // Optional fallback if SHT31 is absent

// 5. WEMOS LOLIN D32 Safe GPIO Pin & Bus Assignments
#define I2C_SDA_PIN                21  // LOLIN D32 default hardware I2C SDA
#define I2C_SCL_PIN                22  // LOLIN D32 default hardware I2C SCL
#define SHT31_I2C_ADDR             0x44
#define INA226_I2C_ADDR            0x40
#define BH1750_I2C_ADDR            0x23

#define DS18B20_ONEWIRE_PIN        4   // Safe digital GPIO (avoid strapping/flash pins)
#define DHT_PIN                    16  // Safe digital GPIO if ENABLE_DHT11 == 1
#define DHT_TYPE                   DHT11

#define LOLIN_D32_VBAT_PIN         35  // ADC1_CH7 wired to 100k/100k LiPo divider (2:1)
#define VBAT_DIVIDER_RATIO         2.0f
#define VBAT_MIN_PRESENT_V         2.60f
#define VBAT_MAX_PRESENT_V         4.40f

#define STATUS_LED_PIN             5   // LOLIN D32 onboard LED (active LOW)

// INA226 shunt calibration (match your physical shunt resistor in Ohms)
#define INA226_SHUNT_OHMS          0.100f

// 6. Timing, Heartbeat & Firebase Spark Free-Tier Quota Optimization (ms)
#define SERIAL_BAUD_RATE           115200
#define HTTP_SERVER_PORT           80
#define SENSOR_READ_INTERVAL_MS    2000UL
#define FIREBASE_TELEMETRY_MS      10000UL  // Check every 10s; PUT only on deadband change
#define FIREBASE_HEARTBEAT_MS      20000UL  // Max heartbeat / liveness interval (20s)
#define FIREBASE_HISTORY_MS        300000UL // Append /history/SOLAR_001 every 5 min (~35 KB/day)
#define WIFI_CONNECT_TIMEOUT_MS    15000UL
#define WIFI_RECONNECT_INTERVAL_MS 10000UL
#define AUTH_RETRY_BACKOFF_MIN_MS  10000UL
#define AUTH_RETRY_BACKOFF_MAX_MS  120000UL
#define QUOTA_BACKOFF_MIN_MS       60000UL  // 1 min initial backoff on HTTP 429/402/503
#define QUOTA_BACKOFF_MAX_MS       600000UL // 10 min max backoff on Spark quota limit

// Deadband thresholds to avoid redundant repeated writes on Spark plan
#define DEADBAND_TEMP_C            0.10f
#define DEADBAND_HUMIDITY_PCT      0.50f
#define DEADBAND_VOLTAGE_V         0.05f
#define DEADBAND_CURRENT_A         0.02f
#define DEADBAND_VBAT_V            0.03f

// 7. Physical Sensor Validation Bounds
#define MIN_AMBIENT_TEMP_C         -20.0f
#define MAX_AMBIENT_TEMP_C          85.0f
#define MIN_PANEL_TEMP_C           -20.0f
#define MAX_PANEL_TEMP_C           125.0f
#define MIN_HUMIDITY_PCT             0.0f
#define MAX_HUMIDITY_PCT           100.0f
#define MAX_BUS_VOLTAGE_V          100.0f
#define MAX_ABS_CURRENT_A           50.0f
