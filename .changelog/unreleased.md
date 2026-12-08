<!--
Release notes for the next release. Add a line in the SAME commit that makes the
change. `README.md` in this directory carries the rules for what goes in and how
to word it.

Keep every section, an empty one included.
-->

## Before the update

## New features

## Improvements

- **Traefik sends no usage data and logs fewer warnings.** HELIOS turns off the daily version check of Traefik, which also sent usage data. Traefik now rejects request paths with an encoded null character. This removes a warning from the Traefik log at startup.

## Fixes

## Maintenance
