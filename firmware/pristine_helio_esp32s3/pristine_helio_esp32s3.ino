/*
 * Pristine Helio - ESP32-S3 Firebase Realtime Database & Heartbeat Firmware
 * -------------------------------------------------------------------------
 * Physical ESP32-S3 -> Wi-Fi -> Firebase Auth -> Firebase Realtime Database
 *   1. Real-time telemetry : PUT   /devices/SOLAR_001/latest.json
 *   2. Genuine heartbeat   : PATCH /devices/SOLAR_001/metadata.json (last_seen UTC)
 *                            (updated ONLY after a confirmed HTTP 200 Firebase write)
 *   3. Historical records  : POST  /history/SOLAR_001.json (every 60s)
 *   4. Local LAN fallback  : GET   /health, GET /api/sensors (port 80)
 *
 * Supported Hardware Sensors (configured in config.h):
 *   - SHT31   (I2C 0x44) : Ambient Temperature (°C) & Relative Humidity (%)
 *   - DS18B20 (1-Wire)   : Solar Panel Surface Temperature (°C) [filters -127 / 85]
 *   - INA226  (I2C 0x40) : Solar Bus Voltage (V), Current (A), Power (W)
 *   - DHT11   (GPIO 4)   : Optional fallback when ENABLE_DHT11 == 1
 *   - BH1750  (I2C 0x23) : Optional Light Intensity (lux) when ENABLE_BH1750 == 1
 *
 * Required Arduino Libraries:
 *   - Adafruit SHT31 Library (if ENABLE_SHT31 == 1)
 *   - OneWire & DallasTemperature (if ENABLE_DS18B20 == 1)
 *   - DHT sensor library & Adafruit Unified Sensor (if ENABLE_DHT11 == 1)
 * Built-in ESP32 Arduino Core Libraries:
 *   - WiFi.h, WiFiClientSecure.h, HTTPClient.h, WebServer.h, Wire.h, time.h
 */

#include <Arduino.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include <WebServer.h>
#include <Wire.h>
#include <time.h>
#include <math.h>

#include "config.h"

#if ENABLE_SHT31
#include <Adafruit_SHT31.h>
#endif

#if ENABLE_DS18B20
#include <OneWire.h>
#include <DallasTemperature.h>
#endif

#if ENABLE_DHT11
#include <DHT.h>
#endif

// ============================================================================
// 1. SENSOR & FIREBASE AUTH STATE
// ============================================================================

enum SensorState {
  SENSOR_INITIALIZING = 0,
  SENSOR_OK,
  SENSOR_ERROR,
  SENSOR_DISABLED
};

struct SensorSnapshot {
  float ambientTempC;
  float humidityPct;
  SensorState ambientState;

  float panelTempC;
  SensorState ds18b20State;

  float busVoltageV;
  float currentA;
  float powerW;
  SensorState ina226State;

  float lightLux;
  SensorState lightState;

  unsigned long sampleTimeMs;
};

struct FirebaseAuthState {
  String idToken;
  String refreshToken;
  unsigned long tokenIssuedMs;
  unsigned long tokenLifetimeMs;
  unsigned long nextRetryAtMs;
  unsigned long retryBackoffMs;
  bool authenticated;
};

static WebServer server(HTTP_SERVER_PORT);

#if ENABLE_SHT31
static Adafruit_SHT31 sht31 = Adafruit_SHT31();
static bool g_sht31Initialized = false;
#endif

#if ENABLE_DS18B20
static OneWire oneWire(DS18B20_ONEWIRE_PIN);
static DallasTemperature ds18b20(&oneWire);
static bool g_ds18b20Initialized = false;
#endif

#if ENABLE_DHT11
static DHT dht(DHT_PIN, DHT_TYPE);
#endif

static bool g_ina226Present = false;
static bool g_bh1750Present = false;

static SensorSnapshot g_sensors = {
  NAN, NAN, SENSOR_INITIALIZING,
  NAN, SENSOR_INITIALIZING,
  NAN, NAN, NAN, SENSOR_INITIALIZING,
  NAN, SENSOR_DISABLED,
  0UL
};

static FirebaseAuthState g_fbAuth = {
  "", "", 0UL, 3300000UL, 0UL, AUTH_RETRY_BACKOFF_MIN_MS, false
};

