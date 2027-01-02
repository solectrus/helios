class Configuration # rubocop:disable Metrics/ClassLength
  YAML_FILENAME = 'config.yaml'.freeze

  # Singletons exist at most once per configuration
  SINGLETONS = %w[
    deployment system dashboard postgresql influxdb redis
    watchtower forecast senec mqtt mosquitto tibber senec_charger shelly reverse_proxy
    backup backup_schedule backup_retention sensors ingest power_splitter public_data_collector
    helios
  ].freeze

  # Sections hidden from the configuration UI (auto-managed). Ingest is not
  # listed: it has user-facing knobs (image, retention_hours) and is surfaced
  # via #visible_settings whenever a balcony sensor activates it.
  # `senec_charger` has no survey of its own: the prices survey configures it
  # alongside the Tibber collector (see BORROWED_FIELDS).
  HIDDEN = %w[
    postgresql redis watchtower power_splitter public_data_collector senec_charger mosquitto helios
  ].freeze

  # Mini-surveys persist into a slice of one singleton section in config.yaml.
  # On save the listed keys overwrite, missing ones are cleared, and any
  # sibling keys in the singleton (owned by other mini-surveys) survive
  # untouched. `#setting_data` returns the slice the mini-survey owns.
  SETTING_GROUPS = {
    'system_general' => { singleton: 'system', keys: %w[installation_date timezone country currency] },
    'system_security' => { singleton: 'system', keys: %w[admin_password] },
    'dashboard_co2' => { singleton: 'dashboard', keys: %w[co2_emission_factor] },
    'dashboard_theme' => { singleton: 'dashboard', keys: %w[ui_theme] },
    'dashboard_geocoding' => { singleton: 'dashboard', keys: %w[nominatim_url] },
    'ingest_settings' => { singleton: 'ingest', keys: %w[active retention_hours] },
  }.freeze

  # The charger fields the prices survey collects on behalf of the
  # `senec_charger` section. `image` is not among them: the Software survey owns
  # it and it is never part of this survey's payload.
  SENEC_CHARGER_SURVEY_FIELDS = (ConfigSchema::SENEC_CHARGER_FIELDS - %w[image]).freeze

  # The InfluxDB fields the deployment survey collects on behalf of the
  # `influxdb` section. Choosing collectors_only means the collectors write to
  # an InfluxDB elsewhere, and HELIOS has no address to fall back on, so the
  # survey asks for the target together with the mode that needs one. `image`
  # and the local-container fields are not among them: they belong to the
  # InfluxDB this host runs, which collectors_only mode has none of.
  DEPLOYMENT_INFLUXDB_FIELDS = (
    ConfigSchema::INFLUXDB_EXTERNAL_FIELDS + %w[org bucket token_write]
  ).freeze

  # The broker fields the MQTT survey collects on behalf of the `mosquitto`
  # section. `image` is not among them: the section keeps whatever an import
  # brought along, and the survey never speaks about it.
  MOSQUITTO_SURVEY_FIELDS = (ConfigSchema::MOSQUITTO_FIELDS - %w[image]).freeze

  # Survey fields persisted in a section other than the survey's own.
  # lockup_codeword, frame_ancestors, trusted_proxy_ranges, force_ssl and
  # host_port are Dashboard environment variables or compose settings and keep
  # living in the `dashboard` section, but surface in the security and
  # reverse-proxy surveys for UX grouping. `#setting_data` merges them in for
  # prefill; `#update` writes them back to their `dashboard` keys.
  BORROWED_FIELDS = {
    # frame_ancestors names the site allowed to embed the dashboard, which is
    # a question about who may reach the interface, so it is asked next to the
    # passwords rather than on a network form of its own.
    'system_security' => { 'lockup_codeword' => 'dashboard', 'frame_ancestors' => 'dashboard' },
    # app_host is the address SOLECTRUS is reached at, and it belongs to the
    # installation rather than to the proxy in front of it, so it stays in
    # `system`. The reverse-proxy form asks for it because that form already
    # poses the question: with a managed Traefik the address is the domain
    # Traefik answers on, behind an external proxy the domain that proxy
    # routes, and without either the address of the machine itself.
    #
    # host_port is the port the dashboard is published on where no proxy takes
    # over the routing. That is the same question this form answers, so the
    # field sits here and the form hides it in the modes that publish no port.
    'reverse_proxy' => {
      'app_host' => 'system', 'trusted_proxy_ranges' => 'dashboard', 'force_ssl' => 'dashboard',
      'host_port' => 'dashboard'
    },
    # The prices survey configures two services at once: the Tibber collector
    # (its own section) plus, where the preconditions hold, the SENEC charger
    # that consumes the prices. The charger's tuning is routed into its own
    # section, so both stay clean per-service collector configs — and the
    # charger section disappears once the survey blanks its fields.
    'tibber' => SENEC_CHARGER_SURVEY_FIELDS.index_with('senec_charger').freeze,
    # The MQTT survey configures the collector plus, where the broker runs
    # under HELIOS, the broker itself. Its settings go into the `mosquitto`
    # section so both stay clean per-service configs, and the section
    # disappears once the survey blanks its fields.
    'mqtt' => MOSQUITTO_SURVEY_FIELDS.index_with('mosquitto').freeze,
    # The deployment survey names the external InfluxDB along with the mode
    # that writes to one. The fields stay in the `influxdb` section, where the
    # export reads them, so no mode switch moves a value from one section to
    # another.
    'deployment' => DEPLOYMENT_INFLUXDB_FIELDS.index_with('influxdb').freeze,
  }.freeze

  # Read-only pseudo-settings: they appear in the Settings UI like real
  # settings (row → modal with survey) but expose derived state instead of
  # persisting anything. `Configuration#setting_data` synthesises the payload
  # the survey prefills with, and `#update` refuses writes.
  READ_ONLY_SETTINGS = %w[storage].freeze

  # The country a timezone stands for, as long as none is chosen. A fixed
  # list, because TZInfo answers from the tz files of the host, and Alpine
  # gives no country for Europe/Amsterdam. Only the member states of the
  # European Union and Switzerland.
  COUNTRY_BY_TIMEZONE = {
    'Europe/Vienna' => 'AT',
    'Europe/Brussels' => 'BE',
    'Europe/Sofia' => 'BG',
    'Asia/Nicosia' => 'CY',
    'Asia/Famagusta' => 'CY',
    'Europe/Nicosia' => 'CY',
    'Europe/Prague' => 'CZ',
    'Europe/Berlin' => 'DE',
    'Europe/Busingen' => 'DE',
    'Europe/Copenhagen' => 'DK',
    'Europe/Tallinn' => 'EE',
    'Europe/Madrid' => 'ES',
    'Africa/Ceuta' => 'ES',
    'Atlantic/Canary' => 'ES',
    'Europe/Helsinki' => 'FI',
    'Europe/Mariehamn' => 'FI',
    'Europe/Paris' => 'FR',
    'Europe/Athens' => 'GR',
    'Europe/Zagreb' => 'HR',
    'Europe/Budapest' => 'HU',
    'Europe/Dublin' => 'IE',
    'Europe/Rome' => 'IT',
    'Europe/Vilnius' => 'LT',
    'Europe/Luxembourg' => 'LU',
    'Europe/Riga' => 'LV',
    'Europe/Malta' => 'MT',
    'Europe/Amsterdam' => 'NL',
    'Europe/Warsaw' => 'PL',
    'Europe/Lisbon' => 'PT',
    'Atlantic/Azores' => 'PT',
    'Atlantic/Madeira' => 'PT',
    'Europe/Bucharest' => 'RO',
    'Europe/Stockholm' => 'SE',
    'Europe/Ljubljana' => 'SI',
    'Europe/Bratislava' => 'SK',
    'Europe/Zurich' => 'CH',
  }.freeze

  # The countries HELIOS tells apart. ISO 3166 codes.
  COUNTRIES = COUNTRY_BY_TIMEZONE.values.uniq.sort.freeze

  # The member states of the European Union among them.
  EU_COUNTRIES = (COUNTRIES - %w[CH]).freeze

  # The zones of each country, the main one first.
  TIMEZONES_BY_COUNTRY = COUNTRY_BY_TIMEZONE.group_by(&:last).transform_values { it.map(&:first) }.freeze

  # The choice for a country not in COUNTRIES. Stored as a value of
  # its own, so it outlasts a timezone that stands for a country.
  OTHER_COUNTRY = 'other'.freeze

  # The Software survey shows a matrix of services (rows) × release
  # channels (columns). Each row stores its persisted image in a different
  # singleton, so we translate between the survey's channel tokens
  # (`'latest'`/`'develop'`) and the registry's full image URLs at load and
  # save time. See #software_setting_data / #update_software.
  SOFTWARE_SERVICES = {
    'dashboard' => { singleton: 'dashboard', registry: :DASHBOARD },
    'senec_collector' => { singleton: 'senec', registry: :SENEC_COLLECTOR },
    'shelly_collector' => { singleton: 'shelly', registry: :SHELLY_COLLECTOR },
    'mqtt_collector' => { singleton: 'mqtt', registry: :MQTT_COLLECTOR },
    'tibber_collector' => { singleton: 'tibber', registry: :TIBBER_COLLECTOR },
    'senec_charger' => { singleton: 'senec_charger', registry: :SENEC_CHARGER },
    'forecast_collector' => { singleton: 'forecast', registry: :FORECAST_COLLECTOR },
    'ingest' => { singleton: 'ingest', registry: :INGEST },
    'power_splitter' => { singleton: 'power_splitter', registry: :POWER_SPLITTER },
    'public_data_collector' => { singleton: 'public_data_collector', registry: :PUBLIC_DATA_COLLECTOR },
    'helios' => { singleton: 'helios', registry: :HELIOS },
  }.freeze

  # Per-service singletons whose `image` is owned by the Software survey.
  SOFTWARE_IMAGE_OWNERS = SOFTWARE_SERVICES.values.pluck(:singleton).uniq.freeze

  # `system` fields the Software survey owns besides the channel matrix: when
  # the stack checks for new images (see WatchtowerSchedule). They live in
  # `system` rather than the `watchtower` section because that section only
  # holds the service's own image, and are written with the same grouped
  # semantics as a mini-survey (see SETTING_GROUPS).
  SOFTWARE_SYSTEM_FIELDS = %w[update_mode update_interval update_time].freeze
  SOFTWARE_SYSTEM_GROUP = { singleton: 'system', keys: SOFTWARE_SYSTEM_FIELDS }.freeze

  # Settings shown on the Settings page in full mode. `influxdb` exposes
  # only a couple of host-level toggles (e.g. UI port publication) here —
  # bucket/org/tokens are auto-managed and never user-editable in full mode.
  # `backup` is intentionally absent: its survey lives on the Backups page.
  SETTINGS = %w[
    deployment software
    system_general system_security
    dashboard_co2 dashboard_theme dashboard_geocoding
    influxdb reverse_proxy
    tibber
    storage
  ].freeze

  # The Settings page renders its settings as rows clustered into
  # thematic groups. The keys are i18n slugs (settings.show.groups.*); the
  # values list setting IDs in the order they should appear inside the group.
  # Mode filtering (`visible_settings`) and empty-group filtering happen in
  # `#grouped_settings` — this map is the static layout.
  #
  # No group leads the page: every setting here ships with a workable value or
  # is asked for before the screen is reachable at all (the basics on first
  # start, the external database with the mode that needs one). So the screen
  # has nothing to single out, and the groups carry the whole order.
  SETTINGS_BY_GROUP = {
    'installation' => %w[deployment system_general software],
    'access' => %w[reverse_proxy influxdb system_security],
    'data' => %w[ingest_settings storage],
    'energy_management' => %w[tibber],
    'dashboard' => %w[dashboard_co2 dashboard_theme dashboard_geocoding],
  }.freeze

  # Settings shown in the configuration UI in collectors_only mode. The host
  # has no public surface: reverse_proxy/backup target the local dashboard and
  # postgres, which don't exist here, and the address the reverse-proxy form
  # asks for only matters when the dashboard runs locally. The InfluxDB card is
  # hidden because the deployment survey asks for the external database, and
  # the local one this card configures does not run here.
  COLLECTORS_ONLY_SETTINGS = %w[
    deployment software
    system_general system_security
    tibber
  ].freeze

  # Settings shown in the configuration UI in dashboard_only mode. The
  # InfluxDB card is hidden because its only user-facing toggle (UI port
  # publication) is forced on anyway — remote collectors need to reach the
  # database across the LAN. `tibber` is listed for the same reason
  # #enforce_mode_constraints! keeps the section here: the collector only
  # fetches from a public API, so it runs alongside the dashboard and must
  # stay editable.
  DASHBOARD_ONLY_SETTINGS = %w[
    deployment software
    system_general system_security
    dashboard_co2 dashboard_theme dashboard_geocoding
    reverse_proxy
    tibber
    storage
  ].freeze

  # Source configurations shown when at least one sensor uses that source
  SOURCE_CONFIGS = %w[mqtt shelly forecast senec].freeze

  # All data sources (SOURCE_CONFIGS + external sources without own configuration)
  ALL_SOURCES = (SOURCE_CONFIGS + %w[external]).freeze

  # Sources allowed for sensors in dashboard_only mode. Device collectors
  # (senec/shelly/mqtt) talk to local hardware and run on a remote
  # collectors_only host that pushes into the dashboard's InfluxDB. The
  # forecast and the Tibber collector only fetch from public APIs and may run
  # alongside the dashboard, so they stay available together with `external`.
  DASHBOARD_ONLY_SOURCES = %w[external forecast tibber].freeze

  # All valid setting names (real singletons + mini-survey IDs + software +
  # read-only pseudo-settings). Software has its own translation layer (see
  # SOFTWARE_SERVICES) instead of the generic SETTING_GROUPS mapping, but is
  # still a routable setting ID. READ_ONLY_SETTINGS are routable too — their
  # survey renders but writes are rejected.
  ALL = (SINGLETONS + SETTING_GROUPS.keys + READ_ONLY_SETTINGS + %w[software]).freeze

  # Key for unmanaged services and env vars (preserved from existing installations)
  UNMANAGED_KEY = '_unmanaged'.freeze

  # Top-level key tracking the schema version for migrations (see ConfigurationMigrator)
  SCHEMA_VERSION_KEY = '_schema_version'.freeze

  # Canonical order for config.yaml output
  YAML_ORDER = SINGLETONS.freeze

  YAML_HEADER = <<~HEADER.freeze
    # ============================================================
    # Managed by HELIOS — DO NOT EDIT MANUALLY!
    #
    # This file stores your HELIOS configuration.
    # It is rewritten whenever you apply changes in HELIOS.
    # Use the HELIOS web interface to modify your configuration.
    # ============================================================
  HEADER

  # Hash wrapper that allows method-style access: config.system.timezone
  class Data < Hash
    def self.wrap(hash)
      wrapped = new
      (hash || {}).each do |k, v|
        wrapped[k.to_s] = v.is_a?(Hash) ? wrap(v) : v
      end
      wrapped
    end

    def method_missing(name, ...)
      self[name.to_s]
    end

    def respond_to_missing?(name, include_private = false)
      key?(name.to_s) || super
    end
  end

  def self.path
    File.join(Rails.configuration.data_path, 'helios', YAML_FILENAME)
  end

  def self.delete!
    FileUtils.rm_f(path)
    Current.configuration = nil
  end

  # Serialize a config hash to the canonical YAML representation, including
  # the header comment. Used by save! and by fixture-generation tasks.
  def self.dump(data)
    YAML_HEADER + YAML.dump(data)
  end

  def self.current
    Current.configuration ||= new(path)
  end

  # In-memory Configuration from a raw data hash. Used by the import pipeline
  # to dry-run Export::Env against intermediate extractor data without
  # touching disk.
  def self.from_data(data)
    config = allocate
    config.send(:initialize_from_data, data)
    config
  end

  # Load and parse a config.yaml file from disk, returning the raw hash. Returns
  # an empty hash when the file is missing or empty. Centralizes the YAML
  # loader options (permitted classes) shared with ConfigurationMigrator.
  #
  # The parsed data is cached process-wide, keyed by file mtime — every request
  # builds a fresh Configuration instance (see `.current`) which used to re-parse
  # the YAML. Each call returns a deep_dup so per-instance mutations
  # (`#update`, `#save!`, ConfigurationMigrator) stay local; the atomic file
  # rename in `#save!` / `write_atomic!` bumps mtime and the next loader sees
  # the updated content.
  def self.load_file(path)
    return {} unless File.exist?(path)

    mtime = File.mtime(path).to_f
    Rails.cache.fetch([:configuration_data, path, mtime]) { parse_yaml_file(path) }.deep_dup
  end

  def self.parse_yaml_file(path)
    YAML.safe_load_file(path, permitted_classes: [Date]) || {}
  end
  private_class_method :parse_yaml_file

  def self.singleton?(setting)
    setting.to_s.in?(SINGLETONS)
  end

  def self.valid?(setting)
    setting.to_s.in?(ALL)
  end

  def self.source?(setting)
    setting.to_s.in?(ALL_SOURCES)
  end

  def initialize(path)
    @path = path
    @data = self.class.load_file(path)
  end

  # Used by Configuration.from_data to skip disk I/O. Reuses Configuration's
  # full surface area (singleton accessors, helper predicates) without going
  # through the file-backed initializer.
  def initialize_from_data(data)
    @path = nil
    @data = (data || {}).deep_stringify_keys
  end
  private :initialize_from_data

  # Dynamic singleton accessors: config.system, config.forecast, config.senec, etc.
  # Sensors are excluded: that section has a hash-of-hashes shape and needs
  # its own sanitation (see #sensors).
  (SINGLETONS - %w[sensors]).each do |setting|
    define_method(setting) do
      Data.wrap(@data[setting] || {})
    end
  end

  # --- Sensor access ---

  # List of enabled sensor names
  def enabled_sensors
    @enabled_sensors ||= (@data['sensors'] || {}).keys.select { |name| SensorRegistry.valid?(name) }
  end

  # Get config for a specific sensor
  def sensor_config(name)
    Data.wrap((@data['sensors'] || {})[name.to_s] || {})
  end

  # All sensors using a specific source
  def sensors_with_source(source)
    (@data['sensors'] || {}).select { |_name, config| config['source'] == source.to_s }
  end

  # SENEC fields to exclude from InfluxDB (SENEC_IGNORE): the fields another
  # writer uses in the SENEC measurement, while no SENEC sensor reads them.
  # This is the "switched vendor, kept the measurement" case, for example a
  # new wallbox feeding SENEC:wallbox_charge_power so history and live data
  # line up. An external sensor counts as such a writer, because HELIOS does
  # not know who writes its data.
  def senec_ignore_fields
    _, measurement, read = influx_write('senec', senec)
    claimed = influx_writes(except: nil).flat_map do |writer, other_measurement, fields|
      writer != 'senec' && other_measurement == measurement ? Array(fields) : []
    end
    SensorMappings::SENEC_WRITTEN_FIELDS & (claimed + external_fields(measurement) - read)
  end

  # The fields that external sensors read in `measurement`.
  def external_fields(measurement)
    sensors_with_source('external').filter_map do |name, config|
      mapping = SensorMappings.mapping_for(name, Data.wrap(config), source_measurement: nil).to_s
      mapping.delete_prefix("#{measurement}:") if mapping.start_with?("#{measurement}:")
    end
  end

  # The fields the SENEC sensors read, which the collector must keep writing.
  # A corrected field does not release the original one: the collector keeps
  # writing both, and its backfill needs the original.
  def senec_read_fields
    sensors_with_source('senec').flat_map do |name, config|
      field = SensorMappings.mapping_for(name, Data.wrap(config), source_measurement: nil).split(':', 2).last
      [field, source_field(name, 'senec')].compact
    end
  end

  # Comma-separated form for the SENEC_IGNORE env var.
  def senec_ignore
    senec_ignore_fields.join(',')
  end

  # Sources currently in use by at least one sensor — plus `mqtt` whenever
  # standalone mappings exist and `shelly` whenever standalone devices exist,
  # so the broker / Shelly section stays editable in the UI even when no
  # HELIOS sensor consumes them. A Shelly device that does feed a sensor lives
  # on that `source: shelly` sensor (with its own device_id/host), so it never
  # needs shelly.devices to stay visible. In collectors_only mode the import
  # deliberately skips logical sensors (canonicalization happens on the
  # remote dashboard host), so we fall back to "section is configured" —
  # otherwise senec/shelly stay invisible despite running collectors.
  def active_sources
    used = collected_sources
    used &= DASHBOARD_ONLY_SOURCES if dashboard_only?
    ALL_SOURCES.select { |source| used.include?(source) }
  end

  # The cards the data sources screen puts on display: every source the mode
  # allows, whether or not something reads through it. A source has to be set
  # up before a sensor can read through it, and MQTT needs a running broker
  # before a device can publish at all, so the screen shows the way in instead
  # of waiting for one. In collectors_only mode there are no logical sensors
  # to wait for anyway.
  #
  # Deliberately not folded into #active_sources: an offered source may have
  # no section at all, and #incomplete_sources would read the missing host as
  # a gap that stops the stack.
  def offered_sources
    return SOURCE_CONFIGS if collectors_only?
    return ALL_SOURCES & DASHBOARD_ONLY_SOURCES if dashboard_only?

    ALL_SOURCES
  end

  # Sources a sensor can be put on: the ones that are set up, plus the
  # external input, which has no settings of its own and is therefore always
  # open. A sensor can no longer bring a source into being, that decision is
  # made on the data sources screen alone (see #offered_sources).
  def source_available?(source)
    return tibber_enabled? if source == 'tibber'

    source == 'external' || source_droppable?(source)
  end

  # A source is switched on once it has settings of its own, and it can be
  # switched off again as long as it has settings to take away. One without a
  # section is not droppable, it is simply not set up yet.
  def source_droppable?(source)
    SOURCE_CONFIGS.include?(source) && configured?(source)
  end

  # Switch the source off: the section goes, and with it the collector. Every
  # sensor that reads through the source goes too, because it would have
  # nothing left to read (the card warns and asks first). The SENEC charger
  # steers the battery over the same local API, so it goes with SENEC.
  #
  # For MQTT the broker HELIOS runs goes as well, down to its storage path.
  # That path is the one field no survey can enter again, and a broker
  # switched back on has to find its retained messages.
  def drop_source!(source)
    remove_sensors(sensors_with_source(source).keys)
    update('senec_charger', {}) if source == 'senec'
    drop_mosquitto! if source == 'mqtt'
    update(source, {})
  end

  # The broker section goes, except for the storage path. That path is the one
  # field no survey can enter again: only an import brings it in, and a broker
  # switched back on has to find its retained messages where it left them.
  def drop_mosquitto!
    update('mosquitto', mosquitto.slice(*ConfigSchema::STORAGE_FIELDS))
  end

  # Enable/update a sensor. Returns true if data changed.
  def update_sensor(name, data) # rubocop:disable Naming/PredicateMethod
    @data['sensors'] ||= {}
    raw = data.is_a?(Data) ? data.to_h : data
    sanitized = sanitize_sensor_data(raw, name)
    return false if @data['sensors'][name.to_s] == sanitized

    rename_mapping_name!(sensor_mqtt_name(name), sanitized['mqtt_name'])
    @data['sensors'][name.to_s] = sanitized
    save!
    true
  end

  # Picking SENEC as a source fills in every other sensor the collector can
  # deliver, so a fresh setup does not have to add them one by one.
  #
  # This is a convenience for that first pick, not a rule the configuration
  # keeps enforcing. Once SENEC is established, the sensor set belongs to the
  # user, and a sensor they removed must stay removed. inverter_power is the
  # case that matters: the total and the parts inverter_power_1..5 are
  # alternatives, never both, so a user who adds a second producer removes the
  # total on purpose. Restoring it would silently put house power back on the
  # total alone and drop that producer from the calculation.
  def auto_enable_senec_sensors!
    return [] unless senec_source_new?

    candidates = SensorRegistry::SENSORS.each_key.select do |name|
      SensorRegistry.sources_for(name).include?('senec') && !sensor_enabled?(name)
    end
    candidates.delete('inverter_power') if senec_total_reader(except: 'inverter_power')
    add_sensors(candidates, 'senec')
    candidates
  end

  # The sensor other than `except` that reads the total generation of SENEC.
  # Only one sensor may read it, because a second one counts the same
  # generation again.
  def senec_total_reader(except:)
    enabled_sensors.find do |name|
      config = sensor_config(name)
      name != except && SensorMappings.senec_total?(name, config.source, config.field)
    end
  end

  # True while at most one sensor reads from SENEC. Callers run after saving
  # that sensor, so "one" is the pick that just happened and nothing before it.
  def senec_source_new?
    enabled_sensors.count { |name| sensor_config(name).source == 'senec' } <= 1
  end

  # Disable/remove a sensor
  def remove_sensor(name)
    remove_sensors([name])
  end

  # The same for a whole set, with one write. `save!` serializes and rewrites
  # the entire config.yaml, so a sensor at a time costs one rewrite each, and
  # switching SENEC off takes all 16 sensors the collector can deliver.
  def remove_sensors(names)
    return if names.empty?

    names.each { |name| @data['sensors']&.delete(name.to_s) }
    save!
  end

  # Adds sensors that read from `source` alone, with one write.
  def add_sensors(names, source)
    return if names.empty?

    @data['sensors'] ||= {}
    names.each { |name| @data['sensors'][name] = { 'source' => source } }
    save!
  end
  private :add_sensors

  # Check if a sensor is enabled
  def sensor_enabled?(name)
    (@data['sensors'] || {}).key?(name.to_s)
  end

  # Standalone topics that mqtt-collector writes into InfluxDB without
  # feeding a HELIOS sensor. Stored under mqtt.mappings (mqtt-collector's
  # native key); addressed by zero-based index.
  def mqtt_topics
    Array(@data.dig('mqtt', 'mappings'))
  end

  def mqtt_topic(index)
    mqtt_topics[index.to_i]
  end

  def add_mqtt_topic(data)
    write_mqtt_topics(mqtt_topics + [sanitize_fields(fold_computed_formula(data, ''), MQTT_TOPIC_FIELDS)])
  end

  def update_mqtt_topic(index, data)
    list = mqtt_topics.dup
    previous = list[index.to_i]
    return unless previous

    sanitized = sanitize_fields(fold_computed_formula(data, ''), MQTT_TOPIC_FIELDS)
    rename_mapping_name!(previous['name'], sanitized['name'])
    list[index.to_i] = sanitized
    write_mqtt_topics(list)
  end

  def remove_mqtt_topic(index)
    list = mqtt_topics.dup
    return unless list.delete_at(index.to_i)

    write_mqtt_topics(list)
  end

  def shelly_devices
    Array(@data.dig('shelly', 'devices'))
  end

  # Every physical device the Shelly collector polls, in a uniform
  # device-shaped form (host/device_id/measurement/password/invert_power) —
  # regardless of whether it is represented on a `source: shelly` sensor
  # (device feeds a dashboard sensor) or as a standalone shelly.devices entry
  # (no consuming sensor). The export rolls both into a single CSV collector,
  # so a stack mixing the two stays intact. Sensors come first (config order),
  # then standalone devices.
  #
  # Deduplicated by physical identity: a 3-phase Shelly (3EM) feeds several
  # sensors (power_a/power_b/power_c) off one host+measurement, but the
  # collector must poll that device only once.
  def shelly_collector_devices
    from_sensors = sensors_with_source('shelly').map do |_name, config|
      {
        'host' => config['shelly_host'],
        'device_id' => config['shelly_device_id'],
        'measurement' => config['measurement'],
        'password' => config['shelly_password'],
        'invert_power' => config['shelly_invert_power'],
      }.compact
    end

    # Sensor-derived devices are sorted by measurement (case-insensitive) so the
    # exported CSV order is stable and matches the historical alphabetized order
    # of the former shelly.devices list. Standalone entries keep their stored
    # order, appended afterwards — pure-standalone stacks (collectors-only,
    # ghost devices) thus export byte-for-byte as before.
    from_sensors
      .uniq { |d| d.values_at('host', 'device_id', 'measurement') }
      .sort_by { |d| d['measurement'].to_s.downcase } + shelly_devices
  end

  def shelly_cloud?
    shelly&.connection == 'cloud'
  end

  def shelly_device(index)
    shelly_devices[index.to_i]
  end

  def add_shelly_device(data)
    write_shelly_devices(shelly_devices + [sanitize_fields(data, SHELLY_DEVICE_FIELDS)])
  end

  def update_shelly_device(index, data)
    list = shelly_devices.dup
    return unless list[index.to_i]

    list[index.to_i] = sanitize_fields(data, SHELLY_DEVICE_FIELDS)
    write_shelly_devices(list)
  end

  def remove_shelly_device(index)
    list = shelly_devices.dup
    return unless list.delete_at(index.to_i)

    write_shelly_devices(list)
  end

  # Shelly devices that write where a sensor of another collector writes:
  # stale leftovers from moving the consuming sensor to a different source.
  # Shelly and external sensors do not count, since the external writer may
  # well be the shelly-collector itself.
  def shadowed_shelly_devices
    writes = (@data['sensors'] || {}).slice(*enabled_sensors).filter_map do |name, config|
      influx_write("sensor:#{name}", config) unless config['source'] == 'shelly'
    end
    shelly_devices.select.with_index do |device, i|
      _, measurement, fields = influx_write("shelly_device:#{i}", device)
      writes.any? do |_, other_measurement, other_fields|
        other_measurement == measurement && fields_overlap?(fields, other_fields)
      end
    end
  end

  # Drops shelly.devices entries that another collector already writes, so a
  # shelly-collector left without any device can be orphaned in /services.
  # Returns true when something was removed.
  def prune_shadowed_shelly_devices! # rubocop:disable Naming/PredicateMethod
    shadowed = shadowed_shelly_devices
    return false if shadowed.empty?

    write_shelly_devices(shelly_devices - shadowed)
    true
  end

  # --- Source requirements ---

  def senec_required?
    sensors_with_source('senec').any?
  end

  def mqtt_required?
    sensors_with_source('mqtt').any?
  end

  # HELIOS runs the broker itself. The collector then reaches it over the
  # internal network, so host, port and SSL of a foreign broker are neither
  # asked for nor emitted (see Export::Services::Mosquitto).
  #
  # Read off the raw data: the export asks several times per run, and the
  # `mqtt` reader would rebuild every mapping sub-hash for one boolean.
  def mqtt_broker_managed?
    @data.dig('mqtt', 'broker_managed') == true
  end

  def shelly_required?
    sensors_with_source('shelly').any?
  end

  def forecast_required?
    sensors_with_source('forecast').any?
  end

  # A forecast collector is actually running, so `INFLUX_MEASUREMENT_FORECAST`
  # is emitted and holds data. Mirrored by
  # `Export::Services::ForecastCollector.enabled?`. Sensor-driven, hence always
  # false in collectors_only mode.
  def forecast_available?
    forecast_required? && forecast.forecast.present?
  end

  # Tibber is not sensor-driven (it writes a standalone Prices measurement),
  # so there is no `sensors_with_source` gate. It runs whenever an API token
  # has been configured. The prices exist for the SENEC charger, but collecting
  # them without one is a valid (if exotic) choice: it builds the history a
  # future consumer could read.
  def tibber_enabled?
    tibber.token.present?
  end

  # The Tibber prices reach the dashboard through a price sensor. Switching
  # Tibber on sets up the first free one, unless a sensor reads through Tibber
  # already, from an earlier contract for example. A stack without a
  # dashboard gets none, as the sensor would start one. Returns its name or
  # nil.
  def auto_enable_tibber_price_sensor!
    return unless tibber_enabled? && dashboard_required? && sensors_with_source('tibber').empty?

    name = SensorRegistry::PRICE_SENSORS.find { it.start_with?('electricity_price') && !sensor_enabled?(it) }
    add_sensors([name], 'tibber') if name
    name
  end

  # Only the dashboard of the Development channel reads the price sensors so
  # far. A price sensor already set up stays on display, so it can go again.
  def price_sensors_offered?
    dashboard_develop? || SensorRegistry::PRICE_SENSORS.any? { sensor_enabled?(it) }
  end

  # The mappings that .env and compose.yaml hand on. A dashboard of another
  # channel does not read the price sensors, so they stay out of its
  # environment.
  def exported_sensor_mappings
    return effective_sensor_mappings if dashboard_develop?

    effective_sensor_mappings.except(*SensorRegistry::PRICE_SENSORS)
  end

  # The charger steers the battery over the local API, so it needs a battery
  # that HELIOS queries locally — V2.1/V3 with the local adapter. Cloud access
  # (Home 4, or a V3 in cloud mode) offers no such control, so charging is not
  # offered there at all, and a stack that pairs the two is refused outright
  # (see Import::CompatibilityCheck). `adapter == 'local'` implies V3/V2.1,
  # since Home 4 forces cloud access.
  #
  # Full mode only, asked of `mode` rather than of the sections: a
  # collectors_only host has no forecast to read (see #forecast_available?),
  # and a dashboard_only one has no battery — #enforce_mode_constraints! drops
  # the senec section there, but only for data that went through it. A config
  # read straight from disk or built via .from_data (the migration does) still
  # carries the old section, so the mode has to be checked here.
  def senec_charger_offered?
    senec.adapter == 'local' && mode == ConfigSchema::MODE_FULL
  end

  # The charger skips grid charging when enough PV yield is expected, so it also
  # reads the forecast. Until a forecast collector runs, the survey names the
  # missing dependency instead of offering the charging questions.
  def senec_charger_configurable?
    senec_charger_offered? && forecast_available?
  end

  # Charging is switched on. The Software survey can leave an `image` behind in
  # an otherwise blanked section, so the section's mere presence says nothing —
  # only its actual tuning does.
  def senec_charger_enabled?
    senec_charger.except('image').present?
  end

  # Export gate: everything the charger's compose service references must exist —
  # a local battery to steer (SENEC_HOST/SENEC_SCHEMA), the Tibber prices
  # (${INFLUX_MEASUREMENT_PRICES}) and the forecast
  # (${INFLUX_MEASUREMENT_FORECAST}).
  def senec_charger_available?
    senec_charger_configurable? && tibber_enabled?
  end

  # Field that must be set for the source's collector to start. Listed per
  # source to avoid treating a partially-filled section ({measurement: 'foo'})
  # as configured.
  SOURCE_REQUIRED_FIELDS = {
    'senec' => 'version',
    'mqtt' => 'mqtt_host',
    'shelly' => 'connection',
    'forecast' => 'forecast',
  }.freeze

  # What a standalone entry may store: every field of a mapping, so the
  # allowlist can never fall behind what the export emits.
  MQTT_TOPIC_FIELDS = ConfigSchema::MQTT_MAPPING_FIELDS

  SHELLY_DEVICE_FIELDS = %w[name measurement host device_id password invert_power].freeze

  def incomplete_sources
    @incomplete_sources ||= active_sources.select do |source|
      SOURCE_CONFIGS.include?(source) && !source_complete?(source)
    end
  end

  def incomplete?
    incomplete_sources.any?
  end

  # Local-mode InfluxDB fields (org/bucket/token) are auto-generated and
  # survive a mode switch, so a plain "section configured?" check would
  # mis-report a half-empty target as ready. The deployment survey asks for the
  # address along with the mode, so a gap here comes from an import, and the
  # warning goes on the setting that owns the question.
  def incomplete_external_influxdb?
    collectors_only? && influxdb.host.blank?
  end

  # system_general carries the user-supplied basics (currently the PV
  # commissioning date), and the date is never auto-filled. The commissioning
  # screen asks for it before any other screen opens, so a gap here comes from
  # an import. In collectors_only mode the date is not asked for at all: it
  # belongs to the dashboard, which runs on another host.
  def incomplete_system_general?
    !collectors_only? && system.installation_date.blank?
  end

  # True while the one answer the mode needs is still missing. The
  # commissioning screen asks for it before any other screen opens (see
  # ApplicationController#require_commissioning), which is what keeps every
  # setting behind that gate free of a sign saying it is still empty.
  #
  # Exactly one of the two applies per mode, so the commissioning screen
  # always has one survey to render.
  def commissioning_incomplete?
    incomplete_external_influxdb? || incomplete_system_general?
  end

  # True while a data source is still open, either because one of its own
  # fields is empty or because a pvnode v1 forecast misses its location. The
  # Data Sources screen carries the warning sign in that state.
  def incomplete_datasources?
    incomplete? || incomplete_forecast_location?
  end

  # Setting ids that are still incomplete and therefore block stack start.
  # Single source of truth for both the per-setting warning badges and the
  # overall #configuration_complete? gate.
  def incomplete_settings
    ids = incomplete_sources.dup
    # incomplete_sources flags 'forecast' only when the `forecast` field itself
    # is blank; incomplete_forecast_location? applies only when it is present.
    # The two target disjoint states and never flag 'forecast' together.
    ids << 'forecast' if incomplete_forecast_location?
    ids << 'deployment' if incomplete_external_influxdb?
    ids << 'system_general' if incomplete_system_general?
    ids
  end

  # pvnode API v2 is site-based: a configured site ID selects it, and location
  # and all PV strings live on the pvnode site rather than in HELIOS. Ships on
  # the stable channel since forecast-collector v0.10.0. The .env / compose
  # exporters read this as the single switch. The survey requires the site ID,
  # so only an installation from before that still uses v1.
  def forecast_pvnode_v2?
    forecast_pvnode? && forecast.forecast_pvnode_site_id.present?
  end

  # The forecast collector writes the clear-sky and the temperature forecast.
  def forecast_pvnode?
    forecast.forecast == 'pvnode'
  end

  # Of all forecast sensors, the provider decides only on the band and on
  # the clear-sky and temperature forecast.
  def forecast_writes?(sensor_name)
    return forecast_pvnode? if SensorRegistry::PVNODE_SENSORS.include?(sensor_name)
    return forecast_band_written? if SensorRegistry::PVNODE_V2_SENSORS.include?(sensor_name)

    true
  end

  # The forecast collector writes the variability band of the PV forecast.
  def forecast_band_written?
    forecast_pvnode_v2? && Forecast::PvnodeRules.plus_plan?(forecast.forecast_pvnode_paid)
  end

  # The same, and a sensor reads the PV forecast itself from that collector.
  def forecast_band_delivered?
    forecast_band_written? && sensor_config('inverter_power_forecast').source == 'forecast'
  end

  # Enables the sensors of the band that are not yet configured.
  def auto_enable_forecast_band_sensors!
    return [] unless forecast_band_delivered?

    candidates = SensorRegistry::PVNODE_V2_SENSORS.reject { |name| sensor_enabled?(name) }
    add_sensors(candidates, 'forecast')
    candidates
  end

  # The location-based pvnode API v1 cannot produce a forecast without the
  # site location and the first roof string. A pvnode setup without a site ID
  # uses v1, so any missing field marks the section incomplete. The survey no
  # longer offers these fields, the site ID it requires completes the section.
  PVNODE_V1_REQUIRED_FIELDS = %w[
    forecast_latitude
    forecast_longitude
    forecast_declination1
    forecast_pvnode_azimuth1
    forecast_kwp1
  ].freeze

  def incomplete_forecast_location?
    return false unless forecast_required?

    return false unless forecast_pvnode? && !forecast_pvnode_v2?

    fc = forecast
    PVNODE_V1_REQUIRED_FIELDS.any? { |field| fc.public_send(field).blank? }
  end

  def setting_incomplete?(setting)
    incomplete_settings.include?(setting)
  end

  # True when the configuration holds everything required to bring the stack
  # up: setup is done and no required section is still incomplete. Single
  # source of truth for every start affordance (status-bar button, compose-up
  # endpoints).
  def configuration_complete?
    setup_completed? && incomplete_settings.empty?
  end

  # Ingest recalculates house_power when a balcony power plant feeds into
  # the home grid and distorts the inverter-reported value. It runs alongside
  # the local InfluxDB only — in collectors_only mode there is nothing to
  # recalculate.
  #
  # SOLECTRUS routes ALL producers through Ingest so it can recompute
  # house_power from the complete picture (roof + balcony + grid + battery −
  # wallbox − heatpump …). An input HELIOS does not manage is part of that
  # picture too: Ingest speaks the InfluxDB write API, so an external source
  # reaches it by writing to its address instead of the database. HELIOS names
  # that address wherever such a source is configured (Export::IngestEndpoint,
  # SensorRow::Component) — a source that keeps writing to InfluxDB
  # leaves the recalculation without one of its terms, and Ingest then writes
  # no house_power at all.
  def ingest_required?
    ingest_offered? && ingest.active != false
  end

  # A balcony power plant is the one reason to run Ingest, so its flag decides
  # whether the service is on offer at all. Whether it then runs is the user's
  # call (the switch in the Ingest settings): a smart-home system can deliver a
  # house power that is already correct, and recalculating it would replace the
  # user's own result with ours.
  def ingest_offered?
    !collectors_only? && balcony_sensors.any?
  end

  # The dashboard looks up addresses for any car, not only one with a location
  # sensor: a charging session entered by hand gets an address too.
  def geocoding_offered?
    mapped_car_roles.any?
  end

  # The roles of the mapped car sensors, without the number of the car. Only
  # a sensor with a complete mapping reaches the dashboard.
  def mapped_car_roles
    effective_sensor_mappings.keys.filter_map { |name| SensorRegistry.car_role(name) }
  end

  def timezone
    system.timezone.presence || 'Europe/Berlin'
  end

  # ISO 4217 code. The dropdown stores the code directly (common choices and
  # the free-text "other" value alike), upcased so config.yaml casing never
  # leaks into .env.
  def currency
    system.currency.presence&.strip&.upcase || 'EUR'
  end

  # A price carries the currency of the installation in its unit.
  def sensor_unit(sensor_name)
    unit = SensorRegistry.unit_for(sensor_name)
    SensorRegistry.price?(sensor_name) ? "#{currency}#{unit}" : unit
  end

  # ISO 3166 code of the chosen country, else the one of the timezone. Nil
  # for a country not in COUNTRIES.
  def country
    chosen = system.country.presence || COUNTRY_BY_TIMEZONE[timezone]
    chosen if COUNTRIES.include?(chosen)
  end

  # Enabled Ingest inputs (INGEST_SENSORS) fed by an external source. They only
  # reach the house_power recalculation when that source writes to Ingest
  # instead of InfluxDB, so every place that explains the endpoint asks for
  # this list.
  def external_ingest_inputs
    @external_ingest_inputs ||= enabled_sensors.select do |name|
      SensorRegistry::INGEST_SENSORS.include?(name) &&
        sensor_config(name).source.to_s == 'external'
    end
  end

  # Fills app_host from the host the browser used, if the field is still empty.
  # Nothing sets it on a fresh install (bootstrap/install.sh writes no
  # APP_HOST), and an imported stack without APP_HOST keeps it empty, yet
  # HELIOS needs the address for the dashboard and for the Ingest endpoint it
  # asks external sources to write to.
  #
  # A loopback name is skipped: it only names the machine to itself, so it
  # would send another machine to itself. The field then stays empty, and
  # every caller falls back to the port alone.
  #
  # Nothing is adopted once a reverse proxy is in play. The field then holds a
  # domain, and the address bar names it nowhere: reached directly, the bar
  # carries the address of the machine, and reached through the proxy it
  # carries the host HELIOS itself answers on, which is not the host the stack
  # is routed at. The form that chooses the mode asks for the domain itself, so
  # a guess would answer a question already asked, with the one value it must
  # not hold.
  def adopt_request_host!(host)
    return if public_host.present? || app_host_must_be_a_domain?

    host = HostAddress.normalize(host)
    return if host.blank? || HostAddress.loopback?(host)
    return unless store_section_field('system', 'app_host', host)

    save!
  end

  # Whether the form of `setting` asks for app_host. A save through it carries
  # the user's own answer, an empty one included, so nothing may fill the field
  # in behind it (see Configurations::SettingsController#adopt_request_host!).
  def self.asks_for_app_host?(setting)
    BORROWED_FIELDS.dig(setting.to_s, 'app_host').present?
  end

  # The address the stack answers on from outside. One field holds it in every
  # mode: the domain a managed Traefik answers on, the domain an external proxy
  # routes, or the address of the machine where no proxy runs.
  def public_host
    system.app_host.presence
  end

  # --- Deployment mode ---

  def mode
    @mode ||= deployment.mode.presence || ConfigSchema::MODE_FULL
  end

  def collectors_only?
    mode == ConfigSchema::MODE_COLLECTORS_ONLY
  end

  def dashboard_only?
    mode == ConfigSchema::MODE_DASHBOARD_ONLY
  end

  # The dashboard runs on the Development channel, which carries features
  # before their release.
  def dashboard_develop?
    software_channel_for(:DASHBOARD, dashboard.image) == 'develop'
  end

  # Reverse-proxy "external Traefik" mode: an external proxy routes to the
  # stack's published host ports, so HELIOS runs no Traefik of its own; an
  # optional bind_ip pins where the ports are published. The stored `mode` says
  # so, and nothing else: this mode publishes the ports, binds them and marks
  # the TLS the proxy terminates without an address of its own. The callers
  # that need the address ask for it separately (see Export::PublicUrl,
  # Export::IngestEndpoint and Export::TraefikConfig).
  def reverse_proxy_external?
    reverse_proxy.mode == 'external'
  end

  # A Docker network the stack joins besides its own. Two stacks carry one,
  # and the mode tells them apart.
  #
  # In the external mode it is how the proxy reaches the stack: the proxy is on
  # that network and finds every service by name, so the stack publishes no
  # host port at all and stays off the host's interfaces.
  #
  # In any other mode it is a network the stack was adopted on, usually a
  # parent compose stack's. Nothing is routed over it, every service joins it
  # the way the adopted stack had it, and the published ports stay.
  def reverse_proxy_network
    reverse_proxy.proxy_network.presence
  end

  # Whether the external proxy reaches the stack over that network instead of
  # over published host ports.
  def reverse_proxy_on_shared_network?
    reverse_proxy_external? && reverse_proxy_network.present?
  end

  # Whether the proxy on that network reads Traefik labels. Only then does
  # HELIOS write routers for it; an nginx or a Caddy carries its own routes and
  # needs the network membership alone.
  def reverse_proxy_labels?
    reverse_proxy_on_shared_network? && reverse_proxy.proxy_entrypoint.present?
  end

  # Reverse-proxy "managed Traefik" mode: HELIOS runs its own Traefik for the
  # configured address and routes the dashboard/influxdb through it via labels
  # (no published host ports). The internal counterpart to
  # reverse_proxy_external?.
  #
  # The address is part of the answer, not just the mode: Traefik routes by
  # host rule, and a rule with nothing in it matches nothing. A stack that
  # names no address keeps its published ports until the form supplies one.
  def reverse_proxy_managed?
    !collectors_only? && reverse_proxy.mode == 'internal' && public_host.present?
  end

  # Whether the address field takes a domain instead of the address of the
  # machine. Either proxy routes the stack at a host of its own, and nothing
  # outside the form knows it, so a caller that would otherwise fill the field
  # from the browser asks this first (see #adopt_request_host! and
  # Surveys::ReverseProxy::Survey).
  #
  # The stored mode alone answers it, which is wider than
  # reverse_proxy_managed?: a hand-edited configuration can name the managed
  # mode before it names an address.
  def app_host_must_be_a_domain?
    reverse_proxy.mode.present? && reverse_proxy.mode != 'none'
  end

  # Settings visible in the configuration UI for the current mode. Ingest is
  # inserted right after influxdb whenever a balcony sensor offers it — the
  # two services sit next to each other in the data path and read more naturally
  # as neighbors on the card grid. In dashboard_only mode the influxdb card is
  # hidden (its only toggle is forced on there), so Ingest lands at the end.
  def visible_settings
    base = case mode
           when ConfigSchema::MODE_COLLECTORS_ONLY then COLLECTORS_ONLY_SETTINGS
           when ConfigSchema::MODE_DASHBOARD_ONLY then DASHBOARD_ONLY_SETTINGS
           else SETTINGS
           end
    base -= %w[dashboard_geocoding] unless geocoding_offered?
    return base unless ingest_offered?

    insert_at = base.index('influxdb')
    insert_at ? base.dup.insert(insert_at + 1, 'ingest_settings') : base + %w[ingest_settings]
  end

  # The Settings page, group by group: every setting the mode makes visible,
  # clustered by SETTINGS_BY_GROUP. A group the mode leaves empty drops out.
  def grouped_settings
    visible = visible_settings
    SETTINGS_BY_GROUP.each_with_object({}) do |(group, settings), result|
      present = settings & visible
      result[group] = present if present.any?
    end
  end

  def balcony_sensors
    @balcony_sensors ||= SensorRegistry::BALCONY_CAPABLE_SENSORS.select do |name|
      sensor_enabled?(name) && sensor_config(name).is_balcony
    end
  end

  # --- Sensor mappings for .env generation ---

  # Effective sensor mappings derived from sensor configuration
  def effective_sensor_mappings
    @effective_sensor_mappings ||= enabled_sensors.each_with_object({}) do |name, mappings|
      config = sensor_config(name)
      mapping = SensorMappings.mapping_for(
        name, config,
        source_measurement: source_measurement(config.source), source_field: source_field(name, config.source)
      )
      mappings[name] = mapping if mapping
    end
  end

  # Why `config`, saved as `owner`, cannot write where it would, as
  # [reason, measurement, detail], or nil. Two writers on one
  # measurement:field overwrite each other. SENEC, Forecast, Tibber and the
  # public-data collector own their measurement alone, and a Shelly device
  # writes all its fields. SENEC keeps only the fields its sensors read and
  # leaves the rest to others.
  #
  # :reserved - the measurement belongs to the collector `detail` names
  # :taken    - `config` needs the whole measurement, another writer is there
  # :shelly   - a Shelly device needs all its fields, another writer uses one
  # :field    - another writer uses the field `detail`
  def influx_write_conflict(owner, config)
    writer, measurement, fields = influx_write(owner, config)
    return unless measurement

    rival = influx_writes(except: owner).find do |other_writer, other_measurement, other_fields|
      other_writer != writer && other_measurement == measurement && fields_overlap?(fields, other_fields)
    end
    influx_conflict_reason(writer, measurement, fields, rival) if rival
  end

  # What the collector of a fixed source writes into. Nothing else has a
  # measurement of its own: every other source carries it per sensor.
  def source_measurement(source)
    return nil unless source.to_s.in?(SensorMappings::FIXED_SOURCES)

    setting_data(source).measurement
  end

  # The field a sensor reads instead of the default one of its source, or nil.
  def source_field(sensor_name, source)
    SensorMappings::SENEC_CORRECTED_FIELDS[sensor_name] if source.to_s == 'senec' && senec_power_factors
  end

  # The collector corrects with local access only and refuses to start when
  # the variable is set for the cloud.
  def senec_power_factors
    senec.wallbox_power_factors.presence unless senec.adapter == 'cloud'
  end

  # Sensor names excluded from house power calculation
  def excluded_from_house_power
    enabled_sensors.select do |name|
      sensor_config(name).exclude_from_house_power == true
    end.map(&:upcase)
  end

  # --- Generic singleton access ---

  # For real singletons, returns the section hash. For mini-survey IDs,
  # returns the slice the mini-survey owns (a `slice` of its parent section).
  # Borrowed fields (see BORROWED_FIELDS) and the `software` matrix are merged
  # in so form prefill and `configured?` see the survey's full view.
  def setting_data(setting)
    setting = setting.to_s
    return software_setting_data if setting == 'software'
    return read_only_setting_data(setting) if READ_ONLY_SETTINGS.include?(setting)

    Data.wrap(merge_borrowed_fields(own_section_data(setting), setting))
  end

  # Create or update a setting. Returns true if data changed.
  #
  # For real singletons (`'system'`, `'backup'`, …) the whole section is
  # replaced by the incoming hash — the survey's view of the section is the
  # full truth. An empty hash removes the section altogether.
  #
  # For mini-survey IDs (`'system_security'`, …) only the keys the mini-survey
  # owns are touched: present keys overwrite, missing keys are deleted, and any
  # other keys in the singleton (owned by sibling mini-surveys) survive
  # untouched.
  #
  # Borrowed fields (see BORROWED_FIELDS) are split off first and written into
  # their own `dashboard` keys, never into the survey's own section.
  def update(setting, data)
    setting = setting.to_s
    return update_software(data) if setting == 'software'
    raise ArgumentError, "Setting '#{setting}' is read-only" if READ_ONLY_SETTINGS.include?(setting)

    raw = normalize_app_host(deep_unwrap(data))
    borrowed_changed = store_borrowed_fields!(setting, raw)
    changed = write_section(setting, raw) || borrowed_changed

    save! if changed
    changed
  end

  def configured?(setting)
    setting_data(setting).present?
  end

  # The dashboard displays sensors, and Postgres and Redis exist for the
  # dashboard alone. The first sensor is what brings the three into being.
  #
  # From then on the section in config.yaml keeps them: Export::Builder writes
  # it once the answer below is yes, and reads the same answer to decide
  # whether to write it (see OPTIONAL_SECTIONS). What the two make together is
  # a one-way switch. Without it, deleting the last sensor would take a
  # running dashboard and the two databases behind it down, minutes before the
  # next sensor brings them back, and an adopted stack that carries no sensor
  # mapping would lose them on the first export.
  def dashboard_required?
    !collectors_only? && (enabled_sensors.any? || configured?('dashboard'))
  end

  # Something writes measurements into the local InfluxDB: a sensor, a
  # standalone topic or Shelly device that feeds it without a sensor of its
  # own, or the Tibber collector, which writes its prices on the token alone
  # and has no sensor to hang on. Every other collector needs a sensor, so
  # `enabled_sensors` covers it. In collectors_only mode the target is a
  # database elsewhere.
  #
  # The stored section holds the database in the same one-way way as the
  # dashboard above, and for a stronger reason: it carries the measurements.
  def influxdb_required?
    return false if collectors_only?

    enabled_sensors.any? || mqtt_topics.any? || shelly_devices.any? || tibber_enabled? ||
      configured?('influxdb')
  end

  # Whether the installation has anything to run. A sensor is the usual
  # answer, but not the only one. HELIOS runs the broker before a single
  # device publishes into it, which is the whole point of running it: a device
  # can publish only once a broker is reachable. A standalone topic or Shelly
  # device writes to InfluxDB without a sensor of its own, and in
  # collectors_only mode no logical sensors are imported at all
  # (canonicalization lives on the remote dashboard host). #active_sources
  # covers the latter two.
  def setup_completed?
    return true if enabled_sensors.any?
    return true if mqtt_broker_managed?

    active_sources.any?
  end

  # Access unmanaged services and env vars
  def unmanaged
    Data.wrap(@data[UNMANAGED_KEY] || {})
  end

  # Store unmanaged services and env vars. Drop the key entirely when empty so
  # removing the last unmanaged service leaves no dangling `_unmanaged:` line.
  def update_unmanaged(data)
    if data.presence
      @data[UNMANAGED_KEY] = data
    else
      @data.delete(UNMANAGED_KEY)
    end
    save!
  end

  # True when `name` is a service preserved verbatim from an existing
  # installation (under `_unmanaged.services`) — HELIOS exports it but does
  # not manage its definition, so it can only be removed, never re-added.
  def unmanaged_service?(name)
    unmanaged_services.key?(name.to_s)
  end

  # Permanently drop an unmanaged service from the configuration. Its
  # env_values live inside the service entry and are removed with it; the
  # top-level `_unmanaged.env_vars` (orphan .env lines) are left untouched.
  # Returns false when no such unmanaged service exists.
  def remove_unmanaged_service(name) # rubocop:disable Naming/PredicateMethod
    return false unless unmanaged_service?(name)

    section = @data[UNMANAGED_KEY]
    services = section['services']
    services.delete(name.to_s)
    section.delete('services') if services.blank?
    update_unmanaged(section)
    true
  end

  def save!
    write_yaml_file! if @path

    @enabled_sensors = nil
    @balcony_sensors = nil
    @external_ingest_inputs = nil
    @effective_sensor_mappings = nil
    @incomplete_sources = nil
    @mode = nil
    Current.configuration = nil
  end

  def ordered_data
    result = {}
    stamp_schema_version!(result)
    YAML_ORDER.each { |key| result[key] = @data[key] if @data.key?(key) }
    sanitize_all_sensors!(result) if result.key?('sensors')
    sanitize_sections!(result)
    prune_orphan_ingest!(result)
    result[UNMANAGED_KEY] = @data[UNMANAGED_KEY] if @data.key?(UNMANAGED_KEY)
    result
  end

  # Drop the `ingest:` section when no sensor is flagged as balcony — Ingest is
  # only meaningful for balcony-power recalculation, so an orphan section is
  # configuration noise (and would re-activate the service on export).
  #
  # Skipped while sensor data still holds raw "MEASUREMENT:field" strings
  # (mid-import, before SensorPersister normalizes them to hash form); the next
  # save after persistence reaches the canonical shape and prunes correctly.
  def prune_orphan_ingest!(result)
    return unless result.key?('ingest')

    sensors = result['sensors'] || {}
    return if sensors.each_value.any? { |v| !v.is_a?(Hash) }

    balcony_present = SensorRegistry::BALCONY_CAPABLE_SENSORS.any? do |name|
      sensors.dig(name, 'is_balcony') == true
    end
    return if balcony_present

    result.delete('ingest')
  end

  # Preserve a higher version that may already be stored (e.g. file written
  # by a newer HELIOS) instead of silently downgrading the stamp. Skipped
  # while no migrations are registered, so legacy files stay untouched until
  # the first migration ships.
  def stamp_schema_version!(result)
    existing = @data[SCHEMA_VERSION_KEY].to_i
    target = [existing, ConfigurationMigrations.current_version].max
    result[SCHEMA_VERSION_KEY] = target if target.positive?
  end

  SENSOR_FIELDS_BY_SOURCE = {
    'senec' => %w[source measurement field is_balcony],
    'forecast' => %w[source measurement field],
    'tibber' => %w[source measurement field],
    'external' => %w[source measurement field name exclude_from_house_power is_balcony],
    'shelly' => %w[
      source measurement field name shelly_connection shelly_host shelly_interval shelly_password
      shelly_device_id shelly_invert_power exclude_from_house_power is_balcony
    ],
    # The mapping fields come from the schema, so a new collector option cannot
    # be stripped here while the export still emits it.
    'mqtt' => [
      'source',
      'name',
      *ConfigSchema::MQTT_MAPPING_SENSOR_KEYS.values,
      'exclude_from_house_power',
      'is_balcony',
    ],
  }.freeze

  # The collector behind a standalone entry on /datasources.
  INFLUX_ENTRY_SOURCES = { 'shelly_device' => 'shelly', 'mqtt_topic' => 'mqtt' }.freeze
  private_constant :INFLUX_ENTRY_SOURCES

  private

  # One [writer, measurement, fields] per sensor, standalone Shelly device,
  # MQTT mapping, the Tibber and the public-data collector, except `except`.
  # The SENEC and Forecast collectors run exactly when a sensor reads them, so
  # their sensors stand for them. All sensors of one collector or Shelly
  # device count as one writer.
  def influx_writes(except:)
    owners = enabled_sensors.map { ["sensor:#{it}", @data['sensors'][it]] } +
             shelly_devices.map.with_index { |config, i| ["shelly_device:#{i}", config] } +
             mqtt_topics.map.with_index { |config, i| ["mqtt_topic:#{i}", config] } +
             collector_owners
    owners.filter_map { |owner, config| influx_write(owner, config) unless owner == except }
  end

  # The running collectors that no sensor stands for. The measurements of the
  # public-data collector are fixed, it takes no setting for them.
  def collector_owners
    owners = []
    owners << ['tibber', tibber] if tibber_enabled?
    owners + Export::Services::PublicDataCollector.measurements(self).map do |measurement|
      ['public_data_collector', { 'measurement' => measurement }]
    end
  end

  # `owner` is "sensor:<name>", "shelly_device:<index>", "mqtt_topic:<index>"
  # or the section of a collector with a measurement of its own, like
  # "senec". Fields are nil for a collector that claims the whole
  # measurement. Nil for what no collector of HELIOS writes, like an external
  # sensor.
  def influx_write(owner, config)
    kind, name = owner.split(':', 2)
    source = kind == 'sensor' ? config['source'].to_s : INFLUX_ENTRY_SOURCES.fetch(kind, kind)
    return if source.in?(['', 'external']) || config['skip_write']

    measurement, field = influx_mapping(kind, name, source, config).split(':', 2)
    influx_writer(owner, source, measurement, field, config) if measurement.present?
  end

  # A field is nil for the SENEC section, which stands for all its sensors.
  def influx_writer(owner, source, measurement, field, config)
    return [source, measurement, nil] if source.in?(SensorMappings::EXCLUSIVE_SOURCES)
    return ['senec', measurement, field ? [field] : senec_read_fields] if source == 'senec'
    return [owner, measurement, [field]] unless source == 'shelly'

    device = config.values_at('shelly_host', 'host', 'shelly_device_id', 'device_id').compact_blank.first
    ["shelly:#{device}", measurement, SensorMappings::SHELLY_WRITTEN_FIELDS]
  end

  def influx_conflict_reason(writer, measurement, fields, (other_writer, _, other_fields))
    return [:reserved, measurement, other_writer] if other_writer.in?(SensorMappings::EXCLUSIVE_SOURCES)
    return [:taken, measurement, writer] unless fields
    return [:shelly, measurement] if writer.start_with?('shelly:')

    [:field, measurement, fields.intersection(other_fields).first]
  end

  # Nil fields stand for the whole measurement.
  def fields_overlap?(fields, other_fields)
    fields.nil? || other_fields.nil? || fields.intersect?(other_fields)
  end

  def influx_mapping(kind, name, source, config)
    case kind
    when 'sensor'
      SensorMappings.mapping_for(name, Data.wrap(config), source_measurement: source_measurement(source))
    when *SensorMappings::DEFAULT_MEASUREMENTS.keys
      config['measurement'].presence || SensorMappings::DEFAULT_MEASUREMENTS[kind]
    else
      "#{config['measurement']}:#{config['field']}"
    end
  end

  # `_unmanaged.services` as it sits in the YAML, empty when the stack
  # preserves none. Deliberately not routed through #unmanaged: that wraps
  # every preserved compose entry in a Data reader, which #unmanaged_service?
  # would pay for on every rendered service row, and which
  # #remove_unmanaged_service must not write back into config.yaml.
  def unmanaged_services
    services = @data[UNMANAGED_KEY]&.dig('services')
    services.is_a?(Hash) ? services : {}
  end

  # Synthesises the payload a read-only pseudo-setting's survey prefills
  # with. Routed via `setting_data` so the SettingForm component picks it up
  # without any special-casing on its side.
  def read_only_setting_data(setting)
    case setting
    when 'storage' then Data.wrap(StoragePaths.call(configuration: self))
    end
  end

  # The raw section/slice a survey owns, before borrowed fields are merged in.
  def own_section_data(setting)
    group = SETTING_GROUPS[setting]
    return (@data[group[:singleton]] || {}).slice(*group[:keys]) if group

    (@data[setting] || {}).dup
  end

  # Merges a survey's borrowed fields (see BORROWED_FIELDS) into `base`.
  def merge_borrowed_fields(base, setting)
    BORROWED_FIELDS.fetch(setting, {}).each do |field, section|
      value = (@data[section] || {})[field]
      base[field] = value if value.present?
    end
    base
  end

  # app_host names a machine and nothing else. It arrives as the user pasted
  # it, with the scheme, the port or the path the browser bar carries. Storage
  # holds the host alone, so every reader can put the value into a URL or into
  # a host rule without taking it apart again.
  #
  # A value that leaves no host behind becomes nil and keeps its key. The key
  # is what says the payload spoke for the field: a borrowed field the payload
  # does not name is left untouched (see #store_borrowed_fields!), so a cleared
  # address has to arrive as an answer rather than as a silence.
  def normalize_app_host(raw)
    return raw unless raw.is_a?(Hash) && raw.key?('app_host')

    raw.merge('app_host' => HostAddress.normalize(raw['app_host']))
  end

  # Extracts a survey's borrowed fields from `raw` (mutating it) and writes
  # each into its foreign section. Returns true if any borrowed value changed.
  # `#update` writes the result to disk, so a save that touches both halves of
  # the payload leaves config.yaml complete in one step.
  def store_borrowed_fields!(setting, raw)
    changed = false
    BORROWED_FIELDS.fetch(setting, {}).each do |field, section|
      next unless raw.key?(field)

      changed = true if store_section_field(section, field, raw.delete(field))
    end
    changed
  end

  # Writes a single field into a singleton section without disturbing its
  # other keys. A blank value removes the key (and the section, if it empties).
  def store_section_field(section, field, value) # rubocop:disable Naming/PredicateMethod
    current = @data[section]&.dup || {}
    return false unless section_field_changes?(current, field, value)

    if value.blank?
      current.delete(field)
    else
      current[field] = value
    end

    if current.empty?
      @data.delete(section)
    else
      @data[section] = current
    end
    true
  end

  def section_field_changes?(current, field, value)
    return current.key?(field) if value.blank?

    current[field] != value
  end

  # Writes what is left of the payload once the borrowed fields are split off:
  # into the slice a mini-survey owns, or over the section of its own. An empty
  # section is dropped rather than kept as a stub, the same way #update_grouped
  # and #store_section_field drop theirs: `update(name, {})` then removes the
  # section with every key it holds, including the ones no survey speaks for
  # (`image`, the storage path), which would otherwise come back on the next run
  # of the service.
  def write_section(setting, raw)
    group = SETTING_GROUPS[setting]
    return update_grouped(group, raw) if group
    return false if @data[setting] == raw
    return false if raw.blank? && !@data.key?(setting)

    if raw.blank?
      @data.delete(setting)
    else
      @data[setting] = raw
    end
    enforce_mode_constraints! if setting == 'deployment'
    true
  end

  def update_grouped(group, data) # rubocop:disable Naming/PredicateMethod
    singleton = group[:singleton]
    keys = group[:keys]
    incoming = data.slice(*keys)

    current = @data[singleton]&.dup || {}
    next_section = current.merge(incoming)
    (keys - incoming.keys).each { |k| next_section.delete(k) }

    return false if current == next_section

    if next_section.empty?
      @data.delete(singleton)
    else
      @data[singleton] = next_section
    end
    true
  end

  # Read side of the Software survey: the persisted image URL in each
  # service-owning singleton is mapped back to a `'latest'`/`'develop'` token
  # so the matrix can preselect the right column. Unrecognised URLs (legacy
  # tags, registry overrides) leave the row blank.
  def software_setting_data
    channels = software_channel_tokens
    payload = (@data['system'] || {}).slice(*SOFTWARE_SYSTEM_FIELDS).compact_blank
    payload['service_channels'] = channels if channels.any?
    Data.wrap(payload)
  end

  def software_channel_tokens
    SOFTWARE_SERVICES.each_with_object({}) do |(key, spec), result|
      image = (@data[spec[:singleton]] || {})['image']
      token = software_channel_for(spec[:registry], image)
      result[key] = token if token
    end
  end

  # Write side: translate `'latest'`/`'develop'` tokens into the registry's
  # full image URL and merge into each service's singleton. The update-check
  # fields ride along into `system`.
  def update_software(data)
    raw = deep_unwrap(data)
    changed = apply_software_channels(raw['service_channels'] || {})
    # Grouped semantics for the update-check fields: what the survey submits is
    # the truth, anything it left out is removed. SurveyJS drops the field of
    # the mode that isn't active, so config.yaml never keeps a setting that
    # nothing acts on.
    changed = true if update_grouped(SOFTWARE_SYSTEM_GROUP, raw)
    save! if changed
    changed
  end

  def apply_software_channels(channels)
    changed = false
    SOFTWARE_SERVICES.each do |key, spec|
      token = channels[key]
      next if token.blank?

      image = software_image_for(spec[:registry], token)
      next unless image
      next unless merge_singleton_field(spec[:singleton], 'image', image)

      changed = true
    end
    changed
  end

  def software_channel_for(registry, image)
    return nil if image.blank?

    choices = DockerImages.choices(registry)
    return nil unless choices&.include?(image)

    image_channel(image)
  end

  def software_image_for(registry, token)
    choices = DockerImages.choices(registry)
    return nil unless choices

    choices.find { |image| image_channel(image) == token }
  end

  # The channel token (`'latest'`/`'develop'`) is the tag part of an image URL.
  def image_channel(image)
    image.split(':').last
  end

  def merge_singleton_field(singleton, key, value) # rubocop:disable Naming/PredicateMethod
    current = @data[singleton]&.dup || {}
    return false if current[key] == value

    current[key] = value
    @data[singleton] = current
    true
  end

  def write_yaml_file!
    dir = File.dirname(@path)
    FileUtils.mkdir_p(dir) unless File.directory?(dir)

    tmp_path = "#{@path}.tmp"
    File.write(tmp_path, self.class.dump(ordered_data))
    File.rename(tmp_path, @path)
  end

  def sanitize_fields(data, fields)
    deep_unwrap(data).slice(*fields).compact_blank
  end

  # The surveys ask for the two kinds of formula in two questions, because a
  # formula over a topic reads {value} while a calculated one reads the names
  # of other mappings, and one question could not validate both. mqtt-collector
  # knows a single MAPPING_X_FORMULA, so they are folded here. The UI-only key
  # is dropped by the field slice right after.
  # Only the incoming survey payload carries the UI-only key, so the stored
  # sensors this runs over on every save are returned untouched. Unwrapping
  # them first would rebuild every sensor hash for nothing.
  def fold_computed_formula(data, prefix)
    computed = data["#{prefix}computed_formula"]
    return data if computed.blank?

    deep_unwrap(data).merge("#{prefix}formula" => computed)
  end

  # A sensor can still be stored as a bare "measurement:field" string, so the
  # entry is not always a hash.
  def sensor_mqtt_name(name)
    entry = @data['sensors'][name.to_s]
    entry['mqtt_name'] if entry.is_a?(Hash)
  end

  # Carries a renamed MAPPING_X_NAME into every formula that reads it, in both
  # kinds of entry. Without this the collector would refuse to start on the
  # next export, naming a reference that no mapping defines any more, and that
  # message is only visible in its own log.
  #
  # Clearing a name is not handled here: the surveys make the field mandatory
  # while something reads it, so the case does not arise through the UI.
  def rename_mapping_name!(previous, current)
    return if previous.blank? || current.blank? || previous == current

    from = "{#{previous}}"
    to = "{#{current}}"

    rewrite_formula_key!((@data['sensors'] || {}).values, 'mqtt_formula', from, to)
    rewrite_formula_key!(mqtt_topics, 'formula', from, to)
  end

  def rewrite_formula_key!(entries, key, from, to)
    entries.each do |entry|
      next unless entry.is_a?(Hash) && entry[key]&.include?(from)

      entry[key] = entry[key].gsub(from, to)
    end
  end

  def write_mqtt_topics(list)
    @data['mqtt'] ||= {}
    if list.empty?
      @data['mqtt'].delete('mappings')
    else
      @data['mqtt']['mappings'] = list
    end
    save!
  end

  def write_shelly_devices(list)
    @data['shelly'] ||= {}
    if list.empty?
      @data['shelly'].delete('devices')
    else
      @data['shelly']['devices'] = list
    end
    save!
  end

  # Recursively converts Configuration::Data (and any nested Data) back into
  # plain Hash/Array structures so YAML.safe_load can read them back.
  def deep_unwrap(value)
    case value
    when Hash then value.each_with_object({}) { |(k, v), h| h[k.to_s] = deep_unwrap(v) }
    when Array then value.map { |v| deep_unwrap(v) }
    else value
    end
  end

  def source_complete?(source)
    # A managed broker has no host to fill in — HELIOS knows where it runs.
    return true if source == 'mqtt' && mqtt_broker_managed?

    setting_data(source)[SOURCE_REQUIRED_FIELDS.fetch(source)].present?
  end

  def collected_sources
    used = (@data['sensors'] || {}).each_value.filter_map { |config| config['source'] }.to_set
    used << 'mqtt' if mqtt_topics.any?
    used << 'shelly' if shelly_devices.any?
    SOURCE_CONFIGS.each { |source| used << source if configured?(source) } if collectors_only?
    used
  end

  # Drop config sections that are unreachable in the current mode and rewrite
  # sensors when the mode restricts their sources. Idempotent — re-running on
  # an already clean config is a no-op.
  #
  # Postgres/Redis/Influx data sections (and their auto-generated passwords)
  # stay untouched on purpose: dropping them would orphan the on-disk volumes
  # the next time the mode flips back.
  def enforce_mode_constraints!
    case @data.dig('deployment', 'mode')
    when ConfigSchema::MODE_DASHBOARD_ONLY
      # senec_charger goes with senec: it steers the battery over the local
      # API, so it belongs wherever that hardware is reachable. `tibber` stays,
      # like `forecast` — both only fetch from a public API and keep running
      # alongside the dashboard.
      %w[shelly senec senec_charger mqtt mosquitto].each { |key| @data.delete(key) }
      rewrite_sensors_to_external!
      strip_influxdb_fields!(ConfigSchema::INFLUXDB_EXTERNAL_FIELDS)
    when ConfigSchema::MODE_COLLECTORS_ONLY
      %w[reverse_proxy backup sensors].each { |key| @data.delete(key) }
      strip_influxdb_fields!(ConfigSchema::INFLUXDB_OPTIONAL_FIELDS)
    else
      # MODE_FULL (or missing — defaults to full)
      strip_influxdb_fields!(ConfigSchema::INFLUXDB_EXTERNAL_FIELDS)
    end
  end

  # External InfluxDB connection fields (host/port/schema) belong only in
  # collectors_only mode; local-container fields (publish_port/host_port/
  # use_hashed_tokens) belong only in modes with a local InfluxDB. Switching
  # between modes through the UI used to leave the now-irrelevant fields
  # behind, so the running stack pointed at the wrong target on the next
  # render. Removing them here keeps config.yaml in sync with the mode.
  def strip_influxdb_fields!(fields)
    section = @data['influxdb']
    return unless section.is_a?(Hash)

    fields.each { |field| section.delete(field) }
  end

  def rewrite_sensors_to_external!
    sensors = @data['sensors']
    return unless sensors.is_a?(Hash)

    allowed = SENSOR_FIELDS_BY_SOURCE.fetch('external')
    sensors.transform_values! do |config|
      next config unless config.is_a?(Hash)
      next config if DASHBOARD_ONLY_SOURCES.include?(config['source'])

      config.merge('source' => 'external').slice(*allowed)
    end
  end

  def sanitize_sections!(result)
    result.each do |section, data|
      next unless data.is_a?(Hash)

      fields = ConfigSchema.fields_for(section)
      next unless fields.is_a?(Array)

      result[section] = data.slice(*fields)
    end
  end

  def sanitize_sensor_data(data, name)
    return data unless data.is_a?(Hash)

    source = data['source']
    allowed = SENSOR_FIELDS_BY_SOURCE[source]
    return data unless allowed

    fold_computed_formula(with_payload_type(data, name), 'mqtt_').slice(*allowed).compact_blank
  end

  # The data type of an MQTT sensor is no longer asked for: the sensor decides
  # it (see SensorRegistry.payload_type_for), so the survey does not send one.
  # A stored type stays as it is, even where it deviates, because InfluxDB
  # binds a field to the type first written to it and a changed type stops the
  # collector. Merged before the slice, so the key keeps its place in the file.
  def with_payload_type(data, name)
    return data unless data['source'] == 'mqtt' && data['mqtt_payload_type'].blank?

    type = SensorRegistry.payload_type_for(name)
    type ? data.merge('mqtt_payload_type' => type) : data
  end

  def sanitize_all_sensors!(result)
    raw = result['sensors']
    canonical_order = SensorRegistry::GROUPS.values.flatten
    ordered = canonical_order.each_with_object({}) do |name, hash|
      hash[name] = sanitize_sensor_data(raw[name], name) if raw.key?(name)
    end
    # Append any sensors not in GROUPS (shouldn't happen, but safe)
    raw.each { |name, v| ordered[name] ||= sanitize_sensor_data(v, name) }
    result['sensors'] = ordered
  end
end
