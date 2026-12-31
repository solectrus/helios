require 'open3'
require 'tempfile'
require 'timeout'

module Orchestration
  # Thin wrappers around `docker` invocations, shared by the detached
  # backup/restore runners and by request threads reading a container log.
  # Each helper returns plain values so callers can raise their own
  # domain-specific errors with their own i18n keys.
  module DockerCli
    extend Loggable

    RunningContainer = Data.define(:started_at, :args)

    module_function

    def inspect_container(name)
      output, status = Open3.capture2e('docker', 'inspect', name)
      return nil unless status.success?

      JSON.parse(output).first
    rescue JSON::ParserError
      nil
    end

    def running_container(name)
      info = inspect_container(name)
      state = info&.dig('State')
      return nil unless state

      if state['Running']
        RunningContainer.new(
          started_at: Time.zone.parse(state['StartedAt']),
          args: Array(info['Args']),
        )
      else
        # Container exists but isn't running — the exited/removing window
        # that masks crashes from the UI (the SIGPIPE-141 restore.sh bug
        # surfaced exactly here). Logging fires once per such transition,
        # never during the steady "container absent" state.
        logger.info(
          "#{name} not running: status=#{state['Status'].inspect} " \
          "exit_code=#{state['ExitCode'].inspect} error=#{state['Error'].inspect}",
        )
        nil
      end
    end

    # Last `lines` lines of a container's log. Deliberately the CLI and not
    # docker-api, whose non-TTY log stream is multiplexed and would have to be
    # de-framed. Read from request threads on every poll, so a hung Docker
    # daemon must not pile up Puma workers — the timeout is generous because a
    # tail read is normally sub-second. Returns '' when the log is unreadable.
    LOG_TAIL_TIMEOUT = 5

    def log_tail(name, lines:, timestamps: false)
      command = ['docker', 'logs', '--tail', lines.to_s]
      command << '--timestamps' if timestamps

      Timeout.timeout(LOG_TAIL_TIMEOUT) do
        output, = Open3.capture2e(*command, name)
        output
      end
    rescue StandardError
      ''
    end

    # A pull can lose its content lease when another process removes an image
    # at the same moment ("unable to lease content: lease does not exist" or
    # "failed to lease content: NotFound: lease ...: not found").
    # The containerd image store, the default since Docker 29, collects the
    # garbage of the whole namespace, and HELIOS removes the replaced image
    # of a service while a runner may be pulling its own. The next attempt
    # gets a fresh lease. Removals can follow each other within seconds, so
    # one retry is not always enough. Only the lost lease is retried: a pull
    # that fails for a real reason (unknown tag, no registry) fails at once.
    PULL_ATTEMPTS = 4
    PULL_RETRY_DELAY = 2
    LEASE_LOST = /(?:unable|failed) to lease content/

    # Docker gives up on its own when the registry does not answer, but a
    # download that stalls halfway waits forever. `timeout` (seconds) ends the
    # attempt, nil waits as long as Docker does.
    def pull_image(image, timeout: nil)
      output = nil

      PULL_ATTEMPTS.times do |attempt|
        sleep(PULL_RETRY_DELAY) if attempt.positive?
        output, status = capture2e_within(timeout, 'docker', 'pull', image)
        return [true, output] if status.success?
        break unless output.match?(LEASE_LOST)
      end

      [false, output]
    end

    # Open3.capture2e with a time limit. Timeout.timeout around capture2e is
    # not enough: on its way out, capture2e still waits for the process.
    def capture2e_within(seconds, *command)
      return Open3.capture2e(*command) unless seconds

      Tempfile.create('helios-docker') do |log|
        process = Process.detach(Process.spawn(*command, in: ::File::NULL, out: log.path, err: %i[child out]))
        timed_out = process.join(seconds).nil?
        kill_process(process.pid) if timed_out
        status = process.value

        output = ::File.read(log.path)
        output += "\nno result after #{seconds} seconds\n" if timed_out
        [output, status]
      end
    end
    private_class_method :capture2e_within

    def kill_process(pid)
      Process.kill('KILL', pid)
    rescue Errno::ESRCH
      # Ended by itself at the last moment.
    end
    private_class_method :kill_process

    # Names of the Docker networks on the host, or nil when the daemon does
    # not answer. Nil is not the empty list: a caller that refuses a network
    # name it cannot find must not refuse every name because Docker is out of
    # reach for a moment.
    def network_names
      output, status = Open3.capture2e('docker', 'network', 'ls', '--format', '{{.Name}}')
      return nil unless status.success?

      output.split("\n").map(&:strip).compact_blank
    end

    # Force-removes a single container by name or id (`docker rm -f`). Used to
    # clear a stale container that blocks `compose up` with a name conflict.
    # Data is unaffected: SOLECTRUS stores it in bind mounts, not the container.
    # Returns [success, output].
    def force_remove_container(name)
      output, status = Open3.capture2e('docker', 'rm', '--force', name)
      [status.success?, output]
    end
  end
end
