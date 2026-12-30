#pragma once

// ============================================================================
// Pristine Helio - ESP32-S3 Production Solar & Environmental Firmware Config
// ============================================================================
// Set your 2.4 GHz Wi-Fi credentials and Firebase Web API Key + Device Auth
// credentials below before flashing to the ESP32-S3.
// Never commit personal Wi-Fi passwords or device secrets to public repos.

// 1. Wi-Fi Station Configuration (2.4 GHz router with internet access)
#define WIFI_SSID                  "YOUR_WIFI_SSID"
#define WIFI_PASSWORD              "YOUR_WIFI_PASSWORD"

// 2. Canonical Device Identity
#define DEVICE_ID                  "SOLAR_001"
#define DEVICE_NAME                "Solar Unit 01"
#define ARRAY_ZONE                 "Primary Solar Array"
#define FIRMWARE_VERSION           "2.1.0-firebase-s3"

// 3. Firebase Realtime Database & Authentication (pristine-helio-retrofit)
#define FIREBASE_PROJECT_ID        "pristine-helio-retrofit"
#define FIREBASE_DATABASE_URL      "https://pristine-helio-retrofit-default-rtdb.firebaseio.com"
#define FIREBASE_WEB_API_KEY       "YOUR_FIREBASE_WEB_API_KEY"

// Option A (Recommended): Dedicated Firebase Auth device/service account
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
#define ENABLE_DHT11               0   // Optional Stage-1 fallback if SHT31 absent
#define ENABLE_BH1750              0   // Optional I2C Lux Light Sensor (0x23)

// 5. Pin & Bus Mapping (ESP32-S3)
#define I2C_SDA_PIN                8
#define I2C_SCL_PIN                9
#define SHT31_I2C_ADDR             0x44
#define INA226_I2C_ADDR            0x40
#define BH1750_I2C_ADDR            0x23
#define DS18B20_ONEWIRE_PIN        5
#define DHT_PIN                    4
#define DHT_TYPE                   DHT11

// INA226 shunt calibration (adjust to match physical shunt resistor in Ohms)
#define INA226_SHUNT_OHMS          0.100f

// 6. Timing & Heartbeat Intervals (milliseconds)
#define SERIAL_BAUD_RATE           115200
#define HTTP_SERVER_PORT           80
#define SENSOR_READ_INTERVAL_MS    2000UL
#define FIREBASE_TELEMETRY_MS      5000UL   // Real-time /devices/SOLAR_001/latest + heartbeat
#define FIREBASE_HISTORY_MS        60000UL  // Historical /history/SOLAR_001 append (60s)
#define WIFI_CONNECT_TIMEOUT_MS    15000UL
#define WIFI_RECONNECT_INTERVAL_MS 10000UL
#define AUTH_RETRY_BACKOFF_MIN_MS  10000UL
#define AUTH_RETRY_BACKOFF_MAX_MS  120000UL

// 7. Physical Sensor Validation Bounds
#define MIN_AMBIENT_TEMP_C         -20.0f
#define MAX_AMBIENT_TEMP_C          85.0f
#define MIN_PANEL_TEMP_C           -20.0f
#define MAX_PANEL_TEMP_C           125.0f
#define MIN_HUMIDITY_PCT             0.0f
#define MAX_HUMIDITY_PCT           100.0f
#define MAX_BUS_VOLTAGE_V          100.0f
#define MAX_ABS_CURRENT_A           50.0f
