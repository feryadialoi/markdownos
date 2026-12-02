#!/bin/sh
# Builds MarkdownOS.app into ./build. Pass --install to copy it to ~/Applications
# and the mdos command to ~/.local/bin.
set -eu
cd "$(dirname "$0")"

# UNIVERSAL=1 builds one binary for Apple silicon and Intel (needs full Xcode; used by CI).
ARCH_FLAGS=""
[ "${UNIVERSAL:-0}" = "1" ] && ARCH_FLAGS="--arch arm64 --arch x86_64"
# shellcheck disable=SC2086
swift build -c release $ARCH_FLAGS
# shellcheck disable=SC2086
BIN_DIR="$(swift build -c release $ARCH_FLAGS --show-bin-path)"
BIN="$BIN_DIR/MarkdownOS"
APP="build/MarkdownOS.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MarkdownOS"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Layout engine source (run in JavaScriptCore) and SwiftPM resource bundles.
cp Resources/dagre.min.js "$APP/Contents/Resources/"
for b in "$BIN_DIR"/*.bundle; do
  [ -e "$b" ] && cp -R "$b" "$APP/Contents/Resources/"
done

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>MarkdownOS</string>
  <key>CFBundleDisplayName</key><string>MarkdownOS</string>
  <key>CFBundleIdentifier</key><string>dev.markdownos.app</string>
  <key>CFBundleExecutable</key><string>MarkdownOS</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION:-0.2.0}</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Markdown Document</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key>
      <array><string>net.daringfireball.markdown</string></array>
      <key>CFBundleTypeExtensions</key>
      <array><string>md</string><string>markdown</string><string>mdown</string><string>mkd</string><string>mdx</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>OpenAPI / YAML / JSON</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key>
      <array><string>public.yaml</string><string>public.json</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Folder</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key>
      <array><string>public.folder</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST
codesign --force --deep --sign - "$APP" 2>/dev/null
echo "built $APP"

if [ "${1:-}" = "--install" ]; then
  mkdir -p "$HOME/Applications" "$HOME/.local/bin"
  rm -rf "$HOME/Applications/MarkdownOS.app"
  cp -R "$APP" "$HOME/Applications/"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/MarkdownOS.app"
  install -m 755 bin/mdos "$HOME/.local/bin/mdos"
  # Terminal mode runs a copy outside the app bundle, so macOS never mistakes a running
  # terminal viewer for the app ("The application MarkdownOS is not open anymore").
  LIB="$HOME/.local/lib/markdownos"
  rm -rf "$LIB" && mkdir -p "$LIB"
  cp "$HOME/Applications/MarkdownOS.app/Contents/MacOS/MarkdownOS" "$LIB/markdownos-term"
  cp -R "$HOME/Applications/MarkdownOS.app/Contents/Resources/." "$LIB/"
  echo "installed ~/Applications/MarkdownOS.app and ~/.local/bin/mdos"
fi
