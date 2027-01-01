class UserPreferences
  COOKIE_NAME = :preferences

  DEFAULTS = { 'hide_unused' => false }.freeze

  THEMES = %w[auto light dark].freeze

  def initialize(cookies)
    raw = cookies[COOKIE_NAME]
    @data = raw ? parse(raw) : {}
  end

  def hide_unused?
    @data.fetch('hide_unused', DEFAULTS['hide_unused'])
  end

  def locale
    @data['locale']
  end

  def theme
    THEMES.include?(@data['theme']) ? @data['theme'] : 'auto'
  end

  # Name of the daisyUI theme to force, nil to let the stylesheet follow the
  # system.
  def daisyui_theme
    "helios-#{theme}" unless theme == 'auto'
  end

  def resolved_locale(accept_language)
    locale&.to_sym ||
      AcceptLanguage.locale_from(accept_language, I18n.available_locales) ||
      I18n.default_locale
  end

  private

  def parse(raw)
    JSON.parse(raw)
  rescue JSON::ParserError
    {}
  end
end
