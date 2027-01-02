<!--
Release notes for the next release. Add a line in the SAME commit that makes the
change. `README.md` in this directory carries the rules for what goes in and how
to word it.

Keep every section, an empty one included.
-->

## Before the update

- **The pvnode forecast needs a site ID.** pvnode discontinued its old interface (API v1) on December 31, 2026. To keep the forecast, create a site on pvnode.com and enter its ID in the forecast settings. The data sources page shows a notice while the ID is missing.

## New features

- **Power factors correct the SENEC wallbox.** SENEC reports the charging power too high at a low current. The house consumption is then too low. With local access, the SENEC form accepts power factors, and the dashboard shows corrected values for both. The corrected values start with this setting. Older values are missing until the SENEC Collector recalculates them. This needs version 1.2.0 of the SENEC Collector.
- **The interface is available in light colors.** HELIOS follows the light or dark setting of the device. The menu in the header offers a fixed choice, and so does the login page.
- **HELIOS uses the indigo of the SOLECTRUS dashboard.** In light colors, the logo, buttons and links have this color. The header is pale in light colors and dark in dark colors.

## Improvements

- **The logs of a service can be copied.** A button in the log window puts the lines on the clipboard. To include older lines, scroll up first.
- **The generated files can be copied.** The windows for `compose.yaml` and `.env` have the same button. The copy of `.env` contains the passwords.
- **Calmer colors make the interface easier to read.** The background is darker and less saturated, and most texts have more contrast. The status bar is green while all services run, orange for a warning and red for an error. In dark colors, options that are not selected have a clear outline.
- **On a phone, the status bar is at the bottom.** It is right above the navigation, in easy reach of the thumb.
- **All pages have a consistent look.** Headings, texts and buttons have the same size and weight everywhere, the forms included.
- **Data sources that are not in use offer the next step.** A click anywhere on the card starts the setup. For external input, the card opens the instructions.
- **The status bar restarts only the affected services.** After a change of the configuration, the button for it is directly in the bar. All other services keep running.
- **The reason for a restart is easier to see.** A warning sign marks the affected services and the status bar. The hint on the restart button names the changed settings, for example the location or the roof surfaces.
- **The hint on the update button says what happens.** HELIOS checks for an update and restarts the service.
- **The sensor list marks sensors without a value.** The unit now stands only next to a value. The form of a sensor names the unit in its title.
- **The settings page explains each setting.** A plain list shows what each entry is about.
- **The result of a backup is easier to read.** A large button downloads the backup. The finished steps are no longer listed.
- **HELIOS ensures a valid Docker image for the dashboard.** Each start installs the newest version of the selected release channel.
- **Watchtower stays on major version 1.** Watchtower is the service that installs automatic updates. It still updates itself, but no longer moves to a new major version on its own. For existing installations, the services page recommends the switch.
- **The keyboard focus is easy to see.** Links, buttons, cards and form fields all show a ring in the same color.
- **Switzerland is in the list of countries.** With this choice, the dashboard knows the country of the installation.
- **The login page is simpler.** The card holds only the password field and the button. The hint about the password stands below it. Password managers recognize the field.
- **The services page is more compact.** All services share one card. Each service shows either the start button or the stop button, depending on its state.

## Fixes

- **The support bundle masks secrets of imported services.** This covers passwords and tokens that stand directly in the definition of the service. They are masked in the configuration files and in the logs.
- **The status stays correct during automatic updates.** A service that still runs counts as running until its new version takes over.
- **Backups wait for a running update.** Imports and database upgrades wait too. A restore does not wait, but asks to try again later. This way, HELIOS does not interrupt an update and leave a service stopped.
- **All services start again after a restore.** This now also works with automatic updates turned on. If a service was stopped before the restore, the other services still stay stopped.
- **Services that run correctly keep running.** When HELIOS starts or recreates services, it first removes the ones that failed. It now leaves a service alone if the service works again after an earlier error. This also keeps automatic updates turned on.
- **A restore from S3 does not disturb the stored backups.** While HELIOS downloads a backup from S3, it does not upload the unfinished file. It also does not upload the same backup a second time.
- **Each backup appears only once in the list.** In some cases, HELIOS listed a finished backup twice and then kept fewer backups than configured. The update removes the duplicate entries. The backup files stay in place.
- **Open steps of a backup or an import show an empty circle.** Before, the circle was filled.
- **Error messages stay visible until they are closed.** Before, they disappeared after three seconds.
- **The certificate question names the real default address.** The hint now shows the domain entered before, as in webmaster@solectrus.example.com.
- **Hints in the sensor list fit on the screen of a phone.** They open below the name of the sensor.
- **In dark colors, the menu on a phone darkens the page.** This sets the menu apart from the page behind it.

## Maintenance

- Updated to Ruby 4.1
