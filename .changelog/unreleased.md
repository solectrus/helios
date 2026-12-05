<!--
Release notes for the next release. Add a line in the SAME commit that makes the
change. `README.md` in this directory carries the rules for what goes in and how
to word it.

Keep every section, an empty one included.
-->

## Before the update

## New features

- **Backup retention is adjustable.** "Retention" on the Backups page sets how many backups are kept, from 3 to 30. The default stays at 5. HELIOS removes the oldest backups above this number when the setting is saved and with each new backup. Before the save removes backups, HELIOS asks for confirmation. (#774)

## Improvements

- **A restore keeps the backup settings of this host.** Destination, automatic backup and retention stay as set on this host. The values in the restored backup no longer replace them.

## Fixes

- **Import keeps relative data folders like `./influxdb-data`.** A stack that stores its data in a folder next to `compose.yaml` keeps this folder after the import, also when its name differs from the default. The databases start with the existing data. (#774)

## Maintenance
