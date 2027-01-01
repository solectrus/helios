module CsvImportProgress
  # Single panel for the full CSV-import lifecycle. Modelled after
  # BackupProgress::Component — four live phases the user sees as a
  # check-list: preparing → importing → flushing → truncating. The
  # csv-importer image logs one line per file (see
  # CsvImportRunner::LogParser), so the importing phase additionally
  # carries a live X/Y progress bar.
  class Component < ViewComponent::Base
    Step = Data.define(:key, :label, :state)

    PHASES = %i[preparing importing flushing truncating].freeze

    def initialize(state:, progress: nil, success_count: nil, error_message: nil)
      super()
      @state = state
      @progress = progress || { phase: :importing, done: 0, total: 0 }
      @success_count = success_count
      @error_message = error_message
    end

    def running? = @state == :running
    def succeeded? = @state == :succeeded
    def failed? = @state == :failed

    def steps
      PHASES.map { |key| Step.new(key: key, label: t(".phases.#{key}"), state: state_for(key)) }
    end

    def importing_progress_value
      return nil unless running? && current_phase == :importing && @progress[:total].to_i.positive?

      ((@progress[:done] * 100.0) / @progress[:total]).round.clamp(0, 100)
    end

    def heading
      return t('.heading_succeeded') if succeeded?
      return t('.heading_failed') if failed?

      t('.heading_running')
    end

    def header_icon
      return 'fa-solid fa-check' if succeeded?
      return 'fa-solid fa-xmark' if failed?

      'fa-solid fa-file-csv'
    end

    def header_tile_class
      return 'bg-success/15 text-success' if succeeded?
      return 'bg-error/15 text-error' if failed?

      'bg-primary/10 text-primary'
    end

    def success_summary
      return nil unless succeeded? && @success_count

      t('.success_summary', count: @success_count)
    end

    def error_message_text = @error_message

    private

    def current_phase
      @progress[:phase] || :importing
    end

    def state_for(phase)
      idx = PHASES.index(phase)
      cur_idx = PHASES.index(current_phase)
      return :done if idx < cur_idx
      return :pending if idx > cur_idx

      :current
    end
  end
end
