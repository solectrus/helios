<!--
Release notes for the next release. Add a line in the SAME commit that makes the
change. `README.md` in this directory carries the rules for what goes in and how
to word it.

Keep every section, an empty one included.
-->

## Before the update

## New features

- **Backup retention is adjustable.** "Retention" on the Backups page sets how many backups are kept, from 3 to 30. The default stays at 5. HELIOS removes the oldest backups above this number when the setting is saved and with each new backup. Before the save removes backups, HELIOS asks for confirmation. (#774)
- **Development channel collects public power grid data.** If the dashboard runs on the Development channel, HELIOS adds the Public Data Collector with the grid data of Energy-Charts. These are the day-ahead price, the renewable share and, for Germany, the CO2 intensity. The day-ahead price is the price of the power exchange for each quarter hour. HELIOS does not start the new service. It must be started once on the Services page. If the Public Data Collector already runs, it shows "Restart required". The restart turns on the grid data. The first start downloads the history and can take several minutes. Denmark, Italy and Sweden have more than one price zone, and Cyprus and Malta have none. HELIOS leaves the grid data off in these countries. HELIOS also leaves them off if the currency is not the euro, because Energy-Charts gives all prices in euros.
- **Sensors hold the prices of a supplier.** The Sensors page has the group "Prices" if the dashboard runs on the Development channel or a price sensor exists. It holds five sensors for the electricity price and five for the feed-in price, with a price for each quarter hour. Tibber under Settings sets up an electricity price sensor for the Tibber prices when it is switched on. An installation that fetches Tibber prices already gets this sensor with the update. The sensor stays when Tibber is switched off, so the prices fetched so far stay usable.

## Improvements

- **CSV import can use the development version.** Under "Advanced options" on the import page, a switch selects the Stable or the Development version of the CSV importer for this one import. Development is only necessary if a format or a fix is not in the Stable version yet.
- **Traefik 3.8 is the new recommended version.** A new installation starts with Traefik 3.8. An installation with an older Traefik 3 shows "Upgrade recommended" on the Traefik service. The upgrade starts only when it is confirmed there.
- **A restore keeps the backup settings of this host.** Destination, automatic backup and retention stay as set on this host. The values in the restored backup no longer replace them.

## Fixes

- **Import keeps relative data folders like `./influxdb-data`.** A stack that stores its data in a folder next to `compose.yaml` keeps this folder after the import, also when its name differs from the default. The databases start with the existing data. (#774)

## Maintenance
