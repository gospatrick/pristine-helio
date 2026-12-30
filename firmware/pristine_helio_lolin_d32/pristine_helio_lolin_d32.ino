/*
 * Pristine Helio - WEMOS LOLIN D32 (ESP32-D0WD-V3) Firebase Firmware
 * ------------------------------------------------------------------
 * Replacement controller firmware for SOLAR_001:
 *   WEMOS LOLIN D32 -> Wi-Fi -> Firebase Auth -> Firebase Realtime Database
 *
 * Verified Runtime Identity:
 *   1. Reads factory eFuse Wi-Fi MAC via esp_read_mac(ESP_MAC_WIFI_STA)
 *   2. Initializes WiFi.mode(WIFI_STA) and reads runtime WiFi.macAddress()
 *   3. Rejects invalid MACs (00:00:00:00:00:00, FF:FF:FF:FF:FF:FF, multicast)
 *   4. Blocks Firebase registration/publishing if runtime station MAC is invalid
 *      (or mismatches EXPECTED_FACTORY_MAC when STRICT_MAC_MATCH == 1)
 *
 * Firebase Paths (pristine-helio-retrofit):
 *   - Real-time telemetry : PUT   /devices/SOLAR_001/latest.json
 *   - Genuine heartbeat   : PATCH /devices/SOLAR_001/metadata.json
 *                           (updates last_seen UTC + verified hardware_mac ONLY
 *                            after a confirmed HTTP 2xx Firebase operation)
 *   - Historical records  : POST  /history/SOLAR_001.json (every 60s)
 *   - Local LAN fallback  : GET   /health, GET /api/sensors (port 80)
 *
 * WEMOS LOLIN D32 Safe Pinout:
 *   - I2C SDA / SCL : GPIO 21 / GPIO 22  (SHT31 0x44, INA226 0x40, opt. BH1750 0x23)
 *   - DS18B20       : GPIO 4             (1-Wire panel surface temperature probe)
 *   - LiPo VBAT ADC : GPIO 35            (onboard 100k/100k 2:1 divider, ADC1_CH7)
 *   - Status LED    : GPIO 5             (active LOW onboard LED)
 *   - Optional DHT11: GPIO 16
 *
 * Arduino IDE Settings:
 *   - Board  : WEMOS LOLIN D32  (ESP32 Arduino Core 2.x or 3.x)
 *   - Speed  : 115200 baud Serial Monitor
 *   - Libs   : Adafruit SHT31 Library, OneWire, DallasTemperature
 *              (plus DHT sensor library + Adafruit Unified Sensor if ENABLE_DHT11 == 1)
 */

#include <Arduino.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include <WebServer.h>
#include <Wire.h>
#include <time.h>
#include <math.h>
#include <esp_idf_version.h>

#if ESP_IDF_VERSION_MAJOR >= 5
#include <esp_mac.h>
#else
#include <esp_system.h>
#endif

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
// 1. HARDWARE IDENTITY, SENSOR & FIREBASE AUTH STATE
// ============================================================================

enum SensorState {
  SENSOR_INITIALIZING = 0,
  SENSOR_OK,
  SENSOR_ERROR,
  SENSOR_DISABLED
};

struct HardwareIdentity {
  String chipModel;
  int chipRevision;
  esp_err_t efuseReadStatus;
  String factoryMac;
  String stationMac;
  bool factoryMacValid;
  bool stationMacValid;
  bool factoryMatchesStation;
  bool authorizedToPublish;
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

