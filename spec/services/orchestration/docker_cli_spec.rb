RSpec.describe Orchestration::DockerCli do
  describe '.inspect_container' do
    it 'returns the first entry of the inspect array' do
      stub_capture2e(JSON.dump([{ 'Id' => 'abc' }]))

      expect(described_class.inspect_container('helios')).to eq('Id' => 'abc')
    end

    it 'returns nil when docker reports a failure' do
      stub_capture2e('No such object: helios', success: false)

      expect(described_class.inspect_container('helios')).to be_nil
    end

    # A daemon that answers with something other than JSON (a warning banner,
    # a truncated reply) must read as "no container", not take the caller down.
    it 'returns nil when the output is not JSON' do
      stub_capture2e('not json at all')

      expect(described_class.inspect_container('helios')).to be_nil
    end
  end

  describe '.running_container' do
    it 'reports start time and args of a running container' do
      stub_capture2e(
        JSON.dump([{ 'State' => { 'Running' => true, 'StartedAt' => '2026-01-02T03:04:05Z' },
                     'Args' => %w[-c restore.sh] }]),
      )

      expect(described_class.running_container('helios-restore-runner')).to have_attributes(
        started_at: Time.utc(2026, 1, 2, 3, 4, 5),
        args: %w[-c restore.sh],
      )
    end

    it 'returns nil for a container that exists but has exited' do
      stub_capture2e(
        JSON.dump([{ 'State' => { 'Running' => false, 'Status' => 'exited', 'ExitCode' => 141, 'Error' => '' } }]),
      )

      expect(described_class.running_container('helios-restore-runner')).to be_nil
    end

    it 'returns nil for a container that does not exist' do
      stub_capture2e('No such object', success: false)

      expect(described_class.running_container('helios-restore-runner')).to be_nil
    end
  end

  describe '.log_tail' do
    it 'returns the requested number of lines, with timestamps on demand' do
      stub_capture2e("line\n")

      expect(described_class.log_tail('helios', lines: 10, timestamps: true)).to eq("line\n")
      expect(Open3).to have_received(:capture2e).with(
        'docker', 'logs', '--tail', '10', '--timestamps', 'helios'
      )
    end

    # Read from request threads on every poll: a hung daemon must not pile up
    # Puma workers, so an unreadable log is an empty log.
    it 'returns an empty string when the read times out' do
      allow(Open3).to receive(:capture2e).and_raise(Timeout::Error)

      expect(described_class.log_tail('helios', lines: 10)).to eq('')
    end
  end

  describe '.pull_image' do
    before { stub_const("#{described_class}::PULL_RETRY_DELAY", 0) }

    it 'reports success and output' do
      stub_capture2e("Status: Downloaded\n")

      expect(described_class.pull_image('influxdb:2-alpine')).to eq([true, "Status: Downloaded\n"])
      expect(Open3).to have_received(:capture2e).with('docker', 'pull', 'influxdb:2-alpine').once
    end

    # A concurrent image removal can take the content lease away from a
    # running pull. The image itself is fine, so the next attempt succeeds.
    [
      'unable to lease content: lease does not exist: not found',
      'failed to lease content: NotFound: lease "967839165-45Ll": not found',
    ].each do |message|
      it "reports the success of a second attempt after '#{message}'" do
        replies = [
          [message, process_status(success: false)],
          ["Status: Downloaded\n", process_status],
        ]
        allow(Open3).to receive(:capture2e) { replies.shift }

        expect(described_class.pull_image('docker:29-cli')).to eq([true, "Status: Downloaded\n"])
        expect(Open3).to have_received(:capture2e).twice
      end
    end

    it 'gives up after the last attempt when the lease keeps getting lost' do
      stub_capture2e('unable to lease content: lease does not exist: not found', success: false)

      expect(described_class.pull_image('docker:29-cli').first).to be(false)
      expect(Open3).to have_received(:capture2e).exactly(described_class::PULL_ATTEMPTS).times
    end

    it 'fails at once when the pull fails for another reason' do
      stub_capture2e("manifest unknown\n", success: false)

      expect(described_class.pull_image('influxdb:nope')).to eq([false, "manifest unknown\n"])
      expect(Open3).to have_received(:capture2e).once
    end

    context 'with a timeout' do
      let(:bin_dir) { Dir.mktmpdir }

      around do |example|
        path = ENV.fetch('PATH')
        ENV['PATH'] = "#{bin_dir}:#{path}"
        example.run
      ensure
        ENV['PATH'] = path
        FileUtils.rm_rf(bin_dir)
      end

      # A real process in place of docker, because the point is that it ends.
      def fake_docker(script)
        file = File.join(bin_dir, 'docker')
        File.write(file, "#!/bin/sh\n#{script}\n")
        File.chmod(0o755, file)
      end

      it 'reports the result of a pull that finishes in time' do
        fake_docker('echo "$@"')

        expect(described_class.pull_image('redis:8', timeout: 10)).to eq([true, "pull redis:8\n"])
      end

      it 'ends a pull that stalls' do
        fake_docker("echo Downloading\nexec sleep 30")

        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        pulled, output = described_class.pull_image('redis:8', timeout: 0.5)

        expect(pulled).to be(false)
        expect(output.lines.last).to eq("no result after 0.5 seconds\n")
        expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 10
      end
    end
  end

  describe '.network_names' do
    it 'reads one name per line' do
      stub_capture2e("bridge\nhost\nedge\n")

      expect(described_class.network_names).to eq(%w[bridge host edge])
      expect(Open3).to have_received(:capture2e).with('docker', 'network', 'ls', '--format', '{{.Name}}')
    end

    # Nil, not the empty list: a caller that refuses a name it cannot find
    # must tell "Docker has no such network" from "Docker said nothing".
    it 'returns nil when docker reports a failure' do
      stub_capture2e('Cannot connect to the Docker daemon', success: false)

      expect(described_class.network_names).to be_nil
    end
  end

  describe '.force_remove_container' do
    it 'reports failure and output' do
      stub_capture2e("No such container\n", success: false)

      expect(described_class.force_remove_container('abc')).to eq([false, "No such container\n"])
      expect(Open3).to have_received(:capture2e).with('docker', 'rm', '--force', 'abc')
    end
  end
end
