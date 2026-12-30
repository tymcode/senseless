# Fix SenselApp (Mac app)

A double-click front end for [`fix-senselapp.sh`](../fix-senselapp.sh), for people who
don't want to use Terminal. The app contains the script and runs it, so the repair itself
is defined in one place. It includes no Sensel software.

It downloads Sensel's installer from the Internet Archive, or uses a `SenselApp0.19.32.pkg`
that you choose or drop on its window. The repaired app goes in `~/Applications`. If
Rosetta 2 is missing, the app offers to install it.

Requires macOS 13 or later.

## Building

- `scripts/build-app.sh` builds `build/Fix SenselApp.app` for this Mac. `--debug` adds the
  test commands described in `Sources/FixSenselApp/DebugCommands.swift`.
- `scripts/release.sh` builds the disk image to give to other people: signed with a
  Developer ID and notarized. `--no-notarize` tries everything except Apple's check.
- `swift scripts/make-icon.swift Resources/AppIcon.icns` redraws the icon.

The version number is in `VERSION`.
