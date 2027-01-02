module Export
  module Services
    class PublicDataCollector < Base
      def self.service_name
        'public-data-collector'
      end

      def self.config_keys
        ['public_data_collector']
      end

      def self.comment
        'Public Data Collector — Fetches public energy prices'
      end

      # Countries of the European Union without a single bidding zone at
      # Energy-Charts: DK, IT and SE have more than one, CY and MT have none.
      # The collector cannot find the zone of the day-ahead price from COUNTRY
      # there and stops at start.
      NO_SINGLE_ZONE_COUNTRIES = %w[CY DK IT MT SE].freeze
      private_constant :NO_SINGLE_ZONE_COUNTRIES

      # The sources of the prices cover the European Union.
      def self.enabled?(configuration) = sources(configuration).any?

      # The measurements the collector writes into, none while it does not
      # run. Their names are fixed.
      def self.measurements(configuration) = sources(configuration).values

      # { switch => measurement } of each source that the collector reads.
      def self.sources(configuration)
        return {} if configuration.collectors_only?
        return {} unless Configuration::EU_COUNTRIES.include?(configuration.country)

        {
          'ENABLE_FUEL' => ('Fuel' if fuel?(configuration)),
          'ENABLE_GAS' => ('Gas' if heating_comparison?(configuration)),
          'ENABLE_PUBLIC_GRID' => ('PublicGrid' if public_grid?(configuration)),
        }.compact
      end

      # The dashboard compares a car with a combustion car of the same
      # mileage, which only an odometer gives. The fuel prices hold heating
      # oil too, for the heating comparison.
      def self.fuel?(configuration)
        heating_comparison?(configuration) ||
          (configuration.currency == 'EUR' && configuration.mapped_car_roles.include?('car_odometer'))
      end
      private_class_method :fuel?

      # The dashboard compares the heat pump with an oil or a gas heating that
      # makes the same heat, which only the sensor of the generated heat
      # gives. It reads the fuel of the heating from its own settings, so the
      # collector fetches heating oil and natural gas both. The prices are in
      # euros, and the dashboard shows them for that currency alone.
      def self.heating_comparison?(configuration)
        configuration.currency == 'EUR' && configuration.effective_sensor_mappings.key?('heatpump_heating_power')
      end
      private_class_method :heating_comparison?

      # Only the dashboard of the Development channel reads the electricity
      # values. Energy-Charts quotes the day-ahead price in euros for every
      # zone, and the dashboard reads it in its own currency.
      def self.public_grid?(configuration)
        configuration.dashboard_develop? && configuration.currency == 'EUR' &&
          NO_SINGLE_ZONE_COUNTRIES.exclude?(configuration.country)
      end
      private_class_method :public_grid?

      def to_h
        {
          image: configuration.public_data_collector.image.presence ||
            DockerImages.current(:PUBLIC_DATA_COLLECTOR),
          environment: passthrough_vars + explicit_vars,
          depends_on: influxdb_depends_on,
          restart: 'unless-stopped',
        }
      end

      private

      def passthrough_vars
        super + ['COUNTRY']
      end

      # Reads the bucket once at start, to write the price history only from
      # where the other data begins.
      def explicit_vars
        influx_endpoint_vars + [influx_token_readwrite_var] +
          self.class.sources(configuration).keys.map { "#{it}=true" }
      end
    end
  end
end
