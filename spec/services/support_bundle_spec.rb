require 'zip'

RSpec.describe SupportBundle do
  describe '.build' do
    let(:data_path) { Dir.mktmpdir }

    before do
      allow(Rails.configuration).to receive(:data_path).and_return(data_path)
      FileUtils.mkdir_p(File.join(data_path, 'helios'))

      File.write(File.join(data_path, 'compose.yaml'), "services:\n  app:\n    image: foo\n")
      File.write(File.join(data_path, '.env'), "SENEC_PASSWORD=secret\nTZ=Europe/Berlin\n")
      File.write(
        File.join(data_path, 'helios', 'config.yaml'),
        "senec:\n  password: secret\nsystem:\n  admin_password: keepme\n",
      )
      File.write(File.join(data_path, 'compose.yaml.bak'), "old compose\n")
      File.write(File.join(data_path, '.env.bak'), "SENEC_PASSWORD=old_secret\n")
    end

    after { FileUtils.remove_entry(data_path) }

    def entries
      zip = Zip::File.open_buffer(StringIO.new(described_class.build))
      zip.to_h { |e| [e.name, e.get_input_stream.read] }
    end

    # ContainerLogs yields one log at a time so the bundle never holds them
    # all; the stub hands out a prepared set the same way.
    def stub_container_logs(logs = {})
      allow(SupportBundle::ContainerLogs).to receive(:each_log) { |&block| logs.each(&block) }
    end

    context 'with the default fixture' do
      # `build` runs SystemInfo.collect (shells out to df/free/uptime/…) and
      # zips the archive. These read-only assertions all share the same input,
      # so we build the bundle once with aggregate_failures.
      before { stub_container_logs }

      it 'produces a bundle with the expected entries and content', :aggregate_failures do # rubocop:disable RSpec/ExampleLength
        result = entries

        expect(result.keys).to contain_exactly(
          'compose.yaml',
          '.env',
          'config.yaml',
          'compose.yaml.bak',
          '.env.bak',
          'system-info.txt',
        )

        expect(result['system-info.txt']).to include('=== HELIOS ===')
        expect(result['system-info.txt']).to include('=== Docker Engine ===')

        os_section = result['system-info.txt'][/=== Operating System ===\n.*?(?=\n===|\z)/m]
        expect(os_section).to include('Operating system')
        expect(os_section).to include('Kernel')
        expect(os_section).to include('Architecture')
        expect(os_section).not_to include('uname')

        containers_section = result['system-info.txt'][/=== Docker Containers ===\n.*?(?=\n===|\z)/m]
        expect(containers_section).to be_present
        # Either a table header (when containers exist) or the empty-state note.
        expect(containers_section).to match(/(NAME\s+STATE\s+STATUS\s+IMAGE|No containers found)/)

        # Every secret becomes a fixed 5-letter dummy; the exact letter
        # depends on the order the registry first sees each value.
        expect(result['.env']).to match(%r{\ASENEC_PASSWORD=[A-Z]{5}\nTZ=Europe/Berlin\n\z})
        expect(result['.env.bak']).to match(/\ASENEC_PASSWORD=[A-Z]{5}\n\z/)

        parsed = YAML.safe_load(result['config.yaml'])
        expect(parsed['senec']['password']).to match(/\A[A-Z]{5}\z/)
        expect(parsed['system']['admin_password']).to match(/\A[A-Z]{5}\z/)
        # `secret` appears in both .env and config.yaml → same mask in both.
        env_mask = result['.env'][/SENEC_PASSWORD=([A-Z]+)/, 1]
        expect(parsed['senec']['password']).to eq(env_mask)
      end
    end

    it 'includes per-container log files under logs/' do
      stub_container_logs(
        'logs/dashboard.log' => "2026-04-23T10:00:00Z booting\n",
        'logs/postgresql.log' => "2026-04-23T10:00:00Z ready\n",
      )

      expect(entries['logs/dashboard.log']).to eq("2026-04-23T10:00:00Z booting\n")
      expect(entries['logs/postgresql.log']).to eq("2026-04-23T10:00:00Z ready\n")
    end

    it 'scrubs coordinates and secrets from container logs' do
      File.write(
        File.join(data_path, '.env'),
        "FORECAST_LATITUDE=52.51627\nFORECAST_LONGITUDE=13.37774\nINFLUX_TOKEN=example-influx-token\n",
      )
      stub_container_logs(
        'logs/forecast-collector.log' =>
          "fetching https://api.forecast.solar/estimate/52.51627/13.37774/29\n" \
          "Authorization=Token example-influx-token\n",
      )

      log = entries['logs/forecast-collector.log']
      expect(log).not_to include('52.51627')
      expect(log).not_to include('13.37774')
      expect(log).not_to include('example-influx-token')
      expect(log).to include('forecast.solar/estimate/52.00000/13.00000/29')
      expect(log).to match(/Authorization=Token [A-Z]{5}/)
    end

    it 'scrubs the extra variables of a managed service from every file' do
      File.write(File.join(data_path, 'helios', 'config.yaml'), <<~YAML)
        _unmanaged:
          service_env:
            traefik:
              VENDOR_API_KEY: vendor-key
              NEW_OPTION: visible
      YAML
      File.write(File.join(data_path, 'compose.yaml'), <<~YAML)
        services:
          traefik:
            environment:
              VENDOR_API_KEY: vendor-key
      YAML
      stub_container_logs('logs/traefik.log' => "login with vendor-key, mode visible\n")

      result = entries
      expect(result.values.join).not_to include('vendor-key')

      mask = YAML.safe_load(result['config.yaml']).dig('_unmanaged', 'service_env', 'traefik', 'VENDOR_API_KEY')
      expect(result['logs/traefik.log']).to eq("login with #{mask}, mode visible\n")
    end

    it 'scrubs them in the spelling compose.yaml gives them' do
      secrets = {
        'A_TOKEN' => 'abc$word',
        'B_TOKEN' => "it's: tricky",
        'C_PRIVATE_KEY' => "-----BEGIN KEY-----\nfirst-line\nsecond-line\n",
      }
      [nil, { 'DNS_OPTION' => 'x' }].each do |environment|
        Current.configuration = nil
        with_config_yaml(
          'system' => { 'app_host' => 'solar.example.com' },
          'reverse_proxy' => { 'mode' => 'internal', 'environment' => environment }.compact,
          '_unmanaged' => { 'service_env' => { 'traefik' => secrets } },
        )
        compose = Export::Compose.new(Configuration.current).to_yaml
        result = described_class.anonymize('compose.yaml', compose, described_class.value_redactions)

        expect(compose).to include('abc$$word', 'tricky', 'second-line')
        expect(result).not_to match(/word|tricky|BEGIN|first-line|second-line/)
      end
    end

    it 'scrubs the values an imported service carries inline' do
      File.write(File.join(data_path, 'helios', 'config.yaml'), <<~YAML)
        system:
          app_host: solar.example.com
        reverse_proxy: { mode: internal, environment: { CF_DNS_API_TOKEN: dns-secret } }
        _unmanaged:
          services:
            evcc:
              image: evcc/evcc
              environment: [TZ, EVCC_API_TOKEN=evcc-secret]
      YAML
      File.write(File.join(data_path, 'compose.yaml'), Export::Compose.new(Configuration.current).to_yaml)
      stub_container_logs('logs/evcc.log' => "login with evcc-secret\n")

      result = entries
      expect(result['compose.yaml']).to include('CF_DNS_API_TOKEN', 'EVCC_API_TOKEN')
      expect(result.values.join).not_to match(/dns-secret|evcc-secret/)
      expect(result['config.yaml']).to match(/- EVCC_API_TOKEN=[A-Z]{5}$/)
    end

    it 'scrubs an inline value with a doubled dollar sign as the service logs it' do
      File.write(File.join(data_path, 'helios', 'config.yaml'), <<~YAML)
        _unmanaged:
          services:
            evcc:
              image: evcc/evcc
              environment: [EVCC_API_TOKEN=abc$$word]
      YAML
      stub_container_logs('logs/evcc.log' => "login with abc$word\n")

      result = entries
      expect(result['logs/evcc.log']).to match(/\Alogin with [A-Z]{5}\n\z/)
      expect(result['config.yaml']).not_to include('word')
    end

    it 'does not sweep a boolean out of every file' do
      File.write(
        File.join(data_path, 'helios', 'config.yaml'),
        "_unmanaged:\n  service_env:\n    redis:\n      DISABLE_TOKEN_CHECK: true\n",
      )
      stub_container_logs('logs/redis.log' => "persistence: true\n")

      expect(entries['logs/redis.log']).to eq("persistence: true\n")
    end

    it 'scrubs them when there is no .env' do
      File.delete(File.join(data_path, '.env'))
      File.write(
        File.join(data_path, 'helios', 'config.yaml'),
        "_unmanaged:\n  service_env:\n    redis:\n      VENDOR_API_KEY: vendor-key\n",
      )
      stub_container_logs('logs/redis.log' => "login with vendor-key\n")

      expect(entries['logs/redis.log']).to match(/\Alogin with [A-Z]{5}\n\z/)
    end

    it 'builds a bundle from files that are not UTF-8' do
      File.binwrite(File.join(data_path, '.env'), "# Sch\xF6nes Wetter\nSENEC_PASSWORD=secret\n")
      stub_container_logs

      # Zip entries come back tagged BINARY; the bytes themselves are UTF-8.
      env = entries['.env'].force_encoding(Encoding::UTF_8)
      expect(env).to match(/\A# Schönes Wetter\nSENEC_PASSWORD=[A-Z]{5}\n\z/)
    end

    it 'skips files that do not exist on disk' do
      File.delete(File.join(data_path, 'compose.yaml.bak'))

      expect(entries.keys).not_to include('compose.yaml.bak')
    end
  end

  describe '.filename' do
    it 'includes a timestamp and zip extension' do
      allow(Time).to receive(:current).and_return(Time.zone.local(2026, 4, 23, 10, 30, 45))

      expect(described_class.filename).to eq('helios-support-20260423-103045.zip')
    end
  end
end
