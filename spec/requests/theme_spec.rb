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

  it 'colors the browser bar like the header of the theme' do
    colors = -> { response.parsed_body.css('meta[name="theme-color"]').map { [it['content'], it['media']] } }

    get new_session_path
    expect(colors.call).to eq(
      [['#e7e8f8', '(prefers-color-scheme: light)'], ['#2d2e62', '(prefers-color-scheme: dark)']],
    )

    cookies[:preferences] = { theme: 'light' }.to_json
    get new_session_path
    expect(colors.call).to eq([['#e7e8f8', nil]])
  end
end
