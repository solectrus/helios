module CopyButton
  # The button that copies the lines of a text, a log or a file. It belongs in
  # a positioned element that carries the copy-lines controller and holds its
  # source.
  class Component < ViewComponent::Base
    def initialize(hint:)
      super()
      @hint = hint
    end

    attr_reader :hint
  end
end
