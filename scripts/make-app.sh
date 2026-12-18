#!/usr/bin/env bash
set -euo pipefail

cd "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/.."

resolve_version() {
  local raw="${VERSION:-}"
  if [ -z "$raw" ]; then
    raw="$(git describe --tags --abbrev=0 2>/dev/null || true)"
  fi
  raw="${raw#v}"
  if [ -z "$raw" ]; then
    raw="0.1.0"
  fi
  printf '%s' "$raw"
}

APP_VERSION="$(resolve_version)"
BUILD_NUMBER="${BUILD_NUMBER:-1}"

if swift build -c release --arch arm64 --arch x86_64; then
  BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
else
  echo "fallback: universal build failed, using swift build -c release (native arch)" >&2
  swift build -c release
  BIN_DIR="$(swift build -c release --show-bin-path)"
fi

BIN="${BIN_DIR}/ScreenDraw"
rm -rf dist/ScreenDraw.app
mkdir -p dist/ScreenDraw.app/Contents/MacOS
cp "$BIN" dist/ScreenDraw.app/Contents/MacOS/ScreenDraw
chmod +x dist/ScreenDraw.app/Contents/MacOS/ScreenDraw

cat > dist/ScreenDraw.app/Contents/Info.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>th.jtek.screendraw</string>
	<key>CFBundleName</key>
	<string>ScreenDraw</string>
	<key>CFBundleExecutable</key>
	<string>ScreenDraw</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>LSUIElement</key>
	<true/>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>CFBundleShortVersionString</key>
	<string>${APP_VERSION}</string>
	<key>CFBundleVersion</key>
	<string>${BUILD_NUMBER}</string>
	<key>NSHighResolutionCapable</key>
	<true/>
</dict>
</plist>
EOF

codesign --force --deep -s - dist/ScreenDraw.app
rm -f dist/ScreenDraw.zip
ditto -c -k --keepParent dist/ScreenDraw.app dist/ScreenDraw.zip

rm -f dist/ScreenDraw.dmg
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
ditto dist/ScreenDraw.app "$staging/ScreenDraw.app"
ln -s /Applications "$staging/Applications"
hdiutil create -volname ScreenDraw -srcfolder "$staging" -ov -format UDZO dist/ScreenDraw.dmg