static unsigned long g_lastSensorPollMs = 0UL;
static unsigned long g_lastWifiCheckMs = 0UL;
static unsigned long g_lastFirebaseTelemetryMs = 0UL;
static unsigned long g_lastFirebaseHistoryMs = 0UL;
static bool g_wifiWasConnected = false;
static bool g_ntpSynced = false;
static String g_lastHeartbeatUtc = "";

// ============================================================================
// 2. HELPERS & UTC CLOCK (SNTP)
// ============================================================================

const char* sensorStateCode(SensorState s) {
  switch (s) {
    case SENSOR_OK:           return "OK";
    case SENSOR_ERROR:        return "ERROR";
    case SENSOR_DISABLED:     return "DISABLED";
    case SENSOR_INITIALIZING:
    default:                  return "INIT";
  }
}

bool isPlaceholder(const char* val, const char* placeholderPrefix) {
  if (val == nullptr || strlen(val) == 0) return true;
  return strncmp(val, placeholderPrefix, strlen(placeholderPrefix)) == 0;
}

bool hasWifiConfig() {
  return !isPlaceholder(WIFI_SSID, "YOUR_WIFI");
}

bool hasFirebaseConfig() {
  if (isPlaceholder(FIREBASE_DATABASE_URL, "YOUR_") ||
      isPlaceholder(FIREBASE_WEB_API_KEY, "YOUR_")) {
    return false;
  }
  const bool hasEmailAuth = !isPlaceholder(FIREBASE_DEVICE_EMAIL, "YOUR_") &&
                            !isPlaceholder(FIREBASE_DEVICE_PASSWORD, "YOUR_");
  const bool hasCustomAuth = strlen(FIREBASE_AUTH_FUNCTION_URL) > 0 &&
                             strlen(FIREBASE_DEVICE_SECRET) > 0;
  return hasEmailAuth || hasCustomAuth;
}

void syncNtpClock() {
  configTime(0, 0, "pool.ntp.org", "time.google.com");
  struct tm timeinfo;
  if (getLocalTime(&timeinfo, 3000)) {
    g_ntpSynced = (timeinfo.tm_year + 1900) >= 2024;
    if (g_ntpSynced) {
      Serial.println(F("[NTP] UTC clock synchronized."));
    }
  }
}

bool getUtcIso8601(String& outIso, int64_t& outEpochMs) {
  time_t nowSec = time(nullptr);
  if (nowSec < 1704067200) { // 2024-01-01T00:00:00Z
    struct tm timeinfo;
    if (getLocalTime(&timeinfo, 500) && (timeinfo.tm_year + 1900) >= 2024) {
      nowSec = time(nullptr);
      g_ntpSynced = true;
    } else {
      g_ntpSynced = false;
      return false;
    }
  }
  struct tm utcTm;
  gmtime_r(&nowSec, &utcTm);
  char buf[32];
  strftime(buf, sizeof(buf), "%Y-%m-%dT%H:%M:%SZ", &utcTm);
  outIso = String(buf);
  outEpochMs = static_cast<int64_t>(nowSec) * 1000LL;
  return true;
}

String extractJsonStringField(const String& json, const char* key) {
  String pattern = "\"" + String(key) + "\"";
  int keyIdx = json.indexOf(pattern);
  if (keyIdx < 0) return "";
  int colonIdx = json.indexOf(':', keyIdx + pattern.length());
  if (colonIdx < 0) return "";
  int firstQuote = json.indexOf('"', colonIdx + 1);
  if (firstQuote < 0) return "";
  int secondQuote = json.indexOf('"', firstQuote + 1);
  if (secondQuote < 0) return "";
  return json.substring(firstQuote + 1, secondQuote);
}

// ============================================================================
// 3. SENSOR DRIVERS (SHT31, DS18B20, INA226, OPTIONAL DHT11 / BH1750)
// ============================================================================

bool i2cDevicePresent(uint8_t addr) {
  Wire.beginTransmission(addr);
  return Wire.endTransmission() == 0;
}

bool readIna226Register(uint8_t reg, uint16_t& outVal) {
  Wire.beginTransmission(INA226_I2C_ADDR);
  Wire.write(reg);
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom(static_cast<uint8_t>(INA226_I2C_ADDR), static_cast<uint8_t>(2)) != 2) {
    return false;
  }
  outVal = (static_cast<uint16_t>(Wire.read()) << 8) | Wire.read();
  return true;
}

