#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
CONFIGURATION=${CONFIGURATION:-release}
SCRATCH=.build-app
# Universal release needs both architectures lipo'd into one staticlib.
if [ ! -f rust/gifcore/target/release/libgifcore.a ]; then
  export PATH="$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:$PATH"
  (cd rust/gifcore && cargo build --release && cargo build --release --target x86_64-apple-darwin 2>/dev/null && \
     lipo -create target/release/libgifcore.a target/x86_64-apple-darwin/release/libgifcore.a -output target/release/libgifcore-universal.a 2>/dev/null && \
     cp target/release/libgifcore-universal.a target/release/libgifcore.a || true)
fi
swift build --scratch-path "$SCRATCH" -c "$CONFIGURATION" -Xswiftc -target -Xswiftc arm64-apple-macosx15.2
BIN_DIR=$(swift build --scratch-path "$SCRATCH" -c "$CONFIGURATION" -Xswiftc -target -Xswiftc arm64-apple-macosx15.2 --show-bin-path)
APP=build/EnPixPin.app
EXPECTED_INFO=build/EnPixPin.expected-Info.plist
mkdir -p build
cat > "$EXPECTED_INFO" <<'PLIST'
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
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/EnPixPin" "$APP/Contents/MacOS/EnPixPin"
cp "$EXPECTED_INFO" "$APP/Contents/Info.plist"
chmod +x "$APP/Contents/MacOS/EnPixPin"
sh Scripts/build-icon.sh "$APP/Contents/Resources"
if [ "${ENPIXPIN_SIGN_LOCAL:-0}" = 1 ]; then
  bash Scripts/sign-local.sh "$APP"
else
  codesign --force --sign - "$APP" >/dev/null
fi
printf '%s\n' "$APP"
