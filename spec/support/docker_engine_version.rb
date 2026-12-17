# Every export asks the Docker API for the engine version several times, and
# the test environment has no cache that keeps the answer. The version also
# decides whether a healthcheck carries `start_interval`, so without a fixed
# one the snapshots depend on the Docker installation of the machine.
RSpec.configure do |config|
  config.before do |example|
    next if example.metadata[:integration]

    allow(Docker).to receive(:version).and_return('Version' => '29.0.0')
  end
end
