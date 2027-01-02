RSpec.describe SensorRow::Component, type: :component do
  subject(:rendered) do
    render_inline(described_class.new(sensor_name:, configuration: Configuration.current, reading:))
  end

  let(:sensor_name) { 'inverter_power' }
  let(:reading) { nil }

  before do
    Configuration.current.update_sensor('inverter_power', { 'source' => 'senec' })
  end

  it 'leaves the value empty until the first poll has answered' do
    expect(rendered.at_css('#sensor-value-inverter_power').text).to be_blank
  end

  context 'with a reading that carries no value' do
    let(:reading) { Reading.new(value: nil) }

    it 'says so and leaves out the unit' do
      cell = rendered.at_css('#sensor-value-inverter_power')

      expect(cell.at_css('button').text.squish).to eq('– No value in InfluxDB in the last 24h')
      expect(cell.at_css('.dropdown-content').text).to eq('No value in InfluxDB in the last 24h')
    end
  end

  context 'with a sensor that is not in use' do
    let(:sensor_name) { 'inverter_power_1' }
    let(:reading) { Reading.new(value: nil) }

    it 'leaves the value empty' do
      expect(rendered.at_css('#sensor-value-inverter_power_1').text).to be_blank
    end
  end

  context 'with a numeric reading' do
    let(:reading) { Reading.new(value: 1234.56, time: Time.zone.now) }

    it 'renders it with one decimal' do
      expect(rendered).to have_text('1234.6')
    end
  end

  context 'with a car sensor' do
    let(:sensor_name) { 'car_odometer_2' }

    it 'names the role alone, as the group names the car' do
      expect(rendered).to have_text('Odometer')
      expect(rendered).to have_no_text(I18n.t('sensors.car_odometer_2'))
    end
  end

  context 'with a coordinate' do
    let(:sensor_name) { 'car_latitude_2' }
    let(:reading) { Reading.new(value: 48.1371234, time: Time.zone.now) }

    it 'renders it with five decimals' do
      Configuration.current.update_sensor(sensor_name, { 'source' => 'mqtt' })

      expect(rendered).to have_text('48.13712')
    end
  end

  context 'with a price' do
    let(:sensor_name) { 'electricity_price_1' }
    let(:reading) { Reading.new(value: 0.29871, time: Time.zone.now) }

    before do
      Configuration.current.update('system_general', { 'currency' => 'CHF' })
      Configuration.current.update('tibber', { 'token' => 'abc' })
      Configuration.current.update_sensor(sensor_name, { 'source' => 'tibber' })
    end

    it 'renders it with four decimals in the currency of the installation' do
      expect(rendered).to have_text('0.2987')
      expect(rendered).to have_text('CHF/kWh')
    end

    it 'marks Tibber as its source' do
      expect(rendered).to have_css('.badge', text: 'Tibber')
    end

    it 'warns before it goes that the price entries of the dashboard lose their money' do
      expect(rendered).to have_css("[data-turbo-confirm*='Price entries in the dashboard']")
    end
  end

  context 'with a boolean reading' do
    let(:sensor_name) { 'car_connected' }
    let(:reading) { Reading.new(value: 'true', time: Time.zone.now) }

    it 'renders a label instead of the raw value' do
      Configuration.current.update_sensor(sensor_name, { 'source' => 'mqtt' })

      expect(rendered).to have_no_text('true')
    end
  end

  # An import or an older release can store two Shelly devices on one
  # measurement. The row names the collision, the form alone would stay quiet
  # until someone opens it.
  describe 'the write conflict warning' do
    let(:sensor_name) { 'custom_power_04' }

    def shelly(host)
      { 'source' => 'shelly', 'measurement' => 'CUSTOM', 'field' => 'power', 'shelly_host' => host }
    end

    before { Configuration.current.update_sensor('custom_power_04', shelly('10.0.0.1')) }

    it 'names a Shelly device that shares the measurement' do
      Configuration.current.update_sensor('custom_power_05', shelly('10.0.0.2'))

      expect(rendered.css('[data-write-conflict]')).to be_present
      expect(rendered).to have_text(I18n.t('sensors.errors.shelly_measurement_taken', measurement: 'CUSTOM'))
    end

    it 'stays away while the sensor writes alone' do
      expect(rendered.css('[data-write-conflict]')).to be_empty
    end
  end

  # house_power is what the dashboard subtracts the excluded consumers from,
  # so the row names them.
  describe 'the house-power exclusion hint' do
    let(:sensor_name) { 'house_power' }

    before do
      Configuration.current.update_sensor('house_power', { 'source' => 'senec' })
      Configuration.current.update_sensor('custom_power_01', {
                                            'source' => 'mqtt', 'measurement' => 'Oven',
                                            'field' => 'power', 'exclude_from_house_power' => true
                                          })
    end

    it 'names the excluded sensors by their label, not by their internal name' do
      items = rendered.css('.dropdown-content li').map(&:text)

      expect(items).to eq([I18n.t('sensors.custom_power_01')])
      expect(rendered.to_html).not_to include('CUSTOM_POWER_01')
    end

    it 'lists several excluded sensors as their own items' do
      Configuration.current.update_sensor('custom_power_02', {
                                            'source' => 'mqtt', 'measurement' => 'Fridge',
                                            'field' => 'power', 'exclude_from_house_power' => true
                                          })

      expect(rendered.css('.dropdown-content li').size).to eq(2)
    end

    it 'prefers the name the owner gave a custom sensor' do
      Configuration.current.update_sensor('custom_power_01', {
                                            'source' => 'mqtt', 'measurement' => 'Oven',
                                            'field' => 'power', 'exclude_from_house_power' => true,
                                            'name' => 'Backofen'
                                          })

      expect(rendered.css('.dropdown-content li').map(&:text)).to eq(['Backofen'])
    end
  end

  # An external source only reaches the house-power calculation when it writes
  # to Ingest, and nothing but this hint says so on the sensor list.
  describe 'the Ingest address hint' do
    let(:sensor_name) { 'house_power' }

    before do
      Configuration.current.update('system', { 'app_host' => 'solectrus.fritz.box' })
      Configuration.current.update_sensor('house_power', {
                                            'source' => 'external', 'measurement' => 'house', 'field' => 'power'
                                          })
    end

    context 'with a balcony power plant that runs Ingest' do
      before do
        Configuration.current.update_sensor('inverter_power_2', {
                                              'source' => 'shelly', 'is_balcony' => true,
                                              'shelly_host' => 'shelly.local',
                                              'measurement' => 'balcony', 'field' => 'power'
                                            })
      end

      it 'names the address next to the source badge' do
        expect(rendered.css('.dropdown-content').text).to include('http://solectrus.fritz.box:4567')
      end

      it 'names the port alone while no address is configured' do
        Configuration.current.update('system', { 'app_host' => '' })

        text = rendered.css('.dropdown-content').text
        expect(text).to include(Export::IngestEndpoint::PORT.to_s)
        expect(text).not_to include('http')
      end

      it 'leads with a bold marker' do
        expect(rendered.css('.dropdown-content strong').first.text).to eq(I18n.t('sensors.ingest_endpoint_hint_lead'))
      end

      # Every input of the house-power formula counts, not just the balcony one:
      # a single value missing from Ingest stops the calculation entirely.
      it 'sits on every Ingest input that comes from an external source' do
        # inverter_power_2 stays the Shelly balcony sensor: turning it external
        # too would drop the flag and switch Ingest off mid-loop.
        without_hint =
          (SensorRegistry::INGEST_SENSORS - %w[inverter_power_2]).reject do |name|
            Configuration.current.update_sensor(
              name, { 'source' => 'external', 'measurement' => name, 'field' => 'power' }
            )
            row = described_class.new(sensor_name: name, configuration: Configuration.current, reading: nil)
            render_inline(row).css('.dropdown-content').any?
          end

        expect(without_hint).to be_empty
      end
    end

    it 'stays away while no Ingest runs' do
      expect(rendered.css('.dropdown-content')).to be_empty
    end

    it 'stays away on a sensor Ingest does not consume' do
      Configuration.current.update_sensor('inverter_power_2', {
                                            'source' => 'shelly', 'is_balcony' => true,
                                            'shelly_host' => 'shelly.local',
                                            'measurement' => 'balcony', 'field' => 'power'
                                          })
      Configuration.current.update_sensor('outdoor_temp', {
                                            'source' => 'external', 'measurement' => 'outdoor', 'field' => 'temp'
                                          })

      rendered = render_inline(
        described_class.new(sensor_name: 'outdoor_temp', configuration: Configuration.current, reading: nil),
      )
      expect(rendered.css('.dropdown-content')).to be_empty
    end
  end
end
