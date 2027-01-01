#!/usr/bin/env bash
# Builds Rustail-Remote.exe and rustail-remote.deb on Linux. Needs Go and dpkg-deb.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=1.1.0
export CGO_ENABLED=0 GOARCH=amd64
FLAGS=(-trimpath -buildvcs=false)
go test .

GOOS='' go run github.com/tc-hib/go-winres@v0.3.3 simply --arch amd64 --icon icon.png --manifest gui \
  --product-name "Rustail Remote" --file-description "Rustail Remote" --product-version $VERSION --file-version $VERSION
GOOS=windows go build "${FLAGS[@]}" -ldflags '-s -w -H windowsgui' -o Rustail-Remote.exe .
rm -f rsrc_windows_amd64.syso

PKG=$(mktemp -d)
trap 'rm -rf "$PKG"' EXIT
chmod 755 "$PKG"
GOOS=linux go build "${FLAGS[@]}" -ldflags '-s -w' -o "$PKG/usr/bin/rustail-remote" .
install -Dm755 install.sh "$PKG/usr/lib/rustail-remote/install.sh"
install -Dm644 icon.svg "$PKG/usr/share/icons/hicolor/scalable/apps/rustail-remote.svg"
mkdir -p "$PKG"/{DEBIAN,usr/share/applications,usr/share/polkit-1/actions}
cat > "$PKG/usr/share/applications/rustail-remote.desktop" <<END
[Desktop Entry]
Type=Application
Name=Rustail Remote
Comment=Set up and open your remote computers
Exec=rustail-remote
Icon=rustail-remote
Categories=Network;RemoteAccess;
END
cat > "$PKG/usr/share/polkit-1/actions/rustail-remote.policy" <<END
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN" "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
<policyconfig>
  <action id="rustail-remote.setup">
    <message>Rustail Remote needs permission to change this computer</message>
    <icon_name>rustail-remote</icon_name>
    <defaults><allow_any>auth_admin</allow_any><allow_inactive>auth_admin</allow_inactive><allow_active>auth_admin</allow_active></defaults>
    <annotate key="org.freedesktop.policykit.exec.path">/usr/lib/rustail-remote/install.sh</annotate>
  </action>
</policyconfig>
END
cat > "$PKG/DEBIAN/control" <<END
Package: rustail-remote
Version: $VERSION
Architecture: amd64
Maintainer: Ezpayplus1 <Ezpayplus1@users.noreply.github.com>
Depends: pkexec | policykit-1, curl, xdg-utils
Section: net
Priority: optional
Homepage: https://github.com/Ezpayplus1/rustail-remote
Description: Set up and open your remote computers from a local web page
 Installs and configures RustDesk, Tailscale, Moonlight and SSH.
END
chmod -R go-w "$PKG"
dpkg-deb --root-owner-group --build "$PKG" rustail-remote.deb
sha256sum Rustail-Remote.exe rustail-remote.deb
