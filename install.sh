#!/usr/bin/env bash
# Sets up remote access, game streaming and SSH on macOS and Linux. Run: bash install.sh, then choose from the menu.
# The Rustail Remote app runs it as root without the menu: install.sh ACTION [MODE VPN SSH]
set -euo pipefail

RD_VERSION=1.5.5
RD_URL=https://github.com/rustdesk/rustdesk/releases/download/$RD_VERSION
TS_MAC_VERSION=1.106.7
TS_MAC_SHA=f780fb344d96867fea5ba880237c632748454b100d13ac0fe8785d7fedb6859d
PORT=21118
SETUP_FILE=/etc/rustail-remote   # "MODE VPN" of the last setup, for the app to read
ADMIN_URL=https://login.tailscale.com/admin/machines
ML_URL=https://github.com/moonlight-stream/moonlight-qt/releases/download/v6.2.0
TAILNET=100.64.0.0/10,fd7a:115c:a1e0::/48   # Tailscale IP ranges

say()  { printf '\n==> %s\n' "$*"; }
warn() { printf '\n[!] %s\n' "$*" >&2; }
die()  { printf '\n[Error] %s\n' "$*" >&2; exit 1; }
root() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi; }

# ask "QUESTION" "CHOICE1 CHOICE2": repeats until it gets a listed choice, then stores it in ANSWER
ask() {
  local choice
  while read -r -p "$1" ANSWER; do
    for choice in $2; do if [ "$ANSWER" = "$choice" ]; then return; fi; done
  done
  die "Nothing chosen"
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# fetch URL SHA256 FILE
fetch() {
  curl -fL --retry 3 --proto '=https' -o "$3" "$1" || die "Download failed: $1"
  local sum
  if command -v sha256sum >/dev/null; then sum=$(sha256sum "$3"); else sum=$(shasum -a 256 "$3"); fi
  [ "${sum%% *}" = "$2" ] || die "Checksum mismatch, not installing this file: $1"
}

# linux_install PACKAGE: a package name, or a deb/rpm file whose checksum was already verified
linux_install() {
  case $kind in
    deb)  root apt-get -o DPkg::Lock::Timeout=300 update || warn "apt update had a problem, trying the install anyway"; root apt-get -o DPkg::Lock::Timeout=300 install -y "$1" ;;
    rpm)  root dnf install -y "$1" ;;
    suse) root zypper --non-interactive install --allow-unsigned-rpm "$1" ;;
    arch) root pacman -S --needed --noconfirm "$1" ;;
  esac
}

linux_kind() {
  if   command -v apt-get >/dev/null; then kind=deb
  elif command -v zypper  >/dev/null; then kind=suse
  elif command -v dnf     >/dev/null; then kind=rpm
  elif command -v pacman  >/dev/null; then kind=arch
  else die "Unknown package manager on this Linux"; fi
}

# linux_remove [wipe]: removes RustDesk, and with wipe also its settings, passwords and saved computers
linux_remove() {
  say "Removing RustDesk"
  root rm -f "$SETUP_FILE"
  if command -v rustdesk >/dev/null; then
    case $kind in
      deb)  root apt-get -o DPkg::Lock::Timeout=300 purge -y rustdesk ;;
      rpm)  root dnf remove -y rustdesk ;;
      suse) root zypper --non-interactive remove rustdesk ;;
      arch) root pacman -R --noconfirm rustdesk ;;
    esac
  fi
  if [ "${1:-}" = wipe ]; then
    local home
    home=$(getent passwd "${PKEXEC_UID:-$(id -u)}" | cut -d: -f6)
    [ -n "$home" ] || die "Could not find the home folder"
    root rm -rf /root/.config/rustdesk "$home/.config/rustdesk"
  fi
}

linux_ssh() {
  if ! command -v sshd >/dev/null && [ ! -x /usr/sbin/sshd ]; then
    if [ "$kind" = arch ]; then linux_install openssh; else linux_install openssh-server; fi
  fi
  if [ "$kind" = deb ]; then root systemctl enable --now ssh; else root systemctl enable --now sshd; fi
}

