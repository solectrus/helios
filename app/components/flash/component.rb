module Flash
  class Component < ViewComponent::Base
    Message = Data.define(:text, :alert_class, :role, :dismiss_after)

    # An error stays until it is closed: it says what to do next, and nothing
    # else on the page repeats it.
    KINDS = {
      alert: { alert_class: 'alert-error', role: 'alert', dismiss_after: nil },
      notice: { alert_class: 'alert-success', role: 'status', dismiss_after: 3000 },
    }.freeze

    def initialize(flash:)
      super()
      @flash = flash
    end

    def render?
      messages.any?
    end

    private

    def messages
      @messages ||=
        KINDS.filter_map do |key, options|
          text = @flash[key]
          Message.new(text:, **options) if text.present?
        end
    end
  end
end
