# A HELIOS stack with PostgreSQL on an older major, for the specs in
# spec/integration/orchestration/postgresql_upgrade_*_spec.rb. They run the actual
# upgrade and rollback paths against Docker, without mocking the Docker layer.
# Slow: every example runs initdb, most of them several times.
#
# The examples are spread over several files because parallel_tests assigns
# whole files to its workers. In a single file they would run one by one.
RSpec.shared_context 'with an outdated PostgreSQL stack' do
  # A fresh path per example: Docker Desktop loses a bind mount whose source
  # directory is deleted and created again (see clear_data_path!).
  let(:data_path) { Rails.root.join("tmp/pg-upgrade-itest-#{SecureRandom.hex(4)}").to_s }
  # The oldest major still found in the field, and the interesting one: up to
  # 13 the superuser password is stored MD5-encrypted, from 14 on the image
  # demands scram-sha-256 for TCP connections. Starting any closer to the
  # target would exercise a strictly easier path.
  let(:starting_image) { 'postgres:13-alpine' }
  let(:starting_major) { 13 }

  before do
    skip_without_docker

    allow(Rails.configuration).to receive(:data_path).and_return(data_path)
    FileUtils.mkdir_p(data_path)
    write_config!
    Export::Builder.new(Configuration.current).write!
    compose_down!(data_path) # clear any leftovers from a previous interrupted run
  end

  after do
    compose_down!(data_path)
    clear_data_path!(data_path, cleanup_image: starting_image)
  end

  # Builds a known-good HELIOS configuration (a real fixture stack) pinned to
  # the older PostgreSQL major, so Export::Builder produces a valid stack.
  def write_config!
    source = Rails.root.join('spec/scenarios/import/with_ingest/snapshot/helios/config.yaml')
    data = YAML.safe_load_file(source, permitted_classes: [Date])
    data['postgresql']['image'] = starting_image

    FileUtils.mkdir_p(File.dirname(Configuration.path))
    File.write(Configuration.path, YAML.dump(data))
  end

  # Mirrors a real stack: the postgres image creates `solectrus` from
  # POSTGRES_DB and leaves it empty, while SOLECTRUS itself works in
  # `solectrus_production`. Seeding there is what makes the upgrade's own
  # table-count verification (PostgresqlUpgrade::DATABASE) meaningful — against
  # the empty `solectrus` it would compare 0 to 0 and pass no matter what.
  #
  # The CREATE runs from `postgres`, never from `solectrus`: initdb always
  # leaves `postgres` behind, whereas `solectrus` is created one step later by
  # the entrypoint, between initdb and the handover to the real server. A first
  # start interrupted in that window (the image restarts on `unless-stopped`)
  # leaves a cluster that is healthy and accepting TCP connections, logs
  # "Skipping initialization" and has no `solectrus` — the flake this avoids.
  def seed_data!
    run_sql!("CREATE DATABASE #{described_class::DATABASE}", database: 'postgres')
    run_sql!('CREATE TABLE widgets (id serial PRIMARY KEY, name text)')
    run_sql!("INSERT INTO widgets (name) VALUES ('helios')")
  end

  # Logs in the way the dashboard and the collectors do: over TCP with
  # POSTGRES_PASSWORD, against the container's own Docker address. Neither the
  # Unix socket nor 127.0.0.1 would do — the image's pg_hba.conf trusts both
  # unconditionally, so they pass even when no password works at all.
  def password_login_works?
    _stdout, _stderr, code =
      Orchestration::Runner.compose_exec(
        'postgresql', 'sh', '-c',
        'PGPASSWORD="$POSTGRES_PASSWORD" psql -h "$(hostname)" -U postgres ' \
        "-d postgres -tAc 'SELECT 1' > /dev/null"
      )
    code&.zero?
  end

  def widget_names
    stdout, stderr, code = psql('-tAc', 'SELECT name FROM widgets ORDER BY id')
    raise "querying widgets failed: #{stderr}" unless code&.zero?

    stdout.split("\n").map(&:strip)
  end

  def run_sql!(sql, database: described_class::DATABASE)
    _stdout, stderr, code = psql('-c', sql, database:)
    raise "SQL failed (#{sql}): #{stderr}" unless code&.zero?
  end

  def psql(*, database: described_class::DATABASE)
    Orchestration::Runner.compose_exec(
      'postgresql', 'psql', '-U', 'postgres', '-d', database, *
    )
  end

  # Waits until PostgreSQL truly accepts connections — not just until Docker
  # reports the container healthy.
  #
  # On a first-time start the postgres image runs a temporary bootstrap server
  # that listens on the Unix socket only (`listen_addresses=''`). The container
  # healthcheck (`pg_isready` over that socket) can flip to "healthy" against
  # the throwaway server, then the bootstrap server shuts down — so a query
  # racing it dies with "terminating connection due to administrator command".
  # A TCP probe stays negative until the real server is up, mirroring
  # Orchestration::PostgresqlUpgrade#accepting_tcp_connections?.
  def wait_until_ready!(timeout: 120)
    deadline = Time.current + timeout

    loop do
      Orchestration::Container.invalidate_cache
      container = Orchestration::Container.find('postgresql')
      return container if container&.healthy? && postgresql_accepting_tcp_connections?
      raise "PostgreSQL did not become ready within #{timeout}s" if Time.current > deadline

      sleep 1
    end
  end
end