mac_ssh() {
  sudo systemsetup -setremotelogin on >/dev/null 2>&1 || true
  if ! listening 22; then
    say "Open System Settings > General > Sharing and turn on Remote Login (this continues by itself)"
    until listening 22; do sleep 2; done
  fi
}

linux_apps() {
  command -v systemctl >/dev/null || die "Only Linux with systemd is supported"
  command -v curl >/dev/null || die "Install curl first"

  if [ "$VPN" = 1 ] && ! command -v tailscale >/dev/null; then
    say "Installing Tailscale"
    curl -fsSL --proto '=https' -o "$TMP/tailscale.sh" https://tailscale.com/install.sh || die "Could not download Tailscale"
    sh "$TMP/tailscale.sh"
  fi

  linux_kind
  if [ "$ACTION" = reinstall ] || ! command -v rustdesk >/dev/null; then
    say "Installing RustDesk $RD_VERSION"
    local file sha
    case "$kind-$(uname -m)" in
      deb-x86_64)   file=x86_64.deb          sha=351ad84e10042e061170287ef5332c9fd8d2c8a41596441ea1fefbc452f4f26f ;;
      deb-aarch64)  file=aarch64.deb         sha=3d9e5f106b7844a306f6b7041075c47510693b62b3aff3b37d69edb99e5d2520 ;;
      rpm-x86_64)   file=0.x86_64.rpm        sha=0173b9749837c4a8cd6cf76de70788702d190189fbbb14b88cdcaf9ab3a5ca0e ;;
      rpm-aarch64)  file=0.aarch64.rpm       sha=f2795deb6851b77a5df725252b938e71d3fed99d381772a8ddc0c56151acebb1 ;;
      suse-x86_64)  file=0.x86_64-suse.rpm   sha=03f6b2d30f81b32af8fa905f79f3d09551d3e93a0796ba6b93790a3034ce8c36 ;;
      suse-aarch64) file=0.aarch64-suse.rpm  sha=5b969c0ac5f5bb86e039df7a401b685a3d31a6eddfa07527b9749370ff9c1ede ;;
      arch-x86_64)  file=0-x86_64.pkg.tar.zst sha=f77ae8e958b41cc395b74c5f64536761e961cb19c421642fae3fd443045a3501 ;;
      *) die "RustDesk has no installer for $(uname -m) on this system" ;;
    esac
    local pkg="$TMP/rustdesk-$RD_VERSION-$file"
    fetch "$RD_URL/rustdesk-$RD_VERSION-$file" "$sha" "$pkg"
    # remove the old one only now: without a good download this computer would be left without RustDesk
    if [ "$ACTION" = reinstall ]; then linux_remove; fi
    chmod 755 "$TMP"   # so the _apt user can read the file
    if [ $kind = arch ]; then root pacman -U --noconfirm "$pkg"; else linux_install "$pkg"; fi
  fi

  if [ "$VPN" = 1 ] && ! tailscale ip -4 >/dev/null 2>&1; then
    say "Log in to Tailscale: open the link below"
    root tailscale up
  fi
}

linux_host() {
  root systemctl enable --now rustdesk

  say "Turning off sleep"
  root systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target

  if [ "$VPN" = 1 ] && command -v firewall-cmd >/dev/null && root firewall-cmd --state >/dev/null 2>&1; then
    local rule="rule family=ipv4 source address=100.64.0.0/10 port port=$PORT protocol=tcp accept"
    root firewall-cmd --permanent --add-rich-rule="$rule"
    root firewall-cmd --add-rich-rule="$rule"
  fi

  [ "$(systemctl get-default)" = graphical.target ] ||
    warn "This computer does not start a desktop at boot, so RustDesk may have no screen to show. If you only need a command line, use SSH instead"
}

