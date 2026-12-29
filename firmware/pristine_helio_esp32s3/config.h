#pragma once

// ============================================================================
// Pristine Helio - Stage 1 Firmware Configuration
// ============================================================================
// Replace the placeholder Wi-Fi credentials below with your local 2.4 GHz
// Wi-Fi network name and password before uploading to the ESP32-S3.
// Do not commit personal Wi-Fi credentials to public repositories.

#define WIFI_SSID             "YOUR_WIFI_SSID"
#define WIFI_PASSWORD         "YOUR_WIFI_PASSWORD"

// Device identity reported by HTTP endpoints
#define DEVICE_NAME           "Pristine Helio ESP32-S3"

// Confirmed DHT11 hardware wiring (ESP32-S3)
//   DHT11 Left   (DATA) -> GPIO 4
//   DHT11 Middle (VCC)  -> 3V3
//   DHT11 Right  (GND)  -> GND
#define DHT_PIN               4
#define DHT_TYPE              DHT11

// Timing intervals (milliseconds)
#define SERIAL_BAUD_RATE      115200
#define HTTP_SERVER_PORT      80
#define SENSOR_READ_INTERVAL_MS   2000UL
#define WIFI_CONNECT_TIMEOUT_MS   15000UL
#define WIFI_RECONNECT_INTERVAL_MS 10000UL

// Sensible physical bounds for DHT11 validation
#define DHT11_MIN_TEMP_C      -10.0f
#define DHT11_MAX_TEMP_C       60.0f
#define DHT11_MIN_HUMIDITY      0.0f
#define DHT11_MAX_HUMIDITY    100.0f
