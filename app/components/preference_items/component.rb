module PreferenceItems
  # The entries for the language and the theme, for use in a `menu`. The element
  # around it carries the controllers `locale-switcher` and `theme-switcher`.
  class Component < ViewComponent::Base
    LOCALES = { de: 'Deutsch', en: 'English' }.freeze

    THEME_ICONS = {
      'auto' => 'fa-solid fa-circle-half-stroke',
      'light' => 'fa-solid fa-sun',
      'dark' => 'fa-solid fa-moon',
    }.freeze

    TITLE_CLASSES = 'menu-title text-muted border-base-content/10 mt-2 border-t pt-3 text-xs ' \
                    'first:mt-0 first:border-t-0 first:pt-1'.freeze
  end
end
