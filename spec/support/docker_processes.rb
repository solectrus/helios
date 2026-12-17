# Every status bar render and every saved setting asks Docker for the config
# hashes and for a running backup or restore. Each question starts a process
# of about 100 ms, and these specs look at none of the answers.
#
# Specs that want an answer stub it themselves. The specs of the classes that
# ask (spec/services) keep the real methods. So do the integration specs,
# which rspec-rails gives the type :request because of their directory.
RSpec.configure do |config|
  %i[request job component].each do |type|
    config.before(type:) do |example|
      next if example.metadata[:integration]

      allow(Orchestration::Runner).to receive(:config_hashes).and_return({})
      allow(Orchestration::DockerCli).to receive(:inspect_container).and_return(nil)
    end
  end
end
