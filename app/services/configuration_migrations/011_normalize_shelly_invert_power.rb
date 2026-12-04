module ConfigurationMigrations
  # Turns a `shelly_invert_power` string on a sensor into a boolean.
  #
  # An import stored the raw value of SHELLY_INVERT_POWER, so a donor with
  # `false` left the string 'false' on the sensor. The export reads any
  # non-empty value as set and wrote `true` for that device. The collector
  # inverts only for `true`, so every other string drops the flag.
  class NormalizeShellyInvertPower < Base
    version 11

    def up(data)
      sensors = data['sensors']
      return data unless sensors.is_a?(Hash)

      sensors.each_value do |sensor|
        next unless sensor.is_a?(Hash) && sensor['shelly_invert_power'].is_a?(String)

        if sensor['shelly_invert_power'].strip.casecmp?('true')
          sensor['shelly_invert_power'] = true
        else
          sensor.delete('shelly_invert_power')
        end
      end
      data
    end
  end
end
