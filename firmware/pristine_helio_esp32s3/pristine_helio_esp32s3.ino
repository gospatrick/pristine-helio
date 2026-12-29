/*
 * Pristine Helio - Stage 1 ESP32-S3 + DHT11 Firmware
 * --------------------------------------------------
 * Reads actual ambient temperature (°C) and relative humidity (%) from a
 * DHT11 sensor on GPIO 4 and exposes them over local Wi-Fi via HTTP:
 *   - GET /health
 *   - GET /api/sensors
 *
 * Confirmed DHT11 Wiring:
 *   Left   (DATA) -> GPIO 4
 *   Middle (VCC)  -> 3V3
 *   Right  (GND)  -> GND
 *
 * Required Libraries (Arduino Library Manager):
 *   - DHT sensor library (by Adafruit)
 *   - Adafruit Unified Sensor (by Adafruit)
 * Built-in ESP32 Core Libraries:
 *   - WiFi.h
 *   - WebServer.h
 */

#include <Arduino.h>
#include <WiFi.h>
#include <WebServer.h>
#include <DHT.h>
#include <math.h>

#include "config.h"

// ============================================================================
// 1. CONFIGURATION & MODULAR SENSOR STATE
// ============================================================================

enum SensorState {
  SENSOR_INITIALIZING = 0,
  SENSOR_OK,
  SENSOR_ERROR
};

// Modular telemetry snapshot. Additional Stage 2+ sensors (solar voltage,
// current, power, battery, panel temperature) can be added here later without
// rewriting Wi-Fi or HTTP server logic.
struct SensorSnapshot {
  // Current DHT11 reading (valid only when dhtState == SENSOR_OK)
  float ambientTemperatureC;
  float humidityPercent;
  SensorState dhtState;
  unsigned long lastReadMs;

  // Last known valid reading kept separately from current status
  bool hasLastValidReading;
  float lastValidTemperatureC;
  float lastValidHumidityPercent;
  unsigned long lastValidReadMs;
};

static DHT dht(DHT_PIN, DHT_TYPE);
static WebServer server(HTTP_SERVER_PORT);

static SensorSnapshot g_sensors = {
  NAN,                 // ambientTemperatureC
  NAN,                 // humidityPercent
  SENSOR_INITIALIZING, // dhtState
  0UL,                 // lastReadMs
  false,               // hasLastValidReading
  NAN,                 // lastValidTemperatureC
  NAN,                 // lastValidHumidityPercent
  0UL                  // lastValidReadMs
};

static unsigned long g_lastSensorPollMs = 0UL;
static unsigned long g_lastWifiCheckMs = 0UL;
static bool g_wifiWasConnected = false;

// ============================================================================
// 7. SERIAL DIAGNOSTICS (declarations)
// ============================================================================
void printStartupBanner();
void printSensorDiagnostics();
const char* sensorStateToString(SensorState state);

// ============================================================================
// 2. SENSOR INITIALIZATION
// ============================================================================
void initSensors() {
  dht.begin();
  g_sensors.dhtState = SENSOR_INITIALIZING;
  Serial.println(F("DHT11 initialized on GPIO 4 (awaiting first 2s sample)"));
}

// ============================================================================
// 3. SENSOR READING AND VALIDATION
// ============================================================================
bool isValidDhtReading(float tempC, float humidity) {
  if (isnan(tempC) || isnan(humidity)) {
    return false;
  }
  if (tempC < DHT11_MIN_TEMP_C || tempC > DHT11_MAX_TEMP_C) {
    return false;
  }
  if (humidity < DHT11_MIN_HUMIDITY || humidity > DHT11_MAX_HUMIDITY) {
    return false;
  }
  return true;
}

void readDht11() {
  const float humidity = dht.readHumidity();
  const float tempC = dht.readTemperature(); // Celsius by default
  const unsigned long now = millis();

  g_sensors.lastReadMs = now;

  if (isValidDhtReading(tempC, humidity)) {
    g_sensors.ambientTemperatureC = tempC;
    g_sensors.humidityPercent = humidity;
    g_sensors.dhtState = SENSOR_OK;

    g_sensors.hasLastValidReading = true;
    g_sensors.lastValidTemperatureC = tempC;
    g_sensors.lastValidHumidityPercent = humidity;
    g_sensors.lastValidReadMs = now;
  } else {
    // Do not substitute fake values when a sensor reading fails.
    g_sensors.ambientTemperatureC = NAN;
    g_sensors.humidityPercent = NAN;
    g_sensors.dhtState = SENSOR_ERROR;
  }
}

void updateSensors(bool forceImmediate = false) {
  const unsigned long now = millis();
  if (!forceImmediate && (now - g_lastSensorPollMs < SENSOR_READ_INTERVAL_MS)) {
    return;
  }
  g_lastSensorPollMs = now;

  readDht11();
  printSensorDiagnostics();
}

// ============================================================================
// 4. WI-FI MANAGEMENT
// ============================================================================
bool hasConfiguredCredentials() {
  return String(WIFI_SSID) != "YOUR_WIFI_SSID" && String(WIFI_SSID).length() > 0;
}

