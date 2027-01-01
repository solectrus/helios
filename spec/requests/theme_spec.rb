RSpec.describe 'Theme', :with_admin_password do
  before { with_config_yaml }

  let(:html) { response.parsed_body }

  it 'leaves the choice to the system by default' do
    get new_session_path

    expect(html.at_css('html')['data-theme']).to be_nil
  end

  it 'forces the stored theme' do
    cookies[:preferences] = { theme: 'dark' }.to_json
    get new_session_path

    expect(html.at_css('html')['data-theme']).to eq('helios-dark')
  end

  it 'keeps the bar dark but opens its menu in the theme of the page' do
    login
    get services_path

    dark = '[data-theme="helios-dark"]'
    expect(html.at_css("nav #{dark} [data-nav-highlight-target]")).to be_present
    expect(html.at_css('nav .dropdown-content button')).to be_present
    expect(html.at_css("#{dark} .dropdown-content")).to be_nil
  end
end