linux_moonlight() {
  if [ "$(uname -m)" != x86_64 ]; then
    warn "For Moonlight on $(uname -m), see the install instructions at https://github.com/moonlight-stream/moonlight-qt"
    return
  fi
  # the AppImage needs these two to start
  if [ "$kind" = deb ]; then root apt-get -o DPkg::Lock::Timeout=300 install -y fuse3 libopengl0; fi
  local app="$HOME/.local/bin/Moonlight.AppImage" menu="$HOME/.local/share/applications"
  if [ "$(id -u)" = 0 ]; then app=/usr/local/bin/Moonlight.AppImage menu=/usr/local/share/applications; fi
  [ ! -e "$app" ] || return 0
  say "Installing Moonlight"
  fetch "$ML_URL/Moonlight-6.2.0-x86_64.AppImage" 787b0dcbd42ae90620e76fb8d77d7c441ba6473a91c2d7fc3a0fc2466f992437 "$TMP/moonlight"
  mkdir -p "$menu"
  install -Dm755 "$TMP/moonlight" "$app"
  printf '[Desktop Entry]\nType=Application\nName=Moonlight\nExec="%s"\nCategories=Game;\n' "$app" > "$menu/moonlight.desktop"
}

# install_dmg APP URL SHA256: copies APP.app from the dmg into Applications
install_dmg() {
  [ ! -d "/Applications/$1.app" ] || return 0
  say "Installing $1"
  fetch "$2" "$3" "$TMP/$1.dmg"
  hdiutil attach "$TMP/$1.dmg" -nobrowse -readonly -mountpoint "$TMP/dmg" >/dev/null
  local copied=1
  sudo ditto "$TMP/dmg/$1.app" "/Applications/$1.app" || copied=0
  hdiutil detach "$TMP/dmg" >/dev/null
  if [ $copied = 0 ]; then sudo rm -rf "/Applications/$1.app"; die "Could not copy $1"; fi
}

mac_apps() {
  [ "$(id -u)" != 0 ] || die "On a Mac, run this without sudo. The script asks for the password itself"

  if [ "$VPN" = 1 ] && [ ! -d /Applications/Tailscale.app ]; then
    say "Installing Tailscale"
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ] || die "Tailscale $TS_MAC_VERSION needs macOS 13 or later"
    fetch "https://pkgs.tailscale.com/stable/Tailscale-$TS_MAC_VERSION-macos.pkg" "$TS_MAC_SHA" "$TMP/tailscale.pkg"
    sudo installer -pkg "$TMP/tailscale.pkg" -target /
  fi

  if [ "$(uname -m)" = arm64 ]; then
    install_dmg RustDesk "$RD_URL/rustdesk-$RD_VERSION-aarch64.dmg" 9ba7e31579d205f8e45aa2701f476f0bd42800f816a98167adec51202c98eb0a
  else
    install_dmg RustDesk "$RD_URL/rustdesk-$RD_VERSION-x86_64.dmg" 394f9951c073bc5c6e26a99fe91da84f97287fb4ba933f626bd1afeb90a0120c
  fi

  [ "$VPN" = 1 ] || return 0
  say "Tailscale: in the window that opens, allow the VPN/system extension and log in (this continues by itself)"
  open -a Tailscale
  until tailscale_ip >/dev/null 2>&1; do sleep 2; done
}

mac_host() {
  say "RustDesk: do 2 things in the window that opens (this continues by itself)
    1. Click Install to install the service, then enter your Mac password
    2. Click Configure for Accessibility and for Screen Recording, and turn on RustDesk in both"
  open -a RustDesk
  until [ -f /Library/LaunchDaemons/com.carriez.RustDesk_service.plist ] &&
        [ -f /Library/LaunchAgents/com.carriez.RustDesk_server.plist ]; do sleep 2; done
  read -r -p "Press Enter once both are on: "

  say "Turning off sleep while plugged in"
  sudo pmset -c sleep 0
}

tailscale_ip() {
  if [ "$OS" = Darwin ]; then /Applications/Tailscale.app/Contents/MacOS/Tailscale ip -4; else tailscale ip -4; fi
}