bool writeIna226Register(uint8_t reg, uint16_t val) {
  Wire.beginTransmission(INA226_I2C_ADDR);
  Wire.write(reg);
  Wire.write(static_cast<uint8_t>((val >> 8) & 0xFF));
  Wire.write(static_cast<uint8_t>(val & 0xFF));
  return Wire.endTransmission() == 0;
}

void initSensors() {
  Wire.begin(I2C_SDA_PIN, I2C_SCL_PIN);

#if ENABLE_SHT31
  g_sht31Initialized = sht31.begin(SHT31_I2C_ADDR);
  g_sensors.ambientState = g_sht31Initialized ? SENSOR_INITIALIZING : SENSOR_ERROR;
  Serial.println(g_sht31Initialized
      ? F("[Sensor] SHT31 initialized on I2C 0x44")
      : F("[Sensor] SHT31 not detected at 0x44"));
#elif ENABLE_DHT11
  dht.begin();
  g_sensors.ambientState = SENSOR_INITIALIZING;
  Serial.println(F("[Sensor] DHT11 initialized on GPIO 4"));
#else
  g_sensors.ambientState = SENSOR_DISABLED;
#endif

#if ENABLE_DS18B20
  ds18b20.begin();
  g_ds18b20Initialized = ds18b20.getDeviceCount() > 0;
  g_sensors.ds18b20State = g_ds18b20Initialized ? SENSOR_INITIALIZING : SENSOR_ERROR;
  Serial.println(g_ds18b20Initialized
      ? F("[Sensor] DS18B20 panel probe detected")
      : F("[Sensor] DS18B20 not detected on 1-Wire bus"));
#else
  g_sensors.ds18b20State = SENSOR_DISABLED;
#endif

#if ENABLE_INA226
  g_ina226Present = i2cDevicePresent(INA226_I2C_ADDR);
  if (g_ina226Present) {
    // 16-sample averaging, 1.1ms conversion time, continuous shunt + bus
    writeIna226Register(0x00, 0x4527);
    g_sensors.ina226State = SENSOR_INITIALIZING;
    Serial.println(F("[Sensor] INA226 detected on I2C 0x40"));
  } else {
    g_sensors.ina226State = SENSOR_ERROR;
    Serial.println(F("[Sensor] INA226 not detected at 0x40"));
  }
#else
  g_sensors.ina226State = SENSOR_DISABLED;
#endif

#if ENABLE_BH1750
  g_bh1750Present = i2cDevicePresent(BH1750_I2C_ADDR);
  if (g_bh1750Present) {
    Wire.beginTransmission(BH1750_I2C_ADDR);
    Wire.write(0x10); // Continuous high-res lux mode
    Wire.endTransmission();
    g_sensors.lightState = SENSOR_INITIALIZING;
    Serial.println(F("[Sensor] BH1750 light sensor initialized on 0x23"));
  } else {
    g_sensors.lightState = SENSOR_ERROR;
  }
#else
  g_sensors.lightState = SENSOR_DISABLED;
#endif
}

