module Header
  class Component < ViewComponent::Base
    TAB_DEFINITIONS = [
      { id: :configuration, path_helper: :sensors_path, icon: 'fa-solid fa-wrench' },
      { id: :services, path_helper: :services_path, icon: 'fa-solid fa-server' },
      {
        id: :backup,
        path_helper: :backups_path,
        icon: 'fa-solid fa-box-archive',
        # Collectors-only stacks have no local databases, so backup never applies.
        visible_if: -> { !Configuration.current.collectors_only? },
      },
    ].freeze

    THEME_ICONS = {
      'auto' => 'fa-solid fa-circle-half-stroke',
      'light' => 'fa-solid fa-sun',
      'dark' => 'fa-solid fa-moon',
    }.freeze

    TAB_BASE_CLASSES = 'flex items-center gap-2 rounded-full px-4 py-1.5 font-medium transition-colors'.freeze

    # Split out because the nav-highlight Stimulus controller swaps the same
    # two sets on click, before the new page arrives. Keeping them here makes
    # the template the single place that spells them out.
    TAB_ACTIVE_CLASSES = 'text-on-chrome-active bg-chrome-active'.freeze
    TAB_INACTIVE_CLASSES = 'text-base-content/85 hover:bg-base-content/10 hover:text-base-content'.freeze

    # The warning sign on a level the reader has already opened. Shared with
    # the configuration side column, so one level hands over to the next
    # without a change of shape.
    MUTED_WARNING_CLASSES = 'text-base-content/30'.freeze

    def initialize(active_tab:)
      super()
      @active_tab = active_tab
    end

    private

    attr_reader :active_tab

    def tabs
      @tabs ||=
        TAB_DEFINITIONS
        .select { |tab| tab[:visible_if].nil? || tab[:visible_if].call }
        .map { |tab| tab.merge(path: tab_path(tab), label: t(".#{tab[:id]}")) }
    end

    def tab_path(tab)
      tab[:id] == :configuration ? helpers.configuration_entry_path : send(tab[:path_helper])
    end

    # A shade of the bar rather than primary: in the dark theme, primary is the
    # gold of the wordmark right next to the tabs.
    def tab_classes(tab)
      class_names(
        TAB_BASE_CLASSES,
        TAB_ACTIVE_CLASSES => active?(tab),
        TAB_INACTIVE_CLASSES => !active?(tab),
      )
    end

    def active?(tab)
      tab[:id] == active_tab
    end

    # Points at an open setting. The sign stands on every level, so the path to
    # it reads from anywhere, but the color belongs to the level that still
    # leads somewhere. Where the reader already stands, the sign steps back:
    # the more specific one is on the screen (see ConfigNav::Component).
    def show_warning?(tab)
      tab[:id] == :configuration && configuration_incomplete?
    end

    def warning_classes(tab)
      active?(tab) ? MUTED_WARNING_CLASSES : 'text-warning'
    end

    def configuration_incomplete?
      Configuration.current.incomplete_settings.any?
    end

    # Cache keys for the two fragment-cached regions in the template. The
    # right-side dropdown (HostStats, locale switcher, CSRF logout) stays
    # uncached.
    #
    # NOTE: Rails' template digest does not fingerprint ViewComponent
    # templates (the Digestor can't resolve their virtual path), so neither
    # this template nor the components rendered inside the cached blocks
    # bust the fragments on change. That's acceptable: :memory_store
    # self-clears on every process restart, so a stale fragment can never
    # outlive a deploy. In development with caching enabled, restart the
    # server (or switch locale) after editing the cached templates.
    def tabs_cache_key
      [
        :header_tabs,
        active_tab,
        I18n.locale,
        # Hides the Backup tab.
        Configuration.current.collectors_only?,
        # Puts the sign on the Configuration tab.
        configuration_incomplete?,
        # Where that tab leads. Keyed on the rendered target rather than on
        # what it is derived from, so a cached strip can never point at a
        # screen the configuration has moved away from.
        helpers.configuration_entry_path,
      ]
    end

    def drawer_cache_key
      [
        :header_drawer,
        I18n.locale,
        Configuration.current.setup_completed?,
        StackBackup.exist?,
      ]
    end
  end
end
