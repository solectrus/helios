RSpec.describe RestartReason::SettingGroup do
  describe '.for' do
    it 'finds the group of a variable' do
      expect(described_class.for('FORECAST_LATITUDE')).to eq(:location)
    end

    it 'finds the group of a numbered variable' do
      expect(described_class.for('FORECAST_1_KWP')).to eq(:roofs)
      expect(described_class.for('MAPPING_12_AGGREGATE_INTERVAL')).to eq(:mqtt_topics)
    end

    it 'knows no group for a variable of the user' do
      expect(described_class.for('FOO')).to be_nil
    end
  end

  it 'lists every variable once' do
    names = described_class::VARIABLES.values.flatten

    expect(names).to eq(names.uniq)
  end

  # A variable without a group shows up in the hint by its bare name. This
  # guard makes sure that nobody adds one without deciding what to call it.
  describe 'the variables HELIOS writes' do
    # No form changes these, so they need no group.
    let(:without_group) do
      %w[
        DOCKER_INFLUXDB_INIT_MODE DOCKER_INFLUXDB_INIT_USERNAME INFLUXD_USE_HASHED_TOKENS INFLUX_MODE
        INFLUX_POWER_DATA_TYPE PGDATA POSTGRES_DB STATS_PASSWORD WATCHTOWER_CLEANUP WATCHTOWER_SCOPE
        WATCHTOWER_TIMEOUT WEB_CONCURRENCY
      ]
    end

    # These stand in .env alone. A service gets their value under another name.
    let(:env_only) do
      %w[
        INFLUX_ADMIN_TOKEN INFLUX_MEASUREMENT_SENEC INFLUX_PASSWORD INFLUX_TOKEN_READ INFLUX_TOKEN_READWRITE
        INFLUX_TOKEN_WRITE LETSENCRYPT_EMAIL
      ]
    end

    let(:env_variables) do
      Rails.root.glob('app/services/export/env/*.rb').flat_map do |file|
        file.read.gsub(/_\#{\w+}_/, '_').scan(/entry\(\s*['"]([A-Z][A-Z0-9_]+)['"]/).flatten
      end
    end

    let(:compose_variables) do
      managed = Rails.root.glob('app/services/export/services/*.rb').map { it.basename('.rb').to_s.dasherize }

      Rails.root.glob('spec/scenarios/*/*/snapshot/compose.yaml').flat_map do |file|
        services = YAML.load_file(file, aliases: true)['services'].slice(*managed)
        services.values.flat_map { |service| Array(service['environment']).map { it.split('=').first } }
      end
    end

    it 'finds the variables at all' do
      expect(env_variables).to include('FORECAST_LATITUDE', 'FORECAST_KWP')
      expect(compose_variables).to include('INSTALLATION_DATE', 'TZ')
    end

    it 'all have a group' do
      names = (env_variables + compose_variables).uniq - without_group - env_only
      missing = names.reject { |name| name.start_with?('INFLUX_SENSOR_') || described_class.for(name) }

      expect(missing).to be_empty, <<~MESSAGE
        No setting group for: #{missing.sort.join(', ')}
        Add it to RestartReason::SettingGroup::VARIABLES. A new group also needs a label in both locale files.
        If no form changes the variable, add it to without_group in this spec.
      MESSAGE
    end
  end
end