void readAllSensors() {
  g_sensors.sampleTimeMs = millis();

  // 1. Ambient Temperature & Humidity (SHT31 or DHT11)
#if ENABLE_SHT31
  if (!g_sht31Initialized) {
    g_sht31Initialized = sht31.begin(SHT31_I2C_ADDR);
  }
  if (g_sht31Initialized) {
    const float t = sht31.readTemperature();
    const float h = sht31.readHumidity();
    if (!isnan(t) && !isnan(h) &&
        t >= MIN_AMBIENT_TEMP_C && t <= MAX_AMBIENT_TEMP_C &&
        h >= MIN_HUMIDITY_PCT && h <= MAX_HUMIDITY_PCT) {
      g_sensors.ambientTempC = t;
      g_sensors.humidityPct = h;
      g_sensors.ambientState = SENSOR_OK;
    } else {
      g_sensors.ambientTempC = NAN;
      g_sensors.humidityPct = NAN;
      g_sensors.ambientState = SENSOR_ERROR;
    }
  }
#elif ENABLE_DHT11
  const float h = dht.readHumidity();
  const float t = dht.readTemperature();
  if (!isnan(t) && !isnan(h) &&
      t >= MIN_AMBIENT_TEMP_C && t <= MAX_AMBIENT_TEMP_C &&
      h >= MIN_HUMIDITY_PCT && h <= MAX_HUMIDITY_PCT) {
    g_sensors.ambientTempC = t;
    g_sensors.humidityPct = h;
    g_sensors.ambientState = SENSOR_OK;
  } else {
    g_sensors.ambientTempC = NAN;
    g_sensors.humidityPct = NAN;
    g_sensors.ambientState = SENSOR_ERROR;
  }
#endif

  // 2. Solar Panel Surface Temperature (DS18B20)
#if ENABLE_DS18B20
  ds18b20.requestTemperatures();
  const float pt = ds18b20.getTempCByIndex(0);
  // Reject DS18B20 fault (-127.0) and power-on reset sentinel (85.0)
  if (!isnan(pt) && pt != -127.0f && pt != 85.0f &&
      pt >= MIN_PANEL_TEMP_C && pt <= MAX_PANEL_TEMP_C) {
    g_sensors.panelTempC = pt;
    g_sensors.ds18b20State = SENSOR_OK;
  } else {
    g_sensors.panelTempC = NAN;
    g_sensors.ds18b20State = SENSOR_ERROR;
  }
#endif

  // 3. Solar Electrical Voltage, Current & Power (INA226)
#if ENABLE_INA226
  if (!g_ina226Present) {
    g_ina226Present = i2cDevicePresent(INA226_I2C_ADDR);
  }
  uint16_t rawShunt = 0;
  uint16_t rawBus = 0;
  if (g_ina226Present &&
      readIna226Register(0x01, rawShunt) &&
      readIna226Register(0x02, rawBus)) {
    // INA226 datasheet LSBs: Bus = 1.25 mV/bit, Shunt = 2.5 uV/bit
    const float busV = static_cast<float>(rawBus) * 0.00125f;
    const int16_t signedShunt = static_cast<int16_t>(rawShunt);
    const float shuntV = static_cast<float>(signedShunt) * 0.0000025f;
    const float curA = (INA226_SHUNT_OHMS > 0.0f) ? (shuntV / INA226_SHUNT_OHMS) : NAN;
    if (isfinite(busV) && busV >= 0.0f && busV <= MAX_BUS_VOLTAGE_V &&
        isfinite(curA) && fabs(curA) <= MAX_ABS_CURRENT_A) {
      g_sensors.busVoltageV = busV;
      g_sensors.currentA = curA;
      g_sensors.powerW = fabs(busV * curA);
      g_sensors.ina226State = SENSOR_OK;
    } else {
      g_sensors.busVoltageV = NAN;
      g_sensors.currentA = NAN;
      g_sensors.powerW = NAN;
      g_sensors.ina226State = SENSOR_ERROR;
    }
  } else {
    g_sensors.busVoltageV = NAN;
    g_sensors.currentA = NAN;
    g_sensors.powerW = NAN;
    g_sensors.ina226State = SENSOR_ERROR;
  }
#endif

  // 4. Optional Light Intensity (BH1750)
#if ENABLE_BH1750
  if (g_bh1750Present &&
      Wire.requestFrom(static_cast<uint8_t>(BH1750_I2C_ADDR), static_cast<uint8_t>(2)) == 2) {
    const uint16_t rawLux = (static_cast<uint16_t>(Wire.read()) << 8) | Wire.read();
    g_sensors.lightLux = static_cast<float>(rawLux) / 1.2f;
    g_sensors.lightState = SENSOR_OK;
  } else {
    g_sensors.lightLux = NAN;
    g_sensors.lightState = SENSOR_ERROR;
  }
#endif
}

const char* aggregateSensorStatus() {
  bool anyOk = false;
  bool anyErr = false;

  const SensorState states[] = {
    g_sensors.ambientState,
    g_sensors.ds18b20State,
    g_sensors.ina226State,
    g_sensors.lightState
  };
  for (size_t i = 0; i < 4; i++) {
    if (states[i] == SENSOR_OK) anyOk = true;
    else if (states[i] == SENSOR_ERROR) anyErr = true;
  }
  if (anyOk && !anyErr) return "OK";
  if (anyOk && anyErr)  return "PARTIAL";
  return "ERROR";
}

bool hasAnyValidSensorReading() {
  return g_sensors.ambientState == SENSOR_OK ||
         g_sensors.ds18b20State == SENSOR_OK ||
         g_sensors.ina226State == SENSOR_OK ||
         g_sensors.lightState == SENSOR_OK;
}

// ============================================================================
// 4. WI-FI MANAGEMENT
// ============================================================================

