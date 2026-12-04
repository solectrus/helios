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

- **Import keeps relative data folders like `./influxdb-data`.** A stack that stores its data in a folder next to `compose.yaml` keeps this folder after the import, also when its name differs from the default. The databases start with the existing data. (#774)

## Maintenance
