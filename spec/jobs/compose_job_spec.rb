RSpec.describe ComposeJob do
  before do
    allow(Export::Builder).to receive(:new)
      .and_return(instance_double(Export::Builder, write!: nil))
  end

  after do
    Orchestration::ErrorStore.clear_all
    Orchestration::PendingOperations.clear_all
    Orchestration::StackStatus.reset!
  end

  describe '#perform' do
    context 'when command succeeds' do
      before do
        allow(Orchestration::Runner).to receive(:start).and_return(
          Orchestration::CommandResult.new(output: 'OK', exit_status: 0),
        )
        allow(Orchestration::Runner).to receive(:stop)
        allow(Orchestration::Container).to receive(:find).and_return(nil)
      end

      it 'executes start command' do
        described_class.perform_now(:start, 'redis')

        expect(Orchestration::Runner).to have_received(:start).with('redis')
      end

      it 'removes a previously errored container before restarting it' do
        Orchestration::ErrorStore.set('redis', 'port is already allocated')

        described_class.perform_now(:start, 'redis')

        expect(Orchestration::Runner).to have_received(:stop).with('redis')
        expect(Orchestration::Runner).to have_received(:start).with('redis')
      end

      # The container is gone or Docker is busy: the stale error is dropped
      # anyway and the start goes ahead.
      it 'starts the service even when removing the errored container fails' do
        Orchestration::ErrorStore.set('redis', 'port is already allocated')
        allow(Orchestration::Runner).to receive(:stop).and_raise(
          Orchestration::Runner::CommandError.new('no such container', stdout: '', exit_status: 1),
        )

        described_class.perform_now(:start, 'redis')

        expect(Orchestration::Runner).to have_received(:start).with('redis')
      end

      # A refused operation leaves an error at a service that runs well. An
      # unhealthy one has to go: `up` would leave its container as it is and
      # fail again for every service that waits for it.
      { ok: 'keeps', starting: 'keeps', error: 'removes', stopped: 'removes' }.each do |effective_status, verb|
        it "#{verb} an errored container with status #{effective_status}" do
          Orchestration::ErrorStore.set('influxdb', 'some error')
          influxdb = instance_double(Orchestration::Container, effective_status:)
          allow(Orchestration::Container).to receive(:find).with('influxdb').and_return(influxdb)
          stopped = []
          allow(Orchestration::Runner).to receive(:stop) { |name| stopped << name }

          described_class.perform_now(:start, 'dashboard')

          expect(stopped).to eq(verb == 'removes' ? ['influxdb'] : [])
        end
      end

      # A recreate freezes Watchtower before it cleans up. Removed at that
      # moment, nothing would bring the automatic updates back.
      { 'paused' => 'keeps', 'exited' => 'removes' }.each do |status, verb|
        it "#{verb} an errored Watchtower that is #{status}" do
          Orchestration::ErrorStore.set('watchtower', 'some error')
          watchtower = instance_double(Orchestration::Container, effective_status: :stopped, status:)
          allow(Orchestration::Container).to receive(:find).with('watchtower').and_return(watchtower)
          stopped = []
          allow(Orchestration::Runner).to receive(:stop) { |name| stopped << name }

          described_class.perform_now(:start, 'dashboard')

          expect(stopped).to eq(verb == 'removes' ? ['watchtower'] : [])
        end
      end

      it 'removes the errored container when its state cannot be read' do
        Orchestration::ErrorStore.set('influxdb', 'port is already allocated')
        allow(Orchestration::Container).to receive(:find).and_raise(Orchestration::ConnectionError)

        described_class.perform_now(:start, 'redis')

        expect(Orchestration::Runner).to have_received(:stop).with('influxdb')
      end

      it 'does not tear down a healthy service that has no stored error' do
        described_class.perform_now(:start, 'redis')

        expect(Orchestration::Runner).not_to have_received(:stop)
      end

      # Starting a service brings its dependencies up too, so a previously
      # port-blocked dependency (e.g. influxdb when starting dashboard) must be
      # torn down first instead of being silently revived without its host port.
      it 'removes an errored dependency that the start will bring up' do
        Orchestration::ErrorStore.set('influxdb', 'port is already allocated')

        described_class.perform_now(:start, 'dashboard')

        expect(Orchestration::Runner).to have_received(:stop).with('influxdb')
        expect(Orchestration::Runner).to have_received(:start).with('dashboard')
      end

      it 'clears stored error for the started service only' do
        Orchestration::ErrorStore.set('redis', 'old error')
        Orchestration::ErrorStore.set('influxdb', 'other error')

        described_class.perform_now(:start, 'redis')

        expect(Orchestration::ErrorStore.get('redis')).to be_nil
        expect(Orchestration::ErrorStore.get('influxdb')).to eq('other error')
      end

      it 'clears the pending operation for the service it processed' do
        Orchestration::PendingOperations.set('redis', :start)
        Orchestration::PendingOperations.set('influxdb', :recreate)

        described_class.perform_now(:start, 'redis')

        expect(Orchestration::PendingOperations.get('redis')).to be_nil
        expect(Orchestration::PendingOperations.get('influxdb')).to eq(:recreate)
      end
    end

    context 'when command fails' do
      let(:error) do
        Orchestration::Runner::CommandError.new(
          'Command failed',
          stdout: "Pulling image...\nError: manifest unknown",
          stderr: '',
          exit_status: 1,
        )
      end

      let(:compose_service) { instance_double(Compose::Service, name: 'broken-service') }
      let(:services_collection) { instance_double(Compose::ServiceCollection) }
      let(:compose_file) { instance_double(Compose::File, services: services_collection) }

      before do
        allow(Orchestration::Runner).to receive(:start).and_raise(error)
        allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
        allow(ApplicationController).to receive(:render).and_return('<div>html</div>')
        allow(Orchestration::Container).to receive_messages(find: nil, all: [])
        allow(Compose).to receive(:load).and_return(compose_file)
        allow(services_collection).to receive(:each).and_yield(compose_service)
        allow(services_collection).to receive_messages(find: compose_service, reject: [compose_service], empty?: false,
                                                       all?: false)
      end

      it 'broadcasts service status update' do
        described_class.perform_now(:start, 'broken-service')

        expect(Turbo::StreamsChannel).to have_received(:broadcast_replace_to).with(
          'services',
          target: 'service-broken-service',
          attributes: { method: :morph },
          html: '<div>html</div>',
        )
      end

      it 'renders service row component with last line as error message' do
        described_class.perform_now(:start, 'broken-service')

        expect(ApplicationController).to have_received(:render).with(
          an_object_having_attributes(
            class: ServiceRow::Component,
            error_message: 'Error: manifest unknown',
            pending: false,
          ),
          { layout: false },
        )
      end

      it 'stores error in ServiceStore' do
        described_class.perform_now(:start, 'broken-service')

        expect(Orchestration::ErrorStore.get('broken-service')).to eq('Error: manifest unknown')
      end
    end
  end

  describe 'error message extraction' do
    let(:compose_service) { instance_double(Compose::Service, name: 'test-service') }
    let(:services_collection) { instance_double(Compose::ServiceCollection) }
    let(:compose_file) { instance_double(Compose::File, services: services_collection) }

    before do
      allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
      allow(Orchestration::Container).to receive_messages(find: nil, all: [])
      allow(Compose).to receive(:load).and_return(compose_file)
      allow(services_collection).to receive(:each).and_yield(compose_service)
      allow(services_collection).to receive_messages(find: compose_service, reject: [compose_service], empty?: false,
                                                     all?: false)
    end

    def perform_with_error(stdout_message)
      error = Orchestration::Runner::CommandError.new(
        'Command failed',
        stdout: stdout_message,
        stderr: '',
        exit_status: 1,
      )
      allow(Orchestration::Runner).to receive(:start).and_raise(error)
      allow(ApplicationController).to receive(:render).and_return('<div>error</div>')

      described_class.perform_now(:start, 'test-service')
    end

    it 'uses last line of output as error message' do
      perform_with_error("Pulling image...\nError: manifest unknown")

      expect(ApplicationController).to have_received(:render)
        .with(an_object_having_attributes(error_message: 'Error: manifest unknown'), { layout: false })
    end

    it 'strips whitespace from error message' do
      perform_with_error("line 1\n  some error with spaces  \n")

      expect(ApplicationController).to have_received(:render)
        .with(an_object_having_attributes(error_message: 'some error with spaces'), { layout: false })
    end

    it 'returns Unknown error for empty output' do
      perform_with_error('')

      expect(ApplicationController).to have_received(:render)
        .with(an_object_having_attributes(error_message: 'Unknown error'), { layout: false })
    end

    it 'condenses a networking error to the part after the container id' do
      perform_with_error(
        'Error response from daemon: failed to set up container networking: ' \
        'driver failed programming external connectivity on endpoint ' \
        'solectrus-influxdb-1 (bdea3c3168c4f5c2fd5eea79d2adcefb7c591976dd7ae4f2c5a902f321b644c5): ' \
        'Bind for 0.0.0.0:8086 failed: port is already allocated',
      )

      expect(ApplicationController).to have_received(:render)
        .with(an_object_having_attributes(
                error_message: 'Bind for 0.0.0.0:8086 failed: port is already allocated',
              ), { layout: false })
    end

    it 'strips the generic daemon prefix from shorter messages' do
      perform_with_error(
        'Error response from daemon: Conflict. The container name ' \
        '"/solectrus-influxdb-1" is already in use',
      )

      expect(ApplicationController).to have_received(:render)
        .with(an_object_having_attributes(
                error_message: 'Conflict. The container name "/solectrus-influxdb-1" is already in use',
              ), { layout: false })
    end
  end

  describe 'the self_recreate action' do
    before do
      allow(Orchestration::SelfUpdate).to receive(:call)
      allow(Orchestration::AffectedServices).to receive(:invalidate_config_hashes)
    end

    # HELIOS cannot recreate its own container from inside itself, so a helper
    # container does it — and no per-service hash can be baselined afterwards.
    it 'hands the recreate to the self-update helper' do
      described_class.perform_now(:self_recreate)

      expect(Orchestration::SelfUpdate).to have_received(:call)
      expect(Orchestration::AffectedServices).to have_received(:invalidate_config_hashes).at_least(:once)
    end
  end

  # The broadcast is what tells the screen how the action went. A Docker call
  # inside it can fail on its own, and the action it reports has already run,
  # so the failure is logged and the job still ends as a success.
  describe 'a broadcast that fails' do
    before do
      allow(Orchestration::Runner).to receive(:start)
      allow(Orchestration::Container).to receive(:invalidate_cache)
        .and_raise(StandardError, 'Docker API timeout')
    end

    it 'leaves the job standing' do
      expect { described_class.perform_now(:start, 'redis') }.not_to raise_error
    end

    it 'logs what went wrong' do
      allow(Rails.logger).to receive(:error)

      described_class.perform_now(:start, 'redis')

      expect(Rails.logger).to have_received(:error)
        .with(/broadcast failed: StandardError: Docker API timeout/)
    end
  end

  describe 'the self_converge action' do
    before do
      allow(Orchestration::SelfConverge).to receive(:call)
      allow(Orchestration::AffectedServices).to receive(:store_deployed_hashes!)
    end

    # The run carries HELIOS, so a helper container does it. It reaches every
    # service, the same as :up, and the compose file it applies is the one this
    # job has just written.
    it 'hands the run to the converge helper' do
      described_class.perform_now(:self_converge)

      expect(Orchestration::SelfConverge).to have_received(:call)
    end

    it 'baselines every service, the same as a start of all of them' do
      described_class.perform_now(:self_converge)

      expect(Orchestration::AffectedServices).to have_received(:store_deployed_hashes!)
    end
  end

  describe 'the reconcile action' do
    let(:names) { %w[influxdb redis] }

    before do
      services = %w[influxdb redis dashboard].map do |name|
        instance_double(Compose::Service, name:, display_name: name, image: "#{name}:1",
                                          helios?: false, depends_on: {})
      end
      collection = instance_double(Compose::ServiceCollection)
      allow(collection).to receive(:reject) { |&block| services.reject(&block) }
      allow(collection).to receive(:each) { |&block| services.each(&block) }
      allow(collection).to receive(:find) { |name| services.find { |s| s.name == name } }
      allow(Compose).to receive(:load).and_return(instance_double(Compose::File, services: collection))
      allow(Orchestration::Container).to receive(:find).and_return(nil)
      allow(Orchestration::StackStatus).to receive(:refresh!)
      allow(Orchestration::ServiceBroadcaster).to receive(:broadcast_row)
      allow(Orchestration::AffectedServices).to receive(:update_deployed_hash!)
      names.each { |name| Orchestration::PendingOperations.set(name, :up) }
    end

    it 'brings exactly the named services up to date' do
      allow(Orchestration::Runner).to receive(:reconcile)

      described_class.perform_now(:reconcile, names)

      expect(Orchestration::Runner).to have_received(:reconcile).with(names)
      names.each do |name|
        expect(Orchestration::AffectedServices).to have_received(:update_deployed_hash!).with(name)
        expect(Orchestration::ServiceBroadcaster).to have_received(:broadcast_row).with(name, any_args)
        expect(Orchestration::PendingOperations.get(name)).to be_nil
      end
    end

    it 'leaves the other services without an error when it fails' do
      allow(Orchestration::Runner).to receive(:reconcile).and_raise(
        Orchestration::Runner::CommandError.new('failed', stdout: 'no space left on device', exit_status: 1),
      )

      described_class.perform_now(:reconcile, names)

      expect(Orchestration::ErrorStore.get('redis')).to eq('no space left on device')
      expect(Orchestration::ErrorStore.get('dashboard')).to be_nil
    end
  end

  describe 'an unknown action' do
    it 'is refused rather than silently ignored' do
      expect { described_class.perform_now(:teleport, 'redis') }.to raise_error(ArgumentError, /teleport/)
    end
  end

  describe 'affected service extraction' do
    let(:requested_service) do
      instance_double(Compose::Service, name: 'dashboard', depends_on: {}, display_name: 'Dashboard')
    end
    let(:affected_service) do
      instance_double(Compose::Service, name: 'influxdb', depends_on: {}, display_name: 'InfluxDB')
    end
    let(:services_collection) { instance_double(Compose::ServiceCollection) }
    let(:compose_file) { instance_double(Compose::File, services: services_collection) }

    before do
      allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
      allow(Orchestration::Container).to receive_messages(find: nil, all: [])
      allow(Compose).to receive(:load).and_return(compose_file)
      allow(ApplicationController).to receive(:render).and_return('<div>error</div>')
      allow(services_collection).to receive_messages(reject: [requested_service, affected_service], empty?: false,
                                                     all?: false)
    end

    def perform_with_error(stdout_message)
      error = Orchestration::Runner::CommandError.new(
        'Command failed',
        stdout: stdout_message,
        stderr: '',
        exit_status: 1,
      )
      allow(Orchestration::Runner).to receive(:start).and_raise(error)
      described_class.perform_now(:start, 'dashboard')
    end

    context 'when error contains container name from different service' do
      before do
        allow(services_collection).to receive(:find).with('influxdb').and_return(affected_service)
        allow(services_collection).to receive(:find).with('dashboard').and_return(requested_service)
        allow(services_collection).to receive(:each)
          .and_yield(affected_service)
          .and_yield(requested_service)
      end

      it 'broadcasts the requested service with current state' do
        perform_with_error(
          'Error response from daemon: Conflict. The container name "/solectrus-influxdb-1" is already in use',
        )

        expect(Turbo::StreamsChannel).to have_received(:broadcast_replace_to).with(
          'services',
          target: 'service-dashboard',
          attributes: { method: :morph },
          html: '<div>error</div>',
        )
      end

      it 'stores error for affected service in ServiceStore' do
        perform_with_error(
          'Error response from daemon: Conflict. The container name "/solectrus-influxdb-1" is already in use',
        )

        expect(Orchestration::ErrorStore.get('influxdb')).to include('already in use')
      end

      it 'stores dependency error for the requested service' do
        perform_with_error(
          'Error response from daemon: Conflict. The container name "/solectrus-influxdb-1" is already in use',
        )

        expect(Orchestration::ErrorStore.get('dashboard')).to eq(I18n.t('services.errors.blocked_by_dependency',
                                                                        dependency: 'InfluxDB'))
      end
    end

    context 'when error output contains progress lines with other service names' do
      before do
        allow(services_collection).to receive(:find).with('dashboard').and_return(requested_service)
        allow(services_collection).to receive(:each)
          .and_yield(affected_service)
          .and_yield(requested_service)
      end

      it 'ignores progress lines and attributes error to the correct service' do
        # Docker Compose outputs progress lines for dependencies before the actual error
        perform_with_error(
          " Container solectrus-influxdb-1  Running\n " \
          "Container solectrus-dashboard-1  Recreating\n" \
          'Error response from daemon: Conflict. The container name "/solectrus-dashboard-1" is already in use',
        )

        expect(Turbo::StreamsChannel).to have_received(:broadcast_replace_to).with(
          'services',
          target: 'service-dashboard',
          attributes: { method: :morph },
          html: '<div>error</div>',
        )
      end
    end

    # A failing batch `up` reports a pull error that names only the image,
    # never a container, so the row that shows it is found through the image.
    context 'when a batch up fails with an error that only names an image' do
      before do
        allow(requested_service).to receive(:image).and_return('ghcr.io/solectrus/solectrus:latest')
        allow(affected_service).to receive(:image).and_return('influxdb:2-alpine')
        allow(services_collection).to receive(:find).and_return(nil)
        allow(services_collection).to receive(:find).with('influxdb').and_return(affected_service)
        allow(services_collection).to receive(:each) do |&block|
          [requested_service, affected_service].each(&block)
        end
      end

      # Nothing in the output names a service, so the error is stored on every
      # service — the user sees it wherever they look.
      it 'stores the error everywhere when nothing identifies a service' do
        error = Orchestration::Runner::CommandError.new(
          'Command failed', stdout: 'network solectrus_default not found', stderr: '', exit_status: 1
        )
        allow(Orchestration::Runner).to receive(:up).and_raise(error)

        described_class.perform_now(:up)

        expect(Orchestration::ErrorStore.get('dashboard')).to include('network solectrus_default not found')
        expect(Orchestration::ErrorStore.get('influxdb')).to include('network solectrus_default not found')
      end

      it 'stores the error on the service running that image' do
        error = Orchestration::Runner::CommandError.new(
          'Command failed',
          stdout: 'failed to pull influxdb:2-alpine: manifest unknown',
          stderr: '',
          exit_status: 1,
        )
        allow(Orchestration::Runner).to receive(:up).and_raise(error)

        described_class.perform_now(:up)

        expect(Orchestration::ErrorStore.get('influxdb')).to include('manifest unknown')
        expect(Orchestration::ErrorStore.get('dashboard')).to be_nil
      end
    end

    context 'when error does not contain container name' do
      before do
        allow(services_collection).to receive(:find).with('dashboard').and_return(requested_service)
        allow(services_collection).to receive(:each).and_yield(requested_service)
      end

      it 'uses the requested service' do
        perform_with_error('Some generic error without container name')

        expect(Turbo::StreamsChannel).to have_received(:broadcast_replace_to).with(
          'services',
          target: 'service-dashboard',
          attributes: { method: :morph },
          html: '<div>error</div>',
        )
      end
    end
  end

  describe 'deployed hashes management' do
    before do
      allow(Export::Builder).to receive(:new)
        .and_return(instance_double(Export::Builder, write!: nil))
      allow(Orchestration::AffectedServices).to receive(:store_deployed_hashes!)
      allow(Orchestration::AffectedServices).to receive(:update_deployed_hash!)
      allow(Orchestration::AffectedServices).to receive(:invalidate_config_hashes)
    end

    after { Orchestration::StackStatus.reset! }

    context 'when a batch up succeeds' do
      before do
        allow(Orchestration::Runner).to receive(:up).and_return(
          Orchestration::CommandResult.new(output: 'OK', exit_status: 0),
        )
      end

      it 'baselines all services' do
        described_class.perform_now(:up)

        expect(Orchestration::AffectedServices).to have_received(:store_deployed_hashes!)
      end
    end

    # A single-service action recreates only that service, so it must not
    # re-baseline the whole stack — otherwise an untouched service still
    # pending a restart (e.g. the dashboard after a new sensor) would have its
    # restart marker silently cleared.
    %i[start recreate].each do |action|
      context "when a single-service #{action} succeeds" do
        before do
          allow(Orchestration::Runner).to receive(action).and_return(
            Orchestration::CommandResult.new(output: 'OK', exit_status: 0),
          )
        end

        it 'baselines only the affected service' do
          described_class.perform_now(action, 'redis')

          expect(Orchestration::AffectedServices).to have_received(:update_deployed_hash!).with('redis')
          expect(Orchestration::AffectedServices).not_to have_received(:store_deployed_hashes!)
        end
      end
    end

    %i[stop down].each do |action|
      context "when #{action} succeeds" do
        before do
          allow(Orchestration::Runner).to receive(action).and_return(
            Orchestration::CommandResult.new(output: 'OK', exit_status: 0),
          )
        end

        it 'does not store deployed hashes' do
          described_class.perform_now(action, action == :down ? nil : 'redis')

          expect(Orchestration::AffectedServices).not_to have_received(:store_deployed_hashes!)
        end

        it 'invalidates config hashes instead' do
          described_class.perform_now(action, action == :down ? nil : 'redis')

          expect(Orchestration::AffectedServices).to have_received(:invalidate_config_hashes).at_least(:once)
        end
      end
    end
  end

  # A recreate runs `down <svc>` then `up <svc>`; an automatic update landing
  # in that window leaves the service down or rebuilds it from the spec the
  # freshly written compose.yaml has just replaced.
  describe 'the update pause' do
    before do
      allow(Orchestration::UpdatePause).to receive(:pause!)
      allow(Orchestration::UpdatePause).to receive(:resume_if_idle!)
      allow(Orchestration::UpdatePause).to receive(:update_running?).and_return(false)
      allow(Orchestration::Runner).to receive_messages(
        recreate: Orchestration::CommandResult.new(output: 'OK', exit_status: 0),
        start: Orchestration::CommandResult.new(output: 'OK', exit_status: 0),
        stop: Orchestration::CommandResult.new(output: 'OK', exit_status: 0),
        up: Orchestration::CommandResult.new(output: 'OK', exit_status: 0),
      )
    end

    it 'holds it for the whole recreate' do
      allow(Orchestration::Runner).to receive(:recreate) do
        expect(Orchestration::UpdatePause).to have_received(:pause!).with(:service_update)
        expect(Orchestration::UpdatePause).not_to have_received(:resume_if_idle!)
        Orchestration::CommandResult.new(output: 'OK', exit_status: 0)
      end

      described_class.perform_now(:recreate, 'influxdb')

      expect(Orchestration::UpdatePause).to have_received(:resume_if_idle!)
    end

    it 'refuses the recreate when the update still runs after the wait' do
      allow(Orchestration::UpdatePause).to receive(:update_running?).and_return(true)

      described_class.perform_now(:recreate, 'influxdb')

      expect(Orchestration::Runner).not_to have_received(:recreate)
      expect(Orchestration::ErrorStore.get('influxdb')).to eq(I18n.t('services.errors.update_in_progress'))
    end

    it 'goes on when Docker cannot tell whether an update runs' do
      allow(Orchestration::UpdatePause).to receive(:update_running?).and_raise(Docker::Error::ServerError)

      described_class.perform_now(:recreate, 'influxdb')

      expect(Orchestration::Runner).to have_received(:recreate).with('influxdb')
    end

    # The pending flag is what tells UpdatePause the recreate is still running,
    # so the resume has to come after it is gone.
    it 'releases it only after the pending flag is cleared' do
      Orchestration::PendingOperations.set('influxdb', :recreate)
      allow(Orchestration::UpdatePause).to receive(:resume_if_idle!) do
        expect(Orchestration::PendingOperations.get('influxdb')).to be_nil
      end

      described_class.perform_now(:recreate, 'influxdb')

      expect(Orchestration::UpdatePause).to have_received(:resume_if_idle!)
    end

    it 'releases it when the recreate fails' do
      allow(Orchestration::Runner).to receive(:recreate)
        .and_raise(Orchestration::Runner::CommandError.new('boom', stdout: 'boom'))

      described_class.perform_now(:recreate, 'influxdb')

      expect(Orchestration::UpdatePause).to have_received(:resume_if_idle!)
    end

    # Recreating Watchtower brings it straight back, so pausing would leave
    # nothing but a marker for the sweep to clean up.
    it 'leaves Watchtower alone when Watchtower itself is recreated' do
      described_class.perform_now(:recreate, 'watchtower')

      aggregate_failures do
        expect(Orchestration::UpdatePause).not_to have_received(:pause!)
        expect(Orchestration::UpdatePause).not_to have_received(:resume_if_idle!)
      end
    end

    # Batch actions bring Watchtower up or down themselves; start/stop have no
    # down-then-up window to protect.
    it 'does not touch the pause for other actions' do
      described_class.perform_now(:start, 'influxdb')
      described_class.perform_now(:stop, 'influxdb')
      described_class.perform_now(:up)

      expect(Orchestration::UpdatePause).not_to have_received(:pause!)
    end
  end

  describe 'batch error with dependencies' do
    let(:influxdb_service) do
      instance_double(
        Compose::Service,
        name: 'influxdb', helios?: false, image: 'influxdb:2',
        depends_on: {}, display_name: 'InfluxDB'
      )
    end
    let(:dashboard_service) do
      instance_double(
        Compose::Service,
        name: 'dashboard', helios?: false, image: 'solectrus:latest',
        depends_on: { 'influxdb' => { 'condition' => 'service_healthy' } }
      )
    end
    let(:redis_service) do
      instance_double(
        Compose::Service,
        name: 'redis', helios?: false, image: 'redis:7', depends_on: {},
      )
    end
    let(:services_collection) { instance_double(Compose::ServiceCollection) }
    let(:compose_file) { instance_double(Compose::File, services: services_collection) }

    before do
      allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)
      allow(ApplicationController).to receive(:render).and_return('<div>error</div>')
      allow(Orchestration::Container).to receive(:find).and_return(nil)
      allow(Compose).to receive(:load).and_return(compose_file)
      allow(services_collection).to receive(:find).with('influxdb').and_return(influxdb_service)
      allow(services_collection).to receive(:find).with('dashboard').and_return(dashboard_service)
      allow(services_collection).to receive(:find).with('redis').and_return(redis_service)
      allow(services_collection).to receive(:each)
        .and_yield(influxdb_service)
        .and_yield(dashboard_service)
        .and_yield(redis_service)
      allow(services_collection).to receive(:reject)
        .and_return([influxdb_service, dashboard_service, redis_service])
    end

    def perform_batch_with_error(stdout_message)
      error = Orchestration::Runner::CommandError.new(
        'Command failed',
        stdout: stdout_message,
        stderr: '',
        exit_status: 1,
      )
      allow(Orchestration::Runner).to receive(:up).and_raise(error)
      described_class.perform_now(:up)
    end

    it 'stores error for affected service' do
      perform_batch_with_error(
        'Error: container /solectrus-influxdb-1 port is already allocated',
      )

      expect(Orchestration::ErrorStore.get('influxdb')).to include('port is already allocated')
    end

    it 'stores dependency error for services that depend on the failed one' do
      perform_batch_with_error(
        'Error: container /solectrus-influxdb-1 port is already allocated',
      )

      expect(Orchestration::ErrorStore.get('dashboard')).to eq(I18n.t('services.errors.blocked_by_dependency',
                                                                      dependency: 'InfluxDB'))
    end

    it 'does not store error for unrelated services' do
      perform_batch_with_error(
        'Error: container /solectrus-influxdb-1 port is already allocated',
      )

      expect(Orchestration::ErrorStore.get('redis')).to be_nil
    end

    it 'broadcasts dependency error to dependent services' do
      perform_batch_with_error(
        'Error: container /solectrus-influxdb-1 port is already allocated',
      )

      expect(ApplicationController).to have_received(:render).with(
        an_object_having_attributes(
          class: ServiceRow::Component,
          error_message: I18n.t('services.errors.blocked_by_dependency', dependency: 'InfluxDB'),
        ),
        { layout: false },
      )
    end
  end
end