void initWifi() {
  WiFi.mode(WIFI_STA);
  WiFi.setAutoReconnect(true);

  if (!hasWifiConfig()) {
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
    Serial.print(F("[WiFi] Connected. IP: "));
    Serial.print(WiFi.localIP());
    Serial.print(F(" | RSSI: "));
    Serial.print(WiFi.RSSI());
    Serial.println(F(" dBm"));
    syncNtpClock();
  } else {
    g_wifiWasConnected = false;
    Serial.println(F("[WiFi] Initial connect timed out. Retrying in background."));
  }
}

void maintainWifi() {
  const unsigned long now = millis();
  const bool connected = (WiFi.status() == WL_CONNECTED);

  if (connected && !g_wifiWasConnected) {
    g_wifiWasConnected = true;
    Serial.print(F("[WiFi] Reconnected. IP: "));
    Serial.println(WiFi.localIP());
    syncNtpClock();
  } else if (!connected && g_wifiWasConnected) {
    g_wifiWasConnected = false;
    Serial.println(F("[WiFi] Disconnected. Reconnecting in background..."));
  }

  if (!connected && hasWifiConfig() &&
      (now - g_lastWifiCheckMs >= WIFI_RECONNECT_INTERVAL_MS)) {
    g_lastWifiCheckMs = now;
    WiFi.disconnect(false);
    WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  }
}

// ============================================================================
// 5. FIREBASE AUTHENTICATION, REAL-TIME TELEMETRY & GENUINE HEARTBEAT
// ============================================================================

bool authenticateFirebase() {
  if (!hasFirebaseConfig() || WiFi.status() != WL_CONNECTED) return false;
  const unsigned long now = millis();
  if (now < g_fbAuth.nextRetryAtMs) return false;

  WiFiClientSecure client;
  client.setInsecure(); // Replace with Google Trust Services Root CA PEM for strict pinning
  HTTPClient https;
  https.setTimeout(8000);

  // 1. Try refresh token first if available
  if (g_fbAuth.refreshToken.length() > 0) {
    String refreshUrl = "https://securetoken.googleapis.com/v1/token?key=" +
                        String(FIREBASE_WEB_API_KEY);
    if (https.begin(client, refreshUrl)) {
      https.addHeader("Content-Type", "application/json");
      String body = "{\"grant_type\":\"refresh_token\",\"refresh_token\":\"" +
                    g_fbAuth.refreshToken + "\"}";
      int code = https.POST(body);
      String resp = https.getString();
      https.end();
      if (code == 200) {
        String idTok = extractJsonStringField(resp, "id_token");
        String refTok = extractJsonStringField(resp, "refresh_token");
        if (idTok.length() > 0) {
          g_fbAuth.idToken = idTok;
          if (refTok.length() > 0) g_fbAuth.refreshToken = refTok;
          g_fbAuth.tokenIssuedMs = millis();
          g_fbAuth.authenticated = true;
          g_fbAuth.retryBackoffMs = AUTH_RETRY_BACKOFF_MIN_MS;
          Serial.println(F("[FirebaseAuth] Refreshed ID token (HTTP 200)."));
          return true;
        }
      }
    }
  }

  // 2. Optional custom-token exchange via Cloud Function
  if (strlen(FIREBASE_AUTH_FUNCTION_URL) > 0 && strlen(FIREBASE_DEVICE_SECRET) > 0) {
    if (https.begin(client, String(FIREBASE_AUTH_FUNCTION_URL))) {
      https.addHeader("Content-Type", "application/json");
      String reqBody = "{\"deviceId\":\"" + String(DEVICE_ID) +
                       "\",\"deviceSecret\":\"" + String(FIREBASE_DEVICE_SECRET) + "\"}";
      int fnCode = https.POST(reqBody);
      String fnResp = https.getString();
      https.end();
      if (fnCode == 200) {
        String customTok = extractJsonStringField(fnResp, "customToken");
        if (customTok.length() > 0) {
          String exchangeUrl =
              "https://identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key=" +
              String(FIREBASE_WEB_API_KEY);
          if (https.begin(client, exchangeUrl)) {
            https.addHeader("Content-Type", "application/json");
            String exBody = "{\"token\":\"" + customTok + "\",\"returnSecureToken\":true}";
            int exCode = https.POST(exBody);
            String exResp = https.getString();
            https.end();
            if (exCode == 200) {
              g_fbAuth.idToken = extractJsonStringField(exResp, "idToken");
              g_fbAuth.refreshToken = extractJsonStringField(exResp, "refreshToken");
              g_fbAuth.tokenIssuedMs = millis();
              g_fbAuth.authenticated = g_fbAuth.idToken.length() > 0;
              g_fbAuth.retryBackoffMs = AUTH_RETRY_BACKOFF_MIN_MS;
              Serial.println(F("[FirebaseAuth] Custom-token sign-in succeeded (HTTP 200)."));
              return g_fbAuth.authenticated;
            }
          }
        }
      } else {
        Serial.printf("[FirebaseAuth] Custom-token endpoint HTTP %d\n", fnCode);
      }
    }
  }

  // 3. Dedicated device email/password sign-in
  if (!isPlaceholder(FIREBASE_DEVICE_EMAIL, "YOUR_")) {
    String signInUrl =
        "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=" +
        String(FIREBASE_WEB_API_KEY);
    if (https.begin(client, signInUrl)) {
      https.addHeader("Content-Type", "application/json");
      String body = "{\"email\":\"" + String(FIREBASE_DEVICE_EMAIL) +
                    "\",\"password\":\"" + String(FIREBASE_DEVICE_PASSWORD) +
                    "\",\"returnSecureToken\":true}";
      int code = https.POST(body);
      String resp = https.getString();
      https.end();
      if (code == 200) {
        g_fbAuth.idToken = extractJsonStringField(resp, "idToken");
        g_fbAuth.refreshToken = extractJsonStringField(resp, "refreshToken");
        g_fbAuth.tokenIssuedMs = millis();
        g_fbAuth.authenticated = g_fbAuth.idToken.length() > 0;
        g_fbAuth.retryBackoffMs = AUTH_RETRY_BACKOFF_MIN_MS;
        Serial.println(F("[FirebaseAuth] Device sign-in succeeded (HTTP 200)."));
        return g_fbAuth.authenticated;
      } else {
        Serial.printf("[FirebaseAuth] Sign-in failed (HTTP %d): %s\n", code, resp.c_str());
      }
    }
  }

  g_fbAuth.authenticated = false;
  g_fbAuth.nextRetryAtMs = millis() + g_fbAuth.retryBackoffMs;
  g_fbAuth.retryBackoffMs = min(g_fbAuth.retryBackoffMs * 2UL, AUTH_RETRY_BACKOFF_MAX_MS);
  return false;
}

