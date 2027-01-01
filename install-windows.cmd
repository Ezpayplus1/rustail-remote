<# :
@echo off
set "SELF=%~f0"
fltmc >nul 2>&1 && goto admin
powershell -NoProfile -Command "Start-Process -Verb RunAs -FilePath $env:SELF"
if errorlevel 1 pause
exit /b
:admin
powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-Expression ([IO.File]::ReadAllText($env:SELF))"
pause
exit /b
#>
# Sets up remote access, game streaming and SSH on Windows. Double-click this file and choose from the menu.
# The batch part at the top asks for admin rights, then hands this same file to PowerShell. Save it without a BOM and with CRLF line endings.
# The Rustail Remote app runs the PowerShell part without the menu, with its choices in RS_ACTION, RS_MODE, RS_VPN and RS_SSH.
$ErrorActionPreference = 'Stop'
trap { Write-Host "`n[Error] $_" -ForegroundColor Red; exit 1 }
$ProgressPreference = 'SilentlyContinue'   # the progress bar makes downloads very slow in 5.1
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$RdVersion = '1.5.5'
$TsVersion = '1.106.6'
$Port = 21118
$Tailnet = '100.64.0.0/10,fd7a:115c:a1e0::/48'   # Tailscale IP ranges
$Rd = "$env:ProgramFiles\RustDesk\rustdesk.exe"
$Ts = "$env:ProgramFiles\Tailscale\tailscale.exe"
$SunDir = "$env:ProgramFiles\Sunshine"
$SetupFile = "$env:ProgramData\rustail-remote.txt"   # mode and connection of the last setup, for the app to read

function Ask($Prompt, $Choices) { do { $a = "$(Read-Host $Prompt)".Trim() } until ($a -in $Choices); $a }
function Say($Text) { Write-Host "`n==> $Text" -ForegroundColor Cyan }

