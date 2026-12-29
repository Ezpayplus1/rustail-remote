#!/usr/bin/env bash
# ติดตั้ง RustDesk + Tailscale ให้ remote เข้าเครื่องนี้ได้ (macOS และ Linux) รัน: bash install.sh
set -euo pipefail

RD_VERSION=1.5.5
RD_URL=https://github.com/rustdesk/rustdesk/releases/download/$RD_VERSION
TS_MAC_VERSION=1.106.7
TS_MAC_SHA=f780fb344d96867fea5ba880237c632748454b100d13ac0fe8785d7fedb6859d
PORT=21118
ADMIN_URL=https://login.tailscale.com/admin/machines
TAILNET=100.64.0.0/10,fd7a:115c:a1e0::/48   # ช่วง IP ของ Tailscale

say()  { printf '\n==> %s\n' "$*"; }
warn() { printf '\n[!] %s\n' "$*" >&2; }
die()  { printf '\n[ผิดพลาด] %s\n' "$*" >&2; exit 1; }
root() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# fetch URL SHA256 FILE
fetch() {
  curl -fL --retry 3 --proto '=https' -o "$3" "$1" || die "ดาวน์โหลดไม่สำเร็จ: $1"
  local sum
  if command -v sha256sum >/dev/null; then sum=$(sha256sum "$3"); else sum=$(shasum -a 256 "$3"); fi
  [ "${sum%% *}" = "$2" ] || die "checksum ไม่ตรง ไม่ติดตั้งไฟล์นี้: $1"
}

install_linux() {
  command -v systemctl >/dev/null || die "รองรับเฉพาะ Linux ที่ใช้ systemd"
  command -v curl >/dev/null || die "ต้องมี curl ก่อน"

  if ! command -v tailscale >/dev/null; then
    say "ติดตั้ง Tailscale"
    curl -fsSL --proto '=https' -o "$TMP/tailscale.sh" https://tailscale.com/install.sh || die "ดาวน์โหลด Tailscale ไม่สำเร็จ"
    sh "$TMP/tailscale.sh"
  fi

  if ! command -v rustdesk >/dev/null; then
    say "ติดตั้ง RustDesk $RD_VERSION"
    local kind file sha
    if   command -v apt-get >/dev/null; then kind=deb
    elif command -v zypper  >/dev/null; then kind=suse
    elif command -v dnf     >/dev/null; then kind=rpm
    elif command -v pacman  >/dev/null; then kind=arch
    else die "ไม่รู้จักตัวจัดการแพ็กเกจของ Linux ตัวนี้"; fi
    case "$kind-$(uname -m)" in
      deb-x86_64)   file=x86_64.deb          sha=351ad84e10042e061170287ef5332c9fd8d2c8a41596441ea1fefbc452f4f26f ;;
      deb-aarch64)  file=aarch64.deb         sha=3d9e5f106b7844a306f6b7041075c47510693b62b3aff3b37d69edb99e5d2520 ;;
      rpm-x86_64)   file=0.x86_64.rpm        sha=0173b9749837c4a8cd6cf76de70788702d190189fbbb14b88cdcaf9ab3a5ca0e ;;
      rpm-aarch64)  file=0.aarch64.rpm       sha=f2795deb6851b77a5df725252b938e71d3fed99d381772a8ddc0c56151acebb1 ;;
      suse-x86_64)  file=0.x86_64-suse.rpm   sha=03f6b2d30f81b32af8fa905f79f3d09551d3e93a0796ba6b93790a3034ce8c36 ;;
      suse-aarch64) file=0.aarch64-suse.rpm  sha=5b969c0ac5f5bb86e039df7a401b685a3d31a6eddfa07527b9749370ff9c1ede ;;
      arch-x86_64)  file=0-x86_64.pkg.tar.zst sha=f77ae8e958b41cc395b74c5f64536761e961cb19c421642fae3fd443045a3501 ;;
      *) die "RustDesk ไม่มีตัวติดตั้งสำหรับ $(uname -m) บนระบบนี้" ;;
    esac
    local pkg="$TMP/rustdesk-$RD_VERSION-$file"
    fetch "$RD_URL/rustdesk-$RD_VERSION-$file" "$sha" "$pkg"
    chmod 755 "$TMP"   # ให้ผู้ใช้ _apt อ่านไฟล์ได้
    case $kind in
      deb)  root apt-get update || warn "apt update มีปัญหา ลองติดตั้งต่อ"; root apt-get install -y "$pkg" ;;
      rpm)  root dnf install -y "$pkg" ;;
      suse) root zypper --non-interactive install --allow-unsigned-rpm "$pkg" ;;
      arch) root pacman -U --noconfirm "$pkg" ;;
    esac
  fi
  root systemctl enable --now rustdesk

  if ! tailscale ip -4 >/dev/null 2>&1; then
    say "ล็อกอิน Tailscale: เปิดลิงก์ที่ขึ้นด้านล่าง"
    root tailscale up
  fi

  say "ปิด sleep"
  root systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target

  if command -v firewall-cmd >/dev/null && root firewall-cmd --state >/dev/null 2>&1; then
    local rule="rule family=ipv4 source address=100.64.0.0/10 port port=$PORT protocol=tcp accept"
    root firewall-cmd --permanent --add-rich-rule="$rule"
    root firewall-cmd --add-rich-rule="$rule"
  fi

  [ "$(systemctl get-default)" = graphical.target ] ||
    warn "เครื่องนี้ไม่ได้เปิดหน้าจอเดสก์ท็อปตอนบูต RustDesk อาจไม่มีภาพให้ดู ถ้าใช้แค่คำสั่ง ให้ใช้ ssh ผ่านที่อยู่ Tailscale แทน"
}

