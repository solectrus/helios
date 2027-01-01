RSpec.describe Surveys::Forecast::Survey do
  it 'requires a site ID for pvnode' do
    data = JSON.parse(Rails.root.join('app/services/surveys/forecast/survey.json').read)
    site_id = data['pages'].flat_map { |page| page['elements'] }.find { |e| e['name'] == 'forecast_pvnode_site_id' }

    expect(site_id['isRequired']).to be(true)
  end
end
