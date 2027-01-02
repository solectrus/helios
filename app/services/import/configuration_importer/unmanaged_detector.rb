module Import
  class ConfigurationImporter
    class UnmanagedDetector # rubocop:disable Metrics/ClassLength
      # All .env variable keys that HELIOS manages (generates in .env).
      #
      # A few are listed although HELIOS writes them no more: APP_DOMAIN, and
      # LETSENCRYPT_EMAIL or TRAEFIK_VOLUME_PATH wherever the Traefik service
      # carries the value itself (see Export::Env::ReverseProxy). An imported
      # stack still holds them, and dropping them from this list would carry
      # them over as a variable of the user's own, back into the file HELIOS
      # writes.
      MANAGED_ENV_KEYS = %w[
        TZ INSTALLATION_DATE CURRENCY COUNTRY ADMIN_PASSWORD SECRET_KEY_BASE
        APP_HOST CO2_EMISSION_FACTOR
        FORCE_SSL WEB_CONCURRENCY FRAME_ANCESTORS UI_THEME NOMINATIM_URL
        INFLUX_EXCLUDE_FROM_HOUSE_POWER
        LOCKUP_CODEWORD TRUSTED_PROXY_RANGES
        POWER_SPLITTER_INTERVAL
        RETENTION_HOURS STATS_PASSWORD
        WATCHTOWER_POLL_INTERVAL WATCHTOWER_SCHEDULE WATCHTOWER_SCOPE WATCHTOWER_CLEANUP
        POSTGRES_PASSWORD
        INFLUX_PASSWORD INFLUX_ORG INFLUX_BUCKET INFLUX_TOKEN
        INFLUX_ADMIN_TOKEN INFLUX_TOKEN_READ INFLUX_TOKEN_WRITE INFLUX_TOKEN_READWRITE
        INFLUX_MEASUREMENT INFLUX_MEASUREMENT_SENEC INFLUX_MEASUREMENT_FORECAST
        INFLUX_MEASUREMENT_SHELLY INFLUX_MEASUREMENT_MQTT INFLUX_MEASUREMENT_PRICES
        TIBBER_TOKEN
        CHARGER_INTERVAL CHARGER_PRICE_MAX CHARGER_PRICE_TIME_RANGE
        CHARGER_FORECAST_THRESHOLD CHARGER_DRY_RUN
        INFLUX_MODE INFLUX_POWER_DATA_TYPE
        APP_DOMAIN LETSENCRYPT_EMAIL
        AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_REGION AWS_BUCKET
        SENEC_ADAPTER SENEC_HOST SENEC_SCHEMA SENEC_LANGUAGE SENEC_INTERVAL
        SENEC_USERNAME SENEC_PASSWORD SENEC_TOTP_URI SENEC_SYSTEM_ID SENEC_IGNORE
        SENEC_REQUEST_MODE SENEC_WALLBOX_POWER_FACTORS
        FORECAST_PROVIDER FORECAST_LATITUDE FORECAST_LONGITUDE
        FORECAST_DECLINATION FORECAST_AZIMUTH FORECAST_KWP
        FORECAST_CONFIGURATIONS FORECAST_INTERVAL
        FORECAST_DAMPING_MORNING FORECAST_DAMPING_EVENING
        FORECAST_HORIZON FORECAST_INVERTER
        FORECAST_SOLAR_APIKEY SOLCAST_APIKEY SOLCAST_SITE
        PVNODE_SITE_ID PVNODE_APIKEY PVNODE_PAID PVNODE_REQUEST_LIMIT PVNODE_EXTRA_PARAMS
        SHELLY_HOST SHELLY_INTERVAL SHELLY_PASSWORD
        SHELLY_CLOUD_SERVER SHELLY_AUTH_KEY SHELLY_DEVICE_ID SHELLY_INVERT_POWER
        MQTT_HOST MQTT_PORT MQTT_SSL MQTT_USERNAME MQTT_PASSWORD
        PGDATA INFLUXD_USE_HASHED_TOKENS
        DB_VOLUME_PATH INFLUX_VOLUME_PATH REDIS_VOLUME_PATH
        INGEST_VOLUME_PATH MOSQUITTO_VOLUME_PATH
      ].freeze

      # Infrastructure .env keys that HELIOS doesn't generate but are well-known
      # SOLECTRUS vars. These are suppressed from unmanaged to avoid noise — HELIOS
      # bakes the corresponding service hostnames/ports directly into compose, so
      # any user-supplied .env values here are dead weight after import.
      INFRASTRUCTURE_ENV_KEYS = %w[
        INFLUX_HOST INFLUX_SCHEMA INFLUX_PORT INFLUX_USERNAME
        DB_HOST DB_USER DB_PASSWORD DB_DATABASE
        REDIS_URL REDIS_HOST REDIS_PORT
        INGEST_HOST INGEST_PORT
        POSTGRES_HOST POSTGRES_USERNAME
      ].freeze

      # Ingest-only env vars HELIOS owns end-to-end: emitted when ingest is
      # active, dropped entirely when it isn't. Without this list they would
      # leak into the env_values of any unmanaged service that absorbed `.env`
      # via `env_file:` once HELIOS stopped emitting them itself.
      INGEST_MANAGED_ENV_KEYS = %w[INGEST_VOLUME_PATH RETENTION_HOURS].freeze

      # Keys HELIOS drops on import instead of preserving as orphans. Three
      # kinds, all of which would otherwise leak into _unmanaged.env_vars:
      #
      #   - Absorbed: translated into sensors/mappings by LegacySensorAdapter
      #     and MqttExtractor::DEPRECATED_TOPIC_VARS, so re-emitting the
      #     original would only cause noise. Likewise the
      #     {FORECAST,SENEC,SHELLY,MQTT}_INFLUX_MEASUREMENT quartet —
      #     non-canonical aliases of INFLUX_MEASUREMENT_* emitted by the Online
      #     Configurator between 2024-03 and 2024-10, whose value round-trips
      #     via the canonical var. (HELIOS_BIND_IP is absorbed the same way but
      #     only conditionally dropped — see absorbed_bind_ip?.)
      #   - Obsolete: superseded by UI-managed settings (e.g. historical prices)
      #     or ignored by newer releases (INFLUX_POLL_INTERVAL since dashboard
      #     v1.2.0).
      #   - Deliberately not modelled: TIBBER_INTERVAL. HELIOS leaves the
      #     tibber-collector at its own default (3600s) — Tibber publishes
      #     prices many hours ahead, so a tuned cadence buys nothing worth a
      #     knob. Keeping the donor's value as an orphan would be worse than
      #     dropping it: the managed collector doesn't list the var, so the
      #     line would sit in .env reaching nothing.
      LEGACY_CONSUMED_ENV_KEYS = %w[
        INFLUX_MEASUREMENT_PV
        FORECAST_INFLUX_MEASUREMENT SENEC_INFLUX_MEASUREMENT
        SHELLY_INFLUX_MEASUREMENT MQTT_INFLUX_MEASUREMENT
        MQTT_FLIP_GRID_POW MQTT_FLIP_BAT_POWER
        DOCKER_INFLUXDB_INIT_MODE DOCKER_INFLUXDB_INIT_USERNAME
        DOCKER_INFLUXDB_INIT_PASSWORD DOCKER_INFLUXDB_INIT_ADMIN_TOKEN
        DOCKER_INFLUXDB_INIT_ORG DOCKER_INFLUXDB_INIT_BUCKET
        POSTGRES_ADMIN_PASSWORD
        ELECTRICITY_PRICE FEED_IN_TARIFF
        INFLUX_POLL_INTERVAL
        TIBBER_INTERVAL
      ].freeze

      # HELIOS-core env vars that belong to the helios container only —
      # never attach them to an unmanaged service even if it uses env_file.
      HELIOS_CORE_ENV_KEYS = %w[ADMIN_PASSWORD SECRET_KEY_BASE].freeze

      def initialize(reader, known_measurements: [], traefik_adopted: true, emitted_canonical_keys: Set.new)
        @reader = reader
        @known_measurements = known_measurements.to_set
        @traefik_adopted = traefik_adopted
        @emitted_canonical_keys = emitted_canonical_keys.to_set
      end

      def detect
        data = {}

        services = normalized_unmanaged_services
        data['services'] = services if services.present?

        volumes = top_level_volumes
        data['volumes'] = volumes if volumes.present?

        orphaned = detect_orphaned_env_vars(services || {})
        data['env_vars'] = orphaned if orphaned.present?

        data.presence
      end

      private

      # Top-level `volumes:` declarations from the source compose. Preserved
      # verbatim so named volumes referenced by managed and unmanaged
      # services (e.g. `influxdb-data:/var/lib/influxdb2`) keep resolving to
      # the same Docker volume after HELIOS regenerates compose.yaml.
      def top_level_volumes
        raw = @reader.raw_compose['volumes']
        return nil unless raw.is_a?(Hash)

        raw.transform_values { |config| config.is_a?(Hash) ? config : {} }.presence
      end

      def normalized_unmanaged_services
        pre = unmanaged_raw_services.transform_values { |config| extract_referenced(config) }
        distribute_env_file_orphans!(pre)
        pre.transform_values { |service| finalize_service(service) }.presence
      end

      # Services HELIOS will not re-emit, in their untouched compose form.
      # extract_referenced works on copies, so these stay readable afterwards.
      def unmanaged_raw_services
        @unmanaged_raw_services ||=
          (@reader.raw_compose['services'] || {}).reject { |name, config| managed_service?(name, config) }
      end

      # First-pass extraction: split the raw compose service config into
      # a stable shape we can enrich in a second pass.
      #
      #   declared  — names directly listed in `environment:` (the service's
      #               own contract — preserved verbatim, not extended)
      #   referenced — declared + names read from ${VAR} interpolations
      #               (needed in .env for docker compose config resolution,
      #               but must not be injected into the compose environment)
      def extract_referenced(config)
        result = config.dup
        result['environment'] = normalize_environment(result['environment'])
        env_file_used = expand_env_file!(result)
        declared = declared_env_names(result['environment'])
        referenced = referenced_env_names(result['environment']).subtract(HELIOS_CORE_ENV_KEYS)

        {
          raw: result,
          declared: declared,
          referenced: referenced,
          inline: explicit_value_entries(result['environment']),
          value_names: value_carrying_names(result['environment']),
          absorbs_env_file: env_file_used,
        }
      end

      # Services that had `env_file: .env` inherit any raw .env key that no
      # other service already references. With multiple such services, orphans
      # are distributed to all of them (mirrors Docker's env_file semantics).
      # Only `env_file` services get new names injected into their environment
      # list; regular services keep their declared list untouched.
      def distribute_env_file_orphans!(services)
        claimed = services.values.flat_map { |s| s[:referenced].to_a }.to_set
        orphans = promotable_raw_env_keys - claimed

        services.each_value do |service|
          next unless service[:absorbs_env_file]

          service[:declared].merge(orphans)
          service[:referenced].merge(orphans)
        end
      end

      # Second pass: keep the service's declared environment list intact, only
      # sorting its entries. Collect values for every referenced var that the
      # container will read from .env at runtime — bare names and the targets
      # of `${VAR}` interpolations. LHS names of value-carrying entries
      # (`FOO=${BAR}`) are excluded: docker compose resolves them inline, so
      # FOO never needs to live in .env.
      def finalize_service(service)
        result = service[:raw]
        name_only = (service[:declared] - service[:value_names]).to_a
        env_value_names = service[:referenced] - service[:value_names]

        result['environment'] = sort_env_entries(service[:inline] + name_only)
        result['env_values'] = collect_env_values(env_value_names).presence
        result.compact
      end

      # Names that appear directly in `environment:` as either "NAME" or
      # "NAME=value" — the service's own contract.
      def declared_env_names(environment)
        names = Set.new
        Array(environment).each do |entry|
          case entry
          when String
            name = entry.split('=', 2).first
            names << name if valid_env_name?(name)
          when Hash
            entry.each_key { |k| names << k.to_s if valid_env_name?(k.to_s) }
          end
        end
        names
      end

      # Convert hash-style `environment:` (key/value mapping with optional nil values
      # for bare references) into the canonical array-style HELIOS uses everywhere
      # else. Real-world stacks frequently use the hash form together with `<<:`
      # YAML merges; downstream methods only know the array form.
      def normalize_environment(env)
        return env unless env.is_a?(Hash)

        env.filter_map do |key, value|
          name = key.to_s
          next unless valid_env_name?(name)

          value.nil? ? name : "#{name}=#{value}"
        end
      end

      # Detach env_file: .env. Returns true if it was present.
      def expand_env_file!(config)
        files = Array(config['env_file'])
        return false if files.empty?

        used_full_env = files.any? { |f| f.is_a?(String) ? f == '.env' : f['path'] == '.env' }
        config.delete('env_file') if used_full_env
        used_full_env
      end

      # Names referenced either directly in environment entries or via
      # ${VAR} interpolations inside their values.
      def referenced_env_names(environment)
        names = Set.new
        Array(environment).each do |entry|
          case entry
          when String
            name, value = entry.split('=', 2)
            names << name if valid_env_name?(name)
            names.merge(scan_interpolations(value)) if value
          when Hash
            entry.each do |k, v|
              names << k.to_s if valid_env_name?(k.to_s)
              names.merge(scan_interpolations(v.to_s))
            end
          end
        end
        names
      end

      def scan_interpolations(value)
        ::Env::Interpolation.references(value)
      end

      def valid_env_name?(name)
        name.to_s.match?(/\A[A-Z_][A-Z0-9_]*\z/)
      end

      # Raw .env keys eligible to be attached to a service using env_file: .env.
      # HELIOS-core secrets stay out.
      def promotable_raw_env_keys
        @promotable_raw_env_keys ||=
          @reader.raw_env.to_h.keys.to_set - HELIOS_CORE_ENV_KEYS
      end

      # Entries of the form "NAME=value" that carry a value — kept as-is.
      def explicit_value_entries(environment)
        Array(environment).select { |e| e.is_a?(String) && e.include?('=') }
      end

      def value_carrying_names(environment)
        explicit_value_entries(environment).filter_map { |e| e.split('=', 2).first }.to_set
      end

      # Values for name-only environment entries. Skip keys HELIOS will
      # canonically emit (computed by a dry-run Export::Env on the
      # intermediate import data) plus keys HELIOS unconditionally rewrites
      # or replaces (infrastructure hostnames baked into compose, deprecated
      # MQTT topic vars translated to MAPPING_*, legacy sensor aliases). Any
      # remaining referenced var that the source `.env` supplied a value for
      # survives in env_values so the unmanaged service still finds it.
      def collect_env_values(names)
        raw = @reader.raw_env.to_h
        skip = canonical_skip_set
        names.each_with_object({}) do |name, values|
          next if skip.include?(name)

          value = raw[name]
          values[name] = value if value.present?
        end
      end

      def canonical_skip_set
        @canonical_skip_set ||= @emitted_canonical_keys + regenerated_env_keys_set
      end

      # Env-var sort order:
      #   1. TZ
      #   2. INFLUX_* alphabetical
      #   3. MAPPING_<N>_* numeric by N, alphabetical within
      #   4. Everything else alphabetical (service-specific prefixes, etc.)
      # Entries carrying a value ("NAME=...") sort by their NAME part.
      def sort_env_entries(entries)
        entries.sort_by { |entry| sort_key(entry) }
      end

      def sort_key(entry)
        name = entry.split('=', 2).first
        return [0] if name == 'TZ'
        return [1, name] if name.start_with?('INFLUX_')
        return [2, mapping_index(name), name] if name.start_with?('MAPPING_')

        [3, name]
      end

      def mapping_index(name)
        (name[/\AMAPPING_(\d+)_/, 1] || '0').to_i
      end

      # Orphaned env vars: present in raw .env but not attached to any service
      # or managed by HELIOS core.
      def detect_orphaned_env_vars(services)
        attached = services.values.flat_map { |cfg| Array(cfg['env_values']&.keys) }.to_set
        managed = managed_env_keys_set + attached

        @reader.raw_env.to_h.reject { |key, value| suppress_orphan?(managed, key, value) }.presence
      end

      def suppress_orphan?(managed, key, value)
        managed.include?(key) ||
          managed_shelly_env_key?(key) ||
          deprecated_mqtt_collector_var?(key) ||
          absorbed_bind_ip?(key) ||
          referenced_only_by_managed_services?(key) ||
          redundant_measurement_alias?(key, value) ||
          unreferenced_in_stack?(key)
      end

      # HELIOS_BIND_IP is absorbed into reverse_proxy.bind_ip and baked into
      # every port HELIOS publishes itself, so the variable reaches nothing
      # once every reader is managed. A service HELIOS does not re-emit keeps
      # its ports verbatim though, `${HELIOS_BIND_IP}` and all: dropping the
      # variable would leave that reference resolving to nothing, and the
      # service would publish on every interface instead of the private IP.
      def absorbed_bind_ip?(key)
        key == 'HELIOS_BIND_IP' && vars_referenced_by_unmanaged_services.exclude?(key)
      end

      # Names an unmanaged service interpolates anywhere in its config, rather
      # than in `environment:` alone. A `ports:` or `volumes:` entry has no env
      # slot the value could travel in, so the variable itself has to survive.
      def vars_referenced_by_unmanaged_services
        @vars_referenced_by_unmanaged_services ||=
          unmanaged_raw_services.each_value.with_object(Set.new) do |config, vars|
            scan_strings(config) { |string| vars.merge(scan_interpolations(string)) }
          end
      end

      # True if no service can read this var: not interpolated as ${VAR}
      # anywhere in compose, and not bare-listed in any service's environment
      # block. Catches stale leftovers like FS_FORECAST_* after a
      # forecast.solar → pvnode migration, or PYTHONUNBUFFERED for a container
      # that no longer exists.
      #
      # .env values are deliberately not scanned: Env::File resolves their
      # references on read, so a var reachable only from another .env value is
      # already baked into that value and nothing needs it any more. The one
      # `${VAR}` text that survives reading sits inside single quotes, where
      # docker passes it on literally rather than as a reference.
      def unreferenced_in_stack?(key)
        @referenced_vars ||= collect_referenced_vars
        @referenced_vars.exclude?(key)
      end

      def collect_referenced_vars
        vars = Set.new
        scan_strings(@reader.raw_compose) { |s| vars.merge(scan_interpolations(s)) }
        each_service_environment { |env| vars.merge(declared_env_names(env) - value_carrying_names(env)) }
        vars
      end

      def each_service_environment
        (@reader.raw_compose['services'] || {}).each_value do |cfg|
          next unless cfg.is_a?(Hash)

          yield normalize_environment(cfg['environment'])
        end
      end

      def scan_strings(obj, &)
        case obj
        when Hash then obj.each_value { |v| scan_strings(v, &) }
        when Array then obj.each { |v| scan_strings(v, &) }
        when String then yield obj
        end
      end

      # mqtt-collector's pre-MAPPING-style env var namespace. Vars HELIOS
      # recognizes (DEPRECATED_TOPIC_VARS / DEPRECATED_SPLIT_VARS) are
      # translated into canonical sensors.* mappings on import; anything else
      # under the same prefix is silently ignored by mqtt-collector itself,
      # so preserving it as `_unmanaged` would only carry dead weight forward.
      def deprecated_mqtt_collector_var?(key)
        key.start_with?('MQTT_TOPIC_', 'MQTT_FLIP_')
      end

      # Indirection vars (e.g. ${PN_INFLUX_TOKEN} feeding `INFLUX_TOKEN: ${PN_INFLUX_TOKEN}`)
      # are dead weight after import: HELIOS rewrites the consuming environment block
      # to canonical names, and the value survives via the canonical config. Only
      # suppress when every consumer is canonical — otherwise an unmanaged service
      # still reads the var and would silently lose its value.
      def referenced_only_by_managed_services?(key)
        names = service_env_references[key]
        return false if names.blank?

        names.all? { |name| canonically_managed_service_names.include?(name) }
      end

      # Service names HELIOS will re-emit canonically. Built from @reader.services,
      # which has already resolved image aliases (incl. via `<<:` YAML merge keys),
      # so services like `app` (→ solectrus) or `pvnode_collector` (→ forecast-collector)
      # match. When multiple services share one image, only the first wins the alias
      # — the rest stay unmanaged so their referenced vars survive round-trip.
      def canonically_managed_service_names
        @canonically_managed_service_names ||= compute_canonically_managed_service_names
      end

      def compute_canonically_managed_service_names
        services = @reader.services
        canonical_ids =
          services.values_at(*StackReader::SERVICE_IMAGE_PREFIXES.keys).compact.to_set(&:object_id)
        services.each_with_object(Set.new) do |(name, cfg), result|
          result << name if canonical_ids.include?(cfg.object_id)
        end
      end

      # Map of env_var_name => [service_name, ...] built from `${VAR}`
      # interpolations inside each service's `environment:` block. Only
      # interpolations count as indirections — bare names (e.g. `- MY_VAR`)
      # mean the service reads the var directly under its own name and the
      # value still belongs to that service after HELIOS takes over.
      def service_env_references
        @service_env_references ||= build_service_env_references
      end

      def build_service_env_references
        refs = Hash.new { |h, k| h[k] = [] }
        (@reader.raw_compose['services'] || {}).each do |name, config|
          next unless config.is_a?(Hash)

          env = normalize_environment(config['environment'])
          (referenced_env_names(env) - declared_env_names(env)).each { |var| refs[var] << name }
        end
        refs
      end

      # User-defined INFLUX_MEASUREMENT_* / SHELLY_MEASUREMENT_* vars are pure
      # naming aliases — the SOLECTRUS stack never reads them directly, only the
      # value they expand to. If the value is already captured as a measurement
      # in the imported sensor config, the alias is redundant and would only
      # clutter the unmanaged section.
      def redundant_measurement_alias?(key, value)
        return false unless key.start_with?('INFLUX_MEASUREMENT_', 'SHELLY_MEASUREMENT_')

        @known_measurements.include?(value)
      end

      # A service is "managed" iff HELIOS will re-emit it on export. Shelly
      # instances always qualify (regenerated from shelly.devices). Other services
      # match by canonical name only — image-only duplicates (e.g. a second
      # mqtt-collector for ingest) stay in _unmanaged so they survive round-trip.
      def managed_service?(name, config)
        # In the wild, Traefik configs vary widely (custom entrypoints,
        # resolver names, multi-host TCP routes) and rarely fit HELIOS's
        # opinionated managed shape. When ReverseProxyExtractor can't
        # adopt the imported Traefik (no Host(...) label on dashboard),
        # let the service fall through to _unmanaged.services so its
        # command/labels/volumes survive the round-trip instead of vanishing.
        return false if name == 'traefik' && !@traefik_adopted

        canonically_managed_service_names.include?(name) ||
          ShellyExtractor.shelly_image?(config['image'])
      end

      # Pattern-named shelly-collector env vars: per-device helpers from both
      # multi-service stacks (SHELLY_DEVICE_ID_FRIDGE, INFLUX_MEASUREMENT_SHELLY_FRIDGE)
      # and single-service collectors_only stacks (SHELLY_HOST_FRIDGE, absorbed
      # into shelly.devices on import).
      def managed_shelly_env_key?(key)
        key.start_with?('SHELLY_DEVICE_ID_', 'INFLUX_MEASUREMENT_SHELLY_', 'SHELLY_HOST_')
      end

      # TRAEFIK_VOLUME_PATH counts as managed only while HELIOS adopts Traefik.
      # A Traefik that stays in `_unmanaged.services` keeps its compose entry
      # verbatim, and the `${TRAEFIK_VOLUME_PATH}` in its `volumes:` has no env
      # slot the value could travel in. Dropping the variable would break the
      # bind mount.
      def managed_env_keys_set
        @managed_env_keys_set ||=
          MANAGED_ENV_KEYS.to_set + regenerated_env_keys_set +
          (@traefik_adopted ? Set['TRAEFIK_VOLUME_PATH'] : Set.new)
      end

      # Keys HELIOS unconditionally regenerates or replaces on export. Unlike
      # plain MANAGED_ENV_KEYS, these never need to survive in env_values:
      # infrastructure hostnames are baked into compose, sensor mappings are
      # rebuilt from sensors.*, and deprecated MQTT vars are rewritten as
      # MAPPING_* form. Forecast/pvnode/mqtt indexed slots are likewise
      # regenerated from the canonical config.
      def regenerated_env_keys_set
        @regenerated_env_keys_set ||= (
          INFRASTRUCTURE_ENV_KEYS +
            INGEST_MANAGED_ENV_KEYS +
            LEGACY_CONSUMED_ENV_KEYS +
            MqttExtractor::DEPRECATED_TOPIC_VARS.keys +
            MqttExtractor::DEPRECATED_SPLIT_VARS.keys +
            sensor_env_keys +
            forecast_indexed_env_keys +
            pvnode_indexed_env_keys +
            mqtt_mapping_env_keys +
            forecast_regenerated_env_keys
        ).to_set
      end

      # The numbered variables of car 1 come back without the number
      def sensor_env_keys
        (SensorRegistry::SENSORS.keys + SensorsExtractor::CAR_1_ALIASES.keys).map { |s| "INFLUX_SENSOR_#{s.upcase}" }
      end

      # Forecast knobs HELIOS rebuilds from forecast.* on every export —
      # imported copies in an unmanaged service's env_values would only
      # re-introduce stale data (e.g. a leftover FORECAST_INTERVAL after
      # switching to pvnode, where the collector ignores it entirely).
      def forecast_regenerated_env_keys
        %w[FORECAST_INTERVAL FORECAST_CONFIGURATIONS]
      end

      def forecast_indexed_env_keys
        (0..3).flat_map do |i|
          ["FORECAST_#{i}_DECLINATION", "FORECAST_#{i}_AZIMUTH", "FORECAST_#{i}_KWP", "SOLCAST_#{i}_SITE"]
        end
      end

      def pvnode_indexed_env_keys
        (0..3).map { |i| "PVNODE_#{i}_EXTRA_PARAMS" }
      end

      def mqtt_mapping_env_keys
        # Detect all MAPPING_N_* keys from the raw .env
        @reader.raw_env.to_h.keys.grep(/\AMAPPING_\d+_/)
      end
    end
  end
end
