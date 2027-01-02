RSpec.describe Import::ConfigurationImporter::SensorPersister do
  describe '#persist!' do
    # The fourth channel of a Pro 4PM. Without it, the sensor lands on
    # `external` and no longer follows the device.
    it 'hands a mapping on power_d to the Shelly device' do
      persister = described_class.new(
        sensors_data: { 'custom_power_01' => 'Pumps:power_d' },
        devices: [{ name: 'Pumps', data: { 'data_source' => 'shelly' } }],
        enabled_collectors: [:shelly],
        mqtt_mappings: [],
      )
      config = Configuration.current

      persister.persist!(config)

      expect(config.sensor_config('custom_power_01').to_h)
        .to include('source' => 'shelly', 'measurement' => 'Pumps', 'field' => 'power_d')
    end

    describe 'a SENEC sensor next to power factors for the wallbox' do
      def persist(mapping)
        config = Configuration.current
        described_class.new(sensors_data: { 'wallbox_power' => mapping }, devices: [], enabled_collectors: [:senec],
                            mqtt_mappings: [], senec_measurement: 'SENEC', senec_corrected: true).persist!(config)
        config.sensor_config('wallbox_power').to_h
      end

      it 'stores no field when it reads the corrected one' do
        expect(persist('SENEC:wallbox_charge_power_corrected')).to eq('source' => 'senec')
      end

      it 'keeps reading the original field' do
        expect(persist('SENEC:wallbox_charge_power')).to include('source' => 'senec', 'field' => 'wallbox_charge_power')
      end
    end

    describe 'a price sensor next to a Tibber collector' do
      def persist(sensors_data)
        config = Configuration.current
        described_class.new(sensors_data:, devices: [], enabled_collectors: [], mqtt_mappings: [],
                            tibber_measurement: 'Tibber').persist!(config)
        config
      end

      it 'reads through Tibber when it reads what the collector writes' do
        config = persist('electricity_price_1' => 'Tibber:amount')

        expect(config.sensor_config('electricity_price_1').to_h).to eq('source' => 'tibber')
      end

      it 'stays external when it reads somewhere else' do
        config = persist('electricity_price_2' => 'Tibber:level')

        expect(config.sensor_config('electricity_price_2').to_h)
          .to include('source' => 'external', 'measurement' => 'Tibber', 'field' => 'level')
      end

      it 'keeps a feed-in price external, which Tibber does not deliver' do
        config = persist('feed_in_price_1' => 'Tibber:amount')

        expect(config.sensor_config('feed_in_price_1').source).to eq('external')
      end
    end
  end
end
