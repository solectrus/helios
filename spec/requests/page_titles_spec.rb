RSpec.describe 'PageTitles' do
  before { with_startable_config_yaml }

  {
    '/services' => 'Services',
    '/sensors' => 'Sensors',
    '/datasources' => 'Data Sources',
    '/settings' => 'Settings',
    '/backups' => 'Backup',
  }.each do |path, title|
    it "shows one main heading on #{path}" do
      get path

      expect(response.parsed_body.css('h1').map { it.text.strip }).to eq([title])
    end
  end
end