# set_opt KEY VALUE: sets it and reads it back, because RustDesk does not report a failed save
set_opt() {
  root "$RD" --option "$1" "$2" >/dev/null 2>&1 || true
  root "$RD" --option "$1" 2>/dev/null | grep -qxF -- "$2" || die "Could not save RustDesk setting: $1"
}

save_setup() { if [ "$OS" = Linux ]; then echo "$MODE $VPN" | root tee "$SETUP_FILE" >/dev/null; fi; }

# An earlier setup may have left this computer open to connections, with a password that still works.
stop_hosting() {
  if [ "$OS" = Darwin ] && [ ! -f /Library/LaunchDaemons/com.carriez.RustDesk_service.plist ]; then return; fi
  if [ "$(root "$RD" --option verification-method 2>/dev/null)" = use-permanent-password ]; then
    say "Turning off connections to this computer"
    set_opt stop-service Y
  fi
}

uses_wayland() {
  local s
  for s in $(loginctl list-sessions --no-legend | awk '{print $1}'); do
    if [ "$(loginctl show-session "$s" -p Type --value)" = wayland ]; then return 0; fi
  done
  return 1
}

listening() { if [ "$OS" = Darwin ]; then nc -z 127.0.0.1 "$1"; else (exec 3<>"/dev/tcp/127.0.0.1/$1"); fi 2>/dev/null; }

configure_rustdesk() {
  say "Setting up RustDesk"
  PASSWORD=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
  local i
  for i in {1..30}; do   # the service has just started and may not be ready
    if root "$RD" --password "$PASSWORD" 2>&1 | grep -q 'Done!'; then break; fi
    [ "$i" -lt 30 ] || die "Could not set the password. Log in to the desktop on this computer first, then run this again"
    sleep 2
  done
  set_opt verification-method use-permanent-password
  set_opt stop-service N
  if [ "$OS" = Linux ] && uses_wayland; then
    set_opt allow-drm-capture Y
    WAYLAND=1
  fi
  if [ "$VPN" = 1 ]; then
    # restrict IPs before opening the port, so nobody on the LAN can connect in between
    set_opt whitelist "$TAILNET"
    set_opt direct-server Y
    for i in {1..15}; do if listening $PORT; then break; fi; sleep 1; done
    listening $PORT || die "RustDesk did not open port $PORT"
    ADDRESS=$(tailscale_ip | head -n1)
    [ -n "$ADDRESS" ] || die "Tailscale has no IP address yet"
  else
    set_opt direct-server N      # direct IP connections are not encrypted, so keep them off without Tailscale
    set_opt whitelist 0.0.0.0    # RustDesk treats this as allow all
    ADDRESS=$(root "$RD" --get-id 2>/dev/null | grep -oE '^[0-9]+$' | tail -n1) || true
    [ -n "$ADDRESS" ] || die "RustDesk has no ID yet. Check the internet connection and run this again"
  fi
}

OS=$(uname -s)
WAYLAND=0
case $OS in
  Linux)  RD=/usr/bin/rustdesk ;;
  Darwin) RD=/Applications/RustDesk.app/Contents/MacOS/RustDesk ;;
  *) die "$OS is not supported (on Windows, use install-windows.cmd)" ;;
esac

ACTION=${1:-setup}
if [ $# -gt 0 ]; then
  [ "$OS" = Linux ] || die "The app only supports Linux and Windows"
  export DEBIAN_FRONTEND=noninteractive
  MODE=${2:-} VPN=${3:-} SSH=${4:-n}
  linux_kind
  case $ACTION in
    setup | reinstall) ;;
    remove)    linux_remove; exit 0 ;;
    wipe)      linux_remove wipe; exit 0 ;;
    ssh-on)    say "Turning on SSH"; linux_ssh; exit 0 ;;
    ssh-off)
      say "Turning off SSH"
      for unit in ssh.socket ssh.service sshd.socket sshd.service; do
        if systemctl cat "$unit" >/dev/null 2>&1; then root systemctl disable --now "$unit"; fi
      done
      exit 0 ;;
    *) die "Unknown action: $ACTION" ;;
  esac
  [[ $MODE == [13] && $VPN == [12] && $SSH == [yn] ]] || die "Bad options: $*"
