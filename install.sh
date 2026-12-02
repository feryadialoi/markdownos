#!/bin/sh
# Installs the latest MarkdownOS release: the app into ~/Applications and the mdos
# command into ~/.local/bin. Downloads prebuilt files; nothing is cloned or compiled.
#
#   curl -fsSL https://raw.githubusercontent.com/feryadialoi/markdownos/main/install.sh | sh
#
# Options (environment): MDOS_VERSION=build-12 to pin a release,
# MDOS_APP_DIR and MDOS_BIN_DIR to change where things go.
set -eu

REPO="feryadialoi/markdownos"
APP_DIR="${MDOS_APP_DIR:-$HOME/Applications}"
BIN_DIR="${MDOS_BIN_DIR:-$HOME/.local/bin}"

say() { printf '%s\n' "$*"; }
die() { printf 'mdos install: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || die "MarkdownOS is a macOS app"
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 14 ] || die "macOS 14 or later is required (found $(sw_vers -productVersion))"
for tool in curl ditto shasum; do command -v "$tool" >/dev/null 2>&1 || die "$tool is required"; done

if [ -n "${MDOS_VERSION:-}" ]; then
  api="https://api.github.com/repos/$REPO/releases/tags/$MDOS_VERSION"
else
  api="https://api.github.com/repos/$REPO/releases/latest"
fi
tag="$(curl -fsSL "$api" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -n 1)"
[ -n "$tag" ] || die "could not find a release of $REPO"
base="https://github.com/$REPO/releases/download/$tag"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT INT TERM

say "Downloading MarkdownOS $tag"
for f in MarkdownOS.zip mdos SHA256SUMS; do
  curl -fsSL "$base/$f" -o "$tmp/$f" || die "download failed: $f"
done
(cd "$tmp" && shasum -a 256 -c SHA256SUMS >/dev/null) || die "checksum mismatch, aborting"

ditto -x -k "$tmp/MarkdownOS.zip" "$tmp/app"
[ -d "$tmp/app/MarkdownOS.app" ] || die "archive does not contain MarkdownOS.app"

mkdir -p "$APP_DIR" "$BIN_DIR"
if pgrep -x MarkdownOS >/dev/null 2>&1; then
  osascript -e 'quit app "MarkdownOS"' >/dev/null 2>&1 || true
  sleep 1
fi
rm -rf "$APP_DIR/MarkdownOS.app"
ditto "$tmp/app/MarkdownOS.app" "$APP_DIR/MarkdownOS.app"
xattr -dr com.apple.quarantine "$APP_DIR/MarkdownOS.app" 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "$APP_DIR/MarkdownOS.app" >/dev/null 2>&1 || true
install -m 755 "$tmp/mdos" "$BIN_DIR/mdos"
# Terminal mode runs a copy outside the app bundle (see bin/mdos).
LIB_DIR="${MDOS_LIB_DIR:-$HOME/.local/lib/markdownos}"
rm -rf "$LIB_DIR" && mkdir -p "$LIB_DIR"
cp "$APP_DIR/MarkdownOS.app/Contents/MacOS/MarkdownOS" "$LIB_DIR/markdownos-term"
cp -R "$APP_DIR/MarkdownOS.app/Contents/Resources/." "$LIB_DIR/"

say "Installed $APP_DIR/MarkdownOS.app and $BIN_DIR/mdos ($tag)"
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) say "Add $BIN_DIR to your PATH to use mdos, for example: echo 'export PATH=\"$BIN_DIR:\$PATH\"' >> ~/.zshrc" ;;
esac
say "Try: mdos README.md   or   mdos --term README.md"