  float batteryVoltageV;
  float batteryPercent;
  SensorState batteryState;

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

static HardwareIdentity g_hw = {
  "", 0, ESP_FAIL, "", "", false, false, false, false
};

static SensorSnapshot g_sensors = {
  NAN, NAN, SENSOR_INITIALIZING,
  NAN, SENSOR_INITIALIZING,
  NAN, NAN, NAN, SENSOR_INITIALIZING,
  NAN, NAN, SENSOR_DISABLED,
  NAN, SENSOR_DISABLED,
  0UL
};

static FirebaseAuthState g_fbAuth = {
  "", "", 0UL, 3300000UL, 0UL, AUTH_RETRY_BACKOFF_MIN_MS, false
};

static unsigned long g_lastSensorPollMs = 0UL;
static unsigned long g_lastWifiCheckMs = 0UL;
static unsigned long g_lastFirebaseTelemetryMs = 0UL;
static unsigned long g_lastFirebaseHeartbeatMs = 0UL;
static unsigned long g_lastFirebaseHistoryMs = 0UL;
static unsigned long g_quotaBackoffUntilMs = 0UL;
static unsigned long g_quotaBackoffMs = QUOTA_BACKOFF_MIN_MS;
static bool g_hasLastUploaded = false;
static SensorSnapshot g_lastUploaded = {
  NAN, NAN, SENSOR_INITIALIZING,
  NAN, SENSOR_INITIALIZING,
  NAN, NAN, NAN, SENSOR_INITIALIZING,
  NAN, NAN, SENSOR_DISABLED,
  NAN, SENSOR_DISABLED,
  0UL
};
static bool g_wifiWasConnected = false;
static bool g_ntpSynced = false;
static String g_lastHeartbeatUtc = "";
static int g_lastWriteHttpCode = 0;

bool differsByDeadband(float a, float b, float threshold) {
  if (isnan(a) && isnan(b)) return false;
  if (isnan(a) != isnan(b)) return true;
  return fabsf(a - b) >= threshold;
}

bool hasMeaningfulSensorChange(const SensorSnapshot& curr) {
  if (!g_hasLastUploaded) return true;
  if (curr.ambientState != g_lastUploaded.ambientState ||
      curr.ds18b20State != g_lastUploaded.ds18b20State ||
      curr.ina226State != g_lastUploaded.ina226State ||
      curr.batteryState != g_lastUploaded.batteryState ||
      curr.lightState != g_lastUploaded.lightState) {
    return true;
  }
  return differsByDeadband(curr.ambientTempC, g_lastUploaded.ambientTempC, DEADBAND_TEMP_C) ||
         differsByDeadband(curr.humidityPct, g_lastUploaded.humidityPct, DEADBAND_HUMIDITY_PCT) ||
         differsByDeadband(curr.panelTempC, g_lastUploaded.panelTempC, DEADBAND_TEMP_C) ||
         differsByDeadband(curr.busVoltageV, g_lastUploaded.busVoltageV, DEADBAND_VOLTAGE_V) ||
         differsByDeadband(curr.currentA, g_lastUploaded.currentA, DEADBAND_CURRENT_A) ||
         differsByDeadband(curr.batteryVoltageV, g_lastUploaded.batteryVoltageV, DEADBAND_VBAT_V) ||
         differsByDeadband(curr.lightLux, g_lastUploaded.lightLux, 5.0f);
}

// ============================================================================
// 2. MAC ADDRESS VALIDATION & RUNTIME HARDWARE VERIFICATION
// ============================================================================

String formatMacBytes(const uint8_t mac[6]) {
  char buf[18];
  snprintf(buf, sizeof(buf), "%02X:%02X:%02X:%02X:%02X:%02X",
           mac[0], mac[1], mac[2], mac[3], mac[4], mac[5]);
  return String(buf);
}

bool isValidMacAddress(const String& raw) {
  String mac = raw;
  mac.trim();
  mac.toUpperCase();
  if (mac.length() != 17) return false;
  if (mac == "00:00:00:00:00:00" || mac == "FF:FF:FF:FF:FF:FF") return false;

  uint8_t octets[6] = {0};
  for (int i = 0; i < 6; i++) {
    const int pos = i * 3;
    if (i < 5 && mac.charAt(pos + 2) != ':') return false;
    char hi = mac.charAt(pos);
    char lo = mac.charAt(pos + 1);
    auto hexVal = [](char c) -> int {
      if (c >= '0' && c <= '9') return c - '0';
      if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
      return -1;
    };
    int vHi = hexVal(hi);
    int vLo = hexVal(lo);
    if (vHi < 0 || vLo < 0) return false;
    octets[i] = static_cast<uint8_t>((vHi << 4) | vLo);
  }

  // Reject multicast MAC addresses (LSB of first octet == 1)
  if ((octets[0] & 0x01) != 0) return false;
  return true;
}

void verifyHardwareMac() {
  g_hw.chipModel = String(ESP.getChipModel());
  g_hw.chipRevision = ESP.getChipRevision();

  // 1. Read factory eFuse Wi-Fi STA MAC
  uint8_t factoryBytes[6] = {0};
  g_hw.efuseReadStatus = esp_read_mac(factoryBytes, ESP_MAC_WIFI_STA);
  if (g_hw.efuseReadStatus == ESP_OK) {
    g_hw.factoryMac = formatMacBytes(factoryBytes);
    g_hw.factoryMacValid = isValidMacAddress(g_hw.factoryMac);
  } else {
    g_hw.factoryMac = "00:00:00:00:00:00";
    g_hw.factoryMacValid = false;
  }

  // 2. Activate WIFI_STA interface and read runtime Wi-Fi station MAC
  WiFi.mode(WIFI_STA);
  delay(50);
  g_hw.stationMac = WiFi.macAddress();
  g_hw.stationMac.trim();
  g_hw.stationMac.toUpperCase();
  g_hw.stationMacValid = isValidMacAddress(g_hw.stationMac);

  g_hw.factoryMatchesStation =
      g_hw.factoryMacValid &&
      g_hw.stationMacValid &&
      (g_hw.factoryMac == g_hw.stationMac);

  bool strictOk = true;
#if STRICT_MAC_MATCH
  strictOk = g_hw.stationMac == String(EXPECTED_FACTORY_MAC);
#endif

  g_hw.authorizedToPublish = g_hw.stationMacValid && strictOk;

  Serial.println(F("-------------------------------------------------"));
  Serial.printf("Board Model      : %s\n", BOARD_MODEL);
  Serial.printf("Chip Model       : %s (rev %d)\n", g_hw.chipModel.c_str(), g_hw.chipRevision);
  Serial.printf("eFuse MAC Status : %d (%s)\n",
                static_cast<int>(g_hw.efuseReadStatus),
                g_hw.efuseReadStatus == ESP_OK ? "OK" : "FAILED");
  Serial.printf("Factory Wi-Fi MAC: %s (valid=%s)\n",
                g_hw.factoryMac.c_str(), g_hw.factoryMacValid ? "true" : "false");
  Serial.printf("Runtime STA MAC  : %s (valid=%s)\n",
                g_hw.stationMac.c_str(), g_hw.stationMacValid ? "true" : "false");
  Serial.printf("Expected Ref MAC : %s\n", EXPECTED_FACTORY_MAC);

  if (!g_hw.stationMacValid) {
    Serial.println(F("[MAC] ERROR: Invalid runtime Wi-Fi station MAC! Firebase publish BLOCKED."));
  } else if (!g_hw.factoryMatchesStation) {
    Serial.println(F("[MAC] NOTICE: Runtime STA MAC differs from factory eFuse MAC (custom MAC active)."));
  } else {
    Serial.println(F("[MAC] Verified: Runtime Wi-Fi station MAC matches factory MAC."));
  }

  if (!strictOk) {
    Serial.println(F("[MAC] ERROR: STRICT_MAC_MATCH rejected station MAC mismatch. Firebase publish BLOCKED."));
  }
  Serial.println(F("-------------------------------------------------"));
}

// ============================================================================
// 3. HELPERS & UTC CLOCK (SNTP)
// ============================================================================

void setStatusLed(bool on) {
  // LOLIN D32 onboard blue LED on GPIO 5 is active LOW
  digitalWrite(STATUS_LED_PIN, on ? LOW : HIGH);
}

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
// 4. SENSOR DRIVERS (SHT31, DS18B20, INA226, LOLIN D32 VBAT, OPT. BH1750/DHT11)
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
  Serial.printf("[I2C] Initialized on LOLIN D32 SDA=GPIO%d, SCL=GPIO%d\n",
                I2C_SDA_PIN, I2C_SCL_PIN);

#if ENABLE_SHT31
  g_sht31Initialized = sht31.begin(SHT31_I2C_ADDR);
  g_sensors.ambientState = g_sht31Initialized ? SENSOR_INITIALIZING : SENSOR_ERROR;
  Serial.println(g_sht31Initialized
      ? F("[Sensor] SHT31 initialized on I2C 0x44")
      : F("[Sensor] SHT31 not detected at 0x44"));
#elif ENABLE_DHT11
  dht.begin();
  g_sensors.ambientState = SENSOR_INITIALIZING;
  Serial.printf("[Sensor] DHT11 initialized on GPIO %d\n", DHT_PIN);
#else
  g_sensors.ambientState = SENSOR_DISABLED;
#endif

#if ENABLE_DS18B20
  ds18b20.begin();
  g_ds18b20Initialized = ds18b20.getDeviceCount() > 0;
  g_sensors.ds18b20State = g_ds18b20Initialized ? SENSOR_INITIALIZING : SENSOR_ERROR;
  Serial.printf("[Sensor] DS18B20 on GPIO %d -> %s\n",
                DS18B20_ONEWIRE_PIN,
                g_ds18b20Initialized ? "DETECTED" : "NOT DETECTED");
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

#if ENABLE_VBAT_MONITOR
  analogReadResolution(12);
  analogSetPinAttenuation(LOLIN_D32_VBAT_PIN, ADC_11db);
  g_sensors.batteryState = SENSOR_INITIALIZING;
  Serial.printf("[Sensor] LOLIN D32 VBAT monitor enabled on GPIO %d\n", LOLIN_D32_VBAT_PIN);
#else
  g_sensors.batteryState = SENSOR_DISABLED;
#endif

#if ENABLE_BH1750
  g_bh1750Present = i2cDevicePresent(BH1750_I2C_ADDR);
  if (g_bh1750Present) {
    Wire.beginTransmission(BH1750_I2C_ADDR);
    Wire.write(0x10);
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

  // 1. Ambient Temperature & Humidity (SHT31 or optional DHT11)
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

  // 4. Onboard LOLIN D32 LiPo Battery Divider (GPIO 35)
#if ENABLE_VBAT_MONITOR
  uint32_t mv = analogReadMilliVolts(LOLIN_D32_VBAT_PIN);
  float vbat = (static_cast<float>(mv) / 1000.0f) * VBAT_DIVIDER_RATIO;
  if (isfinite(vbat) && vbat >= VBAT_MIN_PRESENT_V && vbat <= VBAT_MAX_PRESENT_V) {
    g_sensors.batteryVoltageV = vbat;
    float soc = ((vbat - 3.20f) / (4.20f - 3.20f)) * 100.0f;
    g_sensors.batteryPercent = constrain(soc, 0.0f, 100.0f);
    g_sensors.batteryState = SENSOR_OK;
  } else {
    // No LiPo connected (floating/USB-only) -> omit instead of fabricating
    g_sensors.batteryVoltageV = NAN;
    g_sensors.batteryPercent = NAN;
    g_sensors.batteryState = SENSOR_DISABLED;
  }
#endif

  // 5. Optional Light Intensity (BH1750)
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
         g_sensors.lightState == SENSOR_OK ||
         g_sensors.batteryState == SENSOR_OK;
}

// ============================================================================
// 5. WI-FI MANAGEMENT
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
    Serial.printf("[WiFi] Connected | IP=%s | RSSI=%d dBm | STA MAC=%s\n",
                  WiFi.localIP().toString().c_str(),
                  WiFi.RSSI(),
                  g_hw.stationMac.c_str());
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
    Serial.printf("[WiFi] Reconnected | IP=%s | RSSI=%d dBm\n",
                  WiFi.localIP().toString().c_str(), WiFi.RSSI());
    syncNtpClock();
  } else if (!connected && g_wifiWasConnected) {
    g_wifiWasConnected = false;
    setStatusLed(false);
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
// 6. FIREBASE AUTHENTICATION, REAL-TIME TELEMETRY & GENUINE HEARTBEAT
// ============================================================================

bool authenticateFirebase() {
  if (!hasFirebaseConfig() || WiFi.status() != WL_CONNECTED || !g_hw.authorizedToPublish) {
    return false;
  }
  const unsigned long now = millis();
  if (now < g_fbAuth.nextRetryAtMs) return false;

  WiFiClientSecure client;
  client.setInsecure(); // Pin Google Trust Services Root CA PEM for strict TLS
  HTTPClient https;
  https.setTimeout(8000);

  // 1. Refresh existing ID token when available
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
          Serial.println(F("[FirebaseAuth] Token refreshed (HTTP 200)."));
          return true;
        }
      }
    }
  }

  // 2. Optional Cloud Function custom-token authentication
  if (strlen(FIREBASE_AUTH_FUNCTION_URL) > 0 && strlen(FIREBASE_DEVICE_SECRET) > 0) {
    if (https.begin(client, String(FIREBASE_AUTH_FUNCTION_URL))) {
      https.addHeader("Content-Type", "application/json");
      String reqBody = "{\"deviceId\":\"" + String(DEVICE_ID) +
                       "\",\"hardwareMac\":\"" + g_hw.stationMac +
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
              Serial.println(F("[FirebaseAuth] Custom-token auth succeeded (HTTP 200)."));
              return g_fbAuth.authenticated;
            }
          }
        }
      } else {
        Serial.printf("[FirebaseAuth] Custom-token HTTP %d\n", fnCode);
      }
    }
  }

  // 3. Dedicated Firebase Auth device email/password sign-in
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