bool ensureFirebaseToken() {
  if (!g_fbAuth.authenticated || g_fbAuth.idToken.length() == 0) {
    return authenticateFirebase();
  }
  if ((millis() - g_fbAuth.tokenIssuedMs) >= g_fbAuth.tokenLifetimeMs) {
    return authenticateFirebase();
  }
  return true;
}

String buildFirebaseTelemetryJson(const String& utcIso, int64_t epochMs) {
  String json = "{";
  json += "\"device_id\":\"" + String(DEVICE_ID) + "\",";
  json += "\"sensorStatus\":\"" + String(aggregateSensorStatus()) + "\",";
  json += "\"wifiStatus\":\"CONNECTED\",";
  json += "\"rssi_dbm\":" + String(WiFi.RSSI()) + ",";
  json += "\"sampleTimeMs\":" + String(g_sensors.sampleTimeMs) + ",";

#if ENABLE_SHT31 || ENABLE_DHT11
  json += "\"sht31Status\":\"" + String(sensorStateCode(g_sensors.ambientState)) + "\",";
  if (g_sensors.ambientState == SENSOR_OK) {
    json += "\"ambientTemp\":" + String(g_sensors.ambientTempC, 2) + ",";
    json += "\"ambient_temperature\":" + String(g_sensors.ambientTempC, 2) + ",";
    json += "\"humidity\":" + String(g_sensors.humidityPct, 2) + ",";
  }
#endif

#if ENABLE_DS18B20
  json += "\"ds18b20Status\":\"" + String(sensorStateCode(g_sensors.ds18b20State)) + "\",";
  if (g_sensors.ds18b20State == SENSOR_OK) {
    json += "\"panelTemp\":" + String(g_sensors.panelTempC, 2) + ",";
    json += "\"panel_temperature\":" + String(g_sensors.panelTempC, 2) + ",";
  }
#endif

#if ENABLE_INA226
  json += "\"currentStatus\":\"" + String(sensorStateCode(g_sensors.ina226State)) + "\",";
  if (g_sensors.ina226State == SENSOR_OK) {
    json += "\"voltage_v\":" + String(g_sensors.busVoltageV, 3) + ",";
    json += "\"current_a\":" + String(g_sensors.currentA, 6) + ",";
    json += "\"current\":" + String(g_sensors.currentA, 6) + ",";
    json += "\"power_w\":" + String(g_sensors.powerW, 3) + ",";
  }
#endif

#if ENABLE_BH1750
  if (g_sensors.lightState == SENSOR_OK) {
    json += "\"light_intensity\":" + String(g_sensors.lightLux, 1) + ",";
  }
#endif

  json += "\"timestamp\":\"" + utcIso + "\",";
  json += "\"received_at\":\"" + utcIso + "\",";
  json += "\"last_seen\":\"" + utcIso + "\",";
  json += "\"timestamp_ms\":" + String(static_cast<long long>(epochMs));
  json += "}";
  return json;
}

