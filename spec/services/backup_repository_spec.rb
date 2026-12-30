require 'rubygems/package'

RSpec.describe BackupRepository do
  let(:data_path) { Dir.mktmpdir }
  let(:backups_dir) { File.join(data_path, 'helios', 'backups') }

  before do
    allow(Rails.configuration).to receive(:data_path).and_return(data_path)
    FileUtils.mkdir_p(File.join(data_path, 'helios'))
  end

  after { FileUtils.remove_entry(data_path) }

  describe '.all' do
    it 'returns Backup entries for each recorded backup, newest first' do
      record_backup('solectrus-backup-20260508-110000.tar')
      record_backup('solectrus-backup-20260508-120000.tar')

      filenames = described_class.all.map(&:filename)
      expect(filenames).to eq([
                                'solectrus-backup-20260508-120000.tar',
                                'solectrus-backup-20260508-110000.tar',
                              ])
    end

    it 'reads the file list from the archive' do
      record_backup(
        'solectrus-backup-20260508-110000.tar',
        archive: { 'helios/config.yaml' => 'system: {}' },
      )

      backup = described_class.all.first # rubocop:disable Rails/RedundantActiveRecordAllMethod
      expect(backup.files.pluck('name')).to contain_exactly('helios/config.yaml')
    end

    it 'exposes PostgreSQL and InfluxDB sizes from the archive' do
      record_backup(
        'solectrus-backup-20260508-110000.tar',
        archive: {
          'solectrus-postgresql-backup-2026-05-08.sql.gz' => 'p' * 100,
          'solectrus-influxdb-backup-2026-05-08/data.tar.gz' => 'i' * 200,
          'helios/config.yaml' => 'system: {}',
        },
      )

      backup = described_class.all.first # rubocop:disable Rails/RedundantActiveRecordAllMethod
      expect(backup.postgresql_bytes).to eq(100)
      expect(backup.influxdb_bytes).to eq(200)
    end

    it 'collapses many influx shard entries into a single aggregate row' do
      # `influx backup` writes one tarball per shard, so a multi-year database
      # produces hundreds of entries. `backups.files` must stay bounded — the
      # UI only ever surfaces three aggregates (config, postgres, influx).
      record_backup(
        'solectrus-backup-20260508-110000.tar',
        archive: {
          'helios/config.yaml' => 'system: {}',
          'solectrus-postgresql-backup-2026-05-08.sql.gz' => 'p' * 100,
          'solectrus-influxdb-backup-2026-05-08/20260508T100000Z.manifest' => 'm' * 50,
          'solectrus-influxdb-backup-2026-05-08/20260508T100000Z.bolt.gz' => 'b' * 30,
          'solectrus-influxdb-backup-2026-05-08/20260508T100000Z.sqlite.gz' => 's' * 20,
          'solectrus-influxdb-backup-2026-05-08/20260508T100000Z.1.tar.gz' => 'x' * 40,
          'solectrus-influxdb-backup-2026-05-08/20260508T100000Z.2.tar.gz' => 'y' * 60,
        },
      )

      backup = described_class.all.first # rubocop:disable Rails/RedundantActiveRecordAllMethod
      expect(backup.files).to contain_exactly(
        { 'name' => 'helios/config.yaml', 'bytes' => 10 },
        { 'name' => 'solectrus-postgresql-backup-2026-05-08.sql.gz', 'bytes' => 100 },
        { 'name' => 'solectrus-influxdb-backup-2026-05-08', 'bytes' => 200 },
      )
      expect(backup.influxdb_bytes).to eq(200)
    end

    it 'returns created_at in the active Time.zone' do
      Time.use_zone('Europe/Berlin') do
        # The filename's embedded timestamp is the backup's `created_at` and is
        # produced with Time.zone, so a 07:40 Berlin filename must surface as
        # 07:40 CEST regardless of how AR stores the underlying datetime.
        record_backup('solectrus-backup-20260701-074000.tar')

        backup = described_class.all.first # rubocop:disable Rails/RedundantActiveRecordAllMethod
        expect(backup.created_at.zone).to eq('CEST')
        expect(backup.created_at.strftime('%H:%M')).to eq('07:40')
      end
    end

    it 'never auto-imports tars dropped onto the filesystem out-of-band' do
      write_tar('solectrus-backup-20260508-110000.tar')
      File.write(File.join(backups_dir, 'solectrus-backup-20260508-120000.tar.part'), 'in-progress')
      File.write(File.join(backups_dir, 'README.txt'), 'hello')

      expect(described_class.all).to be_empty
    end
  end

  describe '.find!' do
    it 'returns a Backup for an existing recorded filename' do
      record_backup('solectrus-backup-20260508-110000.tar')

      backup = described_class.find!('solectrus-backup-20260508-110000.tar')
      expect(backup.filename).to eq('solectrus-backup-20260508-110000.tar')
    end

    it 'raises NotFound when no row exists for the filename' do
      expect do
        described_class.find!('solectrus-backup-20260508-110000.tar')
      end.to raise_error(described_class::NotFound)
    end

    it 'rejects filenames not matching the pattern' do
      expect { described_class.find!('../etc/passwd') }.to raise_error(described_class::NotFound)
    end
  end

  describe '.destroy!' do
    it 'removes the archive and the row' do
      filename = 'solectrus-backup-20260508-110000.tar'
      record_backup(filename)

      described_class.destroy!(filename)

      expect(File).not_to exist(File.join(backups_dir, filename))
      expect(Backup.where(filename: filename)).not_to exist
    end

    it 'raises NotFound for a missing backup' do
      expect do
        described_class.destroy!('solectrus-backup-20260508-110000.tar')
      end.to raise_error(described_class::NotFound)
    end

    it 'rejects filenames not matching the pattern' do
      expect { described_class.destroy!('../etc/passwd') }.to raise_error(described_class::NotFound)
    end
  end

  describe '.created_at_from' do
    it 'parses the filename timestamp in the app timezone' do
      # The filename encodes wall-clock time in the app timezone
      # (config.time_zone = Europe/Berlin in tests), and created_at_from parses
      # it back with that same Time.zone — the same in every thread.
      result = described_class.created_at_from('solectrus-backup-20260525-222658.tar')

      expected = ActiveSupport::TimeZone['Europe/Berlin'].local(2026, 5, 25, 22, 26, 58)
      expect(result).to eq(expected)
    end

    it 'returns nil for an unparseable filename' do
      expect(described_class.created_at_from('not-a-backup.txt')).to be_nil
    end

    # The pattern only checks the digit count, so an impossible date reaches
    # strptime and must not raise.
    it 'returns nil for a filename with an impossible date' do
      expect(described_class.created_at_from('solectrus-backup-20261345-996060.tar')).to be_nil
    end
  end

  describe '.read_archive' do
    it 'returns an empty archive for a file that is not there' do
      expect(described_class.read_archive(File.join(backups_dir, 'gone.tar')))
        .to eq(described_class::EMPTY_ARCHIVE)
    end

    it 'returns an empty archive for a file that is not a tar' do
      FileUtils.mkdir_p(backups_dir)
      path = File.join(backups_dir, 'broken.tar')
      File.binwrite(path, 'y' * 1024)

      expect(described_class.read_archive(path)).to eq(described_class::EMPTY_ARCHIVE)
    end

    # A backup whose config.yaml is corrupt still lists its entries; only the
    # config is dropped.
    it 'keeps the entries when the embedded config.yaml is unparseable' do
      write_tar('solectrus-backup-20260508-110000.tar', archive: { 'helios/config.yaml' => "a:\n  - b\n c\n" })

      archive = described_class.read_archive(File.join(backups_dir, 'solectrus-backup-20260508-110000.tar'))

      expect(archive.entries.map(&:name)).to eq(['helios/config.yaml'])
      expect(archive.config).to be_nil
    end
  end

  describe BackupRepository::Local do
    # The backup file can be removed between the runner finishing and the
    # record being written (a prune, a user deleting it on the host).
    it 'records nothing when the file vanished before it was read' do
      expect(described_class.record_backup!('solectrus-backup-20260508-110000.tar')).to be_nil
      expect(described_class.all).to be_empty
    end

    it 'raises NotFound when downloading a file that is not there' do
      expect do
        described_class.download('solectrus-backup-20260508-110000.tar') { |chunk| chunk }
      end.to raise_error(BackupRepository::NotFound)
    end
  end

  describe '.prune!' do
    it 'keeps the five newest backups by default (called after a fresh add)' do
      store_backups(6)

      described_class.prune!

      expect(described_class.all.map(&:filename)).to eq(%w[
                                                          solectrus-backup-20260508-110005.tar
                                                          solectrus-backup-20260508-110004.tar
                                                          solectrus-backup-20260508-110003.tar
                                                          solectrus-backup-20260508-110002.tar
                                                          solectrus-backup-20260508-110001.tar
                                                        ])
      expect(Dir.children(backups_dir).size).to eq(5)
    end

    it 'keeps the configured number of backups' do
      configure_retention('3')
      store_backups(6)

      described_class.prune!

      expect(described_class.all.map(&:filename)).to eq(%w[
                                                          solectrus-backup-20260508-110005.tar
                                                          solectrus-backup-20260508-110004.tar
                                                          solectrus-backup-20260508-110003.tar
                                                        ])
    end
  end

  describe '.detect_completion!' do
    # Several polls of the backups page arrive at once when a run finishes.
    it 'processes a finished backup once when two requests detect it' do
      allow(BackupRunner).to receive(:in_progress)
      allow(RestoreRunner).to receive(:in_progress)
      allow(BackupRepository::Local).to receive(:record_backup!).and_wrap_original do |original, *args|
        sleep 0.1
        original.call(*args)
      end
      filename = 'solectrus-backup-20260508-110000.tar'
      write_tar(filename)
      described_class.mark_pending!(filename)

      Array.new(2) { Thread.new { described_class.detect_completion! } }.each(&:join) # rubocop:disable ThreadSafety/NewThread

      expect(BackupRepository::Local).to have_received(:record_backup!).once
      expect(described_class.all.map(&:filename)).to eq([filename])
    end
  end

  describe '.retention_count' do
    it 'reads the configured number of backups' do
      configure_retention('20')

      expect(described_class.retention_count).to eq(20)
    end

    it 'falls back to the default for a missing value' do
      configure_retention(nil)

      expect(described_class.retention_count).to eq(BackupRepository::DEFAULT_RETENTION_COUNT)
    end

    it 'clamps a value outside the offered range into it' do
      configure_retention(1)
      expect(described_class.retention_count).to eq(3)

      configure_retention(1000)
      expect(described_class.retention_count).to eq(30)
    end
  end

  describe 'image versions' do
    it 'reads the InfluxDB and PostgreSQL images from the archived config.yaml' do
      record_backup(
        'solectrus-backup-20260508-110000.tar',
        archive: {
          'helios/config.yaml' => "influxdb:\n  image: influxdb:2.6-alpine\npostgresql:\n  image: postgres:13-alpine\n",
        },
      )

      backup = described_class.find!('solectrus-backup-20260508-110000.tar')
      expect(backup.influxdb_image).to eq('influxdb:2.6-alpine')
      expect(backup.postgresql_image).to eq('postgres:13-alpine')
    end

    it 'is nil when config.yaml carries no image' do
      record_backup('solectrus-backup-20260508-110000.tar')

      backup = described_class.find!('solectrus-backup-20260508-110000.tar')
      expect(backup.influxdb_image).to be_nil
      expect(backup.postgresql_image).to be_nil
    end
  end

  describe '.error_message' do
    it 'returns nil when no error was recorded' do
      expect(described_class.error_message).to be_nil
    end

    it 'returns the message captured for the backup runner' do
      RunnerLog.record_error!(:backup, 'Disk full')

      expect(described_class.error_message).to eq('Disk full')
    end

    it 'returns the message captured for the restore runner when asked' do
      RunnerLog.record_error!(:restore, 'Restore aborted')

      expect(described_class.error_message(RestoreRunner::ERROR_FILENAME)).to eq('Restore aborted')
    end
  end

  describe '.clear_error!' do
    it 'removes error.txt and clears the RunnerLog row' do
      RunnerLog.record_error!(:backup, 'oops')
      runners_dir = File.join(data_path, 'helios', 'runners')
      FileUtils.mkdir_p(runners_dir)
      path = File.join(runners_dir, 'error.txt')
      File.write(path, 'oops')

      described_class.clear_error!

      expect(File).not_to exist(path)
      expect(described_class.error_message).to be_nil
    end

    it 'is a no-op when no error exists' do
      expect { described_class.clear_error! }.not_to raise_error
    end
  end

  describe 'destination switching' do
    it 'preserves Backup rows when the destination changes' do
      record_backup('solectrus-backup-20260508-110000.tar')

      switch_destination('external', external_path: '/mnt/x')

      expect(described_class.all).to be_empty
      expect(Backup.where(destination: 'local').count).to eq(1)
    end

    it 'reveals the local list again when the destination is switched back' do
      record_backup('solectrus-backup-20260508-110000.tar')
      switch_destination('external', external_path: '/mnt/x')
      expect(described_class.all).to be_empty

      switch_destination('local')
      expect(described_class.all.map(&:filename)).to contain_exactly('solectrus-backup-20260508-110000.tar')
    end
  end

  describe '.storage' do
    it 'returns the local adapter when destination is unset' do
      expect(described_class.storage).to eq(BackupRepository::Local)
    end

    it 'returns the local adapter when destination is explicitly "local"' do
      with_config_yaml('backup' => { 'destination' => 'local' })
      expect(described_class.storage).to eq(BackupRepository::Local)
    end

    it 'returns the external adapter when destination is "external"' do
      with_config_yaml('backup' => { 'destination' => 'external', 'external_path' => '/mnt/backups' })
      expect(described_class.storage).to eq(BackupRepository::External)
    end

    it 'returns the S3 adapter when destination is "s3"' do
      with_config_yaml('backup' => { 'destination' => 's3', 'aws_bucket' => 'b',
                                     'aws_access_key_id' => 'k', 'aws_secret_access_key' => 's',
                                     'aws_region' => 'eu-central-1' })
      expect(described_class.storage).to eq(BackupRepository::S3)
    end
  end

  describe '.s3?, .remote?' do
    it 'classifies local as neither s3 nor remote' do
      with_config_yaml('backup' => { 'destination' => 'local' })
      expect([described_class.s3?, described_class.remote?]).to eq([false, false])
    end

    it 'flags external as remote but not s3' do
      with_config_yaml('backup' => { 'destination' => 'external', 'external_path' => '/mnt/x' })
      expect([described_class.s3?, described_class.remote?]).to eq([false, true])
    end

    it 'flags s3 as both' do
      with_config_yaml('backup' => { 'destination' => 's3', 'aws_bucket' => 'b',
                                     'aws_access_key_id' => 'k', 'aws_secret_access_key' => 's', 'aws_region' => 'eu' })
      expect([described_class.s3?, described_class.remote?]).to eq([true, true])
    end
  end

  # Drops a tar on disk *and* records the matching Backup row via the
  # production code path, so the spec exercises the same insert that
  # detect_completion! triggers in production.
  def record_backup(filename, archive: { 'helios/config.yaml' => 'system: {}' })
    write_tar(filename, archive: archive)
    described_class.record_backup!(filename)
  end

  def write_tar(filename, archive: { 'helios/config.yaml' => 'system: {}' })
    FileUtils.mkdir_p(backups_dir)
    File.binwrite(File.join(backups_dir, filename), tar_archive(archive))
  end

  # Writes a minimal config.yaml at the existing data_path and clears the
  # Configuration cache so the new destination is observable immediately —
  # the alternative (`with_config_yaml`) swaps data_path to a fresh tmpdir,
  # which would orphan the recorded backups under the old path.
  def switch_destination(destination, **fields)
    write_config('backup' => { 'destination' => destination, **fields.transform_keys(&:to_s) })
  end

  def configure_retention(count)
    write_config('backup_retention' => { 'keep' => count })
  end

  def write_config(sections)
    FileUtils.mkdir_p(File.join(data_path, 'helios'))
    File.write(Configuration.path, YAML.dump(sections))
    Current.reset
  end
end
