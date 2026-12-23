#!/usr/bin/env bash
# Builds a Debian installer from the Flutter Linux release bundle.
set -euo pipefail
umask 022

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(grep -E '^version:' "$ROOT/pubspec.yaml" | awk '{print $2}' | cut -d+ -f1)"
BUNDLE="$ROOT/build/linux/x64/release/bundle"

if [[ ! -x "$BUNDLE/telstorage" ]]; then
  echo "Missing Linux release bundle at $BUNDLE. Run 'flutter build linux --release' first." >&2
  exit 1
fi

PKG_ROOT="$ROOT/build/linux/deb_root"
rm -rf "$PKG_ROOT"
trap 'rm -rf "$PKG_ROOT"' EXIT
mkdir -p \
  "$PKG_ROOT/DEBIAN" \
  "$PKG_ROOT/usr/lib/telstorage" \
  "$PKG_ROOT/usr/bin" \
  "$PKG_ROOT/usr/share/applications" \
  "$PKG_ROOT/usr/share/icons/hicolor/512x512/apps"

cp -a "$BUNDLE/." "$PKG_ROOT/usr/lib/telstorage/"
find "$PKG_ROOT/usr" -type d -exec chmod 755 {} +
find "$PKG_ROOT/usr" -type f -exec chmod 644 {} +
chmod 755 "$PKG_ROOT" "$PKG_ROOT/usr/lib/telstorage/telstorage" "$PKG_ROOT/DEBIAN"
ln -sf /usr/lib/telstorage/telstorage "$PKG_ROOT/usr/bin/telstorage"
install -m 644 "$ROOT/packaging/linux/com.umair.telstorage.desktop" \
  "$PKG_ROOT/usr/share/applications/com.umair.telstorage.desktop"
install -m 644 "$ROOT/assets/images/logo.png" \
  "$PKG_ROOT/usr/share/icons/hicolor/512x512/apps/com.umair.telstorage.png"

INSTALLED_SIZE="$(du -sk "$PKG_ROOT" | awk '{print $1}')"
cat > "$PKG_ROOT/DEBIAN/control" <<CONTROL
Package: telstorage
Version: ${VERSION}
Section: utils
Priority: optional
Architecture: amd64
Maintainer: TelStorage <noreply@users.noreply.github.com>
Installed-Size: ${INSTALLED_SIZE}
Depends: libgtk-3-0, libsecret-1-0, liblzma5, libblkid1, libstdc++6, libmpv2 | libmpv1, libasound2t64 | libasound2, libjsoncpp25 | libjsoncpp24
Description: Telegram as Ultimate Storage - upload, browse, and manage files via Telegram Bot API.
CONTROL

mkdir -p "$ROOT/dist"
OUTPUT="$ROOT/dist/TelStorage-${VERSION}-linux-amd64.deb"
dpkg-deb --build --root-owner-group "$PKG_ROOT" "$OUTPUT" >/dev/null
echo "Built Linux installer: $OUTPUT"
