module Orchestration
  # Pulls the dashboard image before the dashboard starts. The name of a local
  # image proves nothing: a local build can carry the official name, and so
  # can a test build tagged again. The pull puts the name back on the image
  # the registry publishes.
  #
  # A host that cannot reach the registry starts the image it has. Such a host
  # gets no updates either.
  module DashboardImage
    extend Loggable

    SERVICE = 'dashboard'.freeze

    module_function

    def refresh
      image = ::Compose.load.services.find(SERVICE)&.image
      return unless image

      pulled, output = DockerCli.pull_image(image)
      return if pulled

      logger.warn("starting the dashboard from the local image, the pull of #{image} failed: " \
                  "#{output.to_s.lines.last&.strip}")
    end
  end
end
