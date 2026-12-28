require 'rubygems/package'

RSpec.describe RestoreRunner do
  let(:data_path) { Dir.mktmpdir }
  let(:host_data_path) { '/host/data' }
  let(:filename) { 'solectrus-backup-20260508-110000.tar' }
  let(:state) do
    {
      open3_calls: [],
      docker_run_output: 'container-id',
      docker_run_success: true,
      docker_pull_output: '',
      docker_pull_success: true,
      docker_inspect_success: false,
      docker_inspect_running: false,
      docker_inspect_started_at: '2026-05-08T14:30:00Z',
      docker_inspect_args: ['-c', 'script'],
    }
  end

  before do
    allow(Orchestration::UpdatePause).to receive(:update_running?).and_return(false)
    allow(Rails.configuration).to receive(:data_path).and_return(data_path)
    FileUtils.mkdir_p(File.join(data_path, 'helios', 'backups'))
    File.write(File.join(data_path, '.env'), "INFLUX_ADMIN_TOKEN=secret-token\n")
    File.binwrite(
      File.join(data_path, 'helios', 'backups', filename),
      tar_archive(
        'helios/config.yaml' => restored_config_yaml,
        'solectrus-postgresql-backup-2026-05-08.sql.gz' => 'postgres dump',
        'solectrus-influxdb-backup-2026-05-08/data.tar.gz' => 'influx backup',
      ),
    )

    allow(BackupRepository).to receive(:find!).with(filename).and_return(
      Backup.new(
        filename:,
        bytes: 7,
        created_at: Time.zone.local(2026, 5, 8, 11, 0, 0),
        destination: 'local',
        files: [],
      ),
    )
    allow(Export::Builder).to receive(:new).and_return(instance_double(Export::Builder, write!: nil))
    allow(BackupRunner).to receive(:running?).and_return(false)
    allow(CsvImportRunner).to receive_messages(running?: false, in_progress?: false)
    allow(Orchestration::Runner).to receive(:host_data_path).and_return(host_data_path)
    allow(Compose).to receive(:load).and_return(
      instance_double(
        Compose::File,
        services: instance_double(
          Compose::ServiceCollection,
          names: %w[helios postgresql influxdb dashboard senec-collector forecast-collector],
        ),
      ),
    )
    # The restore pauses automatic updates; no Watchtower in this stack.
    allow(Orchestration::Container).to receive(:find).with('watchtower').and_return(nil)
    allow(Orchestration::Container).to receive(:all).and_return(
      [
        mock_container('solectrus-postgresql-1', 'postgresql', running: true),
        mock_container('solectrus-influxdb-1', 'influxdb', running: true),
        mock_container('solectrus-helios-1', 'helios', running: true),
        mock_container('solectrus-dashboard-1', 'dashboard', running: true),
        mock_container('solectrus-senec-collector-1', 'senec-collector', running: true),
        mock_container('solectrus-forecast-collector-1', 'forecast-collector', running: false),
      ],
    )

    allow(Open3).to receive(:capture2e) do |*args|
      state[:open3_calls] << args
      stub_open3_response(args)
    end
  end

  after { FileUtils.remove_entry(data_path) }

  describe '.start' do
    it 'writes the restored config from the archive before starting the restore helper' do
      described_class.start(filename)

      config = Configuration.load_file(Configuration.path)
      expect(config.dig('postgresql', 'image')).to eq('postgres:18-alpine')
      expect(Export::Builder).to have_received(:new).with(Configuration.current)
    end

    # Before the first subprocess, so the pull, an S3 download and above all
    # the config swap in prepare_restored_stack! are covered too: that step
    # rewrites compose.yaml, and an update recreating a service from the spec
    # it just replaced is exactly what the pause exists to prevent.
    it 'pauses automatic updates before the pull and the config swap' do
      calls_at_pause = nil
      allow(Orchestration::UpdatePause).to receive(:pause!) { calls_at_pause = state[:open3_calls].dup }

      described_class.start(filename)

      expect(Orchestration::UpdatePause).to have_received(:pause!).with(:restore)
      # Only the lock check has run by then, and deliberately so: a restore
      # rejected for a concurrent run must not freeze updates on its way out.
      expect(calls_at_pause.map { |args| args.first(2) }).to all(eq(%w[docker inspect]))
    end

    it 'launches docker:cli with the restore script and required mounts' do
      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      aggregate_failures do
        expect(run).to include('--name', 'helios-restore-runner')
        expect(run).to include('-v', '/var/run/docker.sock:/var/run/docker.sock')
        expect(run).to include('--mount', "type=bind,source=#{host_data_path}/helios/backups,target=/output")
        expect(run).to include('-v', "#{host_data_path}/helios/runners:/runtime")
        expect(run).to include('-v', "#{host_data_path}/influx-backup-staging:/influx-backup-staging")
        expect(run).to include('-v', "#{host_data_path}:/data")
        expect(run).to include('-v', "#{host_data_path}:#{host_data_path}")
        expect(run).to include('--entrypoint', 'sh', described_class::IMAGE, '-c')
      end
    end

    # Moving to a new host: the tar was uploaded to the fresh install's local
    # dir, while the archive's config points at the old host's NAS mount.
    it 'mounts the directory holding the tar, not the destination from the restored config' do
      write_archive_with_backup_config("  destination: external\n  external_path: /mnt/nas\n")

      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      expect(run).to include('--mount', "type=bind,source=#{host_data_path}/helios/backups,target=/output")
    end

    it 'keeps the local tar when the restored config names an S3 destination' do
      write_archive_with_backup_config("  destination: s3\n  aws_bucket: my-bucket\n")

      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      expect(run[run.index('_') + 10]).to eq('0')
    end

    it 'keeps the backup destination of the target, not the one from the archive' do
      Configuration.current.update('backup', { 'destination' => 'local' })
      write_archive_with_backup_config("  destination: external\n  external_path: /mnt/source\n")

      described_class.start(filename)

      expect(Configuration.load_file(Configuration.path)['backup']).to eq('destination' => 'local')
    end

    it 'falls back to the default destination when the target has none configured' do
      write_archive_with_backup_config("  destination: external\n  external_path: /mnt/source\n")

      described_class.start(filename)

      expect(Configuration.load_file(Configuration.path)).not_to have_key('backup')
    end

    it 'keeps the backup retention of the target, not the one from the archive' do
      Configuration.current.update('backup_retention', { 'keep' => 30 })
      write_archive_with_backup_config("  destination: local\n", extra_yaml: "backup_retention:\n  keep: 3\n")

      described_class.start(filename)

      expect(Configuration.load_file(Configuration.path)['backup_retention']).to eq('keep' => 30)
    end

    it 'keeps the backup schedule of the target, not the one from the archive' do
      Configuration.current.update('backup_schedule', { 'schedule_enabled' => true, 'schedule_time' => '03:00' })
      write_archive_with_backup_config(
        "  destination: local\n",
        extra_yaml: "backup_schedule:\n  schedule_enabled: false\n  schedule_time: '22:00'\n",
      )

      described_class.start(filename)

      expect(Configuration.load_file(Configuration.path)['backup_schedule'])
        .to eq('schedule_enabled' => true, 'schedule_time' => '03:00')
    end

    it 'drops the archive retention when the target has none configured' do
      write_archive_with_backup_config("  destination: local\n", extra_yaml: "backup_retention:\n  keep: 3\n")

      described_class.start(filename)

      expect(Configuration.load_file(Configuration.path)).not_to have_key('backup_retention')
    end

    it 'passes runtime values as positional shell args' do
      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      placeholder_index = run.index('_')
      expect(run[placeholder_index + 1, 10]).to eq(
        [
          'secret-token', filename, host_data_path, "#{host_data_path}/postgresql",
          "#{host_data_path}/influxdb", "#{host_data_path}/redis", '0',
          'postgresql influxdb dashboard senec-collector forecast-collector',
          'compose.yaml', '0'
        ],
      )
    end

    # A relative volume_path is relative to the compose project directory, so
    # the restore container has to see it as an absolute host path.
    it 'expands a relative volume_path against the host data path' do
      Configuration.current.update('postgresql', { 'volume_path' => './pgdata' })

      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      placeholder_index = run.index('_')
      expect(run[placeholder_index + 4]).to eq("#{host_data_path}/pgdata")
    end

    it 'passes the actual compose filename when the user uses compose.yml' do
      File.write(File.join(data_path, 'compose.yml'), "services: {}\n")

      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      placeholder_index = run.index('_')
      expect(run[placeholder_index + 9]).to eq('compose.yml')
    end

    it 'passes cleanup-tar flag "1" for the S3 destination so restore.sh removes the staged tar' do
      allow(BackupRepository).to receive(:s3?).and_return(true)
      # The S3 branch parses the archive from the local staging copy that
      # the Downloader would have produced — mirror that by copying the
      # fixture tar to the staging path.
      staging_path = BackupRepository::S3.staging_path(filename)
      FileUtils.mkdir_p(File.dirname(staging_path))
      FileUtils.cp(File.join(data_path, 'helios', 'backups', filename), staging_path)
      # Run the on-complete block inline so docker_run_command actually
      # fires without spawning a download thread or touching S3.
      allow(BackupRepository::S3::Downloader).to receive(:start_async) do |_filename, **_opts, &block|
        block&.call
        true
      end

      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      placeholder_index = run.index('_')
      expect(run[placeholder_index + 10]).to eq('1')
    end

    it 'passes restart-after flag "1" when every configured service has a running container' do
      allow(Orchestration::Container).to receive(:all).and_return(
        [
          mock_container('solectrus-postgresql-1', 'postgresql', running: true),
          mock_container('solectrus-influxdb-1', 'influxdb', running: true),
          mock_container('solectrus-helios-1', 'helios', running: true),
          mock_container('solectrus-dashboard-1', 'dashboard', running: true),
          mock_container('solectrus-senec-collector-1', 'senec-collector', running: true),
          mock_container('solectrus-forecast-collector-1', 'forecast-collector', running: true),
        ],
      )

      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      placeholder_index = run.index('_')
      expect(run[placeholder_index + 7]).to eq('1')
    end

    it 'does not take the paused Watchtower for a stopped service' do
      names = %w[helios postgresql influxdb watchtower]
      allow(Compose).to receive(:load).and_return(
        instance_double(Compose::File, services: instance_double(Compose::ServiceCollection, names:)),
      )
      allow(Orchestration::Container).to receive(:all).and_return(
        names.map do |name|
          mock_container("solectrus-#{name}-1", name, status: name == 'watchtower' ? 'paused' : 'running')
        end,
      )

      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      placeholder_index = run.index('_')
      expect(run[placeholder_index + 7]).to eq('1')
    end

    it 'passes restart-after flag "0" when a configured service has no container at all' do
      allow(Orchestration::Container).to receive(:all).and_return(
        [
          mock_container('solectrus-postgresql-1', 'postgresql', running: true),
          mock_container('solectrus-influxdb-1', 'influxdb', running: true),
        ],
      )

      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      placeholder_index = run.index('_')
      expect(run[placeholder_index + 7]).to eq('0')
    end

    it 'tears down via compose down -v (without helios), wipes data, starts DBs, then conditionally restarts' do
      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      script = run[run.index('-c') + 1]
      aggregate_failures do
        expect(script).to include('compose down -v --remove-orphans $SERVICES > "$STOP_LOG" 2>&1')
        expect(script).to include('rm -rf "$POSTGRES_DATA_PATH" "$INFLUXDB_DATA_PATH" "$REDIS_DATA_PATH"')
        expect(script).to include('compose up --no-build --wait -d postgresql influxdb > "$DB_START_LOG" 2>&1')
        expect(script).to include('docker compose -f "$COMPOSE_PATH"')
        expect(script).to include('--project-directory "$HOST_DATA_PATH"')
        expect(script).to include('if [ "$RESTART_AFTER" = "1" ]; then')
        expect(script).to include('compose up --no-build -d $SERVICES > "$START_LOG" 2>&1')
      end
    end

    it 'marks every restore phase via set_phase so the UI can show progress' do
      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      script = run[run.index('-c') + 1]
      aggregate_failures do
        described_class::KNOWN_PHASES.each do |phase|
          expect(script).to include("set_phase #{phase}"),
                            "expected restore.sh to mark phase #{phase}"
        end
        expect(script).to include('rm -f "$PHASE_PATH"')
      end
    end

    it 'never lists helios in the services arg passed to compose down/up' do
      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      placeholder_index = run.index('_')
      services_arg = run[placeholder_index + 8]
      expect(services_arg.split).not_to include('helios')
    end

    it 'restores InfluxDB through the local container HTTP endpoint' do
      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      script = run[run.index('-c') + 1]
      expect(script).to include('influx restore --full --host http://localhost:8086 \\')
      expect(script).to include('-t "$TOKEN" "$@" "$INFLUX_STAGED_DIR"')
      expect(script).to include('set -- --operator-token "$TOKEN"')
    end

    it 'reports PostgreSQL restore command output on failure' do
      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      script = run[run.index('-c') + 1]
      aggregate_failures do
        expect(script).to include('psql -v ON_ERROR_STOP=1 -h 127.0.0.1 -U postgres')
        expect(script).to include('POSTGRES_RESTORE_LOG="$WORK_DIR/postgresql-restore.log"')
        expect(script).to include('> "$POSTGRES_RESTORE_LOG" 2>&1')
        expect(script).to include('PostgreSQL restore failed: $(tail -n 20 "$POSTGRES_RESTORE_LOG"')
      end
    end

    it 'creates solectrus_production before importing the PostgreSQL dump' do
      described_class.start(filename)

      run = state[:open3_calls].find { |args| args[0..1] == %w[docker run] }
      script = run[run.index('-c') + 1]
      aggregate_failures do
        expect(script).to include("SELECT 1 FROM pg_database WHERE datname='solectrus_production'")
        expect(script).to include('CREATE DATABASE solectrus_production')
        expect(script.index('CREATE DATABASE solectrus_production')).to be < script.index('PostgreSQL restore failed')
      end
    end

    it 'pulls docker:cli before launching so a stale local image is refreshed' do
      described_class.start(filename)

      expect(state[:open3_calls]).to include(['docker', 'pull', described_class::IMAGE])
    end

    it 'clears previous backup and restore errors before launching' do
      FileUtils.mkdir_p(File.join(data_path, 'helios', 'runners'))
      File.write(File.join(data_path, 'helios', 'runners', 'error.txt'), 'backup failure')
      File.write(File.join(data_path, 'helios', 'runners', 'restore-error.txt'), 'restore failure')

      described_class.start(filename)

      expect(File).not_to exist(File.join(data_path, 'helios', 'runners', 'error.txt'))
      expect(File).not_to exist(File.join(data_path, 'helios', 'runners', 'restore-error.txt'))
    end

    it 'raises when a backup is already running' do
      allow(BackupRunner).to receive(:running?).and_return(true)

      expect { described_class.start(filename) }.to raise_error(described_class::Error, /backup is already/)
    end

    it 'raises when a backup is still preparing' do
      allow(BackupRunner).to receive(:preparing?).and_return(true)

      expect { described_class.start(filename) }.to raise_error(described_class::Error, /backup is already/)
    end

    it 'raises at once while an automatic update is running' do
      allow(Orchestration::UpdatePause).to receive(:update_running?).and_return(true)
      allow(Orchestration::UpdatePause).to receive(:pause!)

      expect { described_class.start(filename) }.to raise_error(described_class::Error, /update is currently running/)
      expect(Orchestration::UpdatePause).not_to have_received(:pause!)
    end

    [Orchestration::ConnectionError, Docker::Error::ServerError].each do |error|
      it "leaves a Docker that fails with #{error} to the steps that follow" do
        allow(Orchestration::UpdatePause).to receive(:update_running?).and_raise(error)

        expect { described_class.start(filename) }.not_to raise_error
      end
    end

    it 'raises when a backup has started while the pause waited for an update' do
      allow(Orchestration::UpdatePause).to receive(:pause!) do
        allow(BackupRunner).to receive(:preparing?).and_return(true)
      end

      expect { described_class.start(filename) }.to raise_error(described_class::Error, /backup is already/)
      expect(state[:open3_calls]).not_to include(array_including('docker', 'run'))
    end

    it 'turns a second restore away while the first waits for an update' do
      allow(Orchestration::UpdatePause).to receive(:pause!) do
        expect { described_class.start(filename) }.to raise_error(described_class::Error, /restore is already/)
      end

      described_class.start(filename)

      expect(Orchestration::UpdatePause).to have_received(:pause!).once
      expect(state[:open3_calls].count { |args| args[0..1] == %w[docker run] }).to eq(1)
    end

    it 'accepts a new restore after a failed one' do
      allow(BackupRunner).to receive(:running?).and_return(true, false)

      expect { described_class.start(filename) }.to raise_error(described_class::Error, /backup is already/)
      expect { described_class.start(filename) }.not_to raise_error
    end

    it 'raises when a restore is already running' do
      state[:docker_inspect_success] = true
      state[:docker_inspect_running] = true

      expect { described_class.start(filename) }.to raise_error(described_class::Error, /restore is already/)
    end

    it 'raises when the backup is unknown' do
      allow(BackupRepository).to receive(:find!).with(filename).and_raise(BackupRepository::NotFound)

      expect { described_class.start(filename) }.to raise_error(described_class::Error, /not found/)
    end

    it 'raises when the archive is missing expected content' do
      File.binwrite(
        File.join(data_path, 'helios', 'backups', filename),
        tar_archive('helios/config.yaml' => restored_config_yaml),
      )

      expect { described_class.start(filename) }.to raise_error(
        described_class::Error,
        I18n.t('backups.restorer.errors.missing_postgres'),
      )
    end

    it 'accepts archives whose entries are prefixed with ./ as produced by tar -C dir .' do
      File.binwrite(
        File.join(data_path, 'helios', 'backups', filename),
        tar_archive(
          './helios/config.yaml' => restored_config_yaml,
          './solectrus-postgresql-backup-2026-05-08.sql.gz' => 'postgres dump',
          './solectrus-influxdb-backup-2026-05-08/data.tar.gz' => 'influx backup',
        ),
      )

      expect { described_class.start(filename) }.not_to raise_error
    end

    it 'translates a docker name conflict into a friendly error' do
      state[:docker_inspect_success] = false
      state[:docker_run_output] = 'docker: container name "/helios-restore-runner" is already in use'
      state[:docker_run_success] = false

      expect { described_class.start(filename) }.to raise_error(described_class::Error, /already in progress/)
    end

    # Issue #145: volume_path is host infrastructure. A backup carries the
    # source host's paths in config.yaml; the target's paths must always win
    # so restoring across hosts (Pi → Proxmox, etc.) doesn't write data into
    # directories that don't exist or don't belong there.
    context 'when restoring across hosts with diverging volume_path values' do
      let(:backup_with_volume_paths) do
        YAML.dump(
          'postgresql' => { 'image' => 'postgres:18-alpine', 'volume_path' => '/old/source/postgres' },
          'influxdb' => { 'image' => 'influxdb:2-alpine', 'volume_path' => '/old/source/influx',
                          'token_admin' => 'tok' },
        )
      end

      before do
        File.binwrite(
          File.join(data_path, 'helios', 'backups', filename),
          tar_archive(
            'helios/config.yaml' => backup_with_volume_paths,
            'solectrus-postgresql-backup-2026-05-08.sql.gz' => 'postgres dump',
            'solectrus-influxdb-backup-2026-05-08/data.tar.gz' => 'influx backup',
          ),
        )
      end

      it "drops the backup's volume_path when the target uses the default mount" do
        described_class.start(filename)

        config = Configuration.load_file(Configuration.path)
        expect(config['postgresql']).not_to have_key('volume_path')
        expect(config['influxdb']).not_to have_key('volume_path')
      end

      it "forces the target's volume_path into the restored config when the target sets one" do
        FileUtils.mkdir_p(File.dirname(Configuration.path))
        File.write(Configuration.path, YAML.dump(
                                         'postgresql' => { 'volume_path' => '/local/target/pg' },
                                       ))

        described_class.start(filename)

        config = Configuration.load_file(Configuration.path)
        expect(config.dig('postgresql', 'volume_path')).to eq('/local/target/pg')
        expect(config['influxdb']).not_to have_key('volume_path')
      end
    end

    context 'with S3 destination' do
      let(:s3_client) { Aws::S3::Client.new(stub_responses: true, region: 'eu-central-1') }

      before do
        with_config_yaml('backup' => {
                           'destination' => 's3', 'aws_bucket' => 'my-bucket',
                           'aws_access_key_id' => 'AKIA', 'aws_secret_access_key' => 'secret',
                           'aws_region' => 'eu-central-1'
                         })
        # with_config_yaml overrides data_path; re-seed deps used by start.
        File.write(File.join(Rails.configuration.data_path, '.env'), "INFLUX_ADMIN_TOKEN=secret-token\n")
        FileUtils.mkdir_p(BackupRepository::S3.directory)
        File.binwrite(
          File.join(BackupRepository::S3.directory, filename),
          tar_archive(
            'helios/config.yaml' => restored_config_yaml,
            'solectrus-postgresql-backup-2026-05-08.sql.gz' => 'postgres dump',
            'solectrus-influxdb-backup-2026-05-08/data.tar.gz' => 'influx backup',
          ),
        )
        allow(BackupRepository).to receive(:find!).with(filename).and_return(
          Backup.new(filename:, bytes: 7, created_at: Time.zone.local(2026, 5, 8, 11, 0, 0),
                     destination: 's3', files: []),
        )
        allow(BackupRepository::S3).to receive(:client).and_return(s3_client)
        s3_client.stub_responses(:get_object, body: tar_archive(
          'helios/config.yaml' => restored_config_yaml,
          'solectrus-postgresql-backup-2026-05-08.sql.gz' => 'postgres dump',
          'solectrus-influxdb-backup-2026-05-08/data.tar.gz' => 'influx backup',
        ))
      end

      it 'hands the run to the Downloader, which kicks off the container on completion' do
        allow(BackupRepository::S3::Downloader).to receive(:start_async)

        described_class.start(filename)

        expect(BackupRepository::S3::Downloader)
          .to have_received(:start_async).with(filename, total: 7)
      end

      it 'does not start the docker container synchronously (the Downloader will)' do
        allow(BackupRepository::S3::Downloader).to receive(:start_async)

        described_class.start(filename)

        expect(state[:open3_calls].any? { |args| args[0..1] == %w[docker run] }).to be(false)
      end

      it 'still pulls the docker image up-front so the Downloader does not hit a cold cache later' do
        allow(BackupRepository::S3::Downloader).to receive(:start_async)

        described_class.start(filename)

        expect(state[:open3_calls]).to include(['docker', 'pull', described_class::IMAGE])
      end

      it 'validates the archive in the Downloader callback (after the tar has been staged)' do
        captured_block = nil
        allow(BackupRepository::S3::Downloader).to receive(:start_async) do |_, &block|
          captured_block = block
        end
        # Drop the postgres entry from the staged tar so validate_archive! raises.
        File.binwrite(
          File.join(BackupRepository::S3.directory, filename),
          tar_archive('helios/config.yaml' => restored_config_yaml),
        )

        described_class.start(filename)
        expect(captured_block).not_to be_nil

        expect { captured_block.call }.to raise_error(
          described_class::Error, I18n.t('backups.restorer.errors.missing_postgres')
        )
      end

      # Regression: a stale "no container" entry written into the
      # IN_PROGRESS_CACHE_TTL snapshot during the download would otherwise
      # outlive the Downloader's reset_state! and trick detect_completion!
      # into finishing the restore the moment the container starts.
      it 'invalidates the in-progress cache once the Downloader has launched the container' do
        captured_block = nil
        allow(BackupRepository::S3::Downloader).to receive(:start_async) do |_, &block|
          captured_block = block
        end
        # Stage the tar at the path validate_archive! reads from.
        FileUtils.cp(
          File.join(data_path, 'helios', 'backups', filename),
          BackupRepository::S3.staging_path(filename),
        )

        described_class.start(filename)
        allow(described_class).to receive(:invalidate_in_progress_cache!).and_call_original
        captured_block.call

        expect(described_class).to have_received(:invalidate_in_progress_cache!).at_least(:once)
      end
    end
  end

  describe '.in_progress' do
    it 'returns nil when no container exists' do
      state[:docker_inspect_success] = false

      expect(described_class.in_progress).to be_nil
    end

    it 'returns an InProgress with started_at and filename when running' do
      state[:docker_inspect_success] = true
      state[:docker_inspect_running] = true
      state[:docker_inspect_args] = [
        '-c', 'script-body', '_', 'token', filename, 'pg', 'influx', 'helios', 'dashboard'
      ]

      result = described_class.in_progress
      aggregate_failures do
        expect(result).to be_a(BackupRepository::InProgress)
        expect(result.filename).to eq(filename)
        expect(result.started_at).to eq(Time.zone.parse('2026-05-08T14:30:00Z'))
      end
    end

    context 'with a phase marker on disk' do
      before do
        state[:docker_inspect_success] = true
        state[:docker_inspect_running] = true
        state[:docker_inspect_args] = [
          '-c', 'script-body', '_', 'token', filename, 'pg', 'influx', 'helios', 'dashboard'
        ]
        FileUtils.mkdir_p(File.join(data_path, 'helios', 'runners'))
      end

      it 'enriches the InProgress with the current phase' do
        File.write(File.join(data_path, 'helios', 'runners', 'restore-phase.txt'), "restoring_influx\n")

        expect(described_class.in_progress.phase).to eq(:restoring_influx)
      end

      it 'ignores unknown phase names and falls back to :running' do
        File.write(File.join(data_path, 'helios', 'runners', 'restore-phase.txt'), 'something-else')

        expect(described_class.in_progress.phase).to eq(:running)
      end

      it 'tolerates a missing phase file (window before the first set_phase)' do
        expect(described_class.in_progress.phase).to eq(:running)
      end
    end
  end

  describe '.current_phase' do
    before { FileUtils.mkdir_p(File.join(data_path, 'helios', 'runners')) }

    it 'returns nil when the marker file is missing' do
      expect(described_class.current_phase).to be_nil
    end

    it 'returns the phase symbol when the marker matches the allowlist' do
      File.write(File.join(data_path, 'helios', 'runners', 'restore-phase.txt'), "extracting\n")

      expect(described_class.current_phase).to eq(:extracting)
    end

    it 'returns nil for unknown phase names' do
      File.write(File.join(data_path, 'helios', 'runners', 'restore-phase.txt'), 'bogus')

      expect(described_class.current_phase).to be_nil
    end
  end

  def stub_open3_response(args)
    case args
    in ['docker', 'pull', ^(described_class::IMAGE)]
      [state[:docker_pull_output], instance_double(Process::Status, success?: state[:docker_pull_success])]
    in ['docker', 'inspect', 'helios-restore-runner']
      docker_inspect_response
    in ['docker', 'run', *_rest]
      [state[:docker_run_output], instance_double(Process::Status, success?: state[:docker_run_success])]
    else
      raise "Unexpected Open3 call: #{args.inspect}"
    end
  end

  def docker_inspect_response
    success = state[:docker_inspect_success]
    payload = if success
                JSON.generate([{
                                'State' => {
                                  'Running' => state[:docker_inspect_running],
                                  'StartedAt' => state[:docker_inspect_started_at],
                                },
                                'Args' => state[:docker_inspect_args],
                              }])
              else
                ''
              end
    [payload, instance_double(Process::Status, success?: success)]
  end

  def write_archive_with_backup_config(backup_yaml, extra_yaml: '')
    File.binwrite(
      File.join(data_path, 'helios', 'backups', filename),
      tar_archive(
        'helios/config.yaml' => "#{restored_config_yaml}backup:\n#{backup_yaml}#{extra_yaml}",
        'solectrus-postgresql-backup-2026-05-08.sql.gz' => 'postgres dump',
        'solectrus-influxdb-backup-2026-05-08/data.tar.gz' => 'influx backup',
      ),
    )
  end

  def restored_config_yaml
    <<~YAML
      postgresql:
        image: postgres:18-alpine
        password: restored-secret
      influxdb:
        image: influxdb:2-alpine
        org: solectrus
        bucket: solectrus
        password: restored-secret
        token_admin: restored-token
        token_readwrite: restored-token
        token_write: restored-token
        token_read: restored-token
      system:
        timezone: Europe/Berlin
    YAML
  end

  def mock_container(name, service_name, running: true, status: running ? 'running' : 'exited')
    instance_double(Orchestration::Container, name:, service_name:, status:, running?: status == 'running')
  end
end