int firebaseSendJson(const char* method, const String& dbPath, const String& jsonBody) {
  WiFiClientSecure client;
  client.setInsecure();
  HTTPClient https;
  https.setTimeout(7000);

  String url = String(FIREBASE_DATABASE_URL) + dbPath + ".json?auth=" + g_fbAuth.idToken;
  if (!https.begin(client, url)) return -1;
  https.addHeader("Content-Type", "application/json");
  int code = https.sendRequest(method, jsonBody);
  if (code < 200 || code >= 300) {
    String errResp = https.getString();
    Serial.printf("[Firebase] %s %s failed -> HTTP %d: %s\n",
                  method, dbPath.c_str(), code, errResp.c_str());
  }
  https.end();

  if (code == 401 || code == 403) {
    g_fbAuth.authenticated = false;
    g_fbAuth.idToken = "";
  }
  return code;
}

void publishFirebaseTelemetryAndHeartbeat() {
  const unsigned long now = millis();
  if (now - g_lastFirebaseTelemetryMs < FIREBASE_TELEMETRY_MS) return;
  g_lastFirebaseTelemetryMs = now;

  // Never mark online when Wi-Fi or Firebase Auth or UTC clock is unavailable.
  if (WiFi.status() != WL_CONNECTED || !hasFirebaseConfig()) return;

  String utcIso;
  int64_t epochMs = 0;
  if (!getUtcIso8601(utcIso, epochMs)) {
    syncNtpClock();
    if (!getUtcIso8601(utcIso, epochMs)) {
      Serial.println(F("[Firebase] Deferring publish until SNTP UTC clock syncs."));
      return;
    }
  }

  if (!ensureFirebaseToken()) return;

  const String deviceBase = "/devices/" + String(DEVICE_ID);
  bool writeConfirmed = false;

  // 1. Write real-time telemetry to /devices/SOLAR_001/latest when valid sensor data exists
  if (hasAnyValidSensorReading()) {
    String latestJson = buildFirebaseTelemetryJson(utcIso, epochMs);
    int latestCode = firebaseSendJson("PUT", deviceBase + "/latest", latestJson);
    if (latestCode >= 200 && latestCode < 300) {
      writeConfirmed = true;
      Serial.printf("[Firebase] PUT %s/latest -> HTTP %d (%s)\n",
                    deviceBase.c_str(), latestCode, utcIso.c_str());
    }

    // 2. Periodically append historical record to /history/SOLAR_001 (every 60s)
    if (writeConfirmed &&
        (g_lastFirebaseHistoryMs == 0UL ||
         (now - g_lastFirebaseHistoryMs >= FIREBASE_HISTORY_MS))) {
      int histCode = firebaseSendJson("POST", "/history/" + String(DEVICE_ID), latestJson);
      if (histCode >= 200 && histCode < 300) {
        g_lastFirebaseHistoryMs = now;
        Serial.printf("[Firebase] POST /history/%s -> HTTP %d\n", DEVICE_ID, histCode);
      }
    }
  }

  // 3. Genuine Heartbeat: update /devices/SOLAR_001/metadata/last_seen ONLY after
  //    a confirmed authenticated Firebase operation succeeds (or direct authenticated
  //    metadata PATCH if sensors are warming up).
  String metaPatch = "{";
  metaPatch += "\"device_id\":\"" + String(DEVICE_ID) + "\",";
  metaPatch += "\"name\":\"" + String(DEVICE_NAME) + "\",";
  metaPatch += "\"array_zone\":\"" + String(ARRAY_ZONE) + "\",";
  metaPatch += "\"firmware_version\":\"" + String(FIRMWARE_VERSION) + "\",";
  metaPatch += "\"local_ip\":\"" + WiFi.localIP().toString() + "\",";
  metaPatch += "\"rssi_dbm\":" + String(WiFi.RSSI()) + ",";
  metaPatch += "\"last_seen\":\"" + utcIso + "\"";
  metaPatch += "}";

  if (writeConfirmed || !hasAnyValidSensorReading()) {
    int hbCode = firebaseSendJson("PATCH", deviceBase + "/metadata", metaPatch);
    if (hbCode >= 200 && hbCode < 300) {
      g_lastHeartbeatUtc = utcIso;
      Serial.printf("[Heartbeat] PATCH %s/metadata (last_seen=%s) -> HTTP %d\n",
                    deviceBase.c_str(), utcIso.c_str(), hbCode);
    }
  }
}

