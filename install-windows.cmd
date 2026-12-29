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
# ติดตั้ง RustDesk + Tailscale ให้ remote เข้าเครื่อง Windows นี้ได้: ดับเบิลคลิกไฟล์นี้
# ส่วนบนเป็น batch ที่ขอสิทธิ์ Admin แล้วส่งไฟล์เดียวกันนี้ให้ PowerShell ต้องบันทึกเป็น UTF-8 ไม่มี BOM และ CRLF
$ErrorActionPreference = 'Stop'
trap { Write-Host "`n[ผิดพลาด] $_" -ForegroundColor Red; exit 1 }
$ProgressPreference = 'SilentlyContinue'   # แถบ progress ทำให้ดาวน์โหลดใน 5.1 ช้ามาก
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$RdVersion = '1.5.5'
$TsVersion = '1.106.6'
$Port = 21118
$Tailnet = '100.64.0.0/10,fd7a:115c:a1e0::/48'   # ช่วง IP ของ Tailscale
$Rd = "$env:ProgramFiles\RustDesk\rustdesk.exe"
$Ts = "$env:ProgramFiles\Tailscale\tailscale.exe"

function Say($Text) { Write-Host "`n==> $Text" -ForegroundColor Cyan }

function Install-Msi($Url, $Sha256) {
    $file = Join-Path $env:TEMP ([IO.Path]::GetRandomFileName() + '.msi')
    try {
        Invoke-WebRequest $Url -OutFile $file -UseBasicParsing
        if ((Get-FileHash $file -Algorithm SHA256).Hash -ne $Sha256) { throw "checksum ไม่ตรง ไม่ติดตั้งไฟล์นี้: $Url" }
        $p = Start-Process msiexec.exe -ArgumentList '/i', "`"$file`"", '/qn', '/norestart' -Wait -PassThru
        if ($p.ExitCode -eq 3010) { Write-Warning 'Windows ขอให้รีสตาร์ตหลังติดตั้งเสร็จ' }
        elseif ($p.ExitCode -ne 0) { throw "ติดตั้งไม่สำเร็จ (msiexec $($p.ExitCode)): $Url" }
    } finally { Remove-Item $file -ErrorAction SilentlyContinue }
}

# rustdesk.exe เป็นโปรแกรม GUI ต้องส่งผ่าน pipe PowerShell จึงจะรอจนจบและได้ผลลัพธ์
function Invoke-RustDesk { (& $Rd @args | Out-String).Trim() }

function Set-RdOption($Key, $Value) {
    Invoke-RustDesk --option $Key $Value | Out-Null
    # อ่านกลับมาเทียบ เพราะ RustDesk ไม่แจ้งเมื่อบันทึกไม่สำเร็จ
    if ((Invoke-RustDesk --option $Key) -ne $Value) { throw "ตั้งค่า RustDesk ไม่สำเร็จ: $Key" }
}

# PROCESSOR_ARCHITEW6432 มีค่าเมื่อรันใน PowerShell แบบ 32-bit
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
    default { throw "ไม่รองรับ Windows แบบ $arch (ต้องเป็น 64-bit)" }
}
if (-not [Environment]::Is64BitProcess) { throw 'ให้เปิด Windows PowerShell ตัวปกติ ไม่ใช่ตัว (x86)' }

if (-not (Test-Path $Ts)) {
    Say 'ติดตั้ง Tailscale'
    Install-Msi "https://pkgs.tailscale.com/stable/tailscale-setup-$TsVersion-$tsArch.msi" $tsSha
}
if (-not (Test-Path $Rd)) {
    Say "ติดตั้ง RustDesk $RdVersion"
    Install-Msi "https://github.com/rustdesk/rustdesk/releases/download/$RdVersion/rustdesk-$RdVersion-$rdArch.msi" $rdSha
}

if (-not (& $Ts ip -4)) {
    Say 'ล็อกอิน Tailscale ในเบราว์เซอร์ที่เปิดขึ้น (ถ้าไม่เปิด ให้ก๊อปลิงก์ด้านล่างไปเปิดเอง)'
    $ErrorActionPreference = 'Continue'   # tailscale พิมพ์ลิงก์ทาง stderr ซึ่ง 5.1 นับเป็น error ถ้าเป็น Stop
    & $Ts up --unattended 2>&1 | ForEach-Object {
        $line = if ($_ -is [Management.Automation.ErrorRecord]) { $_.Exception.Message } else { $_ }
        Write-Host $line
        if ($line -match 'https://\S+') { explorer.exe $Matches[0] }
    }
    $ErrorActionPreference = 'Stop'
    if ($LASTEXITCODE -ne 0) { throw 'ล็อกอิน Tailscale ไม่สำเร็จ' }
}
& $Ts set --unattended   # ต่อ Tailscale ไว้แม้ยังไม่มีใครล็อกอิน Windows
if ($LASTEXITCODE -ne 0) { throw 'เปิดโหมด unattended ของ Tailscale ไม่สำเร็จ' }

Say 'ปิด sleep ตอนเสียบปลั๊ก'
powercfg /change standby-timeout-ac 0
powercfg /change hibernate-timeout-ac 0

Say 'ตั้งค่า RustDesk'
Set-Service RustDesk -StartupType Automatic
Start-Service RustDesk
$bytes = New-Object byte[] 8
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$rng.GetBytes($bytes)
$password = [BitConverter]::ToString($bytes).Replace('-', '').ToLower()
for ($i = 1; (Invoke-RustDesk --password $password) -notmatch 'Done!'; $i++) {   # service เพิ่งเริ่ม อาจยังไม่พร้อม
    if ($i -ge 30) { throw 'ตั้งรหัสผ่าน RustDesk ไม่สำเร็จ' }
    Start-Sleep 2
}
# จำกัด IP ก่อนเปิดพอร์ต จะได้ไม่มีช่วงที่คนใน LAN ต่อเข้ามาได้
Set-RdOption 'whitelist' $Tailnet
Set-RdOption 'verification-method' 'use-permanent-password'
Set-RdOption 'direct-server' 'Y'
for ($i = 1; -not (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue); $i++) {
    if ($i -ge 15) { throw "RustDesk ไม่ได้เปิดพอร์ต $Port" }
    Start-Sleep 1
}
$ip = & $Ts ip -4 | Select-Object -First 1
if (-not $ip) { throw 'Tailscale ยังไม่มีที่อยู่ IP' }

Write-Host @"

=============== พร้อมใช้งาน ===============
  ที่อยู่:    $ip
  รหัสผ่าน:  $password
===========================================
จดรหัสไว้ตอนนี้ จะไม่แสดงอีก (รันสคริปต์ซ้ำ = ได้รหัสใหม่)

ยังต้องทำเอง:
 1. ในหน้าเว็บที่เปิดขึ้น กด ... ท้ายชื่อเครื่อง $env:COMPUTERNAME > Disable key expiry
    ไม่อย่างนั้นเครื่องจะหลุดจาก Tailscale เมื่อครบอายุ และต้องมาล็อกอินที่หน้าเครื่อง
 2. ลองต่อจากเครื่องอื่น แล้วรีสตาร์ตเครื่องนี้และลองอีกครั้ง ก่อนออกห่างจากเครื่อง
"@
explorer.exe 'https://login.tailscale.com/admin/machines'
exit 0
