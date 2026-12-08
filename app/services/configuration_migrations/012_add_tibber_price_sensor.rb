module ConfigurationMigrations
  # Sets up a price sensor that reads through Tibber where the Tibber
  # collector runs and no sensor reads its prices yet. Switching Tibber on
  # does the same from this version on (see
  # Configuration#auto_enable_tibber_price_sensor!).
  #
  # Only a stack that has sensors already gets one. The first sensor brings
  # the dashboard into being, and an update must not start a dashboard. A
  # collectors_only host runs no dashboard at all.
  class AddTibberPriceSensor < Base
    version 12

    PRICE_SENSORS = (1..5).map { "electricity_price_#{it}" }.freeze

    def up(data)
      sensors = data['sensors']
      return data unless data.dig('tibber', 'token').present? && sensors.is_a?(Hash) && sensors.any?
      return data if data.dig('deployment', 'mode') == 'collectors_only'
      return data if sensors.each_value.any? { it.is_a?(Hash) && it['source'] == 'tibber' }

      name = PRICE_SENSORS.find { !sensors.key?(it) }
      sensors[name] = { 'source' => 'tibber' } if name
      data
    end
  end
end
