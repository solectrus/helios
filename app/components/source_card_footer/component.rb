module SourceCardFooter
  # The foot of every source card on the data sources screen: what the source
  # is set to on the left, how many sensors read through it on the right. Both
  # cards render it, so the two keep one look where they stand side by side.
  #
  # The left cell is the block content, because it is the one part that
  # differs: a status line where the source has settings, and nothing where it
  # has none.
  class Component < ViewComponent::Base
    def initialize(sensor_count:, dimmed: false, stimulus_scope: nil)
      super()
      @sensor_count = sensor_count
      @dimmed = dimmed
      @stimulus_scope = stimulus_scope
    end

    attr_reader :sensor_count

    # The link leads nowhere while the source is switched off. A card that is
    # inert as a whole leaves this off.
    def dimmed?
      @dimmed
    end

    # A card with a Stimulus controller keeps its footer in step with the
    # switch before the server answers, so the link needs its target. The
    # external input has no switch and therefore no controller.
    def link_data
      return { turbo_frame: '_top' } if @stimulus_scope.blank?

      { :turbo_frame => '_top', "#{@stimulus_scope}-target" => 'link' }
    end
  end
end
