module SourceCardAction
  # The next step on a source card that is not in use yet. It only names what a
  # click does: the link in the title covers the whole card and takes it.
  class Component < ViewComponent::Base
    def initialize(label:)
      super()
      @label = label
    end

    attr_reader :label
  end
end
