module Orchestration
  # Pulls the dashboard image before the dashboard starts. The name of a local
  # image proves nothing: a local build can carry the official name, and so
  # can a test build tagged again. The pull puts the name back on the image
  # the registry publishes.
  #
  # A host that cannot reach the registry starts the image it has. Such a host
  # gets no updates either. The same goes for a pull that takes too long, so
  # that a broken connection never keeps the dashboard down.
  module DashboardImage
    extend Loggable

    SERVICE = 'dashboard'.freeze

    # Seconds. The image has about 80 MB, so this is enough from 4 Mbit/s on.
    # restore.sh carries the same limit.
    PULL_TIMEOUT = 180

    module_function

    def refresh
      image = ::Compose.load.services.find(SERVICE)&.image
      return unless image

      pulled, output = DockerCli.pull_image(image, timeout: PULL_TIMEOUT)
      return if pulled

      logger.warn("starting the dashboard from the local image, the pull of #{image} failed: " \
                  "#{output.to_s.lines.last&.strip}")
    end
  end
end
