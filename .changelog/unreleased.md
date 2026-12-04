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

- **Imported Shelly devices keep the sign of their power.** An import inverts the power of a Shelly device only for `SHELLY_INVERT_POWER=true`, as the collector does. The update also corrects this setting for a stack that was imported before. Each sensor that reads a Shelly now has a switch for this setting. (#771)

## Maintenance
