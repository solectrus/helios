RSpec.describe RestartReason::Component, type: :component do
  subject(:rendered) { render_inline(described_class.new(change:, service_name:, new_version:)) }

  let(:change) { build_change }
  let(:service_name) { 'dashboard' }
  let(:new_version) { false }

  def build_change(added: [], removed: [], changed: [], parts: [])
    Orchestration::ConfigFingerprints::Change.new(added:, removed:, changed:, parts:)
  end

  def items
    rendered.css('li').map(&:text)
  end

  before { with_config_yaml }

  context 'with a new, a changed and a removed sensor' do
    let(:change) do
      build_change(
        added: ['INFLUX_SENSOR_GRID_EXPORT_POWER'],
        changed: ['INFLUX_SENSOR_HOUSE_POWER'],
        removed: ['INFLUX_SENSOR_BATTERY_SOC'],
      )
    end

    it 'says that the service must restart' do
      expect(rendered.css('p').text).to eq('Restart required due to a change')
    end

    it 'names each sensor by its label' do
      expect(items).to eq(
        [
          "New sensor: #{I18n.t('sensors.grid_export_power')}",
          "Sensor changed: #{I18n.t('sensors.house_power')}",
          "Sensor removed: #{I18n.t('sensors.battery_soc')}",
        ],
      )
    end
  end

  context 'with a custom sensor that carries its own name' do
    let(:change) { build_change(added: ['INFLUX_SENSOR_CUSTOM_POWER_01']) }

    before { with_config_yaml('sensors' => { 'custom_power_01' => { 'source' => 'external', 'name' => 'Sauna' } }) }

    it 'uses that name' do
      expect(items).to eq(['New sensor: Sauna'])
    end
  end

  context 'with another version in the configuration' do
    let(:change) { build_change(parts: ['image']) }

    it 'says so' do
      expect(items).to eq(['Software version'])
    end

    context 'when the service still runs the old one' do
      let(:new_version) { true }

      it 'names the version once' do
        expect(items).to eq(['Software version'])
      end
    end
  end

  context 'with a sensor and other settings' do
    let(:change) { build_change(added: ['INFLUX_SENSOR_GRID_EXPORT_POWER'], changed: ['INFLUX_TOKEN']) }

    it 'names the group of the settings after the sensor' do
      expect(items.last).to eq('Access to InfluxDB')
    end
  end

  context 'with a variable that only looks like a sensor' do
    let(:change) { build_change(added: %w[INFLUX_SENSOR_GRID_EXPORT_POWER INFLUX_SENSOR_UNKNOWN]) }

    it 'lists it by its name' do
      expect(items).to eq(["New sensor: #{I18n.t('sensors.grid_export_power')}",
                           'Environment variables: INFLUX_SENSOR_UNKNOWN'])
    end
  end

  context 'with more changes than fit' do
    let(:change) do
      build_change(added: %w[INFLUX_SENSOR_GRID_EXPORT_POWER INFLUX_SENSOR_HOUSE_POWER INFLUX_SENSOR_BATTERY_SOC
                             INFLUX_SENSOR_WALLBOX_POWER INFLUX_SENSOR_HEATPUMP_POWER])
    end

    it 'shows the first ones and counts the rest' do
      expect(items.size).to eq(4)
      expect(items.last).to eq('and 2 more changes')
    end
  end

  context 'with a newer image besides the changes' do
    let(:change) { build_change(added: ['INFLUX_SENSOR_GRID_EXPORT_POWER']) }
    let(:new_version) { true }

    it 'mentions the new version last' do
      expect(items.last).to eq('New version available')
    end
  end

  context 'with changed storage, network and technical parts' do
    let(:change) { build_change(parts: %w[depends_on labels logging volumes]) }

    it 'names each category once and leaves the technical parts out' do
      expect(items).to eq(['Storage location of the data', 'Address or network access'])
    end
  end

  # Traefik takes its ports and the address for Let's Encrypt as arguments.
  context 'with another start command of Traefik' do
    let(:service_name) { 'traefik' }
    let(:change) { build_change(parts: %w[command ports]) }

    it 'names the network settings behind it' do
      expect(items).to eq(['Address or network access'])
    end
  end

  context 'with new credentials of the MQTT broker' do
    let(:service_name) { 'mosquitto' }
    let(:change) { build_change(added: %w[MQTT_PASSWORD MQTT_USERNAME], parts: ['command']) }

    it 'names the connection once' do
      expect(items).to eq(['Connection to the MQTT broker'])
    end
  end

  context 'with technical parts alone' do
    let(:change) { build_change(parts: %w[privileged entrypoint command ulimits]) }

    it 'names them in plain words, the unnamed ones last' do
      expect(items).to eq(['Docker settings: start command, file limit, other'])
    end
  end

  context 'with several settings of one group' do
    let(:change) { build_change(changed: %w[FORECAST_LATITUDE FORECAST_LONGITUDE FORECAST_0_KWP FORECAST_PROVIDER]) }

    it 'names each group once' do
      expect(items).to eq(['Location of the PV system', 'Details of the roof surfaces', 'Settings of the PV forecast'])
    end
  end

  context 'with a changed address' do
    let(:change) { build_change(changed: ['APP_HOST'], parts: ['labels']) }

    it 'counts it to the network, together with the parts' do
      expect(items).to eq(['Address or network access'])
    end
  end

  context 'with an InfluxDB that is no longer reachable from outside' do
    let(:change) { build_change(removed: ['INFLUXD_METRICS_DISABLED'], parts: ['ports']) }

    it 'names the one setting once' do
      expect(items).to eq(['Address or network access'])
    end
  end

  context 'with variables of the user' do
    let(:change) { build_change(added: %w[FOO BAR BAZ QUX]) }

    it 'names the first ones' do
      expect(items).to eq(['Environment variables: FOO, BAR, BAZ, …'])
    end
  end

  # Without a name of its own, a part shows up as "other".
  it 'knows every part that HELIOS writes' do
    managed = Rails.root.glob('app/services/export/services/*.rb').map { it.basename('.rb').to_s.dasherize }
    parts = Rails.root.glob('spec/scenarios/*/*/snapshot/compose.yaml').flat_map do |file|
      YAML.load_file(file, aliases: true)['services'].slice(*managed).values.flat_map(&:keys)
    end
    known = described_class::PART_CATEGORIES.keys + described_class::DOCKER_PARTS.keys + ['environment']

    expect(parts).to include('image', 'ports')
    expect(parts.uniq - known).to be_empty
  end

  it 'has a label for every group in both languages' do
    RestartReason::SettingGroup::VARIABLES.keys.without(:network).product(I18n.available_locales) do |group, locale|
      labels = YAML.load_file(Rails.root.join("app/components/restart_reason/component.#{locale}.yml"))
      expect(labels.dig(locale.to_s, 'setting_groups', group.to_s)).to be_present, "#{group} (#{locale})"
    end
  end

  context 'with an empty change' do
    it 'renders nothing' do
      expect(rendered.to_html).to be_empty
    end
  end

  context 'without a known change' do
    let(:change) { nil }

    it 'renders nothing' do
      expect(rendered.to_html).to be_empty
    end
  end
end