String buildFirebaseTelemetryJson(const String& utcIso) {
  // Compact canonical payload optimized for Firebase Spark free-tier bandwidth
  // (no duplicate alias keys; disconnected sensors omitted).
  String json = "{";
  json += "\"sensorStatus\":\"" + String(aggregateSensorStatus()) + "\",";
  json += "\"rssi_dbm\":" + String(WiFi.RSSI()) + ",";

#if ENABLE_SHT31 || ENABLE_DHT11
  json += "\"sht31Status\":\"" + String(sensorStateCode(g_sensors.ambientState)) + "\",";
  if (g_sensors.ambientState == SENSOR_OK) {
    json += "\"ambient_temperature\":" + String(g_sensors.ambientTempC, 2) + ",";
    json += "\"humidity\":" + String(g_sensors.humidityPct, 2) + ",";
  }
#endif

#if ENABLE_DS18B20
  json += "\"ds18b20Status\":\"" + String(sensorStateCode(g_sensors.ds18b20State)) + "\",";
  if (g_sensors.ds18b20State == SENSOR_OK) {
    json += "\"panel_temperature\":" + String(g_sensors.panelTempC, 2) + ",";
  }
#endif

#if ENABLE_INA226
  json += "\"currentStatus\":\"" + String(sensorStateCode(g_sensors.ina226State)) + "\",";
  if (g_sensors.ina226State == SENSOR_OK) {
    json += "\"voltage_v\":" + String(g_sensors.busVoltageV, 3) + ",";
    json += "\"current_a\":" + String(g_sensors.currentA, 4) + ",";
    json += "\"power_w\":" + String(g_sensors.powerW, 3) + ",";
  }
#endif

#if ENABLE_VBAT_MONITOR
  if (g_sensors.batteryState == SENSOR_OK) {
    json += "\"battery_voltage\":" + String(g_sensors.batteryVoltageV, 2) + ",";
    json += "\"battery_percentage\":" + String(g_sensors.batteryPercent, 1) + ",";
  }
#endif

#if ENABLE_BH1750
  if (g_sensors.lightState == SENSOR_OK) {
    json += "\"light_intensity\":" + String(g_sensors.lightLux, 1) + ",";
  }
#endif

  json += "\"timestamp\":\"" + utcIso + "\"";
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
  g_lastWriteHttpCode = code;
  if (code < 200 || code >= 300) {
    String errResp = https.getString();
    Serial.printf("[Firebase] %s %s FAILED -> HTTP %d: %s\n",
                  method, dbPath.c_str(), code, errResp.c_str());
  }
  https.end();

  if (code == 401 || code == 403) {
    g_fbAuth.authenticated = false;
    g_fbAuth.idToken = "";
  } else if (code == 429 || code == 402 || code == 503) {
    // Respect Firebase Spark quota / rate limits with exponential backoff
    g_quotaBackoffUntilMs = millis() + g_quotaBackoffMs;
    Serial.printf("[Firebase] Spark quota/rate limit (HTTP %d) — backing off %lu s\n",
                  code, g_quotaBackoffMs / 1000UL);
    g_quotaBackoffMs = min(g_quotaBackoffMs * 2UL, QUOTA_BACKOFF_MAX_MS);
  } else if (code >= 200 && code < 300) {
    g_quotaBackoffMs = QUOTA_BACKOFF_MIN_MS;
  }
  return code;
}

