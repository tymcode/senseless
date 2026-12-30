#!/bin/sh
# Builds Fix SenselApp to give to other people: signed with a Developer ID, notarized by Apple, in a disk image.
# The result is senselapp-fix/app/build/Fix-SenselApp-<version>.dmg.
#
#   senselapp-fix/app/scripts/release.sh [--no-notarize]
#
# Needs a Developer ID Application certificate in the keychain, and a notarization login. It uses the one saved for
# Inharmoniq (xcrun notarytool store-credentials inharmoniq …), since a login works for every app of the same team.
# RELEASE_IDENTITY and RELEASE_PROFILE choose another certificate or another saved login.
#
# --no-notarize sends nothing to Apple. Other Macs will refuse to open that disk image.
set -eu
cd "$(dirname "$0")/.."

identity=${RELEASE_IDENTITY:-Developer ID Application}
profile=${RELEASE_PROFILE:-inharmoniq}
version=$(tr -d '[:space:]' < VERSION)
notarize=yes
case "${1:-}" in
  "") ;;
  --no-notarize) notarize=no ;;
  *) echo "unknown option: $1" >&2; exit 2 ;;
esac

say() { printf '\n== %s\n' "$*"; }
fail() { echo "$*" >&2; exit 1; }

found=$(security find-identity -v -p codesigning | grep -cF "$identity" || true)
[ "$found" = 1 ] || fail "$found valid certificates match '$identity'. Set RELEASE_IDENTITY to the SHA-1 of the right one."
[ $notarize = no ] || xcrun notarytool history --keychain-profile "$profile" >/dev/null ||
  fail "The notarization login '$profile' doesn't work. See the top of this script."

say "Building $version"
scripts/build-app.sh

stage=build/release
app="$stage/Fix SenselApp.app"
dmg=build/Fix-SenselApp-$version.dmg
rm -rf "$stage" "$dmg"
mkdir -p "$stage"
ditto "build/Fix SenselApp.app" "$app"
xattr -cr "$app"

say "Signing"
codesign --force --options runtime --timestamp --sign "$identity" "$app"
codesign --verify --strict --deep "$app"

# Sends a file to Apple and waits. On a refusal, prints Apple's reasons.
submit() {
  reply=$(xcrun notarytool submit "$1" --keychain-profile "$profile" --wait 2>&1) || true
  echo "$reply" | grep -E '^ *(id|status):' | tail -2
  case $reply in
    *"status: Accepted"*) ;;
    *)
      id=$(echo "$reply" | awk '$1 == "id:" { print $2; exit }')
      if [ -n "$id" ]; then xcrun notarytool log "$id" --keychain-profile "$profile" || true; else echo "$reply"; fi
      fail "Not notarized: $1" ;;
  esac
}

# The app is notarized by itself first, so that a copy dragged out of the disk image opens offline.
if [ $notarize = yes ]; then
  say "Notarizing the app"
  ditto -c -k --keepParent "$app" build/app.zip
  submit build/app.zip
  rm build/app.zip
  xcrun stapler staple -q "$app"
fi

say "Making the disk image"
hdiutil create -quiet -volname "Fix SenselApp" -srcfolder "$stage" -fs HFS+ -format UDZO "$dmg"
codesign --timestamp --sign "$identity" "$dmg"

if [ $notarize = yes ]; then
  say "Notarizing the disk image"
  submit "$dmg"
  xcrun stapler staple -q "$dmg"
  spctl --assess --type execute --verbose=2 "$app"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
fi

say "Done"
echo "$(pwd)/$dmg"
