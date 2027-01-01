RSpec.describe SourceCardFooter::Component, type: :component do
  # The switch of a card unlocks the link before the server answers, which the
  # Stimulus controller does through this target.
  it 'hands the switch of a card the link it unlocks' do
    component = described_class.new(sensor_count: 2, stimulus_scope: 'setting-section--component')

    expect(component.link_data).to eq(
      turbo_frame: '_top',
      'setting-section--component-target' => 'link',
    )
  end

  # The external input has no switch, so it has no controller to report to.
  it 'leaves the target off a card without a switch' do
    component = described_class.new(sensor_count: 0)

    expect(component.link_data).to eq(turbo_frame: '_top')
    expect(component.dimmed?).to be(false)
  end
end
