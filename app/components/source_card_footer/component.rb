module SourceCardFooter
  # The foot of every source card on the data sources screen: what the source
  # is set to on the left, how many sensors read through it on the right. Both
  # cards render it, so the two keep one look where they stand side by side.
  #
  # The left cell is the block content, because it is the one part that
  # differs: a status line where the source has settings, and nothing where it
  # has none.
  class Component < ViewComponent::Base
    def initialize(sensor_count:)
      super()
      @sensor_count = sensor_count
    end

    attr_reader :sensor_count
  end
end
