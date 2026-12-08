RSpec.describe ConfigurationMigrations::AddTibberPriceSensor do
  subject(:up) { described_class.new.up(data) }

  let(:house) { { 'house_power' => { 'source' => 'external' } } }

  context 'with a running Tibber collector and no price sensor' do
    let(:data) { { 'tibber' => { 'token' => 'abc' }, 'sensors' => house.dup } }

    it 'sets up the first electricity price sensor on Tibber' do
      expect(up['sensors']['electricity_price_1']).to eq('source' => 'tibber')
    end
  end

  context 'with the first price sensor taken by another source' do
    let(:data) do
      { 'tibber' => { 'token' => 'abc' },
        'sensors' => house.merge('electricity_price_1' => { 'source' => 'external' }) }
    end

    it 'takes the next free number' do
      expect(up['sensors']['electricity_price_2']).to eq('source' => 'tibber')
    end
  end

  context 'with a sensor reading through Tibber already' do
    let(:data) do
      { 'tibber' => { 'token' => 'abc' }, 'sensors' => house.merge('electricity_price_4' => { 'source' => 'tibber' }) }
    end

    it 'adds no second one' do
      expect(up['sensors'].keys).to eq(%w[house_power electricity_price_4])
    end
  end

  context 'with every electricity price sensor taken' do
    let(:sensors) { (1..5).to_h { ["electricity_price_#{it}", { 'source' => 'external' }] } }
    let(:data) { { 'tibber' => { 'token' => 'abc' }, 'sensors' => sensors.dup } }

    it 'leaves the sensors as they are' do
      expect(up['sensors']).to eq(sensors)
    end
  end

  # The first sensor brings the dashboard into being
  context 'without any sensor' do
    let(:data) { { 'tibber' => { 'token' => 'abc' } } }

    it 'starts no dashboard' do
      expect(up).not_to have_key('sensors')
    end
  end

  context 'with the collectors_only mode' do
    let(:data) do
      { 'deployment' => { 'mode' => 'collectors_only' }, 'tibber' => { 'token' => 'abc' }, 'sensors' => house.dup }
    end

    it 'adds no sensor, as the dashboard runs elsewhere' do
      expect(up['sensors']).to eq(house)
    end
  end

  context 'without a Tibber token' do
    let(:data) { { 'tibber' => { 'measurement' => 'Prices' }, 'sensors' => house.dup } }

    it 'passes the data through' do
      expect(up['sensors']).to eq(house)
    end
  end
end
