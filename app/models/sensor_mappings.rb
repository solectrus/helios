# Derives InfluxDB measurement:field mappings from sensor configuration
class SensorMappings
  # Sources whose measurement+field are fixed by the collector configuration
  # rather than chosen per-sensor.
  FIXED_SOURCES = %w[senec forecast tibber].freeze

  # What a fixed-source collector writes into when nothing tells it otherwise.
  # Each name is the compiled-in default of the collector itself, capital F
  # included (see Import::ConfigurationImporter::ForecastExtractor#measurement
  # for the source it is taken from).
  DEFAULT_MEASUREMENTS = {
    'senec' => 'SENEC',
    'forecast' => 'Forecast',
    'tibber' => 'Prices',
  }.freeze

  # Collectors that own their measurement alone. Nothing else may write into
  # it, whichever field. SENEC is not one of them: it leaves a field to
  # another writer through SENEC_IGNORE.
  EXCLUSIVE_SOURCES = %w[forecast tibber public_data_collector].freeze

  # Every field senec-collector writes (SolectrusRecord::KEYS in
  # github.com/solectrus/senec-collector, without the timestamp). SENEC_IGNORE
  # takes only these: the collector refuses to start on any other name. The
  # SENEC_CORRECTED_FIELDS are left out: nothing else writes them, so an
  # external sensor that reads one reads what this collector writes.
  SENEC_WRITTEN_FIELDS = %w[
    case_temp inverter_power mpp1_power mpp2_power mpp3_power power_ratio house_power
    bat_power_plus bat_power_minus bat_fuel_charge bat_charge_current bat_voltage
    wallbox_charge_power wallbox_charge_power0 wallbox_charge_power1 wallbox_charge_power2 wallbox_charge_power3
    ev_connected grid_power_plus grid_power_minus current_state current_state_code current_state_ok
    application_version response_duration
    grid_voltage_l1 grid_voltage_l2 grid_voltage_l3 grid_frequency
  ].freeze

  # Each mapping is [measurement, field].

  # SENEC collector mappings
  SENEC_DEFAULTS = {
    'inverter_power' => %w[SENEC inverter_power],
    'inverter_power_1' => %w[SENEC mpp1_power],
    'inverter_power_2' => %w[SENEC mpp2_power],
    'inverter_power_3' => %w[SENEC mpp3_power],
    'house_power' => %w[SENEC house_power],
    'grid_import_power' => %w[SENEC grid_power_plus],
    'grid_export_power' => %w[SENEC grid_power_minus],
    'battery_charging_power' => %w[SENEC bat_power_plus],
    'battery_discharging_power' => %w[SENEC bat_power_minus],
    'battery_soc' => %w[SENEC bat_fuel_charge],
    'case_temp' => %w[SENEC case_temp],
    'system_status' => %w[SENEC current_state],
    'system_status_ok' => %w[SENEC current_state_ok],
    'grid_export_limit' => %w[SENEC power_ratio],
    'wallbox_power' => %w[SENEC wallbox_charge_power],
    'wallbox_car_connected' => %w[SENEC ev_connected],
  }.freeze

  # A PV string read through SENEC may take the total generation of the system
  # instead of its own string. This is the one field a fixed-source sensor
  # stores, because the collector writes both.
  SENEC_TOTAL_FIELD = SENEC_DEFAULTS.dig('inverter_power', 1)
  SENEC_TOTAL_CAPABLE_SENSORS = %w[inverter_power_1 inverter_power_2 inverter_power_3].freeze

  # With SENEC_WALLBOX_POWER_FACTORS the collector writes these fields beside
  # the original ones. Both sensors switch together, because the corrected
  # house power is the rest that the corrected wallbox power leaves.
  SENEC_CORRECTED_FIELDS = {
    'wallbox_power' => 'wallbox_charge_power_corrected',
    'house_power' => 'house_power_corrected',
  }.freeze

  # InfluxDB power fields the shelly-collector writes (per
  # github.com/solectrus/shelly-collector). 1- and 2-channel devices fill
  # only `power`; 3-phase devices (Pro 3EM, Plus 3EM) additionally fill
  # `power_a`/`power_b`/`power_c` so a single Shelly can feed multiple
  # HELIOS sensors from one measurement. A 4-channel switch (Pro 4PM) fills
  # `power_d` for its fourth channel.
  SHELLY_POWER_FIELDS = %w[power power_a power_b power_c power_d].freeze

  # Every field shelly-collector writes for a device, whichever one a sensor
  # reads.
  SHELLY_WRITTEN_FIELDS = (SHELLY_POWER_FIELDS + %w[temp response_duration]).freeze

  # Forecast collector mappings.
  # Field names must match exactly what the forecast-collector writes to
  # InfluxDB: `watt`, `watt_clearsky`, `watt_min`, `watt_max` and `temp`
  # (not `temperature`).
  FORECAST_DEFAULTS = {
    'inverter_power_forecast' => %w[Forecast watt],
    'inverter_power_forecast_clearsky' => %w[Forecast watt_clearsky],
    'inverter_power_forecast_min' => %w[Forecast watt_min],
    'inverter_power_forecast_max' => %w[Forecast watt_max],
    'outdoor_temp_forecast' => %w[Forecast temp],
  }.freeze

  # The final price per kWh that tibber-collector writes for each quarter hour
  # (github.com/solectrus/tibber-collector, FluxWriter). Its other field,
  # `level`, is a text like CHEAP.
  TIBBER_PRICE_FIELD = 'amount'.freeze

  # Generic SOLECTRUS defaults, applied to any source that is not tied to a
  # specific collector (i.e. everything except senec/forecast/tibber).
  DEFAULTS = {
    # Inverter
    'inverter_power' => %w[inverter power],
    'inverter_power_1' => %w[inverter_1 power],
    'inverter_power_2' => %w[inverter_2 power],
    'inverter_power_3' => %w[inverter_3 power],
    'inverter_power_4' => %w[inverter_4 power],
    'inverter_power_5' => %w[inverter_5 power],

    # Forecast (when imported via external instead of the forecast collector)
    'inverter_power_forecast' => %w[inverter_forecast power],
    'inverter_power_forecast_clearsky' => %w[inverter_forecast_clearsky power],
    'inverter_power_forecast_min' => %w[inverter_forecast power_min],
    'inverter_power_forecast_max' => %w[inverter_forecast power_max],
    'outdoor_temp_forecast' => %w[outdoor_forecast temperature],

    # Grid / House
    'grid_import_power' => %w[grid import_power],
    'grid_export_power' => %w[grid export_power],
    'grid_export_limit' => %w[grid export_limit],
    'house_power' => %w[house power],

    # Battery
    'battery_charging_power' => %w[battery charging_power],
    'battery_discharging_power' => %w[battery discharging_power],
    'battery_soc' => %w[battery soc],

    # Wallbox
    'wallbox_power' => %w[wallbox power],
    'wallbox_car_connected' => %w[wallbox connected],

    # Car: the measurement takes the number of the car from the sensor name,
    # car_odometer into `car` and car_odometer_2 into `car_2`, so two cars
    # never share a field
    **SensorRegistry::CAR_ROLES.to_h do |name, role|
      [name, ["car#{name.delete_prefix(role)}", role.delete_prefix('car_')]]
    end,

    # Heatpump
    'heatpump_power' => %w[heatpump power],
    'heatpump_heating_power' => %w[heatpump heating_power],
    'heatpump_tank_temp' => %w[heatpump tank_temp],
    'heatpump_tank_temp_setpoint' => %w[heatpump tank_temp_setpoint],
    'heatpump_status' => %w[heatpump status],

    # System / Environment
    'case_temp' => %w[case temperature],
    'outdoor_temp' => %w[outdoor temperature],
    'system_status' => %w[system status],
    'system_status_ok' => %w[system status_ok],

    # Custom (01..20)
    **(1..20).to_h do |i|
      suffix = format('%02d', i)
      ["custom_power_#{suffix}", ["custom_#{suffix}", 'power']]
    end,
  }.freeze

  # Returns the default measurement for a sensor+source combination
  def self.default_measurement(sensor_name, source)
    case source
    when 'senec' then SENEC_DEFAULTS.dig(sensor_name, 0) || 'SENEC'
    when 'forecast' then FORECAST_DEFAULTS.dig(sensor_name, 0) || DEFAULT_MEASUREMENTS['forecast']
    when 'tibber' then DEFAULT_MEASUREMENTS['tibber']
    else DEFAULTS.dig(sensor_name, 0) || sensor_name
    end
  end

  # Returns the default field for a sensor+source combination
  def self.default_field(sensor_name, source)
    case source
    when 'senec' then SENEC_DEFAULTS.dig(sensor_name, 1) || sensor_name
    when 'forecast' then FORECAST_DEFAULTS.dig(sensor_name, 1) || 'value'
    when 'tibber' then TIBBER_PRICE_FIELD
    when 'shelly' then DEFAULTS.dig(sensor_name, 1) || 'power'
    else DEFAULTS.dig(sensor_name, 1) || 'value'
    end
  end

  # The field a SENEC sensor keeps of its own (see SENEC_TOTAL_FIELD), or nil
  # when it reads the default one.
  def self.senec_alternative_field(sensor_name, field)
    field if SENEC_TOTAL_CAPABLE_SENSORS.include?(sensor_name) && field == SENEC_TOTAL_FIELD
  end

  # True when a sensor reads the total generation of SENEC, either as the
  # total sensor or as a PV string that takes the total.
  def self.senec_total?(sensor_name, source, field)
    source.to_s == 'senec' &&
      (field.presence || default_field(sensor_name, 'senec')) == SENEC_TOTAL_FIELD
  end

  # Names that cannot work, for two separate reasons. Line protocol itself is
  # permissive: it escapes `,`, `=` and space, so those survive a round trip.
  # What does not survive:
  #
  #   - A leading underscore. InfluxDB reserves the `_` namespace for system
  #     use, so a measurement or field named that way never receives data.
  #   - A comma or a colon in a measurement. Both are HELIOS separators: a
  #     colon splits the `measurement:field` mapping below, a comma splits the
  #     shelly collector's `INFLUX_MEASUREMENT` list. Either one points a
  #     service at a different measurement than the UI shows, and no consumer
  #     downstream can repair that.
  #
  # Kept in sync with the `regex` validators in the sensor and shelly-device
  # surveys, which spec/services/surveys/influx_name_validators_spec.rb guards.
  #
  # Reference:
  # https://docs.influxdata.com/influxdb/v2/reference/syntax/line-protocol/
  VALID_MEASUREMENT_REGEX = /\A[^_,:][^,:]*\z/
  VALID_FIELD_REGEX = /\A[^_].*\z/

  def self.valid_measurement?(measurement)
    measurement.to_s.match?(VALID_MEASUREMENT_REGEX)
  end

  def self.valid_field?(field)
    field.to_s.match?(VALID_FIELD_REGEX)
  end

  # Same rules as PowerFactorCurve in senec-collector: a list of VA:FACTOR, the
  # apparent power increases, a factor is above 0 and at most 1. The `regex`
  # validator in the senec survey is a copy.
  POWER_FACTORS_REGEX = /\A\d+:(0\.\d*[1-9]\d*|1(\.0+)?)(,\d+:(0\.\d*[1-9]\d*|1(\.0+)?))*\z/

  def self.valid_power_factors?(list)
    return false unless list.to_s.match?(POWER_FACTORS_REGEX)

    list.split(',').map(&:to_i).each_cons(2).all? { |a, b| a < b }
  end

  # True when a stored mapping says no more than HELIOS derives anyway, so
  # storing it adds nothing. A value that differs is not derivable: it says the
  # sensor reads somewhere other than the collector writes, which is the choice
  # of whoever built the stack and stays.
  #
  # Only a fixed source can be derived. Every other source carries its
  # measurement per sensor, and there is nothing to derive it from.
  def self.derivable_mapping?(sensor_name, source, mapping, source_measurement:, source_field: nil)
    return false unless FIXED_SOURCES.include?(source.to_s)

    measurement = source_measurement.presence || DEFAULT_MEASUREMENTS[source.to_s]
    mapping == "#{measurement}:#{source_field || default_field(sensor_name, source)}"
  end

  # Returns the InfluxDB mapping string for a given sensor and its config.
  #
  # `source_measurement` is what a fixed-source collector was told to write
  # into. It comes before the table below, because the table only knows the
  # default of the collector, and a sensor that reads from the default while
  # the collector writes somewhere else reads nothing. `source_field` comes
  # before the table for the same reason (see SENEC_CORRECTED_FIELDS).
  def self.mapping_for(sensor_name, config, source_measurement: nil, source_field: nil)
    source = config.source.to_s
    return nil if source.blank?

    measurement = config['measurement'].presence || source_measurement.presence ||
                  default_measurement(sensor_name, source)
    field = config['field'].presence || source_field || default_field(sensor_name, source)

    "#{measurement}:#{field}"
  end
end
