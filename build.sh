#!/bin/zsh
# Compile Murmure.app et l'installe dans ~/Applications.
set -euo pipefail
cd "${0:A:h}"

BUILD=build
APP="$BUILD/Murmure.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -parse-as-library -swift-version 5 \
  -target arm64-apple-macosx14.0 \
  Sources/*.swift -o "$APP/Contents/MacOS/Murmure"

cp Info.plist "$APP/Contents/Info.plist"
cp Sources/vad.py "$APP/Contents/Resources/vad.py"
# Dossiers de langue : macOS localise les menus système (Édition, Fenêtre…) d'après eux.
mkdir -p "$APP/Contents/Resources/en.lproj" "$APP/Contents/Resources/fr.lproj"

if [[ ! -f "$BUILD/AppIcon.icns" ]]; then
  swift make_icon.swift "$BUILD/AppIcon.iconset"
  iconutil -c icns "$BUILD/AppIcon.iconset" -o "$BUILD/AppIcon.icns"
fi
cp "$BUILD/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"

mkdir -p ~/Applications
rm -rf ~/Applications/Murmure.app
cp -R "$APP" ~/Applications/
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f ~/Applications/Murmure.app
echo "Installé : ~/Applications/Murmure.app"