install_mac() {
  [ "$(id -u)" != 0 ] || die "บน Mac ให้รันแบบไม่ใส่ sudo สคริปต์จะถามรหัสเอง"

  if [ ! -d /Applications/Tailscale.app ]; then
    say "ติดตั้ง Tailscale"
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ] || die "Tailscale $TS_MAC_VERSION ต้องใช้ macOS 13 ขึ้นไป"
    fetch "https://pkgs.tailscale.com/stable/Tailscale-$TS_MAC_VERSION-macos.pkg" "$TS_MAC_SHA" "$TMP/tailscale.pkg"
    sudo installer -pkg "$TMP/tailscale.pkg" -target /
  fi

  if [ ! -d /Applications/RustDesk.app ]; then
    say "ติดตั้ง RustDesk $RD_VERSION"
    local arch sha
    if [ "$(uname -m)" = arm64 ]; then
      arch=aarch64 sha=9ba7e31579d205f8e45aa2701f476f0bd42800f816a98167adec51202c98eb0a
    else
      arch=x86_64  sha=394f9951c073bc5c6e26a99fe91da84f97287fb4ba933f626bd1afeb90a0120c
    fi
    fetch "$RD_URL/rustdesk-$RD_VERSION-$arch.dmg" "$sha" "$TMP/rustdesk.dmg"
    hdiutil attach "$TMP/rustdesk.dmg" -nobrowse -readonly -mountpoint "$TMP/dmg" >/dev/null
    local copied=1
    sudo ditto "$TMP/dmg/RustDesk.app" /Applications/RustDesk.app || copied=0
    hdiutil detach "$TMP/dmg" >/dev/null
    if [ $copied = 0 ]; then sudo rm -rf /Applications/RustDesk.app; die "คัดลอก RustDesk ไม่สำเร็จ"; fi
  fi

  say "Tailscale: ในหน้าต่างที่เปิดขึ้น ให้กดอนุญาต VPN/system extension แล้วล็อกอิน (รอให้อัตโนมัติ)"
  open -a Tailscale
  until tailscale_ip >/dev/null 2>&1; do sleep 2; done

  say "RustDesk: ในหน้าต่างที่เปิดขึ้น ให้ทำ 2 อย่าง (รอให้อัตโนมัติ)
    1. กด Install เพื่อติดตั้ง service แล้วใส่รหัสผ่าน Mac
    2. กด Configure ของ Accessibility และ Screen Recording แล้วเปิดสวิตช์ RustDesk"
  open -a RustDesk
  until [ -f /Library/LaunchDaemons/com.carriez.RustDesk_service.plist ] &&
        [ -f /Library/LaunchAgents/com.carriez.RustDesk_server.plist ]; do sleep 2; done
  read -r -p "เปิดสวิตช์ครบแล้วกด Enter: "

  say "ปิด sleep ตอนเสียบปลั๊ก"
  sudo pmset -c sleep 0
}

