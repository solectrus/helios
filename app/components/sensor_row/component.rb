module SensorRow
  class Component < ViewComponent::Base
    SOURCE_BADGES = {
      'senec' => 'badge-source text-cyan-700 dark:text-cyan-300',
      'shelly' => 'badge-source text-pink-700 dark:text-pink-300',
      'mqtt' => 'badge-source text-amber-700 dark:text-amber-300',
      'forecast' => 'badge-source text-sky-700 dark:text-sky-300',
      'tibber' => 'badge-source text-emerald-700 dark:text-emerald-300',
      'external' => 'badge-source text-indigo-700 dark:text-indigo-300',
    }.freeze

    attr_reader :sensor_name, :configuration, :reading

    def initialize(sensor_name:, configuration:, reading: nil)
      super()
      @sensor_name = sensor_name
      @configuration = configuration
      @reading = reading
    end

    def enabled?
      configuration.sensor_enabled?(sensor_name)
    end

    def sensor_config
      @sensor_config ||= configuration.sensor_config(sensor_name)
    end

    delegate :source, to: :sensor_config

    def source_badge_css
      SOURCE_BADGES[source]
    end

    def source_badge_label
      t(".sources.#{source}")
    end

    # Rendered in two places: a dedicated column on desktop and inline next to
    # the sensor name on mobile. Returns nil for disabled or sourceless sensors.
    def source_badge
      return unless enabled? && source_badge_css

      badge = tag.span(source_badge_label,
                       class: "badge badge-sm #{source_badge_css}")
      return badge unless ingest_hint?

      tag.span(safe_join([badge, ingest_hint_icon]), class: 'inline-flex items-center gap-1')
    end

    # While Ingest runs, an external source has to write to Ingest instead of
    # InfluxDB, otherwise its value never enters the house-power calculation
    # and Ingest writes no house power at all (see Configuration#ingest_required?).
    def ingest_hint?
      source == 'external' &&
        SensorRegistry::INGEST_SENSORS.include?(sensor_name) &&
        configuration.ingest_required?
    end

    def ingest_hint_icon
      hint = Hint::Component.new(text: ingest_hint_content, wrapper_class: 'dropdown-left',
                                 trigger_class: 'flex items-center')

      render(hint) { tag.i(class: 'fa-solid fa-circle-info text-muted text-sm leading-none') }
    end

    # Markup rather than a string, so the sentence reads left-aligned like the
    # exclusion list above it.
    def ingest_hint_content
      lead = safe_join([tag.strong(I18n.t('sensors.ingest_endpoint_hint_lead')), ' ', ingest_hint_endpoint])
      body = safe_join(
        [
          tag.span(lead, class: 'block'),
          tag.span(I18n.t('sensors.ingest_endpoint_hint_consequence'), class: 'mt-2 block'),
        ],
      )

      tag.span(body, class: 'block max-w-3xs px-1 py-0.5 text-left text-xs')
    end

    # A list needs markup, so the hint is built here and not in the template.
    def house_power_exclusion_hint
      items = safe_join(excluded_power_sensor_labels.map { |label| tag.li(label) })

      tag.span(
        safe_join([I18n.t('sensors.house_power_exclusion_hint'), tag.ul(items, class: 'mt-1 list-disc ps-4')]),
        class: 'block px-1 py-0.5 text-left text-xs',
      )
    end

    # Without a known address the hint names the port instead, so no
    # placeholder host ends up in front of the user.
    def ingest_hint_endpoint
      url = Export::IngestEndpoint.url(configuration)
      return I18n.t('sensors.ingest_endpoint_hint', url:) if url

      I18n.t('sensors.ingest_endpoint_hint_port', port: Export::IngestEndpoint::PORT)
    end

    # A collision saved before HELIOS refused it, or brought in by an import.
    # The form refuses to save the sensor until it writes elsewhere.
    def write_conflict
      return unless enabled?

      @write_conflict ||= InfluxWriteConflict.message(configuration, "sensor:#{sensor_name}", sensor_config)
    end

    def unit
      unit = SensorRegistry.unit_for(sensor_name)
      SensorRegistry.price?(sensor_name) ? "#{configuration.currency}#{unit}" : unit
    end

    # Hint shown in the value cell when no live value exists yet: the physical
    # unit (W, %, °C) or a yes/no marker for boolean sensors. Status sensors
    # have neither.
    def unit_label
      return unit if unit.present?

      if SensorRegistry.boolean?(sensor_name)
        return "#{I18n.t('common.boolean_yes')}/#{I18n.t('common.boolean_no')}"
      end

      nil
    end

    def description
      I18n.t("sensors.#{sensor_name}")
    end

    # Prominent, human-readable label. Custom sensors prefer the user-supplied
    # name and fall back to the generic "Consumer N" description. A car sensor
    # names its role alone, because the group above names the car.
    def display_label
      return custom_name if custom_sensor? && custom_name
      return t(".car_roles.#{car_role}") if car_role

      description
    end

    def car_role
      SensorRegistry.car_role(sensor_name)
    end

    def custom_sensor?
      sensor_name.start_with?('custom_power_')
    end

    def custom_name
      sensor_config.name.presence
    end

    def edit_path
      helpers.edit_configuration_setting_path(setting: 'sensor', name: sensor_name)
    end

    def new_path
      helpers.new_configuration_setting_path(setting: 'sensor', name: sensor_name)
    end

    # The dashboard keeps the money of its price entries by the prices of the
    # sensor they name, so a price entry without its sensor loses it.
    def delete_confirm
      return t('.price_delete_confirm') if SensorRegistry.price?(sensor_name)

      t('configurations.settings.delete_confirm')
    end

    def destroy_path
      helpers.configuration_setting_path(setting: 'sensor', name: sensor_name)
    end

    delegate :value?, :timestamp_iso, :freshness_class, :boolean_label, to: :reading, allow_nil: true

    def boolean_value?
      reading&.boolean? || false
    end

    # A coordinate needs five decimals to place a car to about one meter, and
    # a price four to show hundredths of a cent
    def formatted_value
      reading&.formatted(precision:) || Reading::EMPTY_DISPLAY
    end

    def precision
      return 4 if SensorRegistry.price?(sensor_name)

      unit == '°' ? 5 : 1
    end

    # Sensors excluded from house power in SOLECTRUS
    def house_power_exclusions?
      sensor_name == 'house_power' && excluded_power_sensors.any?
    end

    def excluded_power_sensors
      @excluded_power_sensors ||= configuration.enabled_sensors.select do |name|
        configuration.sensor_config(name).exclude_from_house_power == true
      end
    end

    # The tooltip names consumers the way the list does, so a custom sensor
    # appears under the label its owner gave it.
    def excluded_power_sensor_labels
      excluded_power_sensors.map do |name|
        configuration.sensor_config(name).name.presence || I18n.t("sensors.#{name}")
      end
    end
  end
end