void initWifi() {
  WiFi.mode(WIFI_STA);
  WiFi.setAutoReconnect(true);

  if (!hasConfiguredCredentials()) {
    Serial.println(F("[WiFi] ERROR: Set WIFI_SSID and WIFI_PASSWORD in config.h"));
    return;
  }

  Serial.print(F("[WiFi] Connecting to "));
  Serial.println(WIFI_SSID);

  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);

  const unsigned long startMs = millis();
  while (WiFi.status() != WL_CONNECTED &&
         (millis() - startMs) < WIFI_CONNECT_TIMEOUT_MS) {
    delay(250);
    Serial.print('.');
  }
  Serial.println();

  if (WiFi.status() == WL_CONNECTED) {
    g_wifiWasConnected = true;
    Serial.print(F("[WiFi] Connected. Local IP: "));
    Serial.println(WiFi.localIP());
    Serial.print(F("[WiFi] Signal (RSSI): "));
    Serial.print(WiFi.RSSI());
    Serial.println(F(" dBm"));
  } else {
    g_wifiWasConnected = false;
    Serial.println(F("[WiFi] Initial connection timed out. Will retry in background."));
  }
}

void maintainWifi() {
  const unsigned long now = millis();
  const bool connected = (WiFi.status() == WL_CONNECTED);

  if (connected && !g_wifiWasConnected) {
    g_wifiWasConnected = true;
    Serial.print(F("[WiFi] Reconnected. Local IP: "));
    Serial.println(WiFi.localIP());
  } else if (!connected && g_wifiWasConnected) {
    g_wifiWasConnected = false;
    Serial.println(F("[WiFi] Connection lost. Reconnecting without blocking sensors..."));
  }

  if (!connected && hasConfiguredCredentials() &&
      (now - g_lastWifiCheckMs >= WIFI_RECONNECT_INTERVAL_MS)) {
    g_lastWifiCheckMs = now;
    Serial.println(F("[WiFi] Attempting non-blocking reconnect..."));
    WiFi.disconnect(false);
    WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  }
}

// ============================================================================
// 6. JSON RESPONSE GENERATION
// ============================================================================
String buildHealthJson() {
  String json = "{";
  json += "\"status\":\"online\",";
  json += "\"device\":\"" + String(DEVICE_NAME) + "\"";
  json += "}";
  return json;
}

String buildSensorsJson() {
  const bool ok = (g_sensors.dhtState == SENSOR_OK);

  String json = "{";
  json += "\"device\":\"" + String(DEVICE_NAME) + "\",";
  json += "\"sensor_status\":\"" + String(sensorStateToString(g_sensors.dhtState)) + "\",";

  if (ok) {
    json += "\"ambient_temperature\":" + String(g_sensors.ambientTemperatureC, 1) + ",";
    json += "\"humidity\":" + String(g_sensors.humidityPercent, 1) + ",";
  } else {
    json += "\"ambient_temperature\":null,";
    json += "\"humidity\":null,";
  }

  json += "\"temperature_unit\":\"C\",";
  json += "\"humidity_unit\":\"percent\"";
  json += "}";
  return json;
}

// ============================================================================
// 5. HTTP SERVER
// ============================================================================
void handleHealth() {
  server.send(200, "application/json", buildHealthJson());
}

void handleSensors() {
  server.send(200, "application/json", buildSensorsJson());
}

void handleNotFound() {
  String json = "{\"error\":\"Not found\",\"endpoints\":[\"/health\",\"/api/sensors\"]}";
  server.send(404, "application/json", json);
}

void initHttpServer() {
  server.on("/health", HTTP_GET, handleHealth);
  server.on("/api/sensors", HTTP_GET, handleSensors);
  server.onNotFound(handleNotFound);
  server.begin();
  Serial.print(F("[HTTP] Server listening on port "));
  Serial.println(HTTP_SERVER_PORT);
}

// ============================================================================
// 7. SERIAL DIAGNOSTICS
// ============================================================================
const char* sensorStateToString(SensorState state) {
  switch (state) {
    case SENSOR_OK:
      return "ok";
    case SENSOR_ERROR:
      return "error";
    case SENSOR_INITIALIZING:
    default:
      return "initializing";
  }
}

void printStartupBanner() {
  Serial.println();
  Serial.println(F("========================================"));
  Serial.println(F("Pristine Helio - ESP32-S3"));
  Serial.println(F("Stage 1: DHT11 Ambient & Humidity Node"));
  Serial.println(F("========================================"));
}

void printSensorDiagnostics() {
  if (g_sensors.dhtState == SENSOR_OK) {
    Serial.print(F("Temperature: "));
    Serial.print(g_sensors.ambientTemperatureC, 1);
    Serial.println(F(" °C"));

    Serial.print(F("Humidity: "));
    Serial.print(g_sensors.humidityPercent, 1);
    Serial.println(F(" %"));

    Serial.println(F("Sensor status: OK"));
  } else {
    Serial.println(F("Temperature: -- (invalid or missing reading)"));
    Serial.println(F("Humidity: -- (invalid or missing reading)"));
    Serial.println(F("Sensor status: ERROR (check DHT11 wiring on GPIO 4)"));

    if (g_sensors.hasLastValidReading) {
      Serial.print(F("Last valid reading: "));
      Serial.print(g_sensors.lastValidTemperatureC, 1);
      Serial.print(F(" °C, "));
      Serial.print(g_sensors.lastValidHumidityPercent, 1);
      Serial.println(F(" %"));
    }
  }
  Serial.println(F("----------------------------------------"));
}

// ============================================================================
// ARDUINO ENTRY POINTS
// ============================================================================
void setup() {
  Serial.begin(SERIAL_BAUD_RATE);
  delay(500);

  printStartupBanner();
  initSensors();
  initWifi();
  initHttpServer();

  // Wait briefly for DHT11 stabilization before first sample
  delay(2000);
  updateSensors(true);
}

void loop() {
  maintainWifi();
  server.handleClient();
  updateSensors(false);
}
