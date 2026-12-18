#!/usr/bin/env bash
# Usage: bash apply.sh /path/to/your/galla_pro_project
set -euo pipefail
P="${1:?usage: bash apply.sh /path/to/galla_pro_project}"
HERE="$(cd "$(dirname "$0")" && pwd)"
[ -f "$P/pubspec.yaml" ] || { echo "No pubspec.yaml in $P"; exit 1; }
STAMP=$(date +%Y%m%d_%H%M%S)
echo "1/5 Backing up lib/ and pubspec.yaml -> $P/_backup_$STAMP"
mkdir -p "$P/_backup_$STAMP"; cp -r "$P/lib" "$P/pubspec.yaml" "$P/_backup_$STAMP/"
echo "2/5 Replacing lib/ and pubspec.yaml"
rm -rf "$P/lib"; cp -r "$HERE/lib" "$P/lib"; cp "$HERE/pubspec.yaml" "$P/pubspec.yaml"

echo "3/5 Android: MainActivity + USE_BIOMETRIC"
MA=$(find "$P/android/app/src/main" \( -name MainActivity.kt -o -name MainActivity.java \) 2>/dev/null | head -1 || true)
if [ -n "$MA" ]; then
  sed -i 's/FlutterActivity/FlutterFragmentActivity/g' "$MA"
  echo "   patched $MA"
fi
MF="$P/android/app/src/main/AndroidManifest.xml"
if [ -f "$MF" ] && ! grep -q USE_BIOMETRIC "$MF"; then
  sed -i '0,/<application/s//<uses-permission android:name="android.permission.USE_BIOMETRIC"\/>\n    <application/' "$MF"
  echo "   added USE_BIOMETRIC"
fi

echo "4/5 iOS: NSFaceIDUsageDescription"
PL="$P/ios/Runner/Info.plist"
if [ -f "$PL" ] && ! grep -q NSFaceIDUsageDescription "$PL"; then
  sed -i '0,/<dict>/s//<dict>\n\t<key>NSFaceIDUsageDescription<\/key>\n\t<string>Unlock Galla Pro with Face ID<\/string>/' "$PL"
  echo "   added NSFaceIDUsageDescription"
fi

echo "5/5 flutter pub get + analyze"
cd "$P"; flutter pub get; flutter analyze || true
echo "Done. Now: flutter clean && flutter run   (full restart, not hot reload)"
