RSpec.describe Flash::Component, type: :component do
  it 'keeps an error until it is closed' do
    rendered = render_inline(described_class.new(flash: { alert: 'Failed' }))

    message = rendered.at_css('.alert-error[role=alert]')
    expect(message.text).to include('Failed')
    expect(message['data-flash--component-delay-value']).to be_nil
    expect(message.at_css('button')['data-action']).to eq('flash--component#dismiss')
  end

  it 'removes a success message on its own' do
    rendered = render_inline(described_class.new(flash: { notice: 'Saved' }))

    message = rendered.at_css('.alert-success[role=status]')
    expect(message['data-flash--component-delay-value']).to eq('3000')
    expect(message.at_css('button')).to be_nil
  end

  it 'renders nothing without a message' do
    expect(render_inline(described_class.new(flash: {})).to_html).to be_empty
  end
end
