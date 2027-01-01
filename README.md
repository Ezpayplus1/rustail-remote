# Remote access, game streaming and SSH for your own computers

| Program | What it does |
|---|---|
| Tailscale | Private VPN that joins your computers together (optional) |
| RustDesk | Controls the screen, for everyday work |
| SSH | Runs commands from another computer (optional) |
| Sunshine + Moonlight | Streams games smoothly (Sunshine on the gaming PC, Moonlight on the device you play on) |

Use this only on computers you own, or where the owner has given permission.

## 1. Install

Set up a computer you want to control while you are sitting at it and logged in to its desktop.

### With the app (Windows, Ubuntu, Debian)

The app opens a page in your browser where you set up the computer and open your other ones. No terminal needed.

| System | Download | Then |
|---|---|---|
| Windows 10/11 (64-bit) | [Rustail-Remote.exe](https://github.com/Ezpayplus1/rustail-remote/raw/HEAD/Rustail-Remote.exe) | Double-click it. If you see "Windows protected your PC", click More info > Run anyway |
| Ubuntu/Debian (64-bit Intel/AMD) | [rustail-remote.deb](https://github.com/Ezpayplus1/rustail-remote/raw/HEAD/rustail-remote.deb) | Double-click it and click Install, then open Rustail Remote from the app menu |

Answer the questions on the page and click "Set up this computer". Your system asks for permission before anything changes.

- My computers lists the computers on your Tailscale by itself. Use Add for the ones you reach by RustDesk ID
- Connect opens RustDesk. Play opens Moonlight, and Pair is for the first time you play on a gaming PC
- This computer shows its address or ID, and has buttons to set a new password, turn SSH on or off, and change, reinstall or remove the setup

The page only works on the computer it runs on. The app quits by itself a few minutes after you close the page.

If double-clicking the .deb does nothing, install it from a terminal in the download folder:

```bash
sudo apt install ./rustail-remote.deb
```

### From a terminal (Mac, other Linux, Windows on ARM)

macOS 13 or later, and Linux with systemd (Debian/Ubuntu, Fedora, openSUSE, Arch): paste this into Terminal:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Ezpayplus1/rustail-remote/HEAD/install.sh)
```

Windows: double-click `install-windows.cmd` and click Yes, or paste this into PowerShell:

```powershell
iwr https://raw.githubusercontent.com/Ezpayplus1/rustail-remote/HEAD/install-windows.cmd -UseBasicParsing -OutFile $env:TEMP\rs.cmd; & $env:TEMP\rs.cmd
```

Both ways ask the same questions.

### Question 1: what will you use this computer for?

| Choice | Use | Works on |
|---|---|---|
| 1 | Let other computers connect to it for work | Windows, Mac, Linux |
| 2 | Let other computers connect to it for work, and stream its games | Windows 11 (except ARM) |
| 3 | Control other computers, or play games from them | Windows, Mac, Linux |

### Question 2: how should your computers connect?

Pick the same option on every computer.

| | 1 = Tailscale (VPN) | 2 = No VPN |
|---|---|---|
| Connect in RustDesk with | A 100.x.x.x address | An ID number |
| Account needed | The same Tailscale account on every computer | None |
| Who can try to connect | Only computers on your Tailscale | Anyone who knows the ID, but they need the password |
| Depends on servers run by | Tailscale | RustDesk (public, free) |
| Games away from home | Yes | No, only on the same local network |

### Question 3: turn on SSH?

You only get this question if you chose 1 or 2 in question 1.

To switch to another connection method later, click Change setup in the app, or run the terminal program again.

Phones do not need this program. Install the Tailscale, RustDesk and Moonlight apps instead (for RustDesk on Android, download the `.apk` from <https://github.com/rustdesk/rustdesk/releases>).

On a computer that accepts connections, setup ends by showing an address or ID and a password. Write them down, then:

1. If you use Tailscale: on the Tailscale page (<https://login.tailscale.com/admin/machines>), click ... next to this computer > **Disable key expiry**. If you skip this, the computer drops off Tailscale when its key expires.
2. Connect from another computer, restart this one, then connect again before you leave it unattended.

## 2. Remote work

Open RustDesk > enter the address or ID > Connect > enter the password. With Tailscale, make sure it shows as connected first.

A red shield icon is normal over Tailscale. RustDesk does not encrypt direct IP connections itself, but Tailscale already does.

## 3. SSH

Log in with the user name and password of your account on the computer you are connecting to. The RustDesk password does not work here, and neither does a Windows PIN.
If you sign in to Windows with a Microsoft account, use your Microsoft account password.

Over Tailscale, or on the same local network:

```bash
ssh USER@ADDRESS
```

Away from home without a VPN, SSH can go through RustDesk, so you do not have to open a port on your router:

1. In RustDesk, enter the ID > click the arrow next to Connect > TCP tunneling
2. Enter Local port `2222`, Remote host `localhost`, Remote port `22` > Add, and keep that window open
3. Run this command:

```bash
ssh -p 2222 USER@localhost
```

Do not open port 22 on your router to the internet. Strangers will try to guess the password around the clock.

## 4. Games

In Moonlight, use the 100.x.x.x address with Tailscale, or the local network address (such as 192.168.x.x) without it.
The gaming PC shows the right one when setup finishes, and in the app as Game address.

In the app, click Pair and follow the steps. To do it by hand, once per device:

1. Open Moonlight > click + > enter the address > click the computer to get a 4-digit PIN
2. In a browser, open `https://ADDRESS:47990/pin` and continue past the certificate warning
3. Log in as `sunshine` with the same password as RustDesk, then enter the PIN

For the smoothest picture:

- Connect the gaming PC with a network cable, and keep the Moonlight bitrate below about 70% of its upload speed (away from home, start at 1080p 60 fps, 15-20 Mbps)
- Run `tailscale ping 100.x.x.x`. If it always says `via DERP`, traffic is taking a detour through a relay server; try turning on UPnP on your router
- Leave the gaming PC's monitor on, or plug in an HDMI dummy plug
- Gamepads need an extra driver on the gaming PC. See the options on the Sunshine web page (Configuration > Input). Mouse and keyboard work without it

## What the scripts change

- A computer used for controlling others (choice 3) only gets the programs installed. If it was set up to accept RustDesk connections before, those are turned off. SSH stays as it was. The rest of this list is about computers that accept connections
- Programs are installed and set to start with the computer. Ones you already have are not reinstalled
- RustDesk only accepts the random permanent password
  - With Tailscale: only connections from Tailscale addresses are accepted, so **connecting by ID does not work**
  - Without a VPN: only connections by ID are accepted. Direct IP connections are off because they are not encrypted
- SSH (if you turn it on) starts with the computer. On Windows it only accepts the local network and Tailscale; on Mac and Linux it keeps the system's own settings. Answering n on a later run does not turn off SSH that is already on
- Sleep is turned off: on Windows and Mac only while plugged in, on Linux completely, even on battery
- On a gaming PC, Sunshine accepts connections from both the local network and Tailscale, but a device has to be paired with the PIN and password first
- The last choices are noted in `/etc/rustail-remote` (Linux) or `C:\ProgramData\rustail-remote.txt` (Windows), without the password, so the app can show them
- You can run the program again, but every run sets a new password for RustDesk and Sunshine (devices that are already paired keep working)

To turn sleep back on in Linux:

```bash
sudo systemctl unmask sleep.target suspend.target hibernate.target hybrid-sleep.target
```

## Troubleshooting

- **Cannot connect over Tailscale:** check on the Tailscale admin page that both computers show Connected. You cannot reach a computer that is off or has no internet
- **"Your IP is blocked by the peer":** that computer is set up for Tailscale. Use its 100.x.x.x address, or run the program on it again and choose no VPN
- **Mac shows a picture but ignores clicks, or the screen is black:** in System Settings > Privacy & Security, turn on RustDesk under both Accessibility and Screen Recording
- **Mac after a restart:** with FileVault on, someone has to enter the password at the Mac before you can connect. Also turn on "Launch Tailscale at login" in Tailscale
- **Moonlight does not open on Linux:** on Debian/Ubuntu the setup installs what it needs. Elsewhere, install the `fuse3` and `libopengl0` packages (Debian/Ubuntu names, yours may differ)
- **Laptop:** closing the lid may still put it to sleep, so leave it open
- **Black screen on Linux with Wayland:** in RustDesk, go to Settings > General and turn on "Use DRM screen capture", or pick an X11/Xorg session when you log in
- **Fedora/RHEL with SELinux on:** if you can connect but not control it, see <https://rustdesk.com/docs/en/client/linux/>
- **Controlling an Android device:** this works, but you have to allow it on the device every time the app is opened. An iPhone or iPad cannot be controlled
- **The app says it has closed:** open Rustail Remote again from its icon
- **Windows or an antivirus blocks the app:** it is not signed with a paid certificate. Use `install-windows.cmd` instead, or build the app yourself from this repository

## Building the app

`build.sh` builds both downloads on Linux with Go and `dpkg-deb`. The app runs the same `install.sh` and `install-windows.cmd` as the terminal way.