else
cat <<'END'

What will you use this computer for?
  1 = Let other computers connect to it for work
  3 = Control other computers, or play games from them
(Option 2, streaming games from this computer, is only available on Windows 11)
END
ask "Type 1 or 3 and press Enter: " "1 3"; MODE=$ANSWER

cat <<'END'

How should your computers connect? (Pick the same option on every computer)
  1 = Tailscale (private VPN): safer and more stable, and you can play games away from home
  2 = No VPN: connect with a RustDesk ID. Games only work on the same local network
END
ask "Type 1 or 2 and press Enter: " "1 2"; VPN=$ANSWER
SSH=n
if [ "$MODE" = 1 ]; then ask "Turn on SSH, to run commands from another computer? (y/n): " "y Y n N"; SSH=$ANSWER; fi
fi

if [ "$OS" = Darwin ]; then mac_apps; else linux_apps; fi

if [ "$MODE" = 3 ]; then
  if [ "$OS" = Darwin ]; then
    install_dmg Moonlight "$ML_URL/Moonlight-6.2.0.dmg" 43617e5210d53968fcfb4a46526d1625a9056c6fe97e731673c31193dae776fc
  else
    linux_moonlight
  fi
  stop_hosting
  save_setup
  cat <<'END'

=============== Ready to use ===============
Work:   open RustDesk > enter the address or ID you wrote down > Connect > enter the password
SSH:    use the command shown on the other computer when its setup finished
Games (pair once, the first time):
 1. Open Moonlight > click + > enter the address > click the computer to get a 4-digit PIN
 2. In a browser, open https://ADDRESS:47990/pin and continue past the certificate warning
 3. Log in as sunshine with the same password, then enter the PIN
END
  exit 0
fi

if [ "$OS" = Darwin ]; then mac_host; else linux_host; fi
configure_rustdesk
save_setup
if [[ $SSH == [yY] ]]; then
  say "Turning on SSH"
  if [ "$OS" = Darwin ]; then mac_ssh; else linux_ssh; fi
fi

if [ "$VPN" = 1 ]; then LABEL="Address:  "; else LABEL="ID:       "; fi
cat <<END

=============== Ready to use ===============
  $LABEL $ADDRESS
  Password:  $PASSWORD
============================================
Write the password down now. It will not be shown again (running this again sets a new one).
END
if [[ $SSH == [yY] ]]; then
  SSH_USER=${SUDO_USER:-$(id -un)}
  if [ "$VPN" = 1 ]; then
    echo "
SSH:  ssh $SSH_USER@$ADDRESS   (use the password of your account on this computer, not the one above)"
  else
    echo "
SSH from another computer (use the password of your account on this computer, not the one above):
 1. In RustDesk, enter the ID > click the arrow next to Connect > TCP tunneling
 2. Local port 2222, Remote host localhost, Remote port 22 > Add, and keep that window open
 3. ssh -p 2222 $SSH_USER@localhost"
  fi
fi
echo "
Still to do:
 - Connect from another computer, restart this one, then connect again before you leave it unattended"
if [ $WAYLAND = 1 ]; then echo " - This computer uses Wayland, which RustDesk only supports experimentally. If the screen is black, see Wayland in the README"; fi
if [ "$VPN" = 1 ]; then
  echo " - On the web page that opens ($ADMIN_URL),
   click ... next to $(uname -n) > Disable key expiry
   Otherwise this computer drops off Tailscale when its key expires, and you have to log in at the computer itself"
  if [ "$OS" = Darwin ]; then open "$ADMIN_URL"
  elif [ "$(id -u)" != 0 ] && command -v xdg-open >/dev/null; then xdg-open "$ADMIN_URL" >/dev/null 2>&1 & fi
fi
