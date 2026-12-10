RSpec.describe CsvImportRunner::LogParser do
  # Canary log of an importer that names no days yet (AppLogger emits
  # bare `msg\n` without timestamp or severity prefix). If this fixture
  # stops matching the patterns, the importer's stdout format has drifted
  # and the live progress / success counter will silently break. Bump the
  # importer image deliberately and re-record this sample.
  let(:sample_log) do
    <<~LOG
      CSV importer for SOLECTRUS, Version 0.6.0, built at 2026-05-28T11:29:36.650Z
      https://github.com/solectrus/csv-importer
      Using Ruby 4.0.5 on platform aarch64-linux-musl
      Pushing to InfluxDB at http://influxdb:8086, bucket solectrus
      Using time zone Europe/Berlin
      Importing data from /data ...
      Imported /data/Statistische Daten/2025/S1234567890-week-10-2025.csv (SenecAdapter, 2006 rows)
      Imported /data/Statistische Daten/2025/S1234567890-week-11-2025.csv (SenecAdapter, 2007 rows)
      Imported /data/Statistische Daten/2025/S1234567890-week-12-2025.csv (SenecAdapter, 2005 rows)
      Imported 3 files
    LOG
  end

  describe '.progress' do
    it 'counts completed files via the per-file Imported line' do
      expect(described_class.progress(sample_log)[:done]).to eq(3)
    end

    it 'tolerates an empty log without raising' do
      expect(described_class.progress('')).to eq(done: 0)
    end

    it 'does not count the final summary line as a completed file' do
      expect(described_class.progress('Imported 3 files')).to eq(done: 0)
    end

    it 'still counts the legacy points wording' do
      legacy = 'Imported /data/foo.csv (SenecRecord, 2006 points)'

      expect(described_class.progress(legacy)[:done]).to eq(1)
    end
  end

  describe '.total_files' do
    it 'extracts the count from the final summary line' do
      expect(described_class.total_files(sample_log)).to eq(3)
    end

    it 'handles the singular variant' do
      expect(described_class.total_files('Imported 1 file')).to eq(1)
    end

    it 'returns 0 when the summary line is missing' do
      expect(described_class.total_files('whatever')).to eq(0)
    end

    it 'does not pick up the per-file Imported line as a total' do
      per_file = 'Imported /data/foo.csv (SenecAdapter, 50 rows)'

      expect(described_class.total_files(per_file)).to eq(0)
    end
  end

  describe '.covered_dates' do
    let(:log) do
      <<~LOG
        Importing data from /data ...
        Imported /data/week (1).csv (SenecAdapter, 2025-03-29..2025-03-31, 1000 rows)
        Imported /data/Tagesbericht_20250402.csv (SungrowAdapter, 2025-04-02..2025-04-02, 288 rows)
        Imported /data/header-only.csv (SenecAdapter, 0 rows)
        Imported 3 files
      LOG
    end

    it 'joins the days of every file, a file without points left out' do
      expect(described_class.covered_dates(log)).to eq(
        [Date.new(2025, 3, 29), Date.new(2025, 3, 30), Date.new(2025, 3, 31), Date.new(2025, 4, 2)],
      )
    end

    it 'counts a day that two files share once' do
      log = <<~LOG
        Imported /data/a.csv (FroniusAdapter, 2025-10-26..2025-10-27, 576 rows)
        Imported /data/b.csv (FroniusAdapter, 2025-10-27..2025-10-27, 288 rows)
        Imported 2 files
      LOG

      expect(described_class.covered_dates(log)).to eq([Date.new(2025, 10, 26), Date.new(2025, 10, 27)])
    end

    it 'gives up when the line of a file is missing' do
      expect(described_class.covered_dates(log.sub('Imported 3 files', 'Imported 4 files'))).to be_nil
    end

    it 'gives up without the final summary line' do
      expect(described_class.covered_dates(log.sub("Imported 3 files\n", ''))).to be_nil
    end

    it 'gives up for an importer that names no days' do
      expect(described_class.covered_dates(sample_log)).to be_nil
    end

    it 'names no day when no file holds a row' do
      log = <<~LOG
        Imported /data/a.csv (SenecAdapter, 0 rows)
        Imported /data/b.csv (SenecAdapter, 0 rows)
        Imported 2 files
      LOG

      expect(described_class.covered_dates(log)).to eq([])
    end
  end
end
