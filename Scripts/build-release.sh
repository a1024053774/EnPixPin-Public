#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
SCRATCH=.build-app
rm -rf "$SCRATCH"
echo "== building arm64"
# Universal release needs both architectures lipo'd into one staticlib.
if [ ! -f rust/gifcore/target/release/libgifcore.a ]; then
  export PATH="$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:$PATH"
  (cd rust/gifcore && cargo build --release && cargo build --release --target x86_64-apple-darwin 2>/dev/null && \
     lipo -create target/release/libgifcore.a target/x86_64-apple-darwin/release/libgifcore.a -output target/release/libgifcore-universal.a 2>/dev/null && \
     cp target/release/libgifcore-universal.a target/release/libgifcore.a || true)
fi
swift build --scratch-path "$SCRATCH" -c release -Xswiftc -target -Xswiftc arm64-apple-macosx15.2 >/dev/null
ARM_BIN=$(swift build --scratch-path "$SCRATCH" -c release -Xswiftc -target -Xswiftc arm64-apple-macosx15.2 --show-bin-path)/EnPixPin
cp "$ARM_BIN" "$SCRATCH/EnPixPin-arm64"
echo "== building x86_64"
rm -rf "$SCRATCH/x86"
swift build --scratch-path "$SCRATCH/x86" -c release -Xswiftc -target -Xswiftc x86_64-apple-macosx15.2 >/dev/null
X86_BIN=$(swift build --scratch-path "$SCRATCH/x86" -c release -Xswiftc -target -Xswiftc x86_64-apple-macosx15.2 --show-bin-path)/EnPixPin
echo "== lipo universal"
mkdir -p "$SCRATCH/universal"
lipo -create "$SCRATCH/EnPixPin-arm64" "$X86_BIN" -output "$SCRATCH/universal/EnPixPin"
lipo -info "$SCRATCH/universal/EnPixPin"

APP=build/EnPixPin.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$SCRATCH/universal/EnPixPin" "$APP/Contents/MacOS/EnPixPin"
chmod +x "$APP/Contents/MacOS/EnPixPin"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>EnPixPin</string>
  <key>CFBundleIdentifier</key><string>app.enpixpin.EnPixPin</string>
  <key>CFBundleIconFile</key><string>EnPixPin.icns</string>
  <key>CFBundleName</key><string>EnPixPin</string>
  <key>CFBundleDisplayName</key><string>EnPixPin</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0.4</string>
  <key>CFBundleVersion</key><string>96</string>
  <key>LSMinimumSystemVersion</key><string>15.2</string>
  <key>LSUIElement</key><true/>
  <key>NSScreenCaptureUsageDescription</key><string>EnPixPin captures the screen area you select.</string>
</dict>
</plist>
PLIST
sh Scripts/build-icon.sh "$APP/Contents/Resources"
if [ "${ENPIXPIN_SIGN_LOCAL:-0}" = 1 ]; then
  bash Scripts/sign-local.sh "$APP"
else
  codesign --force --sign - "$APP" >/dev/null
fi
echo "== creating DMG"
mkdir -p build/dmg-root
rm -rf build/dmg-root/* build/EnPixPin.dmg
cp -R "$APP" build/dmg-root/
ln -s /Applications build/dmg-root/Applications
hdiutil create -volname EnPixPin -srcfolder build/dmg-root -ov -format UDZO build/EnPixPin.dmg >/dev/null
rm -rf build/dmg-root
echo "== done: build/EnPixPin.dmg"
