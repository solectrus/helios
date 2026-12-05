require 'rails_helper'

RSpec.describe Surveys::BackupRetention::Survey do
  subject(:survey) { described_class.new.call }

  before { with_config_yaml }

  it 'offers the retention range, starting at the default' do
    expect(described_class.find_element(survey, 'keep')).to include(
      'defaultValue' => BackupRepository::DEFAULT_RETENTION_COUNT, 'min' => 3, 'max' => 30,
    )
  end

  it 'asks before a retention below the stored backups removes the oldest ones' do
    store_backups(4)

    expect(survey['confirmSubmit']).to include(
      'field' => 'keep',
      'below' => 4,
      'message' => I18n.t('configurations.settings.retention_confirm', count: 4, keep: '{value}'),
    )
  end
end