// ============================================================================
// 6. LOCAL LAN HTTP FALLBACK (/health & /api/sensors)
// ============================================================================

void handleHealth() {
  String json = "{";
  json += "\"status\":\"online\",";
  json += "\"device_id\":\"" + String(DEVICE_ID) + "\",";
  json += "\"device\":\"" + String(DEVICE_NAME) + "\",";
  json += "\"firebase_authenticated\":" + String(g_fbAuth.authenticated ? "true" : "false") + ",";
  json += "\"last_heartbeat_utc\":\"" + g_lastHeartbeatUtc + "\"";
  json += "}";
  server.send(200, "application/json", json);
}

void handleSensors() {
  String json = "{";
  json += "\"device_id\":\"" + String(DEVICE_ID) + "\",";
  json += "\"device\":\"" + String(DEVICE_NAME) + "\",";
  json += "\"sensor_status\":\"" + String(aggregateSensorStatus()) + "\",";

  if (g_sensors.ambientState == SENSOR_OK) {
    json += "\"ambient_temperature\":" + String(g_sensors.ambientTempC, 2) + ",";
    json += "\"humidity\":" + String(g_sensors.humidityPct, 2) + ",";
  } else {
    json += "\"ambient_temperature\":null,";
    json += "\"humidity\":null,";
  }

  if (g_sensors.ds18b20State == SENSOR_OK) {
    json += "\"panel_temperature\":" + String(g_sensors.panelTempC, 2) + ",";
  }
  if (g_sensors.ina226State == SENSOR_OK) {
    json += "\"voltage_v\":" + String(g_sensors.busVoltageV, 3) + ",";
    json += "\"current_a\":" + String(g_sensors.currentA, 6) + ",";
    json += "\"power_w\":" + String(g_sensors.powerW, 3) + ",";
  }
  if (g_sensors.lightState == SENSOR_OK) {
    json += "\"light_intensity\":" + String(g_sensors.lightLux, 1) + ",";
  }

  json += "\"temperature_unit\":\"C\",";
  json += "\"humidity_unit\":\"percent\"";
  json += "}";
  server.send(200, "application/json", json);
}

void initHttpServer() {
  server.on("/health", HTTP_GET, handleHealth);
  server.on("/api/sensors", HTTP_GET, handleSensors);
  server.onNotFound([]() {
    server.send(404, "application/json",
                "{\"error\":\"Not found\",\"endpoints\":[\"/health\",\"/api/sensors\"]}");
  });
  server.begin();
  Serial.printf("[HTTP] Local fallback server listening on port %d\n", HTTP_SERVER_PORT);
}

// ============================================================================
// 7. ARDUINO SETUP & MAIN LOOP
// ============================================================================

void updateSensors(bool forceImmediate = false) {
  const unsigned long now = millis();
  if (!forceImmediate && (now - g_lastSensorPollMs < SENSOR_READ_INTERVAL_MS)) {
    return;
  }
  g_lastSensorPollMs = now;
  readAllSensors();
}

void setup() {
  Serial.begin(SERIAL_BAUD_RATE);
  delay(400);
  Serial.println();
  Serial.println(F("================================================="));
  Serial.println(F("PRISTINE HELIO - ESP32-S3 Firebase Telemetry Node"));
  Serial.print(F("Device ID: "));
  Serial.println(F(DEVICE_ID));
  Serial.println(F("================================================="));

  initSensors();
  initWifi();
  initHttpServer();

  delay(1000);
  updateSensors(true);
}

void loop() {
  maintainWifi();
  server.handleClient();
  updateSensors(false);
  publishFirebaseTelemetryAndHeartbeat();
}
