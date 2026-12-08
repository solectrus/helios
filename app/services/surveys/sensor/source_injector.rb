module Surveys
  module Sensor
    # Builds the source question of the sensor survey: which sources this
    # sensor can read through, and which of them are actually on offer.
    #
    # Only a source that is set up can be picked, so a sensor never brings one
    # into being. That decision is made on the data sources screen alone (see
    # Configuration#offered_sources).
    class SourceInjector
      # Source choice texts, each a localized "label\n\ndescription" string.
      # The survey frontend renders the part after the blank line as a muted
      # hint.
      TEXTS = {
        'senec' => Base.localized(
          en: "SENEC Collector\n\nRuns as its own service and reads the measurement directly from the SENEC system.",
          de: "SENEC-Collector\n\nLäuft als eigener Dienst und liest den Messwert direkt aus dem SENEC-System.",
        ),
        'shelly' => Base.localized(
          en: "Shelly Collector\n\nRuns as its own service and reads the measurement directly from the Shelly meter.",
          de: "Shelly-Collector\n\nLäuft als eigener Dienst und liest den Messwert direkt vom Shelly-Stromzähler.",
        ),
        'mqtt' => Base.localized(
          en: "MQTT Collector\n\nRuns as its own service and subscribes to a topic on an MQTT broker.",
          de: "MQTT-Collector\n\nLäuft als eigener Dienst und abonniert ein Topic von einem MQTT-Broker.",
        ),
        'forecast' => Base.localized(
          en: "Forecast Collector\n\nRuns as its own service and queries PVNode, forecast.solar, or Solcast directly.",
          de: "Forecast-Collector\n\nLäuft als eigener Dienst und fragt pvnode, forecast.solar oder Solcast direkt ab.",
        ),
        'tibber' => Base.localized(
          en: "Tibber Collector\n\nRuns as its own service and fetches the prices of the Tibber contract.",
          de: "Tibber-Collector\n\nLäuft als eigener Dienst und holt die Preise des Tibber-Vertrags.",
        ),
        'tibber_history' => Base.localized(
          en: "Tibber, historical data only\n\nNo longer filled. The sensor reads the prices fetched so far.",
          de: "Tibber, nur historische Daten\n\nWird nicht mehr befüllt. " \
              'Der Sensor liest die bisher abgerufenen Preise.',
        ),
        'external' => Base.localized(
          en: "External\n\nAnother software, such as Home Assistant or ioBroker, " \
              'writes the measurement into InfluxDB externally.',
          de: "Extern\n\nEine andere Software (z.B. Home Assistant oder ioBroker) " \
              'schreibt den Messwert von außen in die InfluxDB.',
        ),
      }.freeze

      def initialize(sensor_name)
        @sensor_name = sensor_name
      end

      def call(survey)
        sources = SensorRegistry.sources_for(sensor_name)
        sources &= Configuration::DASHBOARD_ONLY_SOURCES if configuration.dashboard_only?
        offered = sources.select { |source| offer?(source) }
        return if offered.empty?

        element = Base.find_element(survey, 'source')
        return unless element

        element['choices'] = offered.map { |source| { 'value' => source, 'text' => text(source) } }
        element['description'] = hint(sources - offered)
      end

      private

      attr_reader :sensor_name

      # A price sensor keeps reading through Tibber after the contract, while
      # the collector no longer runs. The Tibber Collector is on offer only
      # while it runs.
      def text(source)
        return TEXTS['tibber_history'] if source == 'tibber' && !configuration.tibber_enabled?

        TEXTS[source] || source
      end

      # The source a sensor already reads through stays on the list whatever
      # its state, or opening the survey would silently drop it.
      def offer?(source)
        return true if source == current_source
        return true if source == 'tibber' && tibber_history?
        return false if source == 'forecast' && forecast_value_missing?

        configuration.source_available?(source)
      end

      # Tibber is off, but its section still names the measurement a price
      # sensor read when it was switched off. The prices fetched so far are
      # there.
      def tibber_history?
        !configuration.tibber_enabled? && configuration.tibber.measurement.present?
      end

      # The forecast collector is set up, but its provider does not write
      # this sensor.
      def forecast_value_missing?
        configuration.source_available?('forecast') &&
          current_source != 'forecast' &&
          !configuration.forecast_writes?(sensor_name)
      end

      def forecast_value_hint
        if SensorRegistry::PVNODE_V2_SENSORS.include?(sensor_name)
          Base.localized(
            en: 'The Forecast Collector delivers this value only with pvnode, a site ID and the Plus plan.',
            de: 'Der Forecast-Collector liefert diesen Wert nur mit pvnode, Site-ID und Plus-Tarif.',
          )
        else
          Base.localized(
            en: 'The Forecast Collector delivers this value only with pvnode.',
            de: 'Der Forecast-Collector liefert diesen Wert nur mit pvnode.',
          )
        end
      end

      def current_source
        @current_source ||= configuration.sensor_config(sensor_name).source
      end

      # Named so that missing choices do not look like a defect. Dashboard-only
      # mode has a reason of its own and states that instead.
      def hint(dropped)
        return forecast_value_hint if forecast_value_missing?
        return tibber_hint if dropped.include?('tibber')
        return dashboard_only_hint if configuration.dashboard_only?
        return if dropped.empty?

        Base.localized(
          en: 'Further sources appear here once they are switched on under Data Sources.',
          de: 'Weitere Quellen erscheinen hier, sobald sie unter Datenquellen eingeschaltet sind.',
        )
      end

      # Tibber is not a data source but a setting of its own.
      def tibber_hint
        Base.localized(
          en: 'Tibber appears here once it is switched on under Settings.',
          de: 'Tibber erscheint hier, sobald es unter Einstellungen eingeschaltet ist.',
        )
      end

      def dashboard_only_hint
        Base.localized(
          en: 'In dashboard-only mode, device collectors (Shelly, SENEC, MQTT) run ' \
              'on a separate HELIOS installation and are not available here.',
          de: 'In diesem Betriebsmodus laufen Geräte-Kollektoren (Shelly, SENEC, MQTT) ' \
              'auf einer separaten HELIOS-Installation und sind hier nicht verfügbar.',
        )
      end

      def configuration
        @configuration ||= Configuration.current
      end
    end
  end
end