tailscale_ip() {
  if [ "$OS" = Darwin ]; then /Applications/Tailscale.app/Contents/MacOS/Tailscale ip -4; else tailscale ip -4; fi
}

# set_opt KEY VALUE: ตั้งค่าแล้วอ่านกลับมาเทียบ เพราะ RustDesk ไม่แจ้งเมื่อบันทึกไม่สำเร็จ
set_opt() {
  root "$RD" --option "$1" "$2" >/dev/null 2>&1 || true
  root "$RD" --option "$1" 2>/dev/null | grep -qxF -- "$2" || die "ตั้งค่า RustDesk ไม่สำเร็จ: $1"
}

uses_wayland() {
  local s
  for s in $(loginctl list-sessions --no-legend | awk '{print $1}'); do
    if [ "$(loginctl show-session "$s" -p Type --value)" = wayland ]; then return 0; fi
  done
  return 1
}

listening() { if [ "$OS" = Darwin ]; then nc -z 127.0.0.1 $PORT; else (exec 3<>/dev/tcp/127.0.0.1/$PORT); fi 2>/dev/null; }

configure_rustdesk() {
  say "ตั้งค่า RustDesk"
  PASSWORD=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
  local i
  for i in {1..30}; do   # service เพิ่งเริ่ม อาจยังไม่พร้อมรับคำสั่ง
    if root "$RD" --password "$PASSWORD" 2>&1 | grep -q 'Done!'; then break; fi
    [ "$i" -lt 30 ] || die "ตั้งรหัสผ่านไม่สำเร็จ ให้ล็อกอินเข้าหน้าเดสก์ท็อปของเครื่องนี้ก่อน แล้วรันใหม่"
    sleep 2
  done
  # จำกัด IP ก่อนเปิดพอร์ต จะได้ไม่มีช่วงที่คนใน LAN ต่อเข้ามาได้
  set_opt whitelist "$TAILNET"
  set_opt verification-method use-permanent-password
  if [ "$OS" = Linux ] && uses_wayland; then
    set_opt allow-drm-capture Y
    WAYLAND=1
  fi
  set_opt direct-server Y
  for i in {1..15}; do listening && return; sleep 1; done
  die "RustDesk ไม่ได้เปิดพอร์ต $PORT"
}

OS=$(uname -s)
WAYLAND=0
case $OS in
  Linux)  install_linux; RD=/usr/bin/rustdesk ;;
  Darwin) install_mac;   RD=/Applications/RustDesk.app/Contents/MacOS/RustDesk ;;
  *) die "ไม่รองรับ $OS (Windows ให้ใช้ install-windows.cmd)" ;;
esac
configure_rustdesk
IP=$(tailscale_ip | head -n1)
[ -n "$IP" ] || die "Tailscale ยังไม่มีที่อยู่ IP"

cat <<END

=============== พร้อมใช้งาน ===============
  ที่อยู่:    $IP
  รหัสผ่าน:  $PASSWORD
===========================================
จดรหัสไว้ตอนนี้ จะไม่แสดงอีก (รันสคริปต์ซ้ำ = ได้รหัสใหม่)

ยังต้องทำเอง:
 1. ในหน้าเว็บที่เปิดขึ้น ($ADMIN_URL)
    กด ... ท้ายชื่อเครื่อง $(uname -n) > Disable key expiry
    ไม่อย่างนั้นเครื่องจะหลุดจาก Tailscale เมื่อครบอายุ และต้องมาล็อกอินที่หน้าเครื่อง
 2. ลองต่อจากเครื่องอื่น แล้วรีสตาร์ตเครื่องนี้และลองอีกครั้ง ก่อนออกห่างจากเครื่อง
END
if [ $WAYLAND = 1 ]; then echo " 3. เครื่องนี้ใช้ Wayland ซึ่ง RustDesk ยังรองรับแบบทดลอง ถ้าจอดำให้ดูหัวข้อ Wayland ใน README"; fi
if [ "$OS" = Darwin ]; then open "$ADMIN_URL"
elif [ "$(id -u)" != 0 ] && command -v xdg-open >/dev/null; then xdg-open "$ADMIN_URL" >/dev/null 2>&1 & fi
