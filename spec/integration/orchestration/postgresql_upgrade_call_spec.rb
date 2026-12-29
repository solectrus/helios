require 'tmpdir'

# Real PostgreSQL major-version upgrades that succeed.
RSpec.describe Orchestration::PostgresqlUpgrade do
  include_context 'with an outdated PostgreSQL stack'

  describe '.call (real major-version upgrade)' do
    it 'migrates the database to the new major with data intact' do
      Orchestration::Runner.start('postgresql')
      container = wait_until_ready!
      expect(described_class.current_major(container)).to eq(starting_major)
      seed_data!

      expect(described_class.call).to be true

      upgraded = wait_until_ready!
      aggregate_failures do
        expect(described_class.current_major(upgraded)).to eq(described_class.target_major)
        expect(widget_names).to eq(['helios'])
        expect(Configuration.current.postgresql.image).to eq(described_class.target_image)
        expect(Dir.glob(File.join(data_path, 'postgresql-upgrade-*.sql'))).to be_empty
        # The check the other services depend on, and the one every socket-based
        # check misses: PostgreSQL 13 stores the password MD5-encrypted, 18
        # demands scram-sha-256 over TCP and cannot fall back to an MD5 secret.
        # Carrying the old hash over in the dump left a fully restored database
        # that nothing could log in to.
        expect(password_login_works?).to be(true)
        expect(stored_password_verifier).to start_with('SCRAM-SHA-256')
      end
    end

    # Reproduces the field incident: a stack imported from legacy SOLECTRUS,
    # where the database service was named `db`. After the upgrade renames it to
    # `postgresql`, the old container lingers as a crash-looping orphan unless
    # the upgrade's reconcile prunes it (--remove-orphans). Before the fix the
    # orphan survived and only a full host reboot cleaned it up.
    it 'prunes the orphan left by a former database service name' do
      Orchestration::Runner.start('postgresql')
      wait_until_ready!
      seed_data!

      start_orphan!('db')
      expect(project_service_names).to include('db')

      expect(described_class.call).to be true

      wait_until_ready!
      aggregate_failures do
        expect(project_service_names).to include('postgresql')
        expect(project_service_names).not_to include('db')
        expect(widget_names).to eq(['helios'])
      end
    end
  end

  # Starts a container that mimics a leftover from a previously named database
  # service. Created through Docker Compose (a throwaway one-service file under
  # the same project name) so it carries the full label set Compose uses for
  # orphan detection — a `docker run` container with only a subset is not
  # recognized as an orphan. Reuses the already-pulled starting_image, and
  # network_mode: none avoids creating a stray project network. `sleep` runs as
  # PID 1, which discards a signal for which no handler exists, so without
  # stop_grace_period the prune waits out the full 10 second stop timeout.
  def start_orphan!(service)
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'orphan-compose.yaml')
      File.write(file, <<~YAML)
        name: #{Orchestration::PROJECT_NAME}
        services:
          #{service}:
            image: #{starting_image}
            entrypoint: ["sleep", "300"]
            network_mode: none
            stop_grace_period: 0s
      YAML
      system(
        'docker', 'compose', '-f', file, '--project-directory', data_path,
        'up', '--no-build', '-d', service,
        out: File::NULL, err: File::NULL
      ) or raise "failed to start orphan service #{service}"
    end
  end

  def project_service_names
    format = '{{.Label "com.docker.compose.service"}}'
    `docker ps -a --filter label=com.docker.compose.project=#{Orchestration::PROJECT_NAME} --format '#{format}'`
      .split("\n").map(&:strip).reject(&:empty?)
  end

  # How the server has the superuser's password on file: "SCRAM-SHA-256$…" or
  # the bare "md5…" hash of the pre-14 majors.
  def stored_password_verifier
    stdout, stderr, code =
      psql('-tAc', "SELECT rolpassword FROM pg_authid WHERE rolname = 'postgres'",
           database: 'postgres')
    raise "reading the stored password failed: #{stderr}" unless code&.zero?

    stdout.strip
  end
end
