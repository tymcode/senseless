#!/bin/sh
# Build "Morph Designer.app" (universal: Apple Silicon + Intel) into designer/build/.
#   designer/scripts/build-app.sh [--debug]
set -eu
cd "$(dirname "$0")/.."

config=release
[ "${1:-}" = "--debug" ] && config=debug
version=0.1.0

swift build -c "$config" --arch arm64 --arch x86_64
bin=$(swift build -c "$config" --arch arm64 --arch x86_64 --show-bin-path)/MorphDesigner

app="build/Morph Designer.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Morph Designer"

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Morph Designer</string>
  <key>CFBundleDisplayName</key><string>Morph Designer</string>
  <key>CFBundleIdentifier</key><string>io.github.tymcode.senseless.MorphDesigner</string>
  <key>CFBundleExecutable</key><string>Morph Designer</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHumanReadableCopyright</key><string>MIT License. Not affiliated with Sensel, Inc.</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Morph Design</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Owner</string>
      <key>LSItemContentTypes</key><array><string>io.github.tymcode.senseless.morphdesign</string></array>
      <key>NSDocumentClass</key><string>SwiftUI.DocumentGroup</string>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Sensel Map</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>com.sensel.senselmap</string></array>
    </dict>
  </array>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>io.github.tymcode.senseless.morphdesign</string>
      <key>UTTypeDescription</key><string>Morph Design</string>
      <key>UTTypeConformsTo</key><array><string>public.json</string></array>
      <key>UTTypeTagSpecification</key>
      <dict><key>public.filename-extension</key><array><string>morphdesign</string></array></dict>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key><string>io.github.tymcode.senseless.clipboard</string>
      <key>UTTypeDescription</key><string>Morph Designer Clipboard</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key><string>io.github.tymcode.senseless.layout</string>
      <key>UTTypeDescription</key><string>senseless-mpe Layout</string>
      <key>UTTypeConformsTo</key><array><string>public.utf8-plain-text</string></array>
      <key>UTTypeTagSpecification</key>
      <dict><key>public.filename-extension</key><array><string>senselesslayout</string></array></dict>
    </dict>
  </array>
  <key>UTImportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>com.sensel.senselmap</string>
      <key>UTTypeDescription</key><string>Sensel Map</string>
      <key>UTTypeConformsTo</key><array><string>public.utf8-plain-text</string></array>
      <key>UTTypeTagSpecification</key>
      <dict><key>public.filename-extension</key><array><string>senselmap</string></array></dict>
    </dict>
  </array>
</dict>
</plist>
EOF

codesign --force --sign - "$app" >/dev/null
echo "built: $(pwd)/$app"
lipo -archs "$app/Contents/MacOS/Morph Designer"
