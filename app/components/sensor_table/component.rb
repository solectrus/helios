module SensorTable
  class Component < ViewComponent::Base
    attr_reader :configuration, :readings

    delegate :preferences, to: :helpers
    delegate :hide_unused?, to: :preferences

    def initialize(configuration:, polling_enabled: false, readings: {})
      super()
      @configuration = configuration
      @polling_enabled = polling_enabled
      @readings = readings
    end

    def polling_enabled?
      @polling_enabled
    end

    def all_groups
      SensorRegistry::GROUPS.filter_map do |group, sensor_names|
        next if group == :prices && !configuration.price_sensors_offered?

        [group, sensor_names] if sensor_names.any?
      end
    end

    # While the first poll is on its way, a missing reading says nothing yet.
    # Without polling none will come.
    def reading_for(sensor_name)
      readings[sensor_name] || (Reading.new(value: nil) unless polling_enabled?)
    end

    def group_icon(group)
      SENSOR_GROUP_ICONS[group.to_sym] || 'fa-circle-question'
    end

    SENSOR_GROUP_ICONS = {
      inverter: 'fa-solar-panel',
      grid: 'fa-plug',
      battery: 'fa-car-battery',
      wallbox: 'fa-charging-station',
      **SensorRegistry::CAR_SENSORS.keys.to_h { |number| [:"car_#{number}", 'fa-car'] },
      heatpump: 'fa-fan',
      forecast: 'fa-cloud-sun',
      prices: 'fa-coins',
      custom: 'fa-gauge',
    }.freeze
    private_constant :SENSOR_GROUP_ICONS
  end
end
