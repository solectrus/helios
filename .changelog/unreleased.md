<!--
Release notes for the next release. Add a line in the SAME commit that makes the
change. `README.md` in this directory carries the rules for what goes in and how
to word it.

Keep every section, an empty one included.
-->

## Before the update

## New features

## Improvements

## Fixes

- **New installations work again on slower hardware.** This can include a Raspberry Pi 4. A new installation starts with InfluxDB 2.9 until InfluxDB 2.10 is fixed. An installation that already runs InfluxDB 2.10 keeps it. (#751)
- **Services wait until InfluxDB is ready.** The dashboard, the collectors and a restore start only when InfluxDB accepts requests. InfluxDB takes the change over with its next restart.

## Maintenance
