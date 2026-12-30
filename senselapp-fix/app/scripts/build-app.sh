#!/bin/sh
# Build "Fix SenselApp.app" (universal: Apple Silicon + Intel) into senselapp-fix/app/build/, signed ad hoc.
#   senselapp-fix/app/scripts/build-app.sh [--debug]
# To make the disk image for other people, use release.sh.
set -eu
cd "$(dirname "$0")/.."

config=release
[ "${1:-}" = "--debug" ] && config=debug
version=$(tr -d '[:space:]' < VERSION)

swift build -c "$config" --arch arm64 --arch x86_64
bin=$(swift build -c "$config" --arch arm64 --arch x86_64 --show-bin-path)/FixSenselApp

app="build/Fix SenselApp.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Fix SenselApp"
cp ../fix-senselapp.sh Resources/AppIcon.icns "$app/Contents/Resources/"

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Fix SenselApp</string>
  <key>CFBundleDisplayName</key><string>Fix SenselApp</string>
  <key>CFBundleIdentifier</key><string>io.github.tymcode.senselapp-fix</string>
  <key>CFBundleExecutable</key><string>Fix SenselApp</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHumanReadableCopyright</key><string>MIT License. Not affiliated with Sensel, Inc.</string>
</dict>
</plist>
EOF

codesign --force --sign - "$app"
echo "built: $(pwd)/$app"
lipo -archs "$app/Contents/MacOS/Fix SenselApp"
