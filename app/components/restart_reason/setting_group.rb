module RestartReason
  # Translates the environment variables of a service into the groups of
  # settings a user knows from the forms of HELIOS. Every group has a label in
  # the locale files of the component.
  module SettingGroup
    # A numbered variable stands here without its number, for example
    # FORECAST_KWP for FORECAST_0_KWP.
    VARIABLES = {
      # HELIOS closes the metrics of InfluxDB along with opening its port.
      network: %w[APP_HOST FORCE_SSL TRUSTED_PROXY_RANGES INFLUXD_METRICS_DISABLED],
      updates: %w[WATCHTOWER_POLL_INTERVAL WATCHTOWER_SCHEDULE],
      charging: %w[CHARGER_DRY_RUN CHARGER_FORECAST_THRESHOLD CHARGER_INTERVAL CHARGER_PRICE_MAX
                   CHARGER_PRICE_TIME_RANGE],
      interval: %w[FORECAST_INTERVAL POWER_SPLITTER_INTERVAL SENEC_INTERVAL SHELLY_INTERVAL],
      location: %w[FORECAST_LATITUDE FORECAST_LONGITUDE],
      roofs: %w[FORECAST_AZIMUTH FORECAST_CONFIGURATIONS FORECAST_DECLINATION FORECAST_KWP SOLCAST_SITE],
      measurement: %w[INFLUX_MEASUREMENT INFLUX_MEASUREMENT_FORECAST INFLUX_MEASUREMENT_PRICES],
      forecast: %w[FORECAST_DAMPING_EVENING FORECAST_DAMPING_MORNING FORECAST_HORIZON FORECAST_INVERTER
                   FORECAST_PROVIDER FORECAST_SOLAR_APIKEY PVNODE_APIKEY PVNODE_EXTRA_PARAMS PVNODE_PAID
                   PVNODE_REQUEST_LIMIT PVNODE_SITE_ID SOLCAST_APIKEY],
      senec_readings: %w[SENEC_IGNORE],
      senec: %w[SENEC_ADAPTER SENEC_HOST SENEC_LANGUAGE SENEC_PASSWORD SENEC_REQUEST_MODE SENEC_SCHEMA
                SENEC_SYSTEM_ID SENEC_TOTP_URI SENEC_USERNAME SENEC_WALLBOX_POWER_FACTORS],
      shelly_sign: %w[SHELLY_INVERT_POWER],
      shelly: %w[SHELLY_AUTH_KEY SHELLY_CLOUD_SERVER SHELLY_DEVICE_ID SHELLY_HOST SHELLY_PASSWORD],
      tibber: %w[TIBBER_TOKEN],
      mqtt_topics: ConfigSchema::MQTT_MAPPING_FIELDS.map { "MAPPING_#{it.upcase}" },
      mqtt: %w[MQTT_HOST MQTT_PASSWORD MQTT_PORT MQTT_SSL MQTT_USERNAME],
      house_power: %w[INFLUX_EXCLUDE_FROM_HOUSE_POWER],
      influxdb: %w[DOCKER_INFLUXDB_INIT_ADMIN_TOKEN DOCKER_INFLUXDB_INIT_BUCKET DOCKER_INFLUXDB_INIT_ORG
                   DOCKER_INFLUXDB_INIT_PASSWORD INFLUX_BUCKET INFLUX_HOST INFLUX_ORG INFLUX_PORT INFLUX_SCHEMA
                   INFLUX_TOKEN],
      database: %w[DB_HOST DB_PASSWORD DB_USER POSTGRES_PASSWORD REDIS_URL],
      access: %w[ADMIN_PASSWORD FRAME_ANCESTORS LOCKUP_CODEWORD SECRET_KEY_BASE],
      installation_date: %w[INSTALLATION_DATE],
      timezone: %w[TZ],
      country: %w[COUNTRY],
      currency: %w[CURRENCY],
      theme: %w[UI_THEME],
      co2: %w[CO2_EMISSION_FACTOR],
      geocoding: %w[NOMINATIM_URL],
      public_data: %w[ENABLE_FUEL ENABLE_GAS ENABLE_PUBLIC_GRID],
      retention: %w[RETENTION_HOURS],
    }.freeze

    GROUPS = VARIABLES.flat_map { |group, names| names.map { [it, group] } }.to_h.freeze
    private_constant :GROUPS

    # nil for a variable that HELIOS has no form for.
    def self.for(variable)
      GROUPS[variable.sub(/_\d+_/, '_')]
    end
  end
end
