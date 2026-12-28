<!--
Release notes for the next release. Add a line in the SAME commit that makes the
change. `README.md` in this directory carries the rules for what goes in and how
to word it.

Keep every section, an empty one included.
-->

## Before the update

## New features

- **Services accept extra environment variables.** The section `_unmanaged.service_env` in `config.yaml` holds them for each service. HELIOS keeps them on every update. A variable that HELIOS sets itself stays as it is.

## Improvements

- **HELIOS ensures a valid Docker image for the dashboard.** Each start installs the newest version of the selected release channel.

## Fixes

- **The support bundle masks secrets of imported services.** This covers passwords and tokens that stand directly in the definition of the service. They are masked in the configuration files and in the logs.
- **The status stays correct during automatic updates.** A service that still runs counts as running until its new version takes over.
- **Backups wait for a running update.** An import and a database upgrade wait too, and a restore asks for a new attempt later. This prevents that a service stays stopped because HELIOS interrupts its update.
- **All services start again after a restore.** This now also works with automatic updates turned on. If a service was stopped before the restore, the other services still stay stopped.

## Maintenance
