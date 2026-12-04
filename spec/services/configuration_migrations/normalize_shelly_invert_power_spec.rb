RSpec.describe ConfigurationMigrations::NormalizeShellyInvertPower do
  subject(:up) { described_class.new.up(data) }

  let(:data) { { 'sensors' => sensors } }

  def sensor(invert)
    { 'source' => 'shelly', 'shelly_host' => '10.0.0.1', 'shelly_invert_power' => invert }
  end

  context 'with the strings an import stored' do
    let(:sensors) do
      {
        'heatpump_power' => sensor('false'),
        'wallbox_power' => sensor('TRUE'),
        'custom_power_01' => sensor('0'),
      }
    end

    it 'keeps true as a boolean and drops every other value' do
      expect(up['sensors']).to eq(
        'heatpump_power' => sensor('false').except('shelly_invert_power'),
        'wallbox_power' => sensor(true),
        'custom_power_01' => sensor('0').except('shelly_invert_power'),
      )
    end
  end

  context 'with booleans' do
    let(:sensors) { { 'inverter_power' => sensor(true), 'battery_charging_power' => sensor(false) } }

    it 'leaves them as they are' do
      expect(up['sensors']).to eq('inverter_power' => sensor(true), 'battery_charging_power' => sensor(false))
    end
  end

  context 'with a sensor without the flag' do
    let(:sensors) { { 'house_power' => { 'source' => 'senec' } } }

    it 'leaves it as it is' do
      expect(up['sensors']).to eq('house_power' => { 'source' => 'senec' })
    end
  end

  context 'without a sensors section' do
    let(:data) { { 'system' => {} } }

    it 'leaves the data as it is' do
      expect(up).to eq('system' => {})
    end
  end
end
