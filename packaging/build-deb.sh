#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Usage: $0 VERSION [OUTPUT_DIRECTORY]" >&2
    exit 2
fi

VERSION="$1"
OUTPUT_DIR="${2:-dist}"
PACKAGE_NAME="bilberry-flash-checker"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

if ! [[ "$VERSION" =~ ^[0-9][A-Za-z0-9.+:~-]*$ ]]; then
    echo "Invalid Debian package version: $VERSION" >&2
    exit 2
fi

PACKAGE_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$PACKAGE_ROOT"' EXIT

install -D -m 0755 "$SCRIPT_DIR/jetsonGetCloud.sh" \
    "$PACKAGE_ROOT/usr/bin/jetson-get-cloud"
install -D -m 0755 "$SCRIPT_DIR/consoleGetCloud.sh" \
    "$PACKAGE_ROOT/usr/bin/console-get-cloud"
install -D -m 0644 "$SCRIPT_DIR/packaging/copyright" \
    "$PACKAGE_ROOT/usr/share/doc/$PACKAGE_NAME/copyright"

mkdir -p "$PACKAGE_ROOT/DEBIAN"
cat > "$PACKAGE_ROOT/DEBIAN/control" <<EOF
Package: $PACKAGE_NAME
Version: $VERSION
Section: admin
Priority: optional
Architecture: all
Depends: bash, iproute2, iptables, iputils-ping, kea-dhcp4-server, openssh-client, procps, python3, sudo, systemd
Maintainer: Bilberry SAS <embedded@bilberry.io>
Vendor: Bilberry SAS
Homepage: https://github.com/PercevalSA/bilberry-flash-checker
Description: Bilberry Jetson and Console cloud flash checker
 Utilities to configure network access and check device activation in the cloud.
EOF

mkdir -p "$OUTPUT_DIR"
DEB_PATH="$OUTPUT_DIR/${PACKAGE_NAME}_${VERSION}_all.deb"
rm -f -- "$DEB_PATH"
dpkg-deb --build --root-owner-group "$PACKAGE_ROOT" "$DEB_PATH"
echo "Built $DEB_PATH"
