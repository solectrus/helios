module ServiceRow
  class Component < ViewComponent::Base # rubocop:disable Metrics/ClassLength
    include Openable

    # Literal class names so the Tailwind v4 content scanner emits every
    # variant; `bg-#{status_color}` interpolation would drop them from the
    # build. Both maps are keyed by #status_color, the single source of truth
    # for the status color — so the dot and its hint always agree. Success is
    # the normal case, so its green is muted and only outlines the hint.
    DOT_FILL_CLASSES = {
      success: 'bg-success/65',
      warning: 'bg-warning',
      info: 'bg-info',
      neutral: 'bg-neutral',
      error: 'bg-error',
    }.freeze

    HINT_VARIANTS = {
      success: :success,
      warning: :warning,
      info: :info,
      neutral: :neutral,
      muted: :neutral,
      error: :error,
    }.freeze

    attr_reader :compose_service, :container, :error_message, :lazy

    def initialize(
      compose_service:,
      container:,
      pending: false,
      error_message: nil,
      lazy: true
    )
      super()
      @compose_service = compose_service
      @container = container
      @pending = pending
      @error_message = error_message
      @lazy = lazy
    end

    # Combines the explicit @pending flag (set by controllers for instant
    # click feedback) with the persisted PendingOperations store so polling,
    # broadcasts and full-page reloads keep the spinner up for the whole
    # duration of a long-running compose action — not just until the next
    # render reveals the still-running old container.
    def pending
      @pending || pending_operation.present?
    end
    alias pending? pending

    def pending_operation
      return @pending_operation if defined?(@pending_operation)

      @pending_operation = Orchestration::PendingOperations.get(service_name)
    end

    # Operations that bring a container up (start/recreate/upgrade) get a green
    # spinner; stop gets the same muted gray as the "not started" indicator.
    # Prevents the amber primary spinner from looking like a warning.
    def start_pending?
      Orchestration::PendingOperations::START_OPERATIONS.include?(pending_operation)
    end

    def dom_id
      "service-#{service_name}"
    end

    def error?
      error_message.present?
    end

    def service_name
      compose_service.name
    end

    def running?
      container&.running?
    end

    def status
      container&.status
    end

    def health
      container&.health_status
    end

    def version
      container&.version
    end

    def status_value
      return 'pending' if pending
      return 'health_starting' if healthcheck_starting?
      return 'running' if running?

      'stopped'
    end

    # Watchtower is frozen because HELIOS paused it for the duration of a
    # long-running operation (see Orchestration::UpdatePause). Docker reports
    # the container as `paused`, so status label, color and dot need no special
    # case — only the start button does, since starting a paused container does
    # nothing but would silently promise to undo the protection.
    def updates_paused?
      return @updates_paused if defined?(@updates_paused)

      @updates_paused =
        service_name == Orchestration::UpdatePause::SERVICE &&
        !running? && Orchestration::UpdatePause.paused?
    end

    def status_indicator_class
      if pending
        color = start_pending? ? 'text-success' : 'text-base-content/30'
        return "loading loading-spinner loading-sm #{color}"
      end

      dot = 'inline-block size-5 rounded-full'
      # A crash loop never reaches this: the template draws its own pulsing
      # dot before it asks for this class.
      return "#{dot} bg-error" if error?

      if status_starting?
        return 'loading loading-spinner loading-sm text-success'
      end

      "#{dot} #{indicator_class}"
    end

    def status_label
      return pending_label if pending
      return error_message if error?
      return t('.not_created') if container.nil?
      return crash_loop_label if crash_looping?

      running? ? running_status_label : container_status_label
    end

    # Showing the running container's version while a recreate is in flight
    # is misleading — the user just clicked "Update" and still sees the old
    # version. Hide it until the operation finishes; the new version then
    # animates in via the Turbo stream broadcast.
    def show_version?
      !lazy && !pending && version.present?
    end

    def status_starting?
      %w[starting restarting].include?(status)
    end

    def healthcheck_starting?
      running? && health == 'starting'
    end

    # Container is up but its healthcheck has not passed yet: shown as a solid
    # green circle with a dark animated ball inside, bridging the gap between the
    # start spinner and the green check mark. Pending/error states take
    # precedence (spinner/red dot).
    def healthcheck_waiting?
      healthcheck_starting? && health_reportable?
    end

    def healthcheck_passing?
      running? && health == 'healthy' && health_reportable?
    end

    # Whether the container's own health is what the row should report. An
    # operation in flight, a stored error and a restart loop all describe the
    # service better than a healthcheck that happens to pass between two
    # crashes.
    def health_reportable?
      !pending && !error? && !crash_looping?
    end

    # Container keeps dying and being restarted instead of coming up. Docker
    # labels that `restarting` just like a normal start, so without this a
    # service that has been failing for an hour shows the same green spinner
    # as one that started a second ago. A pending operation takes precedence:
    # the user just asked for it and the restarts are its own doing.
    def crash_looping?
      return false if pending

      container&.crash_looping?
    end

    def status_hint_variant
      HINT_VARIANTS.fetch(status_color)
    end

    # A short status label takes the plain bubble, like the other hints. An
    # error message is a sentence: it wraps, and it stays inside the 241px
    # the centered layout leaves beside the card at exactly 1536px.
    def status_hint_text
      return status_label unless error?

      tag.span(status_label, class: 'block max-w-56 text-left text-xs wrap-break-word')
    end

    # Single source of truth for the status color, shared by the dot and its
    # hint. Precedence mirrors how the dot is rendered in the template.
    def status_color
      return start_pending? ? :success : :muted if pending
      return :error if error? || crash_looping?
      return :success if healthcheck_passing? || healthcheck_waiting?
      return :success if status_starting?

      container_color
    end

    def container_color
      case status
      when nil, 'created', 'removing' then :muted
      when 'running' then health.in?([nil, 'healthy']) ? :success : :warning
      when 'paused' then :info
      when 'exited' then :neutral
      else :error
      end
    end

    delegate :helios?, to: :compose_service

    # Preserved (unmanaged) services like dozzle: HELIOS exports but never
    # manages them, so removal is the only configuration action offered.
    def unmanaged?
      Configuration.current.unmanaged_service?(service_name)
    end

    def restart_pending?
      return @restart_pending if defined?(@restart_pending)

      @restart_pending =
        !helios? && !pending &&
        Orchestration::AffectedServices.compute.include?(service_name)
    end

    def row_class
      if helios?
        'block border-y border-edge bg-base-300/60 p-3 sm:px-4 md:rounded-2xl md:border'
      else
        # Rows share one card, so only the outer ones follow its corners.
        'block p-3 sm:px-4 transition-colors duration-200 hover:bg-base-content/3 ' \
          'md:first:rounded-t-2xl md:last:rounded-b-2xl'
      end
    end

    # Stays disabled until the container is actually reachable: a still-running
    # healthcheck ('starting') means the service is up but not ready, so opening
    # it would likely hit a connection error or half-booted UI.
    def open_button_enabled?
      !pending && running? && (health.nil? || health == 'healthy')
    end

    # An unmanaged service keeps its compose entry verbatim, so its image is
    # not HELIOS's to change (a Traefik it did not adopt, for example): the
    # upgrade would write into the section of the managed service of the same
    # name, which the export never renders. The hint would come back on every
    # render.
    def legacy_image?
      return false if helios? || unmanaged?

      DockerImages.legacy?(service_name, compose_service.image)
    end

    # True when the running container's image hash differs from the image
    # configured in compose.yaml — typically because a mutable tag (e.g.
    # `:latest`, `:develop`, `:2-alpine`) was repulled and the container is
    # still on the previous digest. A recreate brings it onto the new image.
    # Suppressed while a legacy upgrade is offered, since recreating now
    # would only entrench the legacy tag.
    def outdated_image?
      return false if helios? || legacy_image?
      return false unless container&.running?

      compose_service.image != container.image
    end

    def recommended_image
      @recommended_image ||= DockerImages.recommended_for(service_name)
    end

    # Why the update button is highlighted. The button does the same thing in
    # every case, but the reason matters to the reader: a repulled image means
    # the service itself moved to a newer version, a changed configuration only
    # means the container comes back with the current settings.
    def recreate_reason
      return @recreate_reason if defined?(@recreate_reason)

      @recreate_reason =
        if outdated_image?
          restart_pending? ? :image_and_config : :image
        elsif restart_pending?
          :config
        end
    end

    def recreate_warning?
      recreate_reason.present?
    end

    def recreate_tooltip
      recreate_reason ? t(".recreate_pending.#{recreate_reason}") : t('.recreate')
    end

    # The list of what a pending restart applies, when the stored fingerprints
    # can name it. It replaces the one-line tooltip.
    def restart_reason
      return unless restart_pending?

      @restart_reason ||= RestartReason::Component.new(
        change: Orchestration::AffectedServices.change_for(service_name),
        service_name:,
        new_version: outdated_image?,
      )
    end

    def restart_reason_shown?
      restart_reason&.render? || false
    end

    # Starting any service is blocked until the whole configuration is complete
    # (sources, InfluxDB target, and the mandatory installation date). Mirrors
    # the global start button and the server-side require_configuration_complete
    # guard, so the UI never offers a start that the server would reject.
    def start_disabled?
      other_start_blocker? || !Configuration.current.configuration_complete?
    end

    # Everything that stops a start on its own, before the configuration is
    # asked. Each of these the row already shows: a running service by its
    # state dot, a pending one by its spinner.
    def other_start_blocker?
      lazy || pending || running? || updates_paused?
    end

    # An incomplete configuration is the one reason the row cannot show
    # anywhere else: it belongs to the installation, not to a single service,
    # so no row marks it (see #incomplete_source? for the ones that do).
    #
    # Only when nothing nearer blocks the start. A running service keeps the
    # plain tooltip, because "it already runs" answers the button, and the
    # warning about the installation belongs to the navigation and the status
    # bar, which carry it at the same time.
    def start_blocked_by_configuration?
      !other_start_blocker? && !Configuration.current.configuration_complete?
    end

    # Per-row source warning (links to /datasources). Narrower than
    # start_disabled?: it flags only this collector's own incomplete source.
    def incomplete_source?
      return false unless service_name.end_with?('-collector')

      source = service_name.delete_suffix('-collector')
      Configuration.current.incomplete_sources.include?(source)
    end

    def stop_disabled?
      lazy || pending || !stoppable?
    end

    def recreate_disabled?
      lazy || pending || !stoppable?
    end

    def stoppable?
      container&.stoppable?
    end

    # Service actions that reach into the container itself (exec, signal) need
    # one that is actually up and not in the middle of an operation.
    def container_actionable?
      !lazy && !pending && running?
    end

    # Flushing the cache is Redis-specific and runs `redis-cli` inside the
    # container, so it only works while Redis is running.
    def clear_cache_enabled?
      redis? && container_actionable?
    end

    def redis?
      service_name == 'redis'
    end

    def power_splitter?
      service_name == Orchestration::PowerSplitter::SERVICE
    end

    # Recalculating means signalling the running container, so it needs a
    # container that is actually up.
    def recalculation_enabled?
      power_splitter? && container_actionable?
    end

    # Snapshot of a running recalculation (nil when none is in flight).
    # Reads the container log, so it is fetched only for the one service
    # that can be recalculating at all, and never for a skeleton row.
    def recalculation
      return @recalculation if defined?(@recalculation)

      @recalculation =
        (Orchestration::PowerSplitter::Progress.call(container) if recalculation_enabled?)
    end

    def recalculating?
      recalculation.present?
    end

    # nil until the log reveals how much there is to do; the badge then shows
    # a spinner instead of a number.
    delegate :percent, to: :recalculation, prefix: true

    # A PostgreSQL major-version upgrade migrates the database via dump &
    # restore (see Orchestration::PostgresqlUpgrade) — offered while an older
    # major than the recommended image is running.
    def postgresql_upgrade_available?
      return false unless service_name == 'postgresql'
      return false if lazy || pending

      Orchestration::PostgresqlUpgrade.available?(container)
    end

    def postgresql_target_major
      Orchestration::PostgresqlUpgrade.target_major
    end

    def logs_available?
      return false unless container

      %w[created removing].exclude?(status)
    end

    private

    def pending_label
      return t('.processing') unless pending_operation

      t(
        ".pending_label.#{pending_operation}",
        default: t('.processing'),
      )
    end

    def indicator_class
      case status
      when nil
        'border-2 border-dashed border-base-content/30'
      when 'created', 'removing'
        'border-2 border-base-content/30'
      else
        DOT_FILL_CLASSES.fetch(status_color, 'bg-error')
      end
    end

    def running_status_label
      return t('.waiting_for_healthcheck') if health == 'starting'
      return t('.unhealthy') if health == 'unhealthy'
      return t('.healthy') if health == 'healthy'

      t('.running')
    end

    def container_status_label
      return t('.unknown') unless status

      t(".statuses.#{status}", default: status.capitalize)
    end

    def crash_loop_label
      t('.crash_looping', restarts: container.restart_count)
    end
  end
end