# $Before runs once the download is known to be good.
function Install-Package($Url, $Sha256, $Before = {}) {
    $file = Join-Path $env:TEMP ([IO.Path]::GetRandomFileName() + [IO.Path]::GetExtension($Url))
    try {
        Invoke-WebRequest $Url -OutFile $file -UseBasicParsing
        if ((Get-FileHash $file -Algorithm SHA256).Hash -ne $Sha256) { throw "Checksum mismatch, not installing this file: $Url" }
        & $Before
        if ($Url -like '*.msi') { $p = Start-Process msiexec.exe -ArgumentList '/i', "`"$file`"", '/qn', '/norestart' -Wait -PassThru }
        else { $p = Start-Process $file -ArgumentList '/quiet', '/norestart' -Wait -PassThru }
        if ($p.ExitCode -eq 3010) { Write-Warning 'Windows needs a restart after setup finishes' }
        elseif ($p.ExitCode -ne 0) { throw "Install failed (exit code $($p.ExitCode)): $Url" }
    } finally { Remove-Item $file -ErrorAction SilentlyContinue }
}

# rustdesk.exe is a GUI program. PowerShell only waits for it and captures its output when it is piped.
function Invoke-RustDesk { (& $Rd @args | Out-String).Trim() }

function Set-RdOption($Key, $Value) {
    Invoke-RustDesk --option $Key $Value | Out-Null
    # read it back, because RustDesk does not report a failed save
    if ((Invoke-RustDesk --option $Key) -ne $Value) { throw "Could not save RustDesk setting: $Key" }
}

function Enable-Ssh {
    Say 'Turning on SSH (downloads from Windows Update, can take several minutes)'
    if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
        Add-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0' | Out-Null
    }
    Set-Service sshd -StartupType Automatic
    Start-Service sshd
    # only accept connections from the local network and Tailscale
    $from = @('LocalSubnet') + $Tailnet.Split(',')
    if (Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue) {
        Set-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -Enabled True -Profile Any -RemoteAddress $from
    } else {
        New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (sshd)' -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow -Profile Any -RemoteAddress $from | Out-Null
    }
}

function Remove-RustDesk {
    Say 'Removing RustDesk'
    if (Test-Path $SetupFile) { Remove-Item $SetupFile }
    $app = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -eq 'RustDesk' -and $_.PSChildName -match '^\{[0-9A-Fa-f-]+\}$' } | Select-Object -First 1
    if ($app) {
        $p = Start-Process msiexec.exe -ArgumentList '/x', $app.PSChildName, '/qn', '/norestart' -Wait -PassThru
        if ($p.ExitCode -notin 0, 3010) { throw "Removing RustDesk failed (exit code $($p.ExitCode))" }
    }
    if (Test-Path $Rd) { throw 'RustDesk is still installed. Remove it in Windows Settings > Apps, then try again' }
}

function Save-Setup { [IO.File]::WriteAllText($SetupFile, "$mode $(if ($vpn) { 1 } else { 2 })") }

# PROCESSOR_ARCHITEW6432 is set when running in 32-bit PowerShell
$arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
switch ($arch) {
    'AMD64' {
        $rdArch = 'x86_64';  $rdSha = 'ce62a2b8a9071c295eb7a8661854005caeca502a27d99fee377ebc5e775efa8b'
        $tsArch = 'amd64';   $tsSha = '9B7BEF47BC3B6EB717118FC591413321EB0737C59B801C5347EC71DD25CAB38B'
    }
    'ARM64' {
        $rdArch = 'aarch64'; $rdSha = '4c1484e1903835b13b853a111e0ac7d7a60965d2f5a658c5115d8270f18017c8'
        $tsArch = 'arm64';   $tsSha = 'A1EEE062B29E7CB4464E212D29AA7F2C7DAD526BA2AC710D1D8070515E0B0E99'
    }
    default { throw "Windows on $arch is not supported (64-bit only)" }
}
if (-not [Environment]::Is64BitProcess) { throw 'Open the regular Windows PowerShell, not the (x86) one' }

switch ($env:RS_ACTION) {
    'remove'    { Remove-RustDesk; exit 0 }
    'wipe' {
        Remove-RustDesk
        # The app deletes the user's own settings: here we may be running as a different admin account.
        $settings = "$env:windir\ServiceProfiles\LocalService\AppData\Roaming\RustDesk"
        if (Test-Path $settings) { Remove-Item $settings -Recurse -Force }
        exit 0
    }
    'ssh-on'    { Enable-Ssh; exit 0 }
    'ssh-off' {
        Say 'Turning off SSH'
        Stop-Service sshd
        Set-Service sshd -StartupType Disabled
        exit 0
    }
}

if ($env:RS_ACTION) { $mode = $env:RS_MODE } else {
Write-Host @'

What will you use this computer for?
  1 = Let other computers connect to it for work
  2 = Let other computers connect to it for work, and stream its games (Windows 11)
  3 = Control other computers, or play games from them
'@
$mode = Ask 'Type 1, 2 or 3 and press Enter' '1', '2', '3'
}
if ($mode -eq '2') {
    if ([Environment]::OSVersion.Version.Build -lt 22000) { throw 'Sunshine needs Windows 11 or later. Run this again and choose 1' }
    if ($arch -ne 'AMD64') { throw 'Sunshine cannot use the graphics card on Windows ARM yet. Run this again and choose 1' }
}

if ($env:RS_ACTION) {
    $vpn = $env:RS_VPN -eq '1'
    $ssh = $env:RS_SSH -eq 'y'
} else {
Write-Host @'

How should your computers connect? (Pick the same option on every computer)
  1 = Tailscale (private VPN): safer and more stable, and you can play games away from home
  2 = No VPN: connect with a RustDesk ID. Games only work on the same local network
'@
$vpn = (Ask 'Type 1 or 2 and press Enter' '1', '2') -eq '1'
$ssh = $mode -ne '3' -and (Ask 'Turn on SSH, to run commands from another computer? (y/n)' 'y', 'n') -eq 'y'
}

if ($vpn -and -not (Test-Path $Ts)) {
    Say 'Installing Tailscale'
    Install-Package "https://pkgs.tailscale.com/stable/tailscale-setup-$TsVersion-$tsArch.msi" $tsSha
}
if ($env:RS_ACTION -eq 'reinstall' -or -not (Test-Path $Rd)) {
    Say "Installing RustDesk $RdVersion"
    Install-Package "https://github.com/rustdesk/rustdesk/releases/download/$RdVersion/rustdesk-$RdVersion-$rdArch.msi" $rdSha { if (Test-Path $Rd) { Remove-RustDesk } }
}

if ($vpn) {
    if (-not (& $Ts ip -4)) {
        Say 'Log in to Tailscale in the browser window that opens (if none opens, copy the link below)'
        $ErrorActionPreference = 'Continue'   # tailscale prints the link to stderr, which 5.1 treats as an error under Stop
        & $Ts up --unattended 2>&1 | ForEach-Object {
            $line = if ($_ -is [Management.Automation.ErrorRecord]) { $_.Exception.Message } else { $_ }
            Write-Host $line
            if ($line -match 'https://\S+') { explorer.exe $Matches[0] }
        }
        $ErrorActionPreference = 'Stop'
        if ($LASTEXITCODE -ne 0) { throw 'Tailscale login failed' }
    }
    & $Ts set --unattended   # stay on Tailscale even when nobody is logged in to Windows
    if ($LASTEXITCODE -ne 0) { throw 'Could not turn on Tailscale unattended mode' }
}

if ($mode -eq '3') {
    if (-not (Test-Path "$env:ProgramFiles\Moonlight Game Streaming\Moonlight.exe")) {
        Say 'Installing Moonlight'
        Install-Package 'https://github.com/moonlight-stream/moonlight-qt/releases/download/v6.2.0/MoonlightSetup-6.2.0.exe' 'EE2A1B56EC83010F4F8A275BB71892A7DC7A3BC874DFAEBE706B74D5D10831BD'
    }
    # An earlier setup may have left this computer open to connections, with a password that still works.
    if ((Invoke-RustDesk --option verification-method) -eq 'use-permanent-password') {
        Say 'Turning off connections to this computer'
        Set-RdOption 'stop-service' 'Y'
    }
    Save-Setup
    Write-Host @'

=============== Ready to use ===============
Work:   open RustDesk > enter the address or ID you wrote down > Connect > enter the password
SSH:    use the command shown on the other computer when its setup finished
Games (pair once, the first time):
 1. Open Moonlight > click + > enter the address > click the computer to get a 4-digit PIN
 2. In a browser, open https://ADDRESS:47990/pin and continue past the certificate warning
 3. Log in as sunshine with the same password, then enter the PIN
'@
    exit 0
}

Say 'Turning off sleep while plugged in'
powercfg /change standby-timeout-ac 0
powercfg /change hibernate-timeout-ac 0

Say 'Setting up RustDesk'
Set-Service RustDesk -StartupType Automatic
Start-Service RustDesk
$bytes = New-Object byte[] 8
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$rng.GetBytes($bytes)
$password = [BitConverter]::ToString($bytes).Replace('-', '').ToLower()
for ($i = 1; (Invoke-RustDesk --password $password) -notmatch 'Done!'; $i++) {   # the service has just started and may not be ready
    if ($i -ge 30) { throw 'Could not set the RustDesk password' }
    Start-Sleep 2
}
Set-RdOption 'verification-method' 'use-permanent-password'
Set-RdOption 'stop-service' 'N'
if ($vpn) {
    # restrict IPs before opening the port, so nobody on the LAN can connect in between
    Set-RdOption 'whitelist' $Tailnet
    Set-RdOption 'direct-server' 'Y'
    for ($i = 1; -not (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue); $i++) {
        if ($i -ge 15) { throw "RustDesk did not open port $Port" }
        Start-Sleep 1
    }
    $label = 'Address:  '
    $address = & $Ts ip -4 | Select-Object -First 1
    if (-not $address) { throw 'Tailscale has no IP address yet' }
    $gameIp = $address
} else {
    Set-RdOption 'direct-server' 'N'       # direct IP connections are not encrypted, so keep them off without Tailscale
    Set-RdOption 'whitelist' '0.0.0.0'     # RustDesk treats this as allow all
    $label = 'ID:       '
    $address = Invoke-RustDesk --get-id
    if ($address -notmatch '^\d+$') { throw 'RustDesk has no ID yet. Check the internet connection and run this again' }
    $gameIp = Get-NetIPConfiguration | Where-Object IPv4DefaultGateway | ForEach-Object { $_.IPv4Address.IPAddress } | Select-Object -First 1
    if ($mode -eq '2' -and -not $gameIp) { throw 'This computer is not connected to a network' }
}

$gameNote = ''
if ($mode -eq '2') {
    if (-not (Test-Path "$SunDir\sunshine.exe")) {
        Say 'Installing Sunshine'
        Install-Package 'https://github.com/LizardByte/Sunshine/releases/download/v2026.914.233613/Sunshine-Windows-AMD64-installer.msi' '1D7FED8BEECD5889DC7FF14CF9F42D6D38F37C3066C13C6C2A5F4E91847E0CCF'
    }
    Say 'Setting up Sunshine'
    Stop-Service SunshineService
    # set the login now, otherwise the first person on the LAN to open the Sunshine web page gets to choose it
    $out = & "$SunDir\sunshine.exe" --creds sunshine $password | Out-String
    if ($out -notmatch 'New credentials have been created') { throw "Could not set the Sunshine password: $out" }
    # allow entering the PIN from another device (the default is localhost only)
    $conf = "$SunDir\config\sunshine.conf"
    $origin = "https://$gameIp"
    $lines = @(if (Test-Path $conf) { [IO.File]::ReadAllLines($conf) })
    if (-not ($lines -match ('^\s*csrf_allowed_origins\s*=.*' + [regex]::Escape($origin) + '\s*(,|$)'))) {
        if ($lines -match '^\s*csrf_allowed_origins\s*=') { $lines = $lines -replace '^(\s*csrf_allowed_origins\s*=.*)$', "`$1,$origin" }
        else { $lines += "csrf_allowed_origins = $origin" }
        [IO.File]::WriteAllLines($conf, [string[]]$lines)
    }
    Set-Service SunshineService -StartupType Automatic
    Start-Service SunshineService
    for ($i = 1; -not (Get-NetTCPConnection -LocalPort 47990 -State Listen -ErrorAction SilentlyContinue); $i++) {
        if ($i -ge 30) { throw 'Sunshine did not start. Update the graphics driver and run this again' }
        Start-Sleep 1
    }
    $gameNote = @"

Games: run this program on the computer you will play on and choose 3 (on a phone, install the Moonlight app)
 Address for Moonlight: $gameIp
 Pair once at https://${gameIp}:47990/pin (user name sunshine, same password as above)
"@
}

Save-Setup
$sshNote = ''
if ($ssh) {
    Enable-Ssh
    if ($vpn) {
        $sshNote = @"

SSH:  ssh $env:USERNAME@$address
 Use the password of the Windows account (not the PIN, and not the password above)
"@
    } else {
        $sshNote = @"

SSH from another computer, with the password of the Windows account (not the PIN, and not the password above):
 1. In RustDesk, enter the ID > click the arrow next to Connect > TCP tunneling
 2. Local port 2222, Remote host localhost, Remote port 22 > Add, and keep that window open
 3. ssh -p 2222 $env:USERNAME@localhost
"@
    }
}

Write-Host @"

=============== Ready to use ===============
  $label $address
  Password:  $password
============================================
Write the password down now. It will not be shown again (running this again sets a new one).
$gameNote
$sshNote

Still to do:
 - Connect from another computer, restart this one, then connect again before you leave it unattended
"@
if ($vpn) {
    Write-Host @"
 - On the web page that opens, click ... next to $env:COMPUTERNAME > Disable key expiry
   Otherwise this computer drops off Tailscale when its key expires, and you have to log in at the computer itself
"@
    if (-not $env:RS_ACTION) { explorer.exe 'https://login.tailscale.com/admin/machines' }
}
exit 0
