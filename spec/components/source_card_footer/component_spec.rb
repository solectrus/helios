RSpec.describe SourceCardFooter::Component, type: :component do
  it 'leads from the number of sensors to the sensors' do
    rendered = render_inline(described_class.new(sensor_count: 2))

    expect(rendered).to have_link(href: '/sensors', text: '2')
  end

  it 'leaves the number out where there are no sensors to count' do
    rendered = render_inline(described_class.new(sensor_count: nil))

    expect(rendered).to have_no_link
  end
end
