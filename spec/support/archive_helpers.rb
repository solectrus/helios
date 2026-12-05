require 'rubygems/package'

# Builds the tar archives the backup specs hand to the repository adapters,
# the uploader and the restore runner. Every one of them needs the same
# in-memory tar, so it lives here rather than in each spec file.
module ArchiveHelpers
  def tar_archive(entries)
    StringIO.new.tap do |io|
      Gem::Package::TarWriter.new(io) do |tar|
        entries.each do |name, content|
          tar.add_file_simple(name, 0o644, content.bytesize) { |entry| entry.write(content) }
        end
      end
    end.string
  end

  # A tar carrying nothing but the HELIOS config — enough for every spec that
  # only cares whether the archive could be read at all.
  def config_only_tar(config = "system: {}\n")
    tar_archive('helios/config.yaml' => config)
  end

  # Writes `count` backups to the local destination and records them, oldest
  # first. Returns their filenames in that order.
  def store_backups(count)
    FileUtils.mkdir_p(BackupRepository.directory)
    Array.new(count) do |i|
      filename = "solectrus-backup-20260508-1100#{format('%02d', i)}.tar"
      File.binwrite(File.join(BackupRepository.directory, filename), config_only_tar)
      BackupRepository.record_backup!(filename)
      filename
    end
  end
end

RSpec.configure { |config| config.include ArchiveHelpers }
