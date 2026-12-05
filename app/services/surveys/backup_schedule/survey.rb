module Surveys
  module BackupSchedule
    class Survey < Base
      private

      # Inject the actually-configured timezone into the schedule_time hint, so
      # the user reads e.g. "Applies in the Europe/Berlin timezone." instead of
      # a vague "server timezone". This is the zone the scheduler fires in — the
      # helios container gets it via the TZ env var (see Export::Services::Helios).
      def customize!(data)
        element = find_element(data, 'schedule_time')
        return unless element

        timezone = configuration.timezone
        element['description'] = self.class.localized(
          en: "Applies in the \"#{timezone}\" timezone.",
          de: "Gilt in der Zeitzone \"#{timezone}\".",
        )
      end
    end
  end
end
