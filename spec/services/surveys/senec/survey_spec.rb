RSpec.describe Surveys::Senec::Survey do
  describe '#call' do
    subject(:result) { described_class.new.call }

    it 'no longer carries an image page (channel choice lives in the software survey)' do
      expect(section_names(result)).not_to include('p_image')
    end

    it 'checks the power factors with the rule of the server' do
      regex = find_survey_element(result, 'wallbox_power_factors')['validators'].sole['regex']

      expect(regex).to eq(SensorMappings::POWER_FACTORS_REGEX.source.sub('\\A', '^').sub('\\z', '$'))
    end
  end
end
