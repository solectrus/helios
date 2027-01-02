module Surveys
  module Sensor
    # The label names the sensor within HELIOS only. The SOLECTRUS dashboard
    # carries its own name for the same sensor.
    LABEL_ELEMENT = {
      'type' => 'text',
      'name' => 'name',
      'title' => Base.localized(en: 'Label for this sensor', de: 'Bezeichnung für diesen Sensor'),
      'description' => Base.localized(
        en: 'Only used inside HELIOS. The name in the SOLECTRUS dashboard is set there separately.',
        de: 'Gilt nur innerhalb von HELIOS. Die Bezeichnung im SOLECTRUS-Dashboard wird dort separat eingestellt.',
      ),
      'placeholder' => Base.localized(en: 'e.g. Fridge', de: 'z.B. Kühlschrank'),
    }.freeze
    private_constant :LABEL_ELEMENT

    # Answer labels of the house-power question, each carrying its own hint.
    HOUSE_POWER_LABELS = { yes: { en: 'Yes', de: 'Ja' }, no: { en: 'No', de: 'Nein' } }.freeze
    private_constant :HOUSE_POWER_LABELS

    # The hints name the device instead of calling it "this consumer". German
    # declines the name, so the article travels with the noun and a future
    # device of another gender stays grammatical.
    FIXED_DEVICES = {
      'heatpump_power' => {
        device_en: 'the heat pump',
        device_de_gen: 'der Wärmepumpe',
        device_de_acc: 'die Wärmepumpe',
      },
      'wallbox_power' => {
        device_en: 'the wallbox',
        device_de_gen: 'der Wallbox',
        device_de_acc: 'die Wallbox',
      },
    }.freeze
    private_constant :FIXED_DEVICES

    # For wallbox and heat pump the setting only decides whether their
    # consumption is double-counted in the house power.
    FIXED_HINTS = {
      yes: {
        en: 'The house power already includes %<device_en>s. It is then reduced by the ' \
            'consumption of %<device_en>s, so that nothing is counted twice.',
        de: 'Der Hausverbrauch zählt %<device_de_acc>s schon mit. Er wird dann um den ' \
            'Verbrauch %<device_de_gen>s reduziert, damit nichts doppelt zählt.',
      },
      no: {
        en: 'The house power is measured separately and does not contain %<device_en>s at all.',
        de: 'Der Hausverbrauch wird separat gemessen und enthält %<device_de_acc>s gar nicht.',
      },
    }.freeze
    private_constant :FIXED_HINTS

    # Custom sensors are part of the house power by default; deducting them
    # promotes them to their own segment in the energy flow.
    CUSTOM_HINTS = {
      yes: {
        en: 'Only for the rare case that this consumer should deliberately not count as ' \
            'house power, for example a separately billed granny flat. Its consumption then ' \
            'appears as a separate segment in the energy flow.',
        de: 'Nur für den Ausnahmefall, dass dieser Verbraucher bewusst nicht als ' \
            'Hausverbrauch gelten soll, etwa eine separat abgerechnete Einliegerwohnung. ' \
            'Der Verbrauch erscheint dann als eigenes Segment in der Strombilanz.',
      },
      no: {
        en: 'The normal case: the sensor measures a consumer inside the house, and its ' \
            'consumption is already part of the house power.',
        de: 'Der Normalfall: Der Sensor misst einen Verbraucher im Haus, dessen Verbrauch ' \
            'ohnehin zum Hausverbrauch gehört.',
      },
    }.freeze
    private_constant :CUSTOM_HINTS

    # Tailors the generic sensor survey to a specific sensor: filters the
    # source choices, locks measurement/field for fixed-source collectors,
    # and injects optional pages based on what the sensor supports.
    class Survey < Base
      private

      def valid?
        sensor_name.present? && SensorRegistry.valid?(sensor_name)
      end

      def customize!(data)
        inject_sensor_title!(data)
        inject_total_generation_hint!(data) if sensor_name == 'inverter_power'
        run_injectors!(data)
        inject_label_page!(data) if custom_power_sensor?
        inject_shelly_connection_page!(data)
        inject_shelly_invert_power!(data)
        inject_house_power_page!(data) if exclude_from_house_power_relevant?
        inject_balcony_page!(data) if balcony_relevant?
      end

      # The parts of the survey that are built by a class of their own.
      def run_injectors!(data)
        [SourceInjector, MqttInjector, MappingInjector, SenecTotalInjector].each do |injector|
          injector.new(sensor_name).call(data)
        end
      end

      def custom_power_sensor?
        sensor_name&.start_with?('custom_power_')
      end

      def exclude_from_house_power_relevant?
        sensor_name.in?(%w[heatpump_power wallbox_power]) || custom_power_sensor?
      end

      def balcony_relevant?
        SensorRegistry::BALCONY_CAPABLE_SENSORS.include?(sensor_name)
      end

      def inject_sensor_title!(data)
        data['title'] = self.class.localized(
          en: title_with_unit(:en),
          de: title_with_unit(:de),
        )
        data['description'] = sensor_name.upcase
      end

      # Names the unit a source has to deliver. A label that ends in
      # parentheses takes the unit into them.
      def title_with_unit(locale)
        label = I18n.t("sensors.#{sensor_name}", locale:)
        unit = configuration.sensor_unit(sensor_name)
        return label if unit.blank?

        label.end_with?(')') ? "#{label.chomp(')')}, in #{unit})" : "#{label} (in #{unit})"
      end

      # The total and the single producers are alternatives, never both: a
      # value here overrides whatever the parts report. A user who adds a
      # second producer to an existing roof system therefore has to give this
      # sensor up, which nothing in the form said so far.
      def inject_total_generation_hint!(data)
        page = find_page(data, 'p_source')
        return unless page

        senec = senec_total_hint
        page['description'] = self.class.localized(
          en: 'Only fill this in when a measurement really covers the whole generation. An ' \
              'inverter does not know about a balcony power plant beside it, for example, so ' \
              "each producer then belongs in PV generator 1 to 5. #{senec[:en]}While this sensor stays " \
              'empty, SOLECTRUS adds the parts up itself. Once it is filled, the ' \
              'delivered measurement counts, whatever the single producers report.',
          de: 'Nur belegen, wenn ein Messwert wirklich die gesamte Erzeugung wiedergibt. Ein ' \
              'Wechselrichter kennt zum Beispiel ein zusätzliches Steckersolargerät nicht, ' \
              "jeder Erzeuger gehört dann als PV-Erzeuger 1 bis 5 eingetragen. #{senec[:de]}Bleibt dieser " \
              'Sensor leer, bildet SOLECTRUS die Summe aus den Teilen. Ist er belegt, ' \
              'gilt der angelieferte Messwert, egal was die einzelnen Erzeuger melden.',
        )
      end

      # Only SENEC delivers the total of the system as a PV string (see
      # SenecTotalInjector).
      def senec_total_hint
        return { en: '', de: '' } unless configuration.source_available?('senec')

        {
          en: 'With SENEC, PV generator 1 can read the total generation of the system. ',
          de: 'Bei SENEC kann PV-Erzeuger 1 dafür die Gesamterzeugung lesen. ',
        }
      end

      def inject_label_page!(data)
        label_page = {
          'name' => 'p_name',
          'title' => self.class.localized(en: 'Label', de: 'Bezeichnung'),
          'elements' => [LABEL_ELEMENT],
        }
        data['pages'].insert(1, label_page)
      end

      def inject_shelly_connection_page!(data)
        shelly = configuration.shelly
        remove_page = shelly&.connection == 'cloud' ? 'p_shelly_local' : 'p_shelly_cloud'
        data['pages']&.reject! { |p| p['name'] == remove_page }
      end

      # The collector inverts a device in local and in cloud mode alike, so the
      # switch goes on whichever connection page the survey kept.
      def inject_shelly_invert_power!(data)
        page = find_page(data, 'p_shelly_local') || find_page(data, 'p_shelly_cloud')

        # Keep the connection-test button as the page's last element.
        elements = page['elements']
        test_index = elements.index { |e| e['name'] == 'shelly_connection_test' }
        position = test_index || elements.length
        elements.insert(position, shelly_invert_power_element)
      end

      def shelly_invert_power_element
        {
          'type' => 'boolean',
          'name' => 'shelly_invert_power',
          'title' => self.class.localized(
            en: 'Invert power values',
            de: 'Leistungswerte invertieren',
          ),
          'description' => self.class.localized(
            en: 'Needed when the Shelly reports power with a negative sign, ' \
                'for example when it measures generation',
            de: 'Nötig, wenn der Shelly die Leistung mit negativem Vorzeichen meldet, ' \
                'etwa bei der Messung einer Erzeugung',
          ),
          'defaultValue' => false,
        }
      end

      def inject_house_power_page!(data)
        data['pages'] << {
          'name' => 'p_house_power',
          'visibleIf' => "{source} = 'shelly' or {source} = 'mqtt' or {source} = 'external'",
          'title' => self.class.localized(
            en: 'Deduct from the house power',
            de: 'Aus dem Hausverbrauch herausrechnen',
          ),
          'elements' => [house_power_element],
        }
      end

      # Radio buttons rather than a toggle: the two answers need an
      # explanation each, and only a choice list can carry it where it
      # belongs, next to the answer it describes.
      def house_power_element
        {
          'type' => 'radiogroup',
          'name' => 'exclude_from_house_power',
          'title' => self.class.localized(
            en: 'Should this consumption be deducted from the house power?',
            de: 'Soll der Verbrauch aus dem Hausverbrauch herausgerechnet werden?',
          ),
          'choices' => [house_power_choice(:yes), house_power_choice(:no)],
          'defaultValue' => false,
        }
      end

      # The stored value is a boolean, so the choices carry one. The frontend
      # splits a choice text at the blank line and renders the remainder as a
      # muted subtitle below the label.
      def house_power_choice(answer)
        label = HOUSE_POWER_LABELS.fetch(answer)

        {
          'value' => answer == :yes,
          'text' => self.class.localized(
            en: "#{label[:en]}\n\n#{house_power_hint(answer, :en)}",
            de: "#{label[:de]}\n\n#{house_power_hint(answer, :de)}",
          ),
        }
      end

      def house_power_hint(answer, locale)
        return CUSTOM_HINTS.fetch(answer).fetch(locale) if custom_power_sensor?

        format(FIXED_HINTS.fetch(answer).fetch(locale), FIXED_DEVICES.fetch(sensor_name))
      end

      def inject_balcony_page!(data)
        balcony_page = {
          'name' => 'p_balcony',
          'visibleIf' => "{source} <> 'senec'",
          'title' => self.class.localized(en: 'Balcony power plant', de: 'Steckersolargerät'),
          'elements' => [balcony_element],
        }
        mapping_index = data['pages'].index { |p| p['name'] == 'p_mapping' } || data['pages'].length
        data['pages'].insert(mapping_index, balcony_page)
      end

      def balcony_element
        {
          'type' => 'boolean',
          'name' => 'is_balcony',
          'title' => self.class.localized(
            en: 'This is a balcony power plant',
            de: 'Das ist ein Steckersolargerät (BKW)',
          ),
          'description' => balcony_description,
          'defaultValue' => false,
        }
      end

      def balcony_description
        self.class.localized(
          en: 'Balcony power plants feed directly into the home grid and distort the ' \
              'house power reported by the inverter. This enables the Ingest service, ' \
              'which corrects the house power. Every value of that correction then has to ' \
              'reach Ingest, an externally delivered one included. Under Settings, the Ingest ' \
              'service can turn the correction off again, for a house power that already ' \
              'arrives corrected.',
          de: 'Steckersolargeräte speisen direkt ins Hausnetz ein und verfälschen den vom ' \
              'Wechselrichter gemeldeten Hausverbrauch. Mit dieser Option wird der Ingest-Dienst ' \
              'aktiviert, der den Hausverbrauch korrigiert. Alle Werte dieser Korrektur müssen ' \
              'dann bei Ingest ankommen, auch extern gelieferte. Unter Einstellungen lässt sich die ' \
              'Korrektur beim Dienst Ingest wieder abschalten, falls der Hausverbrauch bereits ' \
              'korrigiert angeliefert wird.',
        )
      end
    end
  end
end
