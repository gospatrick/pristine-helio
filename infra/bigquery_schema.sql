-- Pristine Helio BigQuery Schema (Single Shared Table for Historical Telemetry)
-- Daily UTC TIMESTAMP partitioning + clustering by (owner_uid, device_id)

CREATE SCHEMA IF NOT EXISTS pristine_helio
OPTIONS (
  location = "US",
  description = "Pristine Helio production solar monitoring telemetry"
);

CREATE TABLE IF NOT EXISTS pristine_helio.sensor_telemetry (
  event_id            STRING    NOT NULL OPTIONS(description="Deterministic key: {device_id}:{seq}"),
  device_id           STRING    NOT NULL OPTIONS(description="Permanent immutable ESP32-S3 device ID"),
  owner_uid           STRING    OPTIONS(description="Firebase UID of assigned customer at ingest time"),
  seq                 INT64     NOT NULL OPTIONS(description="Monotonic device sequence number"),
  schema_version      STRING    NOT NULL OPTIONS(description="Telemetry payload schema version (e.g. 1.0)"),
  event_timestamp     TIMESTAMP NOT NULL OPTIONS(description="UTC event timestamp reported by device"),
  ingested_at         TIMESTAMP NOT NULL OPTIONS(description="UTC timestamp committed by Cloud Run worker"),
  voltage_v           FLOAT64   OPTIONS(description="Solar array voltage (V); NULL if sensor unconnected"),
  current_a           FLOAT64   OPTIONS(description="Solar array current (A); NULL if sensor unconnected"),
  power_w             FLOAT64   OPTIONS(description="Solar array power (W); NULL if sensor unconnected"),
  temperature         FLOAT64   OPTIONS(description="Ambient temperature (C); NULL if sensor unconnected"),
  humidity            FLOAT64   OPTIONS(description="Relative humidity (%); NULL if sensor unconnected"),
  panel_temperature   FLOAT64   OPTIONS(description="Panel temperature (C); NULL if sensor unconnected"),
  battery_voltage     FLOAT64   OPTIONS(description="Battery voltage (V); NULL if sensor unconnected"),
  battery_current     FLOAT64   OPTIONS(description="Battery current (A); NULL if sensor unconnected"),
  battery_percentage  FLOAT64   OPTIONS(description="Battery SoC (%); NULL if sensor unconnected"),
  daily_energy        FLOAT64   OPTIONS(description="Daily energy (kWh); NULL if sensor unconnected"),
  status              STRING    OPTIONS(description="Device operating status string"),
  rssi_dbm            INT64     OPTIONS(description="Wi-Fi RSSI in dBm"),
  source              STRING    NOT NULL OPTIONS(description="Ingestion transport source (e.g. https_ingest)")
)
PARTITION BY DATE(event_timestamp)
CLUSTER BY owner_uid, device_id
OPTIONS (
  require_partition_filter = false,
  description = "Append-only idempotent historical telemetry via BigQuery Storage Write API"
);