void publishFirebaseTelemetryAndHeartbeat() {
  const unsigned long now = millis();
  if (now < g_quotaBackoffUntilMs) return;
  if (now - g_lastFirebaseTelemetryMs < FIREBASE_TELEMETRY_MS) return;
  g_lastFirebaseTelemetryMs = now;

  // Enforce verified MAC + Wi-Fi + Firebase Config before any cloud write
  if (!g_hw.authorizedToPublish || WiFi.status() != WL_CONNECTED || !hasFirebaseConfig()) {
    setStatusLed(false);
    return;
  }

  const bool changed = hasMeaningfulSensorChange(g_sensors);
  const bool heartbeatDue = (g_lastFirebaseHeartbeatMs == 0UL) ||
                            ((now - g_lastFirebaseHeartbeatMs) >= FIREBASE_HEARTBEAT_MS);
  // Skip redundant writes on Spark when nothing changed and heartbeat isn't due
  if (!changed && !heartbeatDue) return;

  String utcIso;
  int64_t epochMs = 0;
  if (!getUtcIso8601(utcIso, epochMs)) {
    syncNtpClock();
    if (!getUtcIso8601(utcIso, epochMs)) {
      Serial.println(F("[Firebase] Deferring publish until SNTP UTC clock syncs."));
      setStatusLed(false);
      return;
    }
  }

  if (!ensureFirebaseToken()) {
    setStatusLed(false);
    return;
  }

  const String deviceBase = "/devices/" + String(DEVICE_ID);
  bool writeConfirmed = false;

  // 1. Write compact sensor telemetry to /devices/SOLAR_001/latest only when changed or heartbeat due
  if (hasAnyValidSensorReading()) {
    String latestJson = buildFirebaseTelemetryJson(utcIso);
    int latestCode = firebaseSendJson("PUT", deviceBase + "/latest", latestJson);
    if (latestCode >= 200 && latestCode < 300) {
      writeConfirmed = true;
      g_lastUploaded = g_sensors;
      g_hasLastUploaded = true;
      Serial.printf("[Firebase] PUT %s/latest -> HTTP %d (%s, %u B)\n",
                    deviceBase.c_str(), latestCode, utcIso.c_str(), latestJson.length());
    }

    // 2. Append historical snapshot to /history/SOLAR_001 every 5 minutes (Spark-friendly)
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

  // 3. Genuine Heartbeat & verified hardware identity PATCH on /devices/SOLAR_001/metadata
  //    Sent only when heartbeat window is due (max every 20s) AND after confirmed auth write.
  if (heartbeatDue && (writeConfirmed || !hasAnyValidSensorReading())) {
    String metaPatch = "{";
    metaPatch += "\"device_id\":\"" + String(DEVICE_ID) + "\",";
    metaPatch += "\"board_model\":\"" + String(BOARD_MODEL) + "\",";
    metaPatch += "\"chip_model\":\"" + g_hw.chipModel + "\",";
    metaPatch += "\"chip_revision\":" + String(g_hw.chipRevision) + ",";
    metaPatch += "\"factory_mac\":\"" + g_hw.factoryMac + "\",";
    metaPatch += "\"hardware_mac\":\"" + g_hw.stationMac + "\",";
    metaPatch += "\"station_mac_verified\":true,";
    metaPatch += "\"firmware_version\":\"" + String(FIRMWARE_VERSION) + "\",";
    metaPatch += "\"local_ip\":\"" + WiFi.localIP().toString() + "\",";
    metaPatch += "\"rssi_dbm\":" + String(WiFi.RSSI()) + ",";
    metaPatch += "\"last_seen\":\"" + utcIso + "\"";
    metaPatch += "}";

    int hbCode = firebaseSendJson("PATCH", deviceBase + "/metadata", metaPatch);
    if (hbCode >= 200 && hbCode < 300) {
      g_lastHeartbeatUtc = utcIso;
      g_lastFirebaseHeartbeatMs = now;
      setStatusLed(true);
      Serial.printf("[Heartbeat] PATCH %s/metadata (last_seen=%s, MAC=%s) -> HTTP %d\n",
                    deviceBase.c_str(), utcIso.c_str(), g_hw.stationMac.c_str(), hbCode);
    } else {
      setStatusLed(false);
    }
  } else if (writeConfirmed) {
    setStatusLed(true);
  }
}

// ============================================================================
// 7. LOCAL LAN HTTP FALLBACK (/health & /api/sensors)
// ============================================================================

void handleHealth() {
  String json = "{";
  json += "\"status\":\"online\",";
  json += "\"device_id\":\"" + String(DEVICE_ID) + "\",";
  json += "\"board_model\":\"" + String(BOARD_MODEL) + "\",";
  json += "\"chip_model\":\"" + g_hw.chipModel + "\",";
  json += "\"chip_revision\":" + String(g_hw.chipRevision) + ",";
  json += "\"factory_mac\":\"" + g_hw.factoryMac + "\",";
  json += "\"station_mac\":\"" + g_hw.stationMac + "\",";
  json += "\"station_mac_valid\":" + String(g_hw.stationMacValid ? "true" : "false") + ",";
  json += "\"firebase_authenticated\":" + String(g_fbAuth.authenticated ? "true" : "false") + ",";
  json += "\"last_firebase_http_code\":" + String(g_lastWriteHttpCode) + ",";
  json += "\"last_heartbeat_utc\":\"" + g_lastHeartbeatUtc + "\"";
  json += "}";
  server.send(200, "application/json", json);
}

void handleSensors() {
  String json = "{";
  json += "\"device_id\":\"" + String(DEVICE_ID) + "\",";
  json += "\"board_model\":\"" + String(BOARD_MODEL) + "\",";
  json += "\"hardware_mac\":\"" + g_hw.stationMac + "\",";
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
  if (g_sensors.batteryState == SENSOR_OK) {
    json += "\"battery_voltage\":" + String(g_sensors.batteryVoltageV, 2) + ",";
    json += "\"battery_percentage\":" + String(g_sensors.batteryPercent, 1) + ",";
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
// 8. ARDUINO SETUP & MAIN LOOP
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
  pinMode(STATUS_LED_PIN, OUTPUT);
  setStatusLed(false);

  Serial.begin(SERIAL_BAUD_RATE);
  delay(400);
  Serial.println();
  Serial.println(F("================================================="));
  Serial.println(F("PRISTINE HELIO - WEMOS LOLIN D32 Telemetry Node"));
  Serial.printf("Device ID: %s | Board: %s\n", DEVICE_ID, BOARD_MODEL);
  Serial.println(F("================================================="));

  verifyHardwareMac();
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
