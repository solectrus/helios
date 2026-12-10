<!--
Release notes for the next release. Add a line in the SAME commit that makes the
change. `README.md` in this directory carries the rules for what goes in and how
to word it.

Keep every section, an empty one included.
-->

## Before the update

## New features

- **The CSV import reads Fronius Solar.web reports.** A report of detail data in steps of 5 minutes holds the readings of up to one year. Solar.web exports such reports only with a paid Premium account.

## Improvements

- **A CSV import resets only the days it holds.** SOLECTRUS keeps a total for each day. After an import, HELIOS deletes these totals only for the days in the imported files, and SOLECTRUS computes them again. This now works for every export format and for renamed files. A file with no data rows changes no total.
- **New installations start with InfluxDB 2.10 again.** InfluxDB 2.10.3 now also sets up on slower hardware, for example a Raspberry Pi 4. An installation that runs InfluxDB 2.9 shows an upgrade recommendation on the services page.
- **Traefik sends no usage data and logs fewer warnings.** HELIOS turns off the daily version check of Traefik, which also sent usage data. Traefik now rejects request paths with an encoded null character. This removes a warning from the Traefik log at startup.

## Fixes

- **The CSV import progress counts every file.** The progress bar now also reaches the end for an upload with more than 1000 files.

## Maintenance
