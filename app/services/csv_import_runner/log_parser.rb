class CsvImportRunner
  # Parses the csv-importer's stdout to drive the progress and success UI
  # and to scope the summaries reset to the imported days.
  #
  # IMPORTANT: This couples HELIOS to the importer's log format. The
  # importer's AppLogger emits bare `msg\n` without timestamp or severity
  # prefix, and each file produces one log line:
  #
  #   Imported /data/<path> (<Adapter>, <first>..<last>, <N> rows)
  #
  # The patterns below match these literal substrings printed by
  # csv-importer (see https://github.com/solectrus/csv-importer/blob/main/app/import.rb):
  #
  #   - `Imported <path> (<Adapter>, <first>..<last>, <N> rows)` (per file)
  #     → FILE_PATTERN; counted to derive "N files done" while running.
  #       The trailing `, <N> rows)` is what disambiguates it from the
  #       final summary line below. The days are the first and the last
  #       local day of the file's points. A file without a point (header
  #       row only, or every column in SENEC_IGNORE) leaves them out.
  #       Every file of the total logs this line, so their number tells
  #       whether the log holds the line of each file. Older importer
  #       versions name no days at all and wrote `points` instead of
  #       `rows`, so both nouns are accepted.
  #
  #   - `Imported <N> files` (the run's final summary, on its own line)
  #     → TOTAL_PATTERN captures the total for the success card
  #
  # If the importer changes any of these strings, the live progress /
  # success counter silently degrades to "0 / no count" and the summaries
  # reset falls back to filenames or a full TRUNCATE — functionally
  # harmless, but the user loses the feedback. A canary spec under
  # spec/services/csv_import_runner/log_parser_spec.rb pins the patterns;
  # bump the importer image with care and re-run that spec when updating.
  module LogParser
    TOTAL_PATTERN = /Imported (?<count>\d+) files?\b/
    DAY = /\d{4}-\d{2}-\d{2}/
    private_constant :DAY
    FILE_PATTERN = /^Imported .+ \(\w+(?:, (?<first>#{DAY})\.\.(?<last>#{DAY}))?, (?<rows>\d+) (?:rows|points)\)$/

    module_function

    # Live snapshot for the progress UI. Returns `{ done: Integer }`.
    def progress(log)
      { done: log.scan(FILE_PATTERN).size }
    end

    # Total file count from the final summary line. Returns 0 when the
    # log does not contain a summary (interrupted run, unexpected log
    # format).
    def total_files(log)
      log[TOTAL_PATTERN, :count].to_i
    end

    # The days the imported points fall on, as a sorted Array<Date>, empty
    # when every file holds no row. Nil when the log cannot tell them: a
    # line of a file is missing (the log was cut), or no line names its
    # days although a file holds rows (an older importer).
    def covered_dates(log)
      files = log.scan(FILE_PATTERN)
      return nil unless files.size == total_files(log)

      spans = files.filter_map { |first, last, _rows| (Date.iso8601(first)..Date.iso8601(last)) if first }
      return nil if spans.empty? && files.any? { |_first, _last, rows| rows.to_i.positive? }

      spans.flat_map(&:to_a).uniq.sort
    end
  end
end
