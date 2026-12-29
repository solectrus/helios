module Export
  class Compose
    WATCHTOWER_LABEL = 'com.centurylinklabs.watchtower.scope=solectrus'.freeze

    # Values baked into an unmanaged service's bare INFLUX_* passthrough entries
    # so it reaches the co-located InfluxDB container — the same local target
    # managed collectors get inline (see Export::Services::Base#explicit_vars).
    # Schema is fixed to http: the InfluxDB container serves plain http on the
    # internal network (any TLS is terminated at Traefik's edge, never
    # container-to-container), which is why managed collectors omit
    # INFLUX_SCHEMA and rely on the same http default.
    UNMANAGED_LOCAL_INFLUX_INFRA = {
      'INFLUX_HOST' => Services::Influxdb.service_name,
      'INFLUX_PORT' => Services::Influxdb::CONTAINER_PORT.to_s,
      'INFLUX_SCHEMA' => 'http',
    }.freeze

    # Order of the services in compose.yaml. Compose::ServiceCollection derives
    # the UI order from it.
    SERVICE_ORDER = [
      Services::Dashboard,
      Services::Influxdb,
      Services::Ingest,
      Services::Postgresql,
      Services::Redis,
      Services::SenecCollector,
      Services::ShellyCollector,
      Services::Mosquitto,
      Services::MqttCollector,
      Services::ForecastCollector,
      Services::TibberCollector,
      Services::PublicDataCollector,
      Services::SenecCharger,
      Services::PowerSplitter,
      Services::Traefik,
      Services::Watchtower,
      Services::Helios,
    ].freeze

    # The services an external reverse proxy routes, in the order they are
    # written. Single source of truth for the three readers that have to agree
    # on the set: the labels and the network membership written here, the file
    # generated for a proxy that routes host ports (Export::TraefikConfig) and
    # the Open button of a service (Export::PublicUrl).
    EXTERNALLY_ROUTABLE = [
      Services::Dashboard,
      Services::Influxdb,
      Services::Ingest,
      Services::Helios,
    ].freeze

    def self.find_service(name)
      SERVICE_ORDER.find { |klass| klass.service_name == name.to_s }
    end

    # The routable services this configuration actually routes.
    def self.externally_routable(configuration)
      EXTERNALLY_ROUTABLE.select { |klass| klass.externally_routable?(configuration) }
    end

    # Service classes this configuration actually renders. Single source of
    # truth for "which services does HELIOS manage here?" — shared with
    # Export::Env::Unmanaged, which has to skip the very same names so compose
    # and .env agree on who owns a service.
    def self.active_service_classes(configuration)
      SERVICE_ORDER.select { |klass| klass.enabled?(configuration) }
    end

    # The unmanaged services this configuration renders, shared with
    # Export::Env::Unmanaged so compose and .env agree.
    #
    # A managed service of the same name always wins: compose has one entry
    # per name, so emitting both would let whichever is written last decide.
    # This happens when a service HELIOS once passed through verbatim became
    # managed (tibber-collector, senec-charger) and the stale passthrough
    # survived — configuring it would otherwise report success while the
    # container kept running the old inline environment.
    # ConfigurationMigrations::PromoteTibberAndSenecCharger clears what it
    # can; this covers what it deliberately leaves behind.
    #
    # The dashboard runs only as the managed service, on an official image
    # (see Export::Services::Dashboard#image and Orchestration::DashboardImage).
    def self.unmanaged_services(configuration)
      managed = active_service_classes(configuration).to_set(&:service_name)

      configuration.unmanaged.services.to_h.reject do |name, config|
        config.blank? || managed.include?(name) ||
          Import::StackReader.image_matches?(config['image'], Import::StackReader::SERVICE_IMAGE_PREFIXES['dashboard'])
      end
    end

    # Service classes that persist data to a host volume. Single source of
    # truth for "which services have a volume_path?" — read off the existing
    # `volume_env_key` declarations on each service class.
    def self.persistent_services
      SERVICE_ORDER.select(&:persistent?)
    end

    # Compose reads `$` as the start of a reference. A reference in braces, like
    # `${INFLUX_TOKEN}`, stays one, every other `$` is meant literally.
    def self.escape_dollars(value)
      value.gsub(/\$(?!\{[A-Za-z_])/) { '$$' }
    end

    def initialize(configuration)
      @configuration = configuration
    end

    def to_yaml
      compose = ::Compose::File.new(::Compose.path)
      compose.header_comment = compose_header_comment
      compose.name = Orchestration::PROJECT_NAME

      # Unmanaged collectors are the stack's primary services in collectors_only
      # mode — render them before HELIOS's own infrastructure (watchtower, helios).
      if configuration.collectors_only?
        add_unmanaged_services(compose)
        add_class_based_services(compose)
      else
        add_class_based_services(compose)
        add_unmanaged_services(compose)
      end

      add_networks(compose)
      add_unmanaged_volumes(compose)

      compose.to_yaml
    end

    def data_directories
      active_service_classes.flat_map { |klass| klass.new(configuration).data_directories }.uniq
    end

    private

    attr_reader :configuration

    def add_class_based_services(compose)
      active_service_classes.each do |service_class|
        compose.add_service(
          service_class.service_name,
          build_service_hash(service_class),
          comment: service_class.comment,
        )
      end
    end

    def build_service_hash(service_class)
      service_hash = service_class.new(configuration).to_h.compact.reverse_merge(default_logging)
      service_hash[:image] = ::Compose.normalize_image(service_hash[:image])
      finalize_service!(service_class, service_hash)
      service_hash
    end

    def finalize_service!(service_class, service_hash)
      service_hash[:labels] = (Array(service_hash[:labels]) + [WATCHTOWER_LABEL]).uniq
      join_proxy_network!(service_class, service_hash)
      bind_published_ports!(service_hash)
      add_extra_environment!(service_class, service_hash)
      sort_environment!(service_hash)
    end

    # Variables the user added by hand under `_unmanaged.service_env`. HELIOS
    # wins on a name it writes itself, so an entry cannot break what the
    # configuration derives.
    def add_extra_environment!(service_class, service_hash)
      extra = configuration.unmanaged_service_env(service_class.service_name)
      return if extra.empty?

      extra = extra.transform_values { |value| self.class.escape_dollars(value.to_s) }
      service_hash[:environment] = merge_environment(service_hash[:environment], extra)
    end

    # An environment is a list, except for an adopted Traefik, which can bring
    # a hash.
    def merge_environment(env, extra)
      return extra.merge(env) if env.is_a?(Hash)

      taken = Array(env).map { |entry| env_name(entry) }
      Array(env) + extra.except(*taken).map { |key, value| "#{key}=#{value}" }
    end

    # In the "external Traefik" reverse-proxy mode the stack publishes host
    # ports for an external proxy to route to. When a bind IP is configured,
    # restrict every published port to that address (e.g. "3000:3000" ->
    # "10.0.0.5:3000:3000"), so the ports are reachable on a single (private)
    # interface instead of all of them. Entries that already carry an explicit
    # IP, or aren't a plain host:container[/proto] mapping, are left untouched.
    def bind_published_ports!(service_hash)
      bind_ip = configuration.reverse_proxy['bind_ip'].presence
      return unless bind_ip

      ports = service_hash[:ports]
      return unless ports.is_a?(Array)

      service_hash[:ports] = ports.map do |entry|
        next entry unless entry.is_a?(String) && entry.match?(%r{\A\d+:\d+(/\w+)?\z})

        "#{bind_ip}:#{entry}"
      end
    end

    # TZ stays first (Docker convention); the rest is alphabetized so each
    # service's compose entry has a predictable, diff-stable layout. Numeric
    # runs are compared as integers so MAPPING_2 sorts before MAPPING_10.
    def sort_environment!(service_hash)
      env = service_hash[:environment]
      return unless env.is_a?(Array)

      service_hash[:environment] = env.sort_by do |entry|
        name = env_name(entry)
        [name == 'TZ' ? 0 : 1, natural_sort_key(name)]
      end
    end

    def env_name(entry)
      entry.to_s.split('=', 2).first
    end

    def natural_sort_key(string)
      string.split(/(\d+)/).each_with_index.map { |part, i| i.odd? ? part.to_i : part }
    end

    def active_service_classes
      @active_service_classes ||= self.class.active_service_classes(configuration)
    end

    def add_unmanaged_services(compose)
      self.class.unmanaged_services(configuration).each do |name, config|
        # env_values is HELIOS-internal state (values for the environment list,
        # rendered into .env on export) — not a compose key.
        service_config = config.to_h.except('env_values')
        inline_unmanaged_influx_infra!(service_config)
        compose.add_service(name, service_config,
                            comment: 'Unmanaged service (preserved from existing installation)')
      end
    end

    # A bare passthrough entry like `- INFLUX_HOST` in an unmanaged service
    # expects its value from .env. On a local-InfluxDB stack HELIOS suppresses
    # INFLUX_HOST/PORT/SCHEMA from .env (managed collectors get them baked
    # inline), so those bare entries would resolve to nothing and the
    # container's `ENV.fetch("INFLUX_HOST")` raises KeyError at startup. Bake
    # the same local values managed collectors use. Skipped in collectors_only
    # mode, where .env carries the external target and the entry must keep
    # reading it.
    def inline_unmanaged_influx_infra!(service_config)
      return if configuration.collectors_only?

      env = service_config['environment']
      return unless env.is_a?(Array)

      service_config['environment'] = env.map do |entry|
        (value = UNMANAGED_LOCAL_INFLUX_INFRA[entry]) ? "#{entry}=#{value}" : entry
      end
    end

    def default_logging
      { logging: { driver: 'json-file', options: { 'max-size' => '10m', 'max-file' => '3' } } }
    end

    # Pin the bridge network to a stable name so it stays the same if the
    # compose project is ever renamed (which would otherwise change Compose's
    # auto-name `<project>_default`). Unmanaged services only reference the
    # compose-internal `default` alias, so the actual Docker network name is
    # transparent to them.
    def add_networks(compose)
      compose.networks['default'] = { 'name' => network_name }
      return unless proxy_network

      # Declared as external: the network belongs to the proxy's own stack,
      # which created it. Compose refuses to start when it is missing, which is
      # the honest answer — HELIOS must not create a network another stack owns
      # and then hand it different options than that stack expects.
      compose.networks[proxy_network] = { 'external' => true }
    end

    def network_name
      configuration.system['network_name'].presence || ConfigSchema::DEFAULT_NETWORK_NAME
    end

    def proxy_network
      configuration.reverse_proxy_network
    end

    # A service that names no network joins `default` alone, so a service on
    # the second network has to name both: the stack's own, where it reaches
    # the database and the collectors, and the second one.
    #
    # Which services join depends on what the network is for. Where a proxy
    # routes the stack over it, only the services it routes join, and the
    # database and the collectors stay off a network other stacks are on.
    # Where the stack merely lives on a parent stack's network, every service
    # joins, because that is how such a stack was written.
    def join_proxy_network!(service_class, service_hash)
      return unless proxy_network
      return if configuration.reverse_proxy_on_shared_network? && routed_services.exclude?(service_class)

      service_hash[:networks] = ['default', proxy_network]
    end

    def routed_services
      @routed_services ||= self.class.externally_routable(configuration)
    end

    # Top-level `volumes:` declarations carried over from the source compose
    # (named volumes referenced by managed or unmanaged services). Without
    # the declaration, Compose would create implicit anonymous volumes
    # rather than reusing the existing ones.
    def add_unmanaged_volumes(compose)
      volumes = configuration.unmanaged.volumes
      return if volumes.blank?

      volumes.each { |name, config| compose.volumes[name] = config.to_h }
    end

    def compose_header_comment
      Env::WARNING_BANNER
    end
  end
end
