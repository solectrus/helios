module HeliosLogo
  # The HELIOS wordmark in the color of the theme: indigo on light surfaces,
  # gold on dark ones. Pass the height and the spacing as css_class.
  class Component < ViewComponent::Base
    def initialize(css_class:, alt: 'HELIOS')
      super()
      @css_class = css_class
      @alt = alt
    end

    private

    attr_reader :css_class, :alt
  end
end
