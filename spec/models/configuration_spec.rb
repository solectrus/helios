RSpec.describe Configuration do
  before { with_config_yaml }

  describe 'BORROWED_FIELDS' do
    # A borrowed field is stripped from the survey's payload and written into a
    # foreign section, keyed by name alone. So a survey must not own a field of
    # the same name: the value would silently leave for the other section, and
    # SurveyJS cannot render two questions of one name to begin with. The trap
    # is real — the prices survey borrows the charger's `interval`, so a future
    # `tibber.interval` would land in `senec_charger` instead.
    it 'never borrows a field the survey section owns itself' do
      described_class::BORROWED_FIELDS.each do |setting, fields|
        own = ConfigSchema.fields_for(setting)
        next unless own.is_a?(Array)

        expect(fields.keys & own).to be_empty,
                                     "#{setting} both owns and borrows #{(fields.keys & own).join(', ')}"
      end
    end

    it 'routes every borrowed field into a section that declares it' do
      described_class::BORROWED_FIELDS.each do |setting, fields|
        fields.each do |field, section|
          expect(ConfigSchema.fields_for(section)).to include(field),
                                                      "#{setting} borrows #{field}, but #{section} has no such field"
        end
      end
    end
  end

  describe '.current' do
    it 'returns a Configuration instance' do
      config = described_class.current
      expect(config).to be_a(described_class)
    end

    it 'reads from config.yaml if it exists' do
      with_raw_config_yaml('system' => { 'timezone' => 'Europe/Berlin' })
      config = described_class.current

      expect(config.system).to eq({ 'timezone' => 'Europe/Berlin' })
    end

    it 'returns empty config when file does not exist' do
      without_config_yaml
      config = described_class.current

      expect(config.system).to eq({})
    end
  end

  describe '.singleton?' do
    it 'returns true for singleton types' do
      expect(described_class.singleton?('system')).to be true
      expect(described_class.singleton?('forecast')).to be true
      expect(described_class.singleton?('senec')).to be true
    end

    it 'returns false for unknown types' do
      expect(described_class.singleton?('unknown')).to be false
    end
  end

  describe '.valid?' do
    it 'returns true for valid settings' do
      expect(described_class.valid?('system')).to be true
      expect(described_class.valid?('senec')).to be true
    end

    it 'returns true for mini-survey IDs' do
      expect(described_class.valid?('system_security')).to be true
    end

    it 'returns false for invalid settings' do
      expect(described_class.valid?('unknown')).to be false
    end
  end

  describe 'singleton accessors' do
    it 'returns empty hash for non-existent singleton' do
      with_raw_config_yaml
      config = described_class.current

      expect(config.system).to eq({})
    end

    it 'returns data for singleton' do
      config = described_class.current
      config.update('system', { 'timezone' => 'Europe/Berlin' })

      expect(config.system).to eq({ 'timezone' => 'Europe/Berlin' })
    end
  end

  describe '#setting_data' do
    it 'returns data for singleton' do
      config = described_class.current
      config.update('system', { 'timezone' => 'Europe/Berlin' })

      expect(config.setting_data('system')).to eq({ 'timezone' => 'Europe/Berlin' })
    end

    it 'slices the parent singleton down to the mini-survey keys' do
      config = described_class.current
      config.update('system', { 'timezone' => 'UTC', 'admin_password' => 'secret' })

      expect(config.setting_data('system_general')).to eq({ 'timezone' => 'UTC' })
      expect(config.setting_data('system_security')).to eq({ 'admin_password' => 'secret' })
    end

    it 'merges borrowed fields in from their foreign section' do
      config = described_class.current
      config.update('system', { 'admin_password' => 'secret' })
      config.update('dashboard', { 'lockup_codeword' => 'open-sesame', 'ui_theme' => 'dark' })

      expect(config.setting_data('system_security')).to eq(
        { 'admin_password' => 'secret', 'lockup_codeword' => 'open-sesame' },
      )
    end

    it 'synthesises read-only storage data from StoragePaths' do
      dir = with_config_yaml('postgresql' => { 'volume_path' => '/mnt/disk1/postgres' })

      data = described_class.current.setting_data('storage')

      expect(data['postgresql']).to eq('/mnt/disk1/postgres')
      expect(data['influxdb']).to eq("#{dir}/influxdb")
    end
  end

  describe '#update with a read-only setting' do
    it 'refuses to write storage' do
      config = described_class.current

      expect { config.update('storage', { 'postgresql' => '/evil' }) }
        .to raise_error(ArgumentError, /read-only/)
    end
  end

  describe 'unmanaged services' do
    describe '#unmanaged_service?' do
      before do
        with_config_yaml(
          '_unmanaged' => {
            'services' => { 'dozzle' => { 'image' => 'amir20/dozzle:latest' } },
          },
        )
      end

      it 'is true for a preserved service' do
        expect(described_class.current.unmanaged_service?('dozzle')).to be true
      end

      it 'is false for a service that is not preserved' do
        expect(described_class.current.unmanaged_service?('nginx')).to be false
      end

      it 'is false when no unmanaged services exist' do
        with_config_yaml
        expect(described_class.current.unmanaged_service?('dozzle')).to be false
      end
    end

    describe '#remove_unmanaged_service' do
      before do
        with_config_yaml(
          '_unmanaged' => {
            'services' => {
              'dozzle' => { 'image' => 'amir20/dozzle:latest' },
              'nginx' => { 'image' => 'nginx:latest' },
            },
            'env_vars' => { 'SOME_VAR' => 'value' },
          },
        )
      end

      it 'removes the named service and leaves the others' do
        expect(described_class.current.remove_unmanaged_service('dozzle')).to be true

        reloaded = described_class.current
        expect(reloaded.unmanaged_service?('dozzle')).to be false
        expect(reloaded.unmanaged_service?('nginx')).to be true
      end

      it 'keeps the orphan env_vars untouched' do
        described_class.current.remove_unmanaged_service('dozzle')

        expect(described_class.current.unmanaged.env_vars.to_h)
          .to eq('SOME_VAR' => 'value')
      end

      it 'drops the services key once the last service is removed' do
        described_class.current.remove_unmanaged_service('dozzle')
        described_class.current.remove_unmanaged_service('nginx')

        expect(described_class.current.unmanaged.to_h).not_to have_key('services')
      end

      it 'drops the whole _unmanaged key when nothing is left' do
        with_config_yaml(
          '_unmanaged' => { 'services' => { 'dozzle' => { 'image' => 'amir20/dozzle:latest' } } },
        )
        described_class.current.remove_unmanaged_service('dozzle')

        raw = YAML.safe_load_file(described_class.path)
        expect(raw).not_to have_key('_unmanaged')
      end

      it 'returns false for a service that is not unmanaged' do
        expect(described_class.current.remove_unmanaged_service('postgresql')).to be false
      end

      it 'persists plain hashes (no Data objects) to YAML' do
        described_class.current.remove_unmanaged_service('dozzle')

        raw = YAML.safe_load_file(described_class.path)
        expect(raw.dig('_unmanaged', 'services', 'nginx')).to eq('image' => 'nginx:latest')
      end
    end
  end

  describe 'mqtt_topics CRUD' do
    let(:basic_topic) do
      { 'topic' => 'sensors/power', 'measurement' => 'house', 'field' => 'power', 'type' => 'integer' }
    end

    it 'returns an empty list when no topics are configured' do
      expect(described_class.current.mqtt_topics).to eq([])
    end

    it 'persists added topics under mqtt.mappings' do
      config = described_class.current
      config.add_mqtt_topic(basic_topic)

      expect(config.mqtt_topics).to contain_exactly(basic_topic)
    end

    it 'returns a single topic by index' do
      config = described_class.current
      config.add_mqtt_topic(basic_topic)

      expect(config.mqtt_topic(0)).to eq(basic_topic)
    end

    it 'updates an existing topic by index' do
      config = described_class.current
      config.add_mqtt_topic(basic_topic)
      config.update_mqtt_topic(0, basic_topic.merge('field' => 'energy'))

      expect(config.mqtt_topic(0)['field']).to eq('energy')
    end

    it 'leaves the list untouched when updating an unknown index' do
      config = described_class.current
      expect { config.update_mqtt_topic(99, basic_topic) }.not_to(change { config.mqtt_topics })
    end

    it 'removes a topic by index' do
      config = described_class.current
      config.add_mqtt_topic(basic_topic)
      config.remove_mqtt_topic(0)

      expect(config.mqtt_topics).to be_empty
    end

    it 'drops the mappings key entirely once empty' do
      config = described_class.current
      config.add_mqtt_topic(basic_topic)
      config.remove_mqtt_topic(0)

      expect(YAML.load_file(described_class.path)['mqtt']).not_to include('mappings')
    end

    it 'strips unknown keys on save' do
      config = described_class.current
      config.add_mqtt_topic(basic_topic.merge('attacker' => 'value'))

      expect(config.mqtt_topic(0)).not_to include('attacker')
    end

    # A formula reads another mapping by its MAPPING_X_NAME. Renaming without
    # carrying the formulas along would leave a reference that no mapping
    # defines, and mqtt-collector refuses to start on that.
    describe 'renaming a mapping that formulas read' do
      before do
        config = described_class.current
        config.add_mqtt_topic(basic_topic.merge('name' => 'washer'))
        config.add_mqtt_topic('measurement' => 'm', 'field' => 'rest', 'type' => 'integer',
                              'formula' => '{house} - {washer}')
        config.update_sensor('house_power',
                             { 'source' => 'mqtt', 'measurement' => 'm', 'field' => 'f',
                               'mqtt_formula' => '{washer} * 2' })
      end

      it 'carries the new name into every formula' do
        config = described_class.current
        config.update_mqtt_topic(0, basic_topic.merge('name' => 'dishwasher'))

        expect(config.mqtt_topic(1)['formula']).to eq('{house} - {dishwasher}')
        expect(config.sensor_config('house_power').mqtt_formula).to eq('{dishwasher} * 2')
      end

      it 'leaves the formulas alone when the name stays' do
        config = described_class.current
        config.update_mqtt_topic(0, basic_topic.merge('name' => 'washer', 'field' => 'energy'))

        expect(config.mqtt_topic(1)['formula']).to eq('{house} - {washer}')
      end

      it 'carries a renamed sensor into every formula' do
        config = described_class.current
        config.update_sensor('house_power',
                             { 'source' => 'mqtt', 'measurement' => 'm', 'field' => 'f',
                               'mqtt_topic' => 'h/p', 'mqtt_name' => 'house' })
        config.update_sensor('house_power',
                             { 'source' => 'mqtt', 'measurement' => 'm', 'field' => 'f',
                               'mqtt_topic' => 'h/p', 'mqtt_name' => 'house_total' })

        expect(config.mqtt_topic(1)['formula']).to eq('{house_total} - {washer}')
      end
    end
  end

  describe 'shelly_devices CRUD' do
    let(:basic_device) do
      { 'name' => 'Heat pump', 'host' => 'shelly-hp.local', 'measurement' => 'shelly_hp' }
    end

    it 'returns an empty list when no devices are configured' do
      expect(described_class.current.shelly_devices).to eq([])
    end

    it 'persists added devices under shelly.devices' do
      config = described_class.current
      config.add_shelly_device(basic_device)

      expect(config.shelly_devices).to contain_exactly(basic_device)
    end

    it 'returns a single device by index' do
      config = described_class.current
      config.add_shelly_device(basic_device)

      expect(config.shelly_device(0)).to eq(basic_device)
    end

    it 'updates an existing device by index' do
      config = described_class.current
      config.add_shelly_device(basic_device)
      config.update_shelly_device(0, basic_device.merge('measurement' => 'shelly_hp_2'))

      expect(config.shelly_device(0)['measurement']).to eq('shelly_hp_2')
    end

    it 'leaves the list untouched when updating an unknown index' do
      config = described_class.current
      expect { config.update_shelly_device(99, basic_device) }.not_to(change { config.shelly_devices })
    end

    it 'removes a device by index' do
      config = described_class.current
      config.add_shelly_device(basic_device)
      config.remove_shelly_device(0)

      expect(config.shelly_devices).to be_empty
    end

    it 'drops the devices key entirely once empty' do
      config = described_class.current
      config.update('shelly', { 'connection' => 'local' })
      config.add_shelly_device(basic_device)
      config.remove_shelly_device(0)

      expect(YAML.load_file(described_class.path)['shelly']).not_to include('devices')
    end

    it 'strips unknown keys on save' do
      config = described_class.current
      config.add_shelly_device(basic_device.merge('attacker' => 'value'))

      expect(config.shelly_device(0)).not_to include('attacker')
    end

    it 'preserves the cloud-mode device_id field' do
      config = described_class.current
      config.add_shelly_device(
        { 'name' => 'Plug', 'device_id' => 'shellyplug-123', 'measurement' => 'plug' },
      )

      expect(config.shelly_device(0)).to include('device_id' => 'shellyplug-123')
    end
  end

  describe '#prune_shadowed_shelly_devices!' do
    it 'removes devices whose measurement another collector writes' do
      with_config_yaml(
        'shelly' => {
          'connection' => 'local',
          'devices' => [
            { 'name' => 'oven', 'host' => 'oven.local', 'measurement' => 'oven' },
            { 'name' => 'attic', 'host' => 'attic.local', 'measurement' => 'attic' },
          ],
        },
        'sensors' => { 'custom_power_01' => { 'source' => 'mqtt', 'measurement' => 'oven' } },
      )
      config = described_class.current

      expect(config.prune_shadowed_shelly_devices!).to be(true)
      expect(config.shelly_devices.pluck('measurement')).to eq(%w[attic])
    end

    it 'keeps devices consumed by an external sensor' do
      with_config_yaml(
        'shelly' => { 'devices' => [{ 'name' => 'oven', 'measurement' => 'oven' }] },
        'sensors' => { 'custom_power_01' => { 'source' => 'external', 'measurement' => 'oven' } },
      )
      expect(described_class.current.prune_shadowed_shelly_devices!).to be(false)
    end

    # A heatpump whose total power comes from a Shelly plug and whose heating
    # power comes from MQTT shares the `heatpump` measurement across two
    # collectors writing different fields. The Shelly device must survive.
    it 'keeps a device still consumed by a Shelly sensor sharing the measurement' do
      with_config_yaml(
        'shelly' => {
          'connection' => 'local',
          'devices' => [{ 'name' => 'heatpump', 'host' => 'hp.local', 'measurement' => 'heatpump' }],
        },
        'sensors' => {
          'heatpump_power' => { 'source' => 'shelly', 'measurement' => 'heatpump', 'field' => 'power' },
          'heatpump_heating_power' => { 'source' => 'mqtt', 'measurement' => 'heatpump', 'field' => 'heating_power' },
        },
      )
      config = described_class.current

      expect(config.prune_shadowed_shelly_devices!).to be(false)
      expect(config.shelly_devices.pluck('measurement')).to eq(%w[heatpump])
    end

    it 'keeps a device when another collector writes another field of its measurement' do
      with_config_yaml(
        'shelly' => { 'devices' => [{ 'name' => 'heatpump', 'host' => 'hp.local', 'measurement' => 'heatpump' }] },
        'sensors' => {
          'heatpump_heating_power' => { 'source' => 'mqtt', 'measurement' => 'heatpump', 'field' => 'heating_power' },
        },
      )

      expect(described_class.current.prune_shadowed_shelly_devices!).to be(false)
    end
  end

  describe '#active_sources' do
    it 'lists sources used by at least one sensor' do
      with_config_yaml('sensors' => { 'inverter_power' => { 'source' => 'senec' } })
      expect(described_class.current.active_sources).to eq(%w[senec])
    end

    it 'includes mqtt when standalone mappings are configured without an MQTT sensor' do
      mappings = [{ 'topic' => 't', 'measurement' => 'm', 'field' => 'f' }]
      with_config_yaml('mqtt' => { 'mqtt_host' => 'broker', 'mappings' => mappings })
      expect(described_class.current.active_sources).to eq(%w[mqtt])
    end

    it 'omits mqtt when only the broker is set without mappings or sensors' do
      with_config_yaml('mqtt' => { 'mqtt_host' => 'broker' })
      expect(described_class.current.active_sources).to be_empty
    end

    it 'includes shelly when standalone devices are configured without a shelly sensor' do
      devices = [{ 'name' => 'Oven', 'host' => 'oven.local', 'measurement' => 'oven' }]
      with_config_yaml(
        'shelly' => { 'connection' => 'local', 'devices' => devices },
        'sensors' => { 'custom_power_01' => { 'source' => 'mqtt', 'measurement' => 'oven' } },
      )
      expect(described_class.current.active_sources).to eq(%w[mqtt shelly])
    end

    it 'omits shelly when the section is set without devices or sensors' do
      with_config_yaml('shelly' => { 'connection' => 'local' })
      expect(described_class.current.active_sources).to be_empty
    end

    it 'lists configured collector sections in collectors_only mode even without sensors' do
      with_config_yaml(
        'deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY },
        'senec' => { 'version' => '4', 'host' => '10.0.0.10' },
        'shelly' => { 'connection' => 'cloud' },
      )
      expect(described_class.current.active_sources).to eq(%w[shelly senec])
    end

    it 'drops device-collector sources in dashboard_only mode' do
      with_config_yaml(
        'deployment' => { 'mode' => ConfigSchema::MODE_DASHBOARD_ONLY },
        'sensors' => {
          'inverter_power' => { 'source' => 'external' },
          'custom_power_01' => { 'source' => 'shelly', 'shelly_host' => 'shelly.local' },
          'inverter_power_forecast' => { 'source' => 'forecast' },
        },
      )
      expect(described_class.current.active_sources).to eq(%w[forecast external])
    end
  end

  describe '#update' do
    it 'creates a new singleton entry' do
      config = described_class.current
      config.update('system', { 'timezone' => 'Europe/Berlin' })

      expect(config.system).to eq({ 'timezone' => 'Europe/Berlin' })
    end

    it 'updates existing singleton data' do
      config = described_class.current
      config.update('system', { 'timezone' => 'UTC' })
      config.update('system', { 'timezone' => 'Europe/Berlin', 'mqtt_host' => '192.168.1.44' })

      expect(config.system).to eq(
        { 'timezone' => 'Europe/Berlin', 'mqtt_host' => '192.168.1.44' },
      )
    end

    it 'persists to YAML file' do
      config = described_class.current
      config.update('system', { 'timezone' => 'UTC' })

      reloaded = described_class.current
      expect(reloaded.system).to eq({ 'timezone' => 'UTC' })
    end

    it 'merges a mini-survey ID into the parent singleton, leaving siblings intact' do
      config = described_class.current
      config.update('system', { 'admin_password' => 'secret', 'timezone' => 'Europe/Berlin' })
      config.update('system_security', { 'admin_password' => 'new-secret' })

      expect(config.system).to eq(
        { 'admin_password' => 'new-secret', 'timezone' => 'Europe/Berlin' },
      )
    end

    it 'drops mini-survey keys that are not in the patch (cleared by the user)' do
      config = described_class.current
      config.update('system', { 'installation_date' => '2020-01-01', 'timezone' => 'Europe/Berlin' })
      config.update('system_general', { 'timezone' => 'Europe/Berlin' })

      expect(config.system).to eq({ 'timezone' => 'Europe/Berlin' })
    end

    it 'removes the singleton entirely once the last mini-survey key is cleared' do
      with_raw_config_yaml
      config = described_class.current
      config.update('system_security', { 'admin_password' => 'pw' })
      config.update('system_security', {})

      expect(config.system).to be_empty
    end

    it 'routes a borrowed field into its foreign section, not the survey section' do
      with_raw_config_yaml
      config = described_class.current
      config.update('dashboard', { 'ui_theme' => 'dark' })
      config.update('system_security', { 'admin_password' => 'pw', 'lockup_codeword' => 'open-sesame' })

      expect(config.system).to eq({ 'admin_password' => 'pw' })
      expect(config.dashboard).to eq({ 'ui_theme' => 'dark', 'lockup_codeword' => 'open-sesame' })
    end

    it 'removes a borrowed field from its section when cleared' do
      config = described_class.current
      config.update('dashboard', { 'ui_theme' => 'dark' })
      config.update('system_security', { 'admin_password' => 'pw', 'lockup_codeword' => 'x' })
      config.update('system_security', { 'admin_password' => 'pw', 'lockup_codeword' => '' })

      expect(config.dashboard).to eq({ 'ui_theme' => 'dark' })
    end

    it 'stores the reverse-proxy address and trusted_proxy_ranges in their own sections' do
      config = described_class.current
      config.update('reverse_proxy',
                    { 'mode' => 'internal', 'app_host' => 'example.com', 'trusted_proxy_ranges' => '10.0.0.0/8' })

      expect(config.reverse_proxy).to eq({ 'mode' => 'internal' })
      expect(config.system).to include({ 'app_host' => 'example.com' })
      expect(config.dashboard).to eq({ 'trusted_proxy_ranges' => '10.0.0.0/8' })
      expect(config.setting_data('reverse_proxy')).to eq(
        { 'mode' => 'internal', 'app_host' => 'example.com', 'trusted_proxy_ranges' => '10.0.0.0/8' },
      )
    end

    it 'recognizes a stored external mode without a bind_ip' do
      config = described_class.current
      config.update('reverse_proxy', { 'mode' => 'external' })

      expect(config.reverse_proxy_external?).to be true
      expect(config.reverse_proxy_managed?).to be false
    end

    # The address is half of the answer: Traefik routes by host rule, and a
    # rule with nothing in it matches nothing.
    it 'runs no managed Traefik while the mode names no address' do
      config = described_class.current
      config.update('reverse_proxy', { 'mode' => 'internal' })

      expect(config.reverse_proxy_managed?).to be false
    end

    # Every save holds the address the managed mode needs (see
    # SettingPersistence#reverse_proxy_mode), so the wider question answers
    # like the two modes for every configuration a save can leave behind. Held
    # together here, because a configuration that says it runs a proxy while
    # neither mode runs one leaves the installation without an address and
    # without a way to reach one.
    [
      {},
      { 'mode' => 'internal', 'app_host' => 'solar.example.com' },
      { 'mode' => 'external', 'app_host' => 'solar.example.com' },
      { 'mode' => 'external' },
    ].each do |stored|
      it "names a proxy exactly where one of the two modes runs it: #{stored}" do
        config = described_class.current
        config.update('reverse_proxy', stored)

        expect(config.app_host_must_be_a_domain?)
          .to eq(config.reverse_proxy_managed? || config.reverse_proxy_external?)
      end
    end

    it 'translates software channel tokens into the registry image URLs' do
      config = described_class.current
      config.update('software', {
                      'service_channels' => { 'dashboard' => 'develop' },
                      'update_interval' => '3600',
                    })

      expect(config.dashboard.image).to eq('ghcr.io/solectrus/solectrus:develop')
      expect(config.system.update_interval).to eq('3600')
    end

    it 'round-trips the fixed update time through the software survey' do
      config = described_class.current
      config.update('software', { 'update_mode' => 'time', 'update_time' => '04:30' })

      expect(config.system.update_mode).to eq('time')
      expect(config.system.update_time).to eq('04:30')
      expect(described_class.current.setting_data('software'))
        .to include('update_mode' => 'time', 'update_time' => '04:30')
    end

    # SurveyJS drops the hidden question of the mode that isn't active, so the
    # payload decides: whatever it leaves out is removed from config.yaml.
    it 'drops the update field the chosen mode does not use' do
      config = described_class.current
      config.update('software', { 'update_mode' => 'interval', 'update_interval' => '3600' })
      config.update('software', { 'update_mode' => 'time', 'update_time' => '04:30' })

      expect(config.system.update_time).to eq('04:30')
      expect(config.system).not_to have_key('update_interval')
    end

    it 'preserves sibling keys in service singletons when updating software channels' do
      config = described_class.current
      config.update('dashboard', { 'co2_emission_factor' => '401' })
      config.update('senec', { 'version' => '4' })
      config.update('software', { 'service_channels' => { 'dashboard' => 'latest' } })

      expect(config.dashboard.co2_emission_factor).to eq('401')
      expect(config.senec.version).to eq('4')
    end

    it 'strips unknown fields from sections on save' do
      config = described_class.current
      config.update('system', { 'timezone' => 'UTC', 'unknown_field' => 'stale' })

      reloaded = described_class.current
      expect(reloaded.system).to include('timezone' => 'UTC')
      expect(reloaded.system).not_to have_key('unknown_field')
    end

    context 'when switching to dashboard_only mode' do
      before do
        with_config_yaml(
          'shelly' => { 'connection' => 'local' },
          'senec' => { 'version' => '4', 'host' => '10.0.0.10' },
          'mqtt' => { 'mqtt_host' => 'broker', 'mappings' => [{ 'topic' => 't' }] },
          'forecast' => { 'forecast' => 'forecast.solar' },
          'tibber' => { 'token' => 'tibber-token' },
          'senec_charger' => { 'interval' => '3600' },
          'sensors' => {
            'inverter_power' => { 'source' => 'senec' },
            'custom_power_01' => { 'source' => 'shelly', 'shelly_host' => 'shelly.local',
                                   'measurement' => 'fridge', 'field' => 'power' },
            'inverter_power_forecast' => { 'source' => 'forecast' },
            'electricity_price_1' => { 'source' => 'tibber' },
          },
        )
        described_class.current.update('deployment',
                                       { 'mode' => ConfigSchema::MODE_DASHBOARD_ONLY })
      end

      it 'drops device-collector sections' do
        reloaded = described_class.current
        expect(reloaded.shelly).to be_empty
        expect(reloaded.senec).to be_empty
        expect(reloaded.mqtt).to be_empty
      end

      # The charger steers the battery over the local API, so it goes wherever
      # the senec section goes.
      it 'drops the senec_charger section along with the senec device it steers' do
        expect(described_class.current.senec_charger).to be_empty
      end

      it 'preserves the forecast section' do
        expect(described_class.current.forecast.forecast).to eq('forecast.solar')
      end

      # Tibber only fetches a public API, so it keeps running next to the
      # dashboard — same reasoning as forecast.
      it 'preserves the tibber section, which still runs here' do
        expect(described_class.current.tibber.token).to eq('tibber-token')
      end

      it 'still exports the tibber-collector' do
        expect(Export::Services::TibberCollector.enabled?(described_class.current)).to be(true)
      end

      it 'rewrites device-source sensors to external, keeping mapping' do
        config = described_class.current
        custom = config.sensor_config('custom_power_01')
        expect(custom.source).to eq('external')
        expect(custom.measurement).to eq('fridge')
        expect(custom.field).to eq('power')
        expect(custom).not_to have_key('shelly_host')
      end

      it 'leaves forecast sensors alone' do
        expect(described_class.current.sensor_config('inverter_power_forecast').source).to eq('forecast')
      end

      it 'leaves a price sensor on Tibber, which still runs here' do
        expect(described_class.current.sensor_config('electricity_price_1').source).to eq('tibber')
      end
    end

    context 'when switching to collectors_only mode' do
      before do
        with_config_yaml(
          'reverse_proxy' => { 'mode' => 'internal' },
          'backup' => { 'aws_bucket' => 'my-bucket' },
          'postgresql' => { 'password' => 'keep-me' },
          'shelly' => { 'connection' => 'cloud' },
          'sensors' => { 'inverter_power' => { 'source' => 'senec' } },
          'influxdb' => {
            'org' => 'solectrus', 'bucket' => 'solectrus',
            'publish_port' => true, 'host_port' => '8086', 'use_hashed_tokens' => true
          },
        )
        described_class.current.update('deployment',
                                       { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY })
      end

      it 'drops dashboard-only sections' do
        reloaded = described_class.current
        expect(reloaded.reverse_proxy).to be_empty
        expect(reloaded.backup).to be_empty
      end

      it 'drops sensors (canonicalization happens on the remote dashboard host)' do
        expect(described_class.current.enabled_sensors).to be_empty
      end

      it 'preserves source-config sections (used as raw mappings here)' do
        expect(described_class.current.shelly.connection).to eq('cloud')
      end

      it 'leaves auto-generated database passwords intact' do
        expect(described_class.current.postgresql.password).to eq('keep-me')
      end

      it 'strips local-container-only fields from the influxdb section' do
        reloaded = described_class.current.influxdb
        expect(reloaded).not_to have_key('publish_port')
        expect(reloaded).not_to have_key('host_port')
        expect(reloaded).not_to have_key('use_hashed_tokens')
        expect(reloaded.org).to eq('solectrus')
      end
    end

    context 'when switching back from collectors_only to full mode' do
      before do
        with_config_yaml(
          'deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY },
          'influxdb' => {
            'host' => 'old.example.com', 'port' => '443', 'schema' => 'https',
            'org' => 'solectrus', 'bucket' => 'solectrus', 'token_admin' => 'tok'
          },
        )
        described_class.current.update('deployment', { 'mode' => ConfigSchema::MODE_FULL })
      end

      it 'strips the external InfluxDB connection fields' do
        reloaded = described_class.current.influxdb
        expect(reloaded).not_to have_key('host')
        expect(reloaded).not_to have_key('port')
        expect(reloaded).not_to have_key('schema')
      end

      it 'preserves auto-generated InfluxDB fields' do
        reloaded = described_class.current.influxdb
        expect(reloaded.org).to eq('solectrus')
        expect(reloaded.bucket).to eq('solectrus')
        expect(reloaded.token_admin).to eq('tok')
      end
    end
  end

  describe '#configured?' do
    it 'returns false for non-existent setting' do
      with_raw_config_yaml
      config = described_class.current

      expect(config.configured?('system')).to be false
    end

    it 'returns true for setting with data' do
      config = described_class.current
      config.update('system', { 'timezone' => 'UTC' })

      expect(config.configured?('system')).to be true
    end
  end

  describe 'sensor management' do
    describe '#update_sensor' do
      it 'adds a sensor with config' do
        config = described_class.current
        config.update_sensor('inverter_power', { 'source' => 'senec' })

        expect(config.sensor_enabled?('inverter_power')).to be true
        expect(config.sensor_config('inverter_power').source).to eq('senec')
      end

      # The survey does not ask for the data type any more, so the sensor
      # decides it on the way in.
      it 'derives the data type of an MQTT sensor' do
        config = described_class.current
        config.update_sensor('inverter_power', { 'source' => 'mqtt', 'mqtt_topic' => 'pv/power' })
        config.update_sensor('wallbox_car_connected', { 'source' => 'mqtt', 'mqtt_topic' => 'evcc/connected' })

        expect(config.sensor_config('inverter_power').mqtt_payload_type).to eq('float')
        expect(config.sensor_config('wallbox_car_connected').mqtt_payload_type).to eq('boolean')
      end

      # InfluxDB binds a field to the type first written to it, so a type
      # stored before HELIOS derived it must survive the next save.
      it 'keeps a stored type that deviates from the derived one' do
        config = described_class.current
        config.update_sensor('inverter_power',
                             { 'source' => 'mqtt', 'mqtt_topic' => 'pv/power', 'mqtt_payload_type' => 'integer' })
        config.update_sensor('inverter_power',
                             { 'source' => 'mqtt', 'mqtt_topic' => 'pv/watts', 'mqtt_payload_type' => 'integer' })

        expect(config.sensor_config('inverter_power').mqtt_payload_type).to eq('integer')
      end

      it 'leaves a sensor of another source without a data type' do
        config = described_class.current
        config.update_sensor('inverter_power', { 'source' => 'senec' })

        expect(config.sensor_config('inverter_power')).not_to have_key('mqtt_payload_type')
      end
    end

    describe '#remove_sensor' do
      it 'removes a sensor' do
        config = described_class.current
        config.update_sensor('inverter_power', { 'source' => 'senec' })
        config.remove_sensor('inverter_power')

        expect(config.sensor_enabled?('inverter_power')).to be false
      end
    end

    describe '#enabled_sensors' do
      it 'returns only valid sensor names' do
        config = described_class.current
        config.update_sensor('inverter_power', { 'source' => 'senec' })
        config.update_sensor('house_power', { 'source' => 'senec' })

        expect(config.enabled_sensors).to contain_exactly('inverter_power', 'house_power')
      end
    end

    describe '#sensors_with_source' do
      it 'filters sensors by source' do
        config = described_class.current
        config.update_sensor('inverter_power', { 'source' => 'senec' })
        config.update_sensor('heatpump_power', { 'source' => 'shelly', 'shelly_host' => '1.2.3.4' })

        senec_sensors = config.sensors_with_source('senec')
        expect(senec_sensors.keys).to eq(['inverter_power'])
      end
    end

    describe '#senec_ignore' do
      it 'is empty when every SENEC-default sensor stays on senec' do
        config = described_class.current
        config.update_sensor('wallbox_power', { 'source' => 'senec' })
        config.update_sensor('inverter_power', { 'source' => 'senec' })

        expect(config.senec_ignore_fields).to eq([])
        expect(config.senec_ignore).to eq('')
      end

      it 'ignores the SENEC field when a foreign source reuses SENEC measurement:field' do
        config = described_class.current
        # Switched-vendor case: new wallbox keeps writing into SENEC:wallbox_charge_power
        config.update_sensor('wallbox_power',
                             { 'source' => 'external', 'measurement' => 'SENEC', 'field' => 'wallbox_charge_power' })

        expect(config.senec_ignore_fields).to eq(['wallbox_charge_power'])
        expect(config.senec_ignore).to eq('wallbox_charge_power')
      end

      it 'does not ignore when the foreign source writes a different measurement' do
        config = described_class.current
        config.update_sensor('wallbox_power',
                             { 'source' => 'mqtt', 'measurement' => 'pv', 'field' => 'wallbox_power',
                               'mqtt_topic' => 'wb/p' })

        expect(config.senec_ignore_fields).to eq([])
      end

      it 'does not ignore when a foreign source uses its generic default measurement' do
        config = described_class.current
        # No explicit measurement/field → external default is wallbox:power, no overlap
        config.update_sensor('wallbox_power', { 'source' => 'external' })

        expect(config.senec_ignore_fields).to eq([])
      end

      it 'derives colliding fields in SENEC_DEFAULTS order' do
        config = described_class.current
        config.update_sensor('battery_soc',
                             { 'source' => 'mqtt', 'measurement' => 'SENEC', 'field' => 'bat_fuel_charge',
                               'mqtt_topic' => 'bat/soc' })
        config.update_sensor('inverter_power_1',
                             { 'source' => 'mqtt', 'measurement' => 'SENEC', 'field' => 'mpp1_power',
                               'mqtt_topic' => 'mpp1' })

        # SENEC_DEFAULTS order: inverter_power_1 (mpp1_power) before battery_soc (bat_fuel_charge)
        expect(config.senec_ignore).to eq('mpp1_power,bat_fuel_charge')
      end

      it 'honors a renamed SENEC measurement' do
        config = described_class.current
        config.update('senec', { 'measurement' => 'MySenec' })
        config.update_sensor('wallbox_power',
                             { 'source' => 'external', 'measurement' => 'MySenec', 'field' => 'wallbox_charge_power' })

        expect(config.senec_ignore_fields).to eq(['wallbox_charge_power'])
      end

      it 'ignores a SENEC field that an MQTT mapping writes' do
        config = described_class.current
        config.add_mqtt_topic('topic' => 'wb/p', 'measurement' => 'SENEC', 'field' => 'wallbox_charge_power1')

        expect(config.senec_ignore_fields).to eq(['wallbox_charge_power1'])
      end

      it 'ignores the fields of the grid meter that an MQTT mapping writes' do
        config = described_class.current
        config.add_mqtt_topic('topic' => 'grid/f', 'measurement' => 'SENEC', 'field' => 'grid_frequency')
        config.add_mqtt_topic('topic' => 'grid/u1', 'measurement' => 'SENEC', 'field' => 'grid_voltage_l1')

        expect(config.senec_ignore_fields).to eq(%w[grid_voltage_l1 grid_frequency])
      end

      it 'keeps a field that a SENEC sensor reads, and leaves out a field SENEC does not write' do
        config = described_class.current
        config.update_sensor('inverter_power', { 'source' => 'senec' })
        config.add_mqtt_topic('topic' => 'pv/p', 'measurement' => 'SENEC', 'field' => 'inverter_power')
        config.add_mqtt_topic('topic' => 'hp/p', 'measurement' => 'SENEC', 'field' => 'heatpump_power')

        expect(config.senec_ignore_fields).to eq([])
      end

      it 'ignores disabled sensors — only an active source counts' do
        config = described_class.current
        config.update_sensor('wallbox_power', { 'source' => 'senec' })

        expect(config.senec_ignore_fields).to eq([])
      end
    end

    describe 'corrected SENEC fields' do
      let(:config) { described_class.current }

      def mappings
        config.effective_sensor_mappings.slice('wallbox_power', 'house_power')
      end

      before do
        config.update('senec', 'adapter' => 'local', 'wallbox_power_factors' => '5500:0.77,12000:1')
        config.update_sensor('wallbox_power', { 'source' => 'senec' })
        config.update_sensor('house_power', { 'source' => 'senec' })
      end

      it 'feeds wallbox and house power while power factors are set' do
        expect(mappings).to eq('wallbox_power' => 'SENEC:wallbox_charge_power_corrected',
                               'house_power' => 'SENEC:house_power_corrected')
      end

      it 'gives way to the original fields without power factors and with cloud access' do
        [{ 'adapter' => 'local' }, { 'adapter' => 'cloud', 'wallbox_power_factors' => '5500:0.77' }].each do |senec|
          config.update('senec', senec)

          expect(mappings).to eq('wallbox_power' => 'SENEC:wallbox_charge_power', 'house_power' => 'SENEC:house_power')
        end
      end

      it 'leaves a sensor of another source alone' do
        config.update_sensor('wallbox_power', { 'source' => 'external', 'measurement' => 'wb', 'field' => 'power' })

        expect(mappings['wallbox_power']).to eq('wb:power')
      end

      it 'does not ignore the original field when an external sensor reads it too' do
        config.update_sensor('custom_power_01',
                             { 'source' => 'external', 'measurement' => 'SENEC', 'field' => 'wallbox_charge_power' })

        expect(config.senec_ignore_fields).to eq([])
      end
    end

    describe '#senec_total_reader' do
      it 'names the total sensor when it reads through SENEC' do
        config = described_class.current
        config.update_sensor('inverter_power', { 'source' => 'senec' })

        expect(config.senec_total_reader(except: 'inverter_power_1')).to eq('inverter_power')
      end

      it 'names a PV string that takes the total' do
        config = described_class.current
        config.update_sensor('inverter_power_2', { 'source' => 'senec', 'field' => 'inverter_power' })

        expect(config.senec_total_reader(except: 'inverter_power_1')).to eq('inverter_power_2')
      end

      it 'passes over the sensor asking, a PV string on its own string and another source' do
        config = described_class.current
        config.update_sensor('inverter_power_1', { 'source' => 'senec', 'field' => 'inverter_power' })
        config.update_sensor('inverter_power_2', { 'source' => 'senec' })
        config.update_sensor('inverter_power', { 'source' => 'external', 'measurement' => 'pv', 'field' => 'power' })

        expect(config.senec_total_reader(except: 'inverter_power_1')).to be_nil
      end
    end

    describe '#auto_enable_senec_sensors!' do
      it 'activates every SENEC-capable sensor that is not yet configured' do
        config = described_class.current

        activated = config.auto_enable_senec_sensors!

        expected = SensorRegistry::SENSORS.each_key
                                          .select { |n| SensorRegistry.sources_for(n).include?('senec') }
        expect(activated).to match_array(expected)
        expected.each do |name|
          expect(config.sensor_config(name).source).to eq('senec')
        end
      end

      it 'leaves the total sensor out while a PV string reads the SENEC total' do
        config = described_class.current
        config.update_sensor('inverter_power_1', { 'source' => 'senec', 'field' => 'inverter_power' })

        activated = config.auto_enable_senec_sensors!

        aggregate_failures do
          expect(activated).to include('inverter_power_2')
          expect(activated).not_to include('inverter_power')
        end
      end

      it 'does not touch sensors that already have a different source' do
        config = described_class.current
        config.update_sensor('wallbox_power', { 'source' => 'mqtt', 'mqtt_topic' => 'wb/p' })

        activated = config.auto_enable_senec_sensors!

        expect(activated).not_to include('wallbox_power')
        expect(config.sensor_config('wallbox_power').source).to eq('mqtt')
      end

      it 'does not touch sensors that are already SENEC' do
        config = described_class.current
        config.update_sensor('inverter_power', { 'source' => 'senec' })

        activated = config.auto_enable_senec_sensors!

        expect(activated).not_to include('inverter_power')
      end

      it 'returns an empty array when nothing changes' do
        config = described_class.current
        config.auto_enable_senec_sensors!

        expect(config.auto_enable_senec_sensors!).to eq([])
      end

      it 'ignores non-SENEC-capable sensors' do
        config = described_class.current
        config.auto_enable_senec_sensors!

        expect(config.sensor_enabled?('heatpump_power')).to be false
        expect(config.sensor_enabled?('car_battery_soc')).to be false
      end

      # The total inverter_power and the parts inverter_power_1..5 are
      # alternatives. A user who adds a second producer removes the total on
      # purpose, and bringing it back would drop that producer from the house
      # power calculation without telling anyone.
      #
      # Ends on saving another SENEC sensor, which is what used to restore it.
      def established_senec_setup_with_total_removed
        described_class.current.tap do |config|
          config.update_sensor('inverter_power', { 'source' => 'senec' })
          config.auto_enable_senec_sensors!
          config.update_sensor('inverter_power_4',
                               { 'source' => 'shelly', 'measurement' => 'balcony', 'field' => 'power' })
          config.remove_sensor('inverter_power')
          config.update_sensor('battery_soc', { 'source' => 'senec' })
        end
      end

      it 'leaves a removed sensor removed once SENEC is established' do
        config = established_senec_setup_with_total_removed

        expect(config.auto_enable_senec_sensors!).to eq([])
        expect(config.sensor_enabled?('inverter_power')).to be false
      end

      it 'keeps the removed total out of the sensor mappings' do
        config = established_senec_setup_with_total_removed
        config.auto_enable_senec_sensors!

        expect(config.effective_sensor_mappings).not_to have_key('inverter_power')
        expect(config.effective_sensor_mappings).to include('inverter_power_4' => 'balcony:power')
      end
    end

    describe '#auto_enable_forecast_band_sensors!' do
      before do
        with_config_yaml(
          'forecast' => { 'forecast' => 'pvnode', 'forecast_pvnode_site_id' => 'site-1',
                          'forecast_pvnode_paid' => 'nowcast' },
          'sensors' => { 'inverter_power_forecast' => { 'source' => 'forecast' } },
        )
      end

      it 'enables the sensors of the band' do
        expect(described_class.current.auto_enable_forecast_band_sensors!).to eq(SensorRegistry::PVNODE_V2_SENSORS)
      end

      it 'keeps sensors of the band that read from another source' do
        config = described_class.current
        external = { 'source' => 'external', 'measurement' => 'band', 'field' => 'value' }
        SensorRegistry::PVNODE_V2_SENSORS.each { |name| config.update_sensor(name, external) }

        aggregate_failures do
          expect(config.auto_enable_forecast_band_sensors!).to eq([])
          expect(config.sensor_config('inverter_power_forecast_min').source).to eq('external')
        end
      end

      it 'enables nothing without the band' do
        config = described_class.current
        config.update('forecast', { 'forecast' => 'pvnode', 'forecast_pvnode_site_id' => 'site-1' })

        expect(config.auto_enable_forecast_band_sensors!).to eq([])
      end
    end
  end

  describe '#mqtt_required?' do
    it 'returns false when no sensors use MQTT' do
      config = described_class.current
      config.update_sensor('inverter_power', { 'source' => 'senec' })

      expect(config.mqtt_required?).to be false
    end

    it 'returns true when a sensor uses MQTT' do
      config = described_class.current
      config.update_sensor('car_battery_soc', { 'source' => 'mqtt', 'mqtt_topic' => 'car/soc' })

      expect(config.mqtt_required?).to be true
    end
  end

  describe '#senec_required?' do
    it 'returns true when a sensor uses SENEC' do
      config = described_class.current
      config.update_sensor('inverter_power', { 'source' => 'senec' })

      expect(config.senec_required?).to be true
    end

    it 'returns false when no sensors use SENEC' do
      config = described_class.current
      config.update_sensor('heatpump_power', { 'source' => 'shelly' })

      expect(config.senec_required?).to be false
    end
  end

  describe '#shelly_required?' do
    it 'returns true when a sensor uses Shelly' do
      config = described_class.current
      config.update_sensor('heatpump_power', { 'source' => 'shelly', 'shelly_host' => '1.2.3.4' })

      expect(config.shelly_required?).to be true
    end
  end

  describe '#effective_sensor_mappings' do
    it 'returns mappings for enabled sensors' do
      config = described_class.current
      config.update_sensor('inverter_power', { 'source' => 'senec' })

      expect(config.effective_sensor_mappings).to include(
        'inverter_power' => 'SENEC:inverter_power',
      )
    end

    it 'reads a Tibber price from the measurement the collector writes into' do
      with_config_yaml(
        'tibber' => { 'token' => 'tibber-token', 'measurement' => 'Tibber' },
        'sensors' => { 'electricity_price_1' => { 'source' => 'tibber' } },
      )

      expect(described_class.current.effective_sensor_mappings).to eq('electricity_price_1' => 'Tibber:amount')
    end
  end

  describe '#source_available?' do
    it 'offers Tibber once the prices are collected' do
      with_config_yaml('tibber' => { 'token' => 'tibber-token' })

      expect(described_class.current.source_available?('tibber')).to be true
    end

    it 'withholds Tibber without a token' do
      expect(described_class.current.source_available?('tibber')).to be false
    end
  end

  describe '#price_sensors_offered?' do
    it 'offers the price sensors to the dashboard of the development channel' do
      with_config_yaml('dashboard' => { 'image' => 'ghcr.io/solectrus/solectrus:develop' })

      expect(described_class.current.price_sensors_offered?).to be true
    end

    it 'withholds them from the stable dashboard' do
      expect(described_class.current.price_sensors_offered?).to be false
    end

    it 'keeps them while one of them is set up' do
      with_config_yaml('sensors' => { 'feed_in_price_2' => { 'source' => 'external' } })

      expect(described_class.current.price_sensors_offered?).to be true
    end
  end

  describe '#excluded_from_house_power' do
    it 'returns sensor names flagged for exclusion' do
      config = described_class.current
      config.update_sensor('custom_power_01', {
                             'source' => 'shelly',
                             'shelly_host' => '1.2.3.4',
                             'exclude_from_house_power' => true,
                           })

      expect(config.excluded_from_house_power).to eq(['CUSTOM_POWER_01'])
    end
  end

  describe '#incomplete_external_influxdb?' do
    it 'returns false in full mode regardless of host' do
      with_config_yaml('influxdb' => { 'org' => 'solectrus' })
      expect(described_class.current.incomplete_external_influxdb?).to be false
    end

    # The deployment survey asks for the host, so only an import can leave it
    # blank in this mode.
    it 'returns true in collectors_only mode without a host' do
      with_config_yaml(
        'deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY },
        'influxdb' => { 'org' => 'solectrus', 'bucket' => 'solectrus' },
      )
      expect(described_class.current.incomplete_external_influxdb?).to be true
    end

    it 'returns false in collectors_only mode once a host is set' do
      with_config_yaml(
        'deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY },
        'influxdb' => { 'host' => 'influx.example.com', 'org' => 'solectrus' },
      )
      expect(described_class.current.incomplete_external_influxdb?).to be false
    end
  end

  # The commissioning screen asks for the date before any screen opens, so
  # only an import arrives without one (see #commissioning_incomplete?).
  describe '#incomplete_system_general?' do
    it 'returns true in full mode without an installation date' do
      with_config_yaml('system' => { 'installation_date' => nil })
      expect(described_class.current.incomplete_system_general?).to be true
    end

    it 'returns false once an installation date is set' do
      expect(described_class.current.incomplete_system_general?).to be false
    end

    it 'returns false in collectors_only mode even without a date' do
      with_config_yaml(
        'deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY },
        'system' => { 'installation_date' => nil },
      )
      expect(described_class.current.incomplete_system_general?).to be false
    end

    it 'surfaces via setting_incomplete?(system_general) when the date is missing' do
      with_config_yaml('system' => { 'installation_date' => nil })
      expect(described_class.current.setting_incomplete?('system_general')).to be true
    end

    it 'clears setting_incomplete?(system_general) once the date is set' do
      expect(described_class.current.setting_incomplete?('system_general')).to be false
    end
  end

  # One survey always answers it, because the two states are mutually
  # exclusive: the date belongs to the modes that run a dashboard, the address
  # of the external database to the one that does not.
  describe '#commissioning_incomplete?' do
    it 'is true while the commissioning date is missing' do
      with_config_yaml('system' => { 'installation_date' => nil })
      expect(described_class.current).to be_commissioning_incomplete
    end

    it 'is true while a collectors-only installation names no database' do
      with_config_yaml('deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY })
      expect(described_class.current).to be_commissioning_incomplete
    end

    it 'is false once the mode has what it needs' do
      expect(described_class.current).not_to be_commissioning_incomplete
    end

    it 'never asks for both at once' do
      with_config_yaml(
        'deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY },
        'system' => { 'installation_date' => nil },
      )
      config = described_class.current
      expect([config.incomplete_system_general?, config.incomplete_external_influxdb?])
        .to contain_exactly(false, true)
    end
  end

  describe '#incomplete_forecast_location?' do
    let(:sensors) { { 'inverter_power_forecast' => { 'source' => 'forecast' } } }

    it 'flags a pvnode v1 setup (no site ID) that is missing the location' do
      # Without a site ID the collector uses the location-based API v1, which
      # needs a location — so the section is incomplete until it is filled in.
      with_config_yaml(
        'sensors' => sensors,
        'forecast' => { 'forecast' => 'pvnode', 'forecast_pvnode_apikey' => 'k' },
      )
      config = described_class.current
      expect(config.incomplete_forecast_location?).to be true
      # Links to the forecast-collector card, where the location is entered.
      expect(config.setting_incomplete?('forecast')).to be true
      expect(config.setting_incomplete?('software')).to be false
    end

    it 'accepts a v2 site config (location lives on pvnode)' do
      with_config_yaml(
        'sensors' => sensors,
        'forecast' => { 'forecast' => 'pvnode', 'forecast_pvnode_apikey' => 'k',
                        'forecast_pvnode_site_id' => 'site-1' },
      )
      config = described_class.current
      expect(config.forecast_pvnode_v2?).to be true
      expect(config.incomplete_forecast_location?).to be false
    end

    it 'accepts a pvnode v1 setup with location and roof' do
      with_config_yaml(
        'sensors' => sensors,
        'forecast' => { 'forecast' => 'pvnode', 'forecast_pvnode_apikey' => 'k',
                        'forecast_latitude' => '51.3', 'forecast_longitude' => '9.5',
                        'forecast_declination1' => '30', 'forecast_pvnode_azimuth1' => '180',
                        'forecast_kwp1' => '10' },
      )
      expect(described_class.current.incomplete_forecast_location?).to be false
    end

    it 'flags a pvnode v1 setup with a location but no roof string' do
      # The location-based API v1 still needs the first roof (kWp/tilt/azimuth)
      # to produce a forecast — a location alone is not enough.
      with_config_yaml(
        'sensors' => sensors,
        'forecast' => { 'forecast' => 'pvnode', 'forecast_pvnode_apikey' => 'k',
                        'forecast_latitude' => '51.3', 'forecast_longitude' => '9.5' },
      )
      expect(described_class.current.incomplete_forecast_location?).to be true
    end

    it 'returns false when forecast is not an active source' do
      with_config_yaml(
        'forecast' => { 'forecast' => 'pvnode', 'forecast_pvnode_site_id' => 'site-1' },
      )
      expect(described_class.current.incomplete_forecast_location?).to be false
    end
  end

  describe '#configuration_complete?' do
    it 'returns false when setup is not completed yet' do
      expect(described_class.current.configuration_complete?).to be false
    end

    it 'returns false when a sensor is configured but the installation date is missing' do
      with_config_yaml(
        'system' => { 'installation_date' => nil },
        'senec' => { 'version' => '4' },
        'sensors' => { 'inverter_power' => { 'source' => 'senec' } },
      )
      expect(described_class.current.configuration_complete?).to be false
    end

    it 'returns true once setup is done and no setting is incomplete' do
      with_config_yaml(
        'senec' => { 'version' => '4' },
        'sensors' => { 'inverter_power' => { 'source' => 'senec' } },
      )
      expect(described_class.current.configuration_complete?).to be true
    end
  end

  describe '#dashboard_required?' do
    it 'is false while no sensor exists' do
      expect(described_class.current.dashboard_required?).to be false
    end

    it 'is true once a sensor exists' do
      config = described_class.current
      config.update_sensor('inverter_power', { 'source' => 'external', 'measurement' => 'm', 'field' => 'f' })

      expect(config.dashboard_required?).to be true
    end

    it 'is false in collectors_only mode, where the dashboard runs elsewhere' do
      with_config_yaml('deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY },
                       'sensors' => { 'inverter_power' => { 'source' => 'senec' } })

      expect(described_class.current.dashboard_required?).to be false
    end
  end

  describe '#influxdb_required?' do
    # A standalone topic writes measurements without a sensor of its own, so
    # the database has to be there although the dashboard has nothing to show.
    it 'is true for a standalone topic without a sensor' do
      config = described_class.current
      config.add_mqtt_topic('measurement' => 'm', 'field' => 'f', 'type' => 'float', 'topic' => 'a/b', 'name' => 'x')

      expect(config.influxdb_required?).to be true
      expect(config.dashboard_required?).to be false
    end

    # The Tibber collector runs on its token alone and writes its prices
    # without a sensor. Its compose service declares `depends_on: influxdb`, so
    # a missing database leaves the whole project invalid.
    it 'is true for the Tibber collector without a sensor' do
      with_config_yaml('tibber' => { 'token' => 'abc' })

      config = described_class.current
      expect(config.influxdb_required?).to be true
      expect(config.dashboard_required?).to be false
    end

    it 'is false while nothing writes into it' do
      expect(described_class.current.influxdb_required?).to be false
    end
  end

  describe '#setup_completed?' do
    it 'returns false when no sensors are configured' do
      config = described_class.current
      expect(config.setup_completed?).to be false
    end

    it 'returns true when at least one sensor is configured' do
      config = described_class.current
      config.update_sensor('inverter_power', { 'source' => 'senec' })

      expect(config.setup_completed?).to be true
    end

    it 'returns true in collectors_only mode when an active source is configured' do
      with_config_yaml(
        'deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY },
        'senec' => { 'version' => '4', 'host' => '10.0.0.10' },
      )
      expect(described_class.current.setup_completed?).to be true
    end

    it 'returns false in collectors_only mode without any active source' do
      with_config_yaml('deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY })
      expect(described_class.current.setup_completed?).to be false
    end

    # A device can publish only once a broker is reachable, so the broker has
    # to run before the first MQTT sensor can exist.
    it 'returns true while HELIOS runs the broker and nothing reads yet' do
      with_config_yaml('mqtt' => { 'broker_managed' => true })

      expect(described_class.current.setup_completed?).to be true
    end

    it 'returns true for a standalone topic without a sensor' do
      config = described_class.current
      config.add_mqtt_topic('measurement' => 'm', 'field' => 'f', 'type' => 'float', 'topic' => 'a/b', 'name' => 'x')

      expect(config.setup_completed?).to be true
    end
  end

  describe '#senec_charger_available?' do
    def config_for(**overrides)
      with_config_yaml({
        'senec' => { 'adapter' => 'local' },
        'tibber' => { 'token' => 'abc' },
        'forecast' => { 'forecast' => 'forecast.solar' },
        'sensors' => { 'inverter_power_forecast' => { 'source' => 'forecast', 'measurement' => 'Forecast' } },
      }.merge(overrides))
      described_class.current
    end

    it 'is true with a local battery, dynamic prices and a forecast' do
      expect(config_for.senec_charger_available?).to be(true)
    end

    it 'is false with a cloud SENEC battery' do
      expect(config_for('senec' => { 'adapter' => 'cloud' }).senec_charger_available?).to be(false)
    end

    it 'is false without dynamic Tibber prices' do
      expect(config_for('tibber' => {}).senec_charger_available?).to be(false)
    end

    it 'is false without a forecast sensor' do
      expect(config_for('sensors' => {}).senec_charger_available?).to be(false)
    end
  end

  describe '#senec_charger_offered?' do
    it 'is true for a locally-queried SENEC battery' do
      with_config_yaml('senec' => { 'adapter' => 'local' })
      expect(described_class.current.senec_charger_offered?).to be(true)
    end

    it 'is false for a cloud SENEC battery' do
      with_config_yaml('senec' => { 'adapter' => 'cloud' })
      expect(described_class.current.senec_charger_offered?).to be(false)
    end

    it 'is false without any SENEC battery' do
      with_config_yaml
      expect(described_class.current.senec_charger_offered?).to be(false)
    end

    it 'is false in collectors_only mode, where there is no forecast to read' do
      with_config_yaml('deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY },
                       'senec' => { 'adapter' => 'local' })
      expect(described_class.current.senec_charger_offered?).to be(false)
    end
  end

  describe '#senec_charger_configurable?' do
    it 'is true with a local battery and a running forecast collector' do
      with_config_yaml(
        'senec' => { 'adapter' => 'local' },
        'forecast' => { 'forecast' => 'forecast.solar' },
        'sensors' => { 'inverter_power_forecast' => { 'source' => 'forecast', 'measurement' => 'Forecast' } },
      )
      expect(described_class.current.senec_charger_configurable?).to be(true)
    end

    it 'is false while the forecast collector is missing' do
      with_config_yaml('senec' => { 'adapter' => 'local' })
      expect(described_class.current.senec_charger_configurable?).to be(false)
    end
  end

  describe '#senec_charger_enabled?' do
    it 'is true once the section carries tuning' do
      with_config_yaml('senec_charger' => { 'price_max' => '70' })
      expect(described_class.current.senec_charger_enabled?).to be(true)
    end

    it 'is false for a section holding nothing but a Software-survey image' do
      with_config_yaml('senec_charger' => { 'image' => 'ghcr.io/solectrus/senec-charger:develop' })
      expect(described_class.current.senec_charger_enabled?).to be(false)
    end

    it 'is false without the section' do
      with_config_yaml
      expect(described_class.current.senec_charger_enabled?).to be(false)
    end
  end

  describe '#country' do
    def country_for(country: nil, timezone: nil)
      described_class.from_data('system' => { 'country' => country, 'timezone' => timezone }.compact).country
    end

    it 'is the chosen country' do
      expect(country_for(country: 'AT', timezone: 'Europe/Berlin')).to eq('AT')
    end

    it 'follows the timezone while none is chosen' do
      expect(country_for(timezone: 'Europe/Vienna')).to eq('AT')
      expect(country_for).to eq('DE')
    end

    it 'knows Switzerland' do
      expect(country_for(timezone: 'Europe/Zurich')).to eq('CH')
      expect(country_for(country: 'CH', timezone: 'Europe/Berlin')).to eq('CH')
    end

    it 'is nil for a timezone of any other country' do
      expect(country_for(timezone: 'Europe/London')).to be_nil
    end

    it 'is nil for the choice of any other country, whatever the timezone' do
      expect(country_for(country: 'other', timezone: 'Europe/Berlin')).to be_nil
      expect(country_for(country: 'GB', timezone: 'Europe/Berlin')).to be_nil
    end

    # TZInfo lists only the canonical zones of a country, not the links to them.
    it 'knows the links to a zone of a member state' do
      expect(country_for(timezone: 'Europe/Mariehamn')).to eq('FI')
      expect(country_for(timezone: 'Europe/Nicosia')).to eq('CY')
    end

    # zone.tab (macOS) lists the own zones of a country. zone1970.tab (Alpine,
    # Ubuntu) lists the zones it shares: Europe/Berlin for Sweden,
    # Europe/Zurich for Germany. A zone of any other country is therefore no
    # gap.
    it 'knows every zone of every listed country' do
      listed, others = TZInfo::Country.all.partition { described_class::COUNTRIES.include?(it.code) }
      zones = listed.flat_map(&:zone_identifiers) - others.flat_map(&:zone_identifiers)

      expect(described_class::COUNTRY_BY_TIMEZONE.keys).to include(*zones)
    end
  end

  describe '#visible_settings' do
    it 'omits ingest_settings by default in full mode' do
      with_config_yaml
      expect(described_class.current.visible_settings).not_to include('ingest_settings')
    end

    it 'inserts ingest_settings right after influxdb when a balcony sensor activates it' do
      with_config_yaml(
        'sensors' => { 'inverter_power_2' => { 'source' => 'shelly', 'is_balcony' => true } },
      )
      settings = described_class.current.visible_settings
      expect(settings[settings.index('influxdb') + 1]).to eq('ingest_settings')
    end

    it 'never surfaces ingest in collectors_only mode (no local InfluxDB to write to)' do
      with_config_yaml(
        'deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY },
        'sensors' => { 'inverter_power_2' => { 'source' => 'shelly', 'is_balcony' => true } },
      )
      expect(described_class.current.visible_settings).not_to include('ingest_settings')
    end

    it 'appends ingest_settings in dashboard_only mode (no influxdb card to anchor it)' do
      with_config_yaml(
        'deployment' => { 'mode' => ConfigSchema::MODE_DASHBOARD_ONLY },
        'sensors' => { 'inverter_power_2' => { 'source' => 'external', 'is_balcony' => true } },
      )
      settings = described_class.current.visible_settings
      expect(settings.last).to eq('ingest_settings')
      expect(settings).not_to include('influxdb')
    end
  end

  # Behind an external reverse proxy the address is the domain that proxy
  # routes, so the reverse-proxy form asks for it. It stays in the `system`
  # section either way, so both forms name the same machine.
  describe 'app_host through the reverse-proxy survey' do
    before do
      with_config_yaml(
        'reverse_proxy' => { 'mode' => 'external', 'bind_ip' => '10.0.0.5' },
        'system' => { 'app_host' => 'solectrus.example.de' },
      )
    end

    it 'prefills the form from the system section' do
      expect(described_class.current.setting_data('reverse_proxy').app_host).to eq('solectrus.example.de')
    end

    it 'writes an answer back into the system section, normalized' do
      described_class.current.update(
        'reverse_proxy',
        { 'mode' => 'external', 'bind_ip' => '10.0.0.5', 'app_host' => 'https://Neu.Example.de:443/' },
      )
      config = described_class.current

      expect(config.system.app_host).to eq('neu.example.de')
      expect(config.reverse_proxy.app_host).to be_nil
    end

    # The field drops out of the payload with the page it sits on, and the
    # address on the local network is none of that form's business.
    it 'keeps the address when the payload carries none' do
      described_class.current.update('reverse_proxy', { 'mode' => 'none' })

      expect(described_class.current.system.app_host).to eq('solectrus.example.de')
    end
  end

  describe '#incomplete_datasources?' do
    it 'is false while every active source carries its required field' do
      with_startable_config_yaml
      expect(described_class.current).not_to be_incomplete_datasources
    end

    it 'is true while an active source misses its required field' do
      with_config_yaml(
        'system' => { 'installation_date' => '2024-01-15' },
        'sensors' => { 'inverter_power' => { 'source' => 'senec' } },
      )
      expect(described_class.current).to be_incomplete_datasources
    end
  end

  describe '#grouped_settings' do
    it 'returns every group with at least one visible setting in full mode' do
      with_config_yaml('senec' => { 'adapter' => 'local' })
      expect(described_class.current.grouped_settings).to eq(
        'installation' => %w[deployment system_general software],
        'access' => %w[reverse_proxy influxdb system_security],
        'data' => %w[storage],
        'energy_management' => %w[tibber],
        'dashboard' => %w[dashboard_co2 dashboard_theme],
      )
    end

    describe 'the address lookup' do
      def dashboard_settings(sensors:)
        with_config_yaml('sensors' => sensors)
        described_class.current.grouped_settings.fetch('dashboard')
      end

      it 'is offered for a car' do
        sensors = { 'car_odometer_2' => { 'source' => 'mqtt' } }

        expect(dashboard_settings(sensors:)).to include('dashboard_geocoding')
      end

      it 'stays away without a car' do
        sensors = { 'inverter_power' => { 'source' => 'mqtt' } }

        expect(dashboard_settings(sensors:)).not_to include('dashboard_geocoding')
      end
    end

    # Nothing on the screen has to be visited, so no chip is lifted out of its
    # group and every visible setting stands in exactly one.
    it 'carries every visible setting' do
      with_config_yaml
      config = described_class.current
      expect(config.grouped_settings.values.flatten).to match_array(config.visible_settings)
    end

    it 'keeps system_security in the access group in collectors_only mode' do
      with_config_yaml('deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY })
      expect(described_class.current.grouped_settings.fetch('access')).to eq(
        %w[system_security],
      )
    end

    it 'keeps the deployment mode at the head of the installation group' do
      with_config_yaml('deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY })
      expect(described_class.current.grouped_settings.fetch('installation')).to eq(
        %w[deployment system_general software],
      )
    end

    it 'surfaces the data group with ingest_settings when a balcony sensor activates it' do
      with_config_yaml(
        'sensors' => { 'inverter_power_2' => { 'source' => 'shelly', 'is_balcony' => true } },
      )
      expect(described_class.current.grouped_settings.fetch('data')).to eq(
        %w[ingest_settings storage],
      )
    end

    it 'offers the prices chip without any SENEC battery — they are collected for their own sake' do
      with_config_yaml
      expect(described_class.current.grouped_settings.fetch('energy_management')).to eq(%w[tibber])
    end

    it 'keeps the installation, access and energy_management groups in collectors_only mode' do
      with_config_yaml('deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY })
      expect(described_class.current.grouped_settings.keys).to contain_exactly(
        'installation',
        'access',
        'energy_management',
      )
    end

    it 'keeps the data group with storage in dashboard_only mode without a balcony sensor' do
      with_config_yaml('deployment' => { 'mode' => ConfigSchema::MODE_DASHBOARD_ONLY })
      expect(described_class.current.grouped_settings.fetch('data')).to eq(%w[storage])
    end
  end

  # Nobody types the address SOLECTRUS is reached at, they paste what the
  # browser showed them. Storage holds the host alone, so no reader has to take
  # the value apart a second time.
  describe '#update with a pasted address' do
    before { with_config_yaml }

    {
      'https://solar.example.com:3000/services' => 'solar.example.com',
      '192.168.1.10:8086' => '192.168.1.10',
      '  Solar.Example.COM  ' => 'solar.example.com',
    }.each do |typed, host|
      it "stores #{host.inspect} for #{typed.inspect}" do
        described_class.current.update('reverse_proxy', { 'app_host' => typed })

        expect(described_class.current.system.app_host).to eq(host)
      end
    end

    it 'clears the field for a value that leaves no host behind' do
      described_class.current.update('reverse_proxy', { 'app_host' => 'solar.example.com' })
      described_class.current.update('reverse_proxy', { 'app_host' => '  ' })

      expect(described_class.current.system.app_host).to be_nil
    end
  end

  describe '#adopt_request_host!' do
    before { with_config_yaml }

    # Nothing sets app_host on a fresh install, so the first save fills it from
    # the host the browser is using.
    it 'stores the request host while the field is empty' do
      described_class.current.adopt_request_host!('solectrus.fritz.box')

      expect(described_class.current.system.app_host).to eq('solectrus.fritz.box')
    end

    it 'keeps a configured host' do
      described_class.current.update('reverse_proxy', { 'app_host' => 'chosen.example.com' })
      described_class.current.adopt_request_host!('solectrus.fritz.box')

      expect(described_class.current.system.app_host).to eq('chosen.example.com')
    end

    # A loopback name only names the machine to itself, so it would send an
    # external source to its own host.
    it 'refuses a loopback host' do
      %w[localhost 127.0.0.1 ::1 0.0.0.0 helios.localhost].each do |host|
        described_class.current.adopt_request_host!(host)
      end

      expect(described_class.current.system.app_host).to be_blank
    end

    it 'refuses a blank host' do
      described_class.current.adopt_request_host!(nil)

      expect(described_class.current.system.app_host).to be_blank
    end

    # Behind either proxy the field holds a domain, and the address bar names
    # it nowhere: reached directly the bar carries the address of the machine,
    # reached through the proxy the host HELIOS itself answers on. The field is
    # mandatory in both modes, so a guess would settle the requirement wrongly.
    %w[external internal].each do |mode|
      it "adopts nothing behind a #{mode} reverse proxy" do
        with_config_yaml('reverse_proxy' => { 'mode' => mode })

        described_class.current.adopt_request_host!('solectrus.fritz.box')

        expect(described_class.current.system.app_host).to be_blank
      end
    end
  end

  describe '.asks_for_app_host?' do
    it 'is true for the form that asks for it' do
      expect(described_class.asks_for_app_host?('reverse_proxy')).to be true
    end

    it 'is false for a form that shares the same section' do
      expect(described_class.asks_for_app_host?('system_general')).to be false
    end

    it 'is false for a form that borrows other fields' do
      expect(described_class.asks_for_app_host?('tibber')).to be false
    end

    it 'is false for a setting with no group of its own' do
      expect(described_class.asks_for_app_host?('sensor')).to be false
    end
  end

  describe '#public_host' do
    subject(:public_host) { described_class.current.public_host }

    it 'is the configured address' do
      with_config_yaml('system' => { 'app_host' => 'solar.example.com' })

      expect(public_host).to eq('solar.example.com')
    end

    it 'is nil while no address is configured' do
      with_config_yaml

      expect(public_host).to be_nil
    end

    # One field holds the address in every mode: the domain the managed Traefik
    # answers on, the domain an external proxy routes, the machine itself where
    # no proxy runs.
    %w[internal external].each do |mode|
      it "is the address behind a #{mode} reverse proxy" do
        with_config_yaml(
          'system' => { 'app_host' => 'demo.example.com' },
          'reverse_proxy' => { 'mode' => mode },
        )

        expect(public_host).to eq('demo.example.com')
      end
    end
  end

  describe '#ingest_required?' do
    def ingest_required_for?(data)
      with_config_yaml(data)
      described_class.current.ingest_required?
    end

    it 'is false without a balcony sensor' do
      expect(ingest_required_for?('sensors' => { 'inverter_power' => { 'source' => 'senec' } })).to be false
    end

    it 'is true when every Ingest input comes from a managed collector' do
      expect(
        ingest_required_for?('sensors' => {
                               'inverter_power' => { 'source' => 'senec' },
                               'inverter_power_2' => { 'source' => 'shelly', 'is_balcony' => true },
                             }),
      ).to be true
    end

    it 'is true when a managed producer is paired with an external Ingest input' do
      expect(
        ingest_required_for?('sensors' => {
                               'inverter_power' => { 'source' => 'external' },
                               'inverter_power_2' => { 'source' => 'shelly', 'is_balcony' => true },
                             }),
      ).to be true
    end

    it 'is true when the balcony sensor itself is external' do
      expect(
        ingest_required_for?('sensors' => { 'inverter_power_2' => { 'source' => 'external', 'is_balcony' => true } }),
      ).to be true
    end

    it 'is true for external sensors Ingest does not consume' do
      expect(
        ingest_required_for?('sensors' => {
                               'outdoor_temp' => { 'source' => 'external' },
                               'inverter_power_2' => { 'source' => 'shelly', 'is_balcony' => true },
                             }),
      ).to be true
    end

    # A smart-home system can deliver a house power that is already corrected.
    # Recalculating it would replace the user's own result, so the switch in the
    # Ingest settings turns the service off again.
    it 'is false when the recalculation is switched off' do
      expect(
        ingest_required_for?(
          'ingest' => { 'active' => false },
          'sensors' => { 'inverter_power_2' => { 'source' => 'shelly', 'is_balcony' => true } },
        ),
      ).to be false
    end

    it 'still offers the setting while the recalculation is off' do
      with_config_yaml(
        'ingest' => { 'active' => false },
        'sensors' => { 'inverter_power_2' => { 'source' => 'shelly', 'is_balcony' => true } },
      )

      expect(described_class.current.visible_settings).to include('ingest_settings')
    end

    it 'is false in collectors_only mode regardless of sensors' do
      expect(
        ingest_required_for?(
          'deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY },
          'sensors' => { 'inverter_power_2' => { 'source' => 'shelly', 'is_balcony' => true } },
        ),
      ).to be false
    end
  end

  describe 'the software survey payload' do
    before { with_config_yaml }

    # The survey shows a channel, not an image URL, so a pinned image has to
    # translate back into the token it was chosen from.
    it 'derives the channel token from the pinned image' do
      config = described_class.current
      config.update('dashboard', { 'image' => DockerImages.choices(:DASHBOARD).last })

      expect(described_class.current.setting_data('software')['service_channels'])
        .to include('dashboard')
    end

    it 'leaves out a service pinned to an image no channel offers' do
      config = described_class.current
      config.update('dashboard', { 'image' => 'example/custom:1.0' })

      expect(described_class.current.setting_data('software')['service_channels'].to_h)
        .not_to include('dashboard')
    end
  end

  describe 'a computed MQTT mapping' do
    before { with_config_yaml }

    # The survey asks for the formula in its own question (a computed mapping
    # reads other mapping names, a topic formula reads {value}); on save it is
    # folded back into the single `formula` field the collector reads.
    it 'stores the formula the survey collected' do
      described_class.current.add_mqtt_topic(
        'measurement' => 'MQTT', 'field' => 'power', 'computed_formula' => '{washer} + {oven}',
      )

      expect(described_class.current.mqtt_topic(0)['formula']).to eq('{washer} + {oven}')
    end
  end

  describe 'the data wrapper' do
    it 'answers respond_to? for the keys it carries' do
      data = Configuration::Data.wrap('image' => 'alpine')

      expect(data).to respond_to(:image)
      expect(data).not_to respond_to(:no_such_key)
    end
  end
end
