module Surveys
  module BackupRetention
    class Survey < Base
      private

      def customize!(data)
        element = find_element(data, 'keep')
        element.merge!(
          'defaultValue' => BackupRepository::DEFAULT_RETENTION_COUNT,
          'min' => BackupRepository::RETENTION_RANGE.min,
          'max' => BackupRepository::RETENTION_RANGE.max,
        )
        data['confirmSubmit'] = submit_confirm
      end

      # A save below the number of stored backups removes the oldest ones
      # right away (see Configurations::SettingsController), so the form asks
      # first. `{value}` stands for the chosen number.
      def submit_confirm
        count = BackupRepository.all.size
        {
          'field' => 'keep',
          'below' => count,
          'message' => I18n.t('configurations.settings.retention_confirm', count:, keep: '{value}'),
          'title' => I18n.t('configurations.settings.retention_confirm_title'),
          'button' => I18n.t('configurations.settings.retention_confirm_button'),
          'variant' => 'error',
        }
      end
    end
  end
end
