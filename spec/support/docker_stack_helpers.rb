# Lifecycle helpers shared by integration specs that drive a real Docker
# Compose stack rooted at a per-spec `data_path`.
module DockerStackHelpers
  # HELIOS uses one fixed Compose project, one fixed network and fixed names
  # for its runner containers. Two specs that drive a stack under these names
  # would clobber each other, and the developer's own stack as well. Every
  # parallel_tests worker therefore gets names of its own. They stay the same
  # from run to run, so a spec can clear what an interrupted run left behind.
  PROJECT_NAME = "helios-itest#{ENV.fetch('TEST_ENV_NUMBER', nil)}".freeze

  # Data paths emptied during the run. They must survive between examples (see
  # clear_data_path!), so the now-empty directories are removed once the suite
  # is over. Without this, a spec whose data path carries a random suffix
  # leaves one empty directory behind per run.
  CLEARED_PATHS = Set.new

  def isolate_docker_stack!
    stub_const('Orchestration::PROJECT_NAME', PROJECT_NAME)
    stub_const('ConfigSchema::DEFAULT_NETWORK_NAME', "#{PROJECT_NAME}_default")
    [BackupRunner, RestoreRunner, CsvImportRunner].each do |runner|
      stub_const("#{runner}::CONTAINER_NAME", "#{PROJECT_NAME}-#{runner::CONTAINER_NAME}")
    end
  end

  # Tears down the compose stack rooted at `data_path`. Idempotent — a no-op
  # when no compose file has been written yet (e.g. a clean first run).
  def compose_down!(data_path)
    return unless File.exist?(Compose.path)

    system(
      'docker', 'compose', '-f', Compose.path, '--project-directory', data_path,
      'down', '-v', '--remove-orphans',
      out: File::NULL, err: File::NULL
    )
  end

  # Empties `data_path` but keeps the directory itself and the directories
  # below `helios/`, which hold the runners' bind-mount sources. Docker Desktop
  # shares the host directory into the VM by path: once a directory that holds
  # a bind-mount source is deleted and created again, the VM keeps seeing the
  # gone one. `-v` then fails with "error while creating mount source path
  # ...: no such file or directory", and `--mount` with "bind source path does
  # not exist", even though the path exists on the host. Linux binds the path
  # directly and does not care, so this only ever failed locally, never in CI.
  # The database directories go completely, as their images initialize only
  # an empty one.
  #
  # Deleting the files succeeds wherever the bind mount maps the container's
  # files to the host user (e.g. Docker Desktop). Only when files survive or
  # a directory cannot be entered — on Linux, where database files stay
  # root-owned — fall back to emptying the directory from inside a container.
  # `cleanup_image` only needs a `find` binary.
  def clear_data_path!(data_path, cleanup_image:)
    data_path = disposable!(data_path)
    CLEARED_PATHS << data_path
    delete_files(data_path)
    return unless leftovers?(data_path)

    system(
      'docker', 'run', '--rm', '--entrypoint', 'find',
      '-v', "#{data_path}:/cleanup", cleanup_image,
      '/cleanup', '-mindepth', '1', '-delete',
      out: File::NULL, err: File::NULL
    )
    FileUtils.rm_rf(children_of(data_path))
  end

  private

  # Guards every deletion in this module. `data_path` reaches it from a spec's
  # `let`, and a spec that forgets to stub it, or stubs it too late, hands the
  # fallback to rm_rf instead. In development that fallback is `stack/`, the
  # live local stack. Only a path below `tmp/` is disposable, so anything else
  # raises.
  def disposable!(data_path)
    resolved = File.expand_path(data_path.to_s)
    scratch = File.expand_path(Rails.root.join('tmp').to_s)
    return resolved if resolved.start_with?("#{scratch}/") && resolved != scratch

    raise ArgumentError,
          "refusing to clear #{resolved.inspect}: only paths below #{scratch}/ are disposable"
  end

  def delete_files(data_path)
    children_of(data_path).each do |child|
      next FileUtils.rm_rf(child) unless File.basename(child) == 'helios' && real_directory?(child)

      FileUtils.rm_f(entries_below(child).reject { |path| real_directory?(path) })
    end
  end

  def leftovers?(data_path)
    entries_below(data_path).any? do |path|
      !real_directory?(path) || !File.readable?(path) || !File.executable?(path)
    end
  end

  def entries_below(data_path)
    Dir.glob('**/*', File::FNM_DOTMATCH, base: data_path).map { |entry| File.join(data_path, entry) }
  end

  def real_directory?(path)
    File.directory?(path) && !File.symlink?(path)
  end

  def children_of(data_path)
    return [] unless Dir.exist?(data_path)

    Dir.children(data_path).map { |child| File.join(data_path, child) }
  end
end

RSpec.configure do |config|
  config.include DockerStackHelpers

  config.before(:each, :integration) { isolate_docker_stack! }

  config.after(:suite) do
    DockerStackHelpers::CLEARED_PATHS.each { |path| FileUtils.rm_rf(path) }
  end
end
