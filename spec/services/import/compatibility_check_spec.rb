RSpec.describe Import::CompatibilityCheck do
  # Builds a check from the donor stack of a real import scenario.
  def check_for(scenario)
    base = Rails.root.join('spec/scenarios/import', scenario, 'input')
    compose = Compose::FILENAMES.lazy.map { |f| base.join(f) }.find(&:file?)
    reader = Import::StackReader.new(compose_path: compose, env_path: base.join('.env'))
    described_class.new(reader)
  end

  describe '#unsupported_services' do
    it 'accepts a pure SOLECTRUS stack' do
      expect(check_for('with_custom_traefik').unsupported_services).to be_empty
    end

    it 'accepts dozzle as an allowlisted companion' do
      expect(check_for('real_world/user3').unsupported_services).to be_empty
    end

    it 'accepts senec-charger (SOLECTRUS, fully managed)' do
      expect(check_for('with_senec_charger').unsupported_services).to be_empty
    end

    it 'accepts tibber-collector (SOLECTRUS, fully managed)' do
      expect(check_for('with_tibber').unsupported_services).to be_empty
    end

    # HELIOS generates the whole broker configuration on export, so no broker
    # in an imported stack is reproducible. Every one is refused: the user
    # takes it out of the stack and switches the managed broker on afterwards.
    it 'flags a self-hosted mosquitto broker (user2)' do
      services = check_for('real_world/user2').unsupported_services
      expect(services.pluck('service', 'reason')).to contain_exactly(%w[mosquitto broker])
    end

    # Removing the broker service alone leaves the proxy routing a broker
    # that is gone. HELIOS would publish the port the proxy still holds.
    it 'flags a reverse proxy that still opens an MQTT entrypoint' do
      reader = instance_double(
        Import::StackReader,
        raw_compose: {
          'services' => {
            'traefik' => { 'image' => 'traefik:v3.7', 'command' => ['--entrypoints.mqtt.address=:1883'] },
          },
        },
      )
      allow(reader).to receive(:service) { |name| reader.raw_compose['services'][name] }

      expect(described_class.new(reader).unsupported_services)
        .to contain_exactly('service' => 'traefik', 'image' => 'traefik:v3.7', 'reason' => 'broker_proxy')
    end

    # Traefik reads its flags case-insensitively, its own documentation spells
    # them camelCase, HELIOS writes a TLS entrypoint next to the plain one,
    # and Compose accepts `command` as a single string.
    {
      'written in camelCase' => ['--entryPoints.mqtt.address=:1883'],
      'that only serves TLS' => ['--entrypoints.mqtts.address=:8883'],
      'inside a single command string' => '--providers.docker --entrypoints.mqtt.address=:1883',
    }.each do |description, command|
      it "flags an MQTT entrypoint #{description}" do
        reader = instance_double(
          Import::StackReader,
          raw_compose: {
            'services' => {
              'traefik' => { 'image' => 'traefik:v3.7', 'command' => command },
            },
          },
        )
        allow(reader).to receive(:service) { |name| reader.raw_compose['services'][name] }

        expect(described_class.new(reader).unsupported_services)
          .to contain_exactly('service' => 'traefik', 'image' => 'traefik:v3.7', 'reason' => 'broker_proxy')
      end
    end

    # A proxy can take its entrypoints from a configuration file HELIOS never
    # reads. The published port is the trace that stays visible.
    it 'flags a reverse proxy that publishes a broker port' do
      reader = instance_double(
        Import::StackReader,
        raw_compose: {
          'services' => {
            'traefik' => { 'image' => 'traefik:v3.7', 'ports' => ['80:80', '127.0.0.1:8883:8883'] },
          },
        },
      )
      allow(reader).to receive(:service) { |name| reader.raw_compose['services'][name] }

      expect(described_class.new(reader).unsupported_services)
        .to contain_exactly('service' => 'traefik', 'image' => 'traefik:v3.7', 'reason' => 'broker_proxy')
    end

    # user6 routes its own broker through its own Traefik, so both the broker
    # and the proxy carry a trace of it.
    it 'flags foreign services while keeping dozzle (user6)' do
      names = check_for('real_world/user6').unsupported_services.pluck('service')
      expect(names).to contain_exactly('mosquitto', 'pgadmin', 'traefik')
    end

    # The import takes over one dashboard, the one named `dashboard` or else
    # the first. The export would drop any further one.
    {
      'beside the one named dashboard' => %w[dashboard-dev dashboard],
      'after the first one' => %w[app dashboard-dev],
    }.each do |description, names|
      it "flags a second dashboard #{description}" do
        reader = instance_double(
          Import::StackReader,
          raw_compose: {
            'services' => names.index_with { |_| { 'image' => 'ghcr.io/solectrus/solectrus:latest' } },
          },
        )
        allow(reader).to receive(:service) { |name| reader.raw_compose['services'][name] }

        expect(described_class.new(reader).unsupported_services).to contain_exactly(
          'service' => 'dashboard-dev', 'image' => 'ghcr.io/solectrus/solectrus:latest', 'reason' => 'second_dashboard',
        )
      end
    end

    it 'flags an unknown third-party image' do
      expect(check_for('with_unknown').unsupported_services)
        .to contain_exactly('service' => 'nginx', 'image' => 'nginx:alpine')
    end
  end

  # HELIOS writes the stack's own network and the single external one an
  # outside proxy reaches it over. A second one would be dropped, and the
  # services on it would lose the way they are reached today.
  describe '#unsupported_networks' do
    def check_for_compose(compose)
      reader = instance_double(Import::StackReader, raw_compose: compose)
      described_class.new(reader)
    end

    it 'accepts a stack on its own network alone' do
      expect(check_for_compose({ 'services' => { 'dashboard' => {} } }).unsupported_networks).to be_empty
    end

    it 'accepts the one external network a proxy reaches the stack over' do
      compose = {
        'services' => { 'dashboard' => { 'networks' => %w[default edge] } },
        'networks' => { 'edge' => { 'external' => true } },
      }

      expect(check_for_compose(compose).unsupported_networks).to be_empty
    end

    it 'flags a second external network' do
      compose = {
        'services' => { 'dashboard' => { 'networks' => %w[edge backend] } },
        'networks' => { 'edge' => { 'external' => true }, 'backend' => { 'external' => true } },
      }

      expect(check_for_compose(compose).unsupported_networks).to contain_exactly('backend')
    end

    it 'flags a network the stack declares itself' do
      compose = {
        'services' => { 'dashboard' => { 'networks' => %w[backend] } },
        'networks' => { 'backend' => {} },
      }

      expect(check_for_compose(compose).unsupported_networks).to contain_exactly('backend')
    end

    it 'raises with the network it cannot write again' do
      compose = {
        'services' => { 'dashboard' => { 'image' => 'ghcr.io/solectrus/solectrus:latest',
                                         'networks' => %w[backend] } },
        'networks' => { 'backend' => {} },
      }
      reader = instance_double(Import::StackReader, raw_compose: compose)
      allow(reader).to receive(:service).and_return(nil)
      allow(reader).to receive(:service).with('dashboard').and_return(compose.dig('services', 'dashboard'))

      expect { described_class.new(reader).call! }
        .to raise_error(Import::UnsupportedStackError) { |error| expect(error.networks).to eq(['backend']) }
    end
  end

  # HELIOS writes the routers of its own services, so a label that says
  # something else would be replaced by its own on the next export.
  describe '#unsupported_routing' do
    def check_for_labels(labels, service: 'dashboard')
      compose = { 'services' => { service => { 'labels' => labels } } }
      reader = instance_double(Import::StackReader, raw_compose: compose)
      allow(reader).to receive(:service).and_return(nil)
      allow(reader).to receive(:service).with(service).and_return(compose.dig('services', service))
      described_class.new(reader)
    end

    it 'accepts the labels HELIOS writes itself' do
      labels = [
        'traefik.enable=true',
        'traefik.http.routers.app-solectrus.rule=Host(`solectrus.example.com`)',
        'traefik.http.routers.app-solectrus.entrypoints=websecure',
        'traefik.http.routers.app-solectrus.tls.certresolver=myresolver',
        'traefik.http.services.app-solectrus.loadbalancer.server.port=3000',
      ]

      expect(check_for_labels(labels).unsupported_routing).to be_empty
    end

    # A stack an outside proxy routes over a shared network carries it, and
    # HELIOS writes it again (see Export::Services::Base#network_label).
    it 'accepts the network a routed service names' do
      labels = [
        'traefik.enable=true',
        'traefik.http.routers.dashboard.rule=Host(`solectrus.example.com`)',
        'traefik.docker.network=edge',
      ]

      expect(check_for_labels(labels).unsupported_routing).to be_empty
    end

    # The shape of the older SOLECTRUS setup: port 80 answers through a
    # middleware. HELIOS does the same on the `web` entrypoint.
    it 'accepts a router that only sends a request on to HTTPS' do
      labels = [
        'traefik.http.routers.app.rule=Host(`solectrus.example.com`)',
        'traefik.http.middlewares.redirect-to-https.redirectscheme.scheme=https',
        'traefik.http.routers.redirs.rule=hostregexp(`{host:.+}`)',
        'traefik.http.routers.redirs.middlewares=redirect-to-https',
      ]

      expect(check_for_labels(labels).unsupported_routing).to be_empty
    end

    it 'flags a middleware HELIOS does not know' do
      labels = ['traefik.http.middlewares.test-ratelimit.ratelimit.average=100']

      expect(check_for_labels(labels).unsupported_routing)
        .to contain_exactly('service' => 'dashboard',
                            'label' => 'traefik.http.middlewares.test-ratelimit.ratelimit.average=100')
    end

    it 'flags a router that answers at another address' do
      labels = [
        'traefik.http.routers.app.rule=Host(`solectrus.example.com`)',
        'traefik.http.routers.db.rule=Host(`influx.example.com`)',
      ]

      expect(check_for_labels(labels).unsupported_routing.pluck('label'))
        .to contain_exactly('traefik.http.routers.db.rule=Host(`influx.example.com`)')
    end

    it 'raises with the label it cannot write again' do
      labels = ['traefik.http.middlewares.auth.basicauth.users=admin:hash']
      check = check_for_labels(labels)

      expect { check.call! }
        .to raise_error(Import::UnsupportedStackError) { |error| expect(error.routing.pluck('label')).to eq(labels) }
    end
  end

  describe '#call!' do
    it 'passes for a supported stack' do
      expect { check_for('real_world/user3').call! }.not_to raise_error
    end

    it 'raises UnsupportedStackError naming the offending services' do
      expect { check_for('real_world/user6').call! }
        .to raise_error(Import::UnsupportedStackError) do |error|
          expect(error.services.map { |s| s['service'] })
            .to contain_exactly('mosquitto', 'pgadmin', 'traefik')
        end
    end
  end
end
