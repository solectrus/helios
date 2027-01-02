module RestartReason
  # Lists in plain words what a pending restart of a service will apply: the
  # sensors that came, went or changed, a new version, changed storage or
  # network settings, the groups of other settings and changed Docker settings.
  class Component < ViewComponent::Base
    SENSOR_PREFIX = 'INFLUX_SENSOR_'.freeze
    MAX_ITEMS = 4
    MAX_VARIABLES = 3

    # Parts of the service definition a user changes through a setting, in
    # the order the list names them.
    PART_CATEGORIES = {
      'image' => :version,
      'volumes' => :storage,
      'ports' => :network,
      'networks' => :network,
      'labels' => :network,
    }.freeze

    # These services take settings of the user through their start command.
    COMMAND_GROUPS = { 'traefik' => :network, 'mosquitto' => :mqtt }.freeze

    # Every other part moves with one of the settings above, or when HELIOS
    # changes the export. These have a name of their own, the rest counts as
    # "other".
    DOCKER_PARTS = {
      'healthcheck' => :healthcheck,
      'logging' => :logging,
      'command' => :command,
      'entrypoint' => :command,
      'restart' => :restart,
      'depends_on' => :depends_on,
      'stop_grace_period' => :stop_grace_period,
      'ulimits' => :ulimits,
    }.freeze

    # new_version: the service runs another image than the configured one. A
    # changed image setting causes that as well, and then it is no second reason.
    def initialize(change:, service_name:, new_version: false)
      super()
      @service_name = service_name
      @change = change
      @new_version = new_version
    end

    def render?
      entries.any?
    end

    private

    attr_reader :change, :service_name, :new_version

    def items
      list = entries.map { |key, argument| label(key, argument) }
      list << t('.new_version') if new_version && change.parts.exclude?('image')
      shortened(list)
    end

    def label(key, argument)
      case key
      when :setting_group then t(".setting_groups.#{argument}")
      when :docker then t('.docker', names: argument.map { |part| t(".parts.#{part}") }.join(', '))
      else t(".#{key}", name: argument)
      end
    end

    def shortened(list)
      return list if list.size <= MAX_ITEMS

      shown = list.first(MAX_ITEMS - 1)
      shown + [t('.more', count: list.size - shown.size)]
    end

    # [i18n key, argument] pairs, translated only while rendering.
    def entries
      return [] if change.blank?

      @entries ||= (sensor_entries + category_entries + setting_group_entries + other_entries).presence ||
                   docker_entries
    end

    def sensor_entries
      { sensor_added: change.added, sensor_changed: change.changed, sensor_removed: change.removed }
        .flat_map { |key, variables| variables.filter_map { |variable| sensor_label(variable) }.map { [key, it] } }
    end

    def category_entries
      PART_CATEGORIES.values.uniq.intersection(groups).map { [it, nil] }
    end

    def setting_group_entries
      (groups - PART_CATEGORIES.values).map { [:setting_group, it] }
    end

    # What the changed parts and variables belong to, each once.
    def groups
      @groups ||= (change.parts.map { part_group(it) } + settings.map { SettingGroup.for(it) }).compact.uniq
    end

    def part_group(part)
      part == 'command' ? COMMAND_GROUPS[service_name] : PART_CATEGORIES[part]
    end

    # A variable without a group comes from the user, so its name says more
    # than any description.
    def other_entries
      names = settings.reject { SettingGroup.for(it) }
      return [] if names.empty?

      shown = names.first(MAX_VARIABLES)
      shown << '…' if names.size > MAX_VARIABLES
      [[:other, shown.join(', ')]]
    end

    # Technical parts alone explain nothing to the user, so they only stand
    # where no setting gives the reason.
    def docker_entries
      return [] if change.parts.empty?

      named = change.parts.map { |part| DOCKER_PARTS.fetch(part, :other) }.uniq
      [[:docker, named.partition { it != :other }.flatten]]
    end

    # Every changed variable that does not stand for a sensor.
    def settings
      (change.added + change.changed + change.removed).reject { sensor_label(it) }
    end

    def sensor_label(variable)
      return unless variable.start_with?(SENSOR_PREFIX)

      name = variable.delete_prefix(SENSOR_PREFIX).downcase
      return unless SensorRegistry.valid?(name)

      Configuration.current.sensor_config(name).name.presence || I18n.t("sensors.#{name}")
    end
  end
end
