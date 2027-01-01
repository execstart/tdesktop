#!/bin/sh
# Turns an installed (DESTDIR) Telegram Desktop into a FreeBSD package.
# usage: make-pkg.sh <stage folder> <version> <output folder>
set -eu
here=$(cd "$(dirname "$0")" && pwd)
STAGE=$(realpath "$1"); VERSION=$2; mkdir -p "$3"; OUT=$(realpath "$3")
PKG=${PKG:-pkg}
ABI=${ABI:-$($PKG config ABI)}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT

grep -v '^#' "$here/depends" | while read -r name; do
    if [ -n "${DEPS_FILE:-}" ]; then grep -F "  \"$name\": {" "$DEPS_FILE"
    else $PKG query '  "%n": {origin: "%o", version: "%v"}' "$name" | grep .
    fi || { echo "missing dependency: $name" >&2; exit 1; }
done > "$W/deps"

cat > "$W/+MANIFEST" <<EOF
name: telegram-desktop
version: "$VERSION"
origin: net-im/telegram-desktop
comment: "Telegram Desktop messaging app (unofficial build)"
desc: "Telegram Desktop, built from the official source with FreeBSD patches by https://github.com/execstart/tdesktop. Not made or supported by Telegram."
maintainer: "local@localhost"
www: "https://github.com/execstart/tdesktop"
abi: "$ABI"
prefix: /usr/local
categories: [net-im]
licenselogic: single
licenses: [GPLv3]
deps: {
$(cat "$W/deps")
}
scripts: {
  post-install: "/usr/local/bin/update-desktop-database -q > /dev/null || true"
  post-deinstall: "/usr/local/bin/update-desktop-database -q > /dev/null || true"
}
EOF
(cd "$STAGE" && find . \( -type f -o -type l \) | sed 's|^\.||' | sort) > "$W/plist"
$PKG create -M "$W/+MANIFEST" -r "$STAGE" -p "$W/plist" -o "$OUT"
ls -l "$OUT/telegram-desktop-$VERSION.pkg"
