<#
  Installer of the UZ801 Debian 12 image (hardened, kernel 6.12.123-uz801) - Windows.
  For a modem that already runs OpenStick / Debian (lk2nd).

  .\install.ps1                         install
  .\install.ps1 -Key C:\path\id_ed25519.pub
  .\install.ps1 -Check                  only check (files, key, modem) - writes nothing
  .\install.ps1 -Yes                    do not ask for YES (for scripts)
  .\install.ps1 -Fastboot C:\...\fastboot.exe   another fastboot program (default: from tools\ or PATH)

  The package contains no LTE or Wi-Fi firmware: the installer copies it from your modem to the firmware\ folder.
  Login: ed25519 SSH key (if there is one, it is added to boot.img) or the password 1234567890,
  which the system makes you change at the first login.
  Details: README.md.
#>
param(
    [string]$Key = (Join-Path $env:USERPROFILE '.ssh\id_ed25519.pub'),
    [switch]$Yes,
    [switch]$Check,
    [string]$Fastboot = ''
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
$Root = $PSScriptRoot
$FB = if ($Fastboot) { $Fastboot } else { Join-Path $Root 'tools\fastboot.exe' }
if (-not (Test-Path $FB)) { $c = Get-Command fastboot.exe -ErrorAction SilentlyContinue; if ($c) { $FB = $c.Source } }
$BootSrc = Join-Path $Root 'images\boot-6.12.123-uz801.img'
$Rootfs = Join-Path $Root 'images\rootfs.img'
$ModemIP = '192.168.200.1'
$Start = Get-Date
$script:Step = 0
$StepCount = 5

function Info($m) { Write-Host "[uz801] $m" -ForegroundColor Cyan }
function Warn($m) { Write-Host "[uz801] $m" -ForegroundColor Yellow }
function Step($m) { $script:Step++; Write-Host ""; Write-Host "=== Step $($script:Step)/$StepCount : $m ===" -ForegroundColor Green }
function Fail($m) { Write-Host ""; Write-Host "[uz801] ERROR: $m" -ForegroundColor Red; exit 1 }

function Get-FbOutput([string[]]$A) {
    # fastboot writes to stderr; in PS 5.1 with ErrorActionPreference=Stop the 2>&1 redirect would abort the script
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $out = @(& $FB @A 2>&1 | ForEach-Object { "$_" }); $code = $LASTEXITCODE }
    finally { $ErrorActionPreference = $eap }
    return @{ Out = $out; Code = $code }
}

function Invoke-Fb {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$A)
    Write-Host "  fastboot $($A -join ' ')" -ForegroundColor DarkGray
    $r = Get-FbOutput $A
    $r.Out | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
    if ($r.Code -ne 0) { Fail "fastboot $($A -join ' ') ended with code $($r.Code). Do not unplug the modem - run the installer again (README.md, 'Troubleshooting')." }
    return $r.Out
}

function Test-Ping([string]$Ip) {
    try { return ((New-Object System.Net.NetworkInformation.Ping).Send($Ip, 700).Status -eq 'Success') } catch { return $false }
}

# What Windows sees on USB - a hint when the modem is not in fastboot mode.
function Get-UsbHint {
    $dev = @()
    try { $dev = @(Get-PnpDevice -PresentOnly -ErrorAction Stop | Where-Object { $_.InstanceId -like 'USB\*' }) } catch { return $null }
    if ($dev | Where-Object { $_.InstanceId -match 'VID_18D1&PID_D00D' -and $_.Status -ne 'OK' }) {
        return "Windows sees the modem in fastboot mode, but without a driver. Install the driver (README.md, 'Fastboot mode')."
    }
    if ((Test-Ping $ModemIP) -or ($dev | Where-Object { $_.InstanceId -match 'VID_1D6B&PID_0104' })) {
        return "The modem booted the normal system (USB network), not fastboot. The easiest way to switch it:`n           ssh -t user@$ModemIP `"sudo systemctl reboot bootloader`""
    }
    if ($dev | Where-Object { $_.InstanceId -match 'VID_05C6&PID_(90B6|F00E|9091)' }) {
        return "The modem runs factory Android. This package needs a modem with OpenStick / Debian."
    }
    # only recently plugged in (last 15 min) - an old "Unknown USB Device" is usually something else
    $recent = $dev | Where-Object { $_.InstanceId -match 'VID_0000' -or $_.FriendlyName -match 'Unknown USB Device' } | Where-Object {
        try { ((Get-Date) - [datetime](Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_LastArrivalDate -ErrorAction Stop).Data).TotalMinutes -lt 15 } catch { $false } }
    if ($recent) {
        return "Windows sees an 'Unknown USB Device' - the USB connection does not work. Plug the modem DIRECTLY into a port of the computer (no hub / adapter), try another port."
    }
    return "Windows does not see the modem on USB. Unplug it and push it fully back in, try another port; then enter fastboot (README.md, 'Fastboot mode')."
}

function Wait-Fastboot([int]$Seconds = 600) {
    $last = ''
    for ($i = 0; $i -lt $Seconds; $i += 2) {
        $d = ((Get-FbOutput @('devices')).Out | Out-String).Trim()
        if ($d -match '(\S+)\s+fastboot') { return $Matches[1] }
        if ($i % 20 -eq 0) {
            $h = Get-UsbHint
            if ($h -and $h -ne $last) { Warn $h; $last = $h }
            elseif ($i -gt 0) { Write-Host ("  ...waiting for fastboot mode ({0} s / {1} s)" -f $i, $Seconds) -ForegroundColor DarkGray }
        }
        Start-Sleep -Seconds 2
    }
    Fail "the modem did not show up in fastboot mode within $Seconds s. $(Get-UsbHint)"
}

if (-not (Test-Path $FB)) { Fail "fastboot not found. Download SDK Platform-Tools from Google (README.md, 'Installation') and unpack it into the tools folder" }

# --- 1. files and checksums ------------------------------------------------------------------
Step "checking the package files (about 30 s)"
$sumsFile = Join-Path $Root 'SHA256SUMS'
if (-not (Test-Path $sumsFile)) { Fail "SHA256SUMS is missing - the package is incomplete" }
$sums = @(Get-Content $sumsFile | Where-Object { $_ -match '^[0-9a-f]{64}  ' })
if ($sums.Count -eq 0) { Fail "SHA256SUMS has no sums in a known format - the package is damaged" }
foreach ($line in $sums) {
    $hash, $rel = $line -split '  ', 2
    $p = Join-Path $Root ($rel -replace '/', '\')
    if (-not (Test-Path $p)) { Fail "file $rel is missing - unpack the whole package again" }
    $h = (Get-FileHash -Algorithm SHA256 $p).Hash.ToLower()
    if ($h -ne $hash) { Fail "wrong checksum: $rel (damaged file - download the package again)" }
}
Info "files OK"

# The system image in the package is compressed (gzip).
if (-not (Test-Path $Rootfs)) {
    $gz = Join-Path $Root 'images\rootfs.img.gz'
    if (-not (Test-Path $gz)) { Fail "system image missing (images\rootfs.img.gz) - download the package again" }
    $expected = ((Get-Content (Join-Path $Root 'images\rootfs.img.sha256') -TotalCount 1) -split '\s+')[0]
    $Rootfs = Join-Path $Root 'work\rootfs.img'
    if ($Check) {
        Info "system image: $gz, will be unpacked during installation"
    } elseif ((Test-Path $Rootfs) -and (Get-FileHash -Algorithm SHA256 $Rootfs).Hash.ToLower() -eq $expected) {
        Info "system image already unpacked: $Rootfs"
    } else {
        Info "unpacking the system image (about 1 minute)"
        New-Item -ItemType Directory -Force (Join-Path $Root 'work') | Out-Null
        $r = [IO.File]::OpenRead($gz); $w = [IO.File]::Create($Rootfs)
        try { $g = New-Object IO.Compression.GZipStream($r, [IO.Compression.CompressionMode]::Decompress); $g.CopyTo($w); $g.Close() } finally { $w.Close(); $r.Close() }
        if ((Get-FileHash -Algorithm SHA256 $Rootfs).Hash.ToLower() -ne $expected) { Remove-Item $Rootfs; Fail "the unpacked system image has a wrong checksum - download the package again" }
        Info "system image unpacked and verified"
    }
}

# --- 2. SSH key -> kernel command line in boot.img --------------------------------------------
Step "SSH key and kernel image"
$k = $null
if (Test-Path $Key) {
    $k = (Get-Content $Key -TotalCount 1).Trim() -split '\s+'
    if ($k.Count -lt 2 -or $k[0] -notin @('ssh-ed25519', 'sk-ssh-ed25519@openssh.com') -or $k[1] -notmatch '^[A-Za-z0-9+/]+=*$') {
        Fail "file $Key is not an ed25519 public key (the system accepts only ed25519; new key: ssh-keygen -t ed25519)"
    }
    Info "SSH key: $Key - you will be able to log in with it"
} else {
    Warn "key $Key not found"
    $others = @(Get-ChildItem (Join-Path $env:USERPROFILE '.ssh') -Filter '*.pub' -ErrorAction SilentlyContinue |
        Where-Object { (Get-Content $_.FullName -TotalCount 1) -match '^(sk-)?ssh-ed25519' })
    if ($others.Count -gt 0) {
        Warn "there are other ed25519 keys on this computer: $((@($others | Select-Object -First 5 | ForEach-Object { $_.Name })) -join ', ')"
        Warn "to use one of them, stop (Ctrl+C) and run: install.bat -Key $(Join-Path $env:USERPROFILE '.ssh')\NAME.pub"
    }
    Warn "installing without a key: log in with the password 1234567890 (the system makes you change it at the first login)"
}
$Work = Join-Path $Root 'work'
New-Item -ItemType Directory -Force $Work | Out-Null
$Boot = Join-Path $Work 'boot-with-key.img'
$b = [IO.File]::ReadAllBytes($BootSrc)
if ([Text.Encoding]::ASCII.GetString($b, 0, 8) -ne 'ANDROID!') { Fail 'boot.img has no ANDROID! header' }
$end = 64; while ($end -lt 576 -and $b[$end] -ne 0) { $end++ }
$cmd = [Text.Encoding]::ASCII.GetString($b, 64, $end - 64)
$cmd = ($cmd -replace '\s*uz801\.key=\S+', '')
if ($k) { $cmd += " uz801.key=$($k[0]),$($k[1])" }
$cb = [Text.Encoding]::ASCII.GetBytes($cmd)
if ($cb.Length -ge 512) { Fail 'kernel command line too long' }
for ($i = 64; $i -lt 576; $i++) { $b[$i] = 0 }
[Array]::Copy($cb, 0, $b, 64, $cb.Length)
[IO.File]::WriteAllBytes($Boot, $b)
Info "kernel image prepared: $Boot"

# --- 3. LTE and Wi-Fi firmware from this modem ----------------------------------------------------
Step "LTE and Wi-Fi firmware from your modem"
$FwDir = Join-Path $Root 'firmware'
$Fw = Join-Path $FwDir 'firmware.tar.gz'
$Tar = Join-Path $env:SystemRoot 'System32\tar.exe' # not from PATH: the tar shipped with Git does not understand C:\
$FwFiles = @('modem.mdt', 'mba.mbn', 'wcnss.mdt', 'wlan/prima/WCNSS_qcom_wlan_nv.bin')
function Test-Fw([string]$File) {
    # tar reads the whole archive, so the gzip checksum detects a truncated copy
    if (-not (Test-Path $File)) { return $false }
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $l = @(& $Tar -tzf $File 2>$null); $rc = $LASTEXITCODE } finally { $ErrorActionPreference = $eap }
    return ($rc -eq 0 -and @($FwFiles | Where-Object { $l -notcontains $_ }).Count -eq 0)
}
if ($Check) {
    if (Test-Fw $Fw) { Info "firmware copy OK: $Fw" } else { Info 'no firmware copy - the installer will fetch it from the running modem' }
} else {
    if (Test-Ping $ModemIP) {
        Info "copying the firmware from the modem (password of the user account on the modem, if asked)"
        New-Item -ItemType Directory -Force $FwDir | Out-Null
        $remote = 'cd /lib/firmware && for f in ' + ($FwFiles -join ' ') + '; do [ -s $f ] || { echo missing $f >&2; exit 9; }; done; tar -chzf - mba.mbn modem.* wcnss.* wlan/prima/WCNSS_qcom_wlan_nv.bin'
        $arg = @('-T')
        $private = $Key -replace '\.pub$', ''
        if ($k -and $private -ne $Key -and (Test-Path $private)) { $arg += @('-i', "`"$private`"") }
        $arg += @("user@$ModemIP", "`"$remote`"")
        # not through a pipe: PowerShell 5.1 corrupts binary data
        $p = Start-Process ssh.exe -ArgumentList $arg -RedirectStandardOutput "$Fw.new" -NoNewWindow -PassThru
        $null = $p.Handle; $p.WaitForExit()
        if ($p.ExitCode -ne 0 -or -not (Test-Fw "$Fw.new")) { Remove-Item "$Fw.new" -ErrorAction SilentlyContinue; Fail 'could not copy the firmware from the modem - nothing was written. Close other SSH windows and try again' }
        Move-Item -Force "$Fw.new" $Fw
        Info "firmware copied: $Fw (do not publish this file)"
    } elseif (Test-Fw $Fw) {
        Warn "the modem does not answer on the USB network - using the earlier copy: $Fw"
        Warn 'the copy must come from THIS modem'
    } else {
        Fail "no firmware. Boot the modem normally (fastboot reboot), wait until $ModemIP answers and run the installer again"
    }
    # appended after the kernel image: at 16 MiB a 512 B header, then the archive (read by uz801-firmware)
    $data = [IO.File]::ReadAllBytes($Fw)
    if ($b.Length -gt 16MB) { Fail 'the kernel image is larger than 16 MiB' }
    $sum = (Get-FileHash -Algorithm SHA256 $Fw).Hash.ToLower()
    $header = [Text.Encoding]::ASCII.GetBytes("UZ801-FIRMWARE-1 $($data.Length) $sum ")
    $w = [IO.File]::Open($Boot, 'Open', 'Write')
    try {
        $w.SetLength(16MB + 512); $w.Position = 16MB; $w.Write($header, 0, $header.Length)
        $w.Position = 16MB + 512; $w.Write($data, 0, $data.Length)
    } finally { $w.Close() }
}

# --- 4. device -------------------------------------------------------------------------------
Step "connecting to the modem in fastboot mode"
if ($Check) {
    $d = ((Get-FbOutput @('devices')).Out | Out-String).Trim()
    if ($d -notmatch '(\S+)\s+fastboot') {
        Warn "the modem is not in fastboot mode now. $(Get-UsbHint)"
        Info "CHECK FINISHED: package and key OK, nothing was written."
        exit 0
    }
    $serial = $Matches[1]
} else {
    Write-Host "Put the modem into fastboot mode (README.md, 'Fastboot mode'). Waiting up to 10 minutes..." -ForegroundColor Yellow
    $serial = Wait-Fastboot 600
}
Info "modem found: $serial"

$pv = ((Get-FbOutput @('getvar', 'partition-size:rootfs')).Out | Out-String)
$hasRootfs = $pv -match 'partition-size:rootfs:\s*(0x[0-9a-fA-F]+)'
if ($hasRootfs) { $part = [Convert]::ToInt64($Matches[1], 16) }
if ($Check) {
    if ($hasRootfs) { Info "the modem has the OpenStick layout (rootfs partition $([math]::Round($part / 1MB)) MiB) - ready to install" }
    else { Info 'the modem has no rootfs partition (factory layout) - this package does not support it' }
    Info "CHECK FINISHED: nothing was written."
    exit 0
}
if (-not $hasRootfs) { Fail 'the modem has no rootfs partition (factory Android?) - install OpenStick first' }
$pv = ((Get-FbOutput @('getvar', 'partition-size:boot')).Out | Out-String)
if ($pv -notmatch 'partition-size:boot:\s*(0x[0-9a-fA-F]+)') { Fail 'cannot read the size of the boot partition' }
if ((Get-Item $Boot).Length -gt [Convert]::ToInt64($Matches[1], 16)) { Fail 'the kernel image with firmware does not fit in the boot partition - nothing was written' }

if (-not $Yes) {
    Write-Host ""
    Write-Host "The installation will overwrite the system on modem $serial." -ForegroundColor Yellow
    $a = Read-Host "Type YES and press Enter to continue"
    if ($a.Trim().ToUpper() -ne 'YES') { Fail 'cancelled - nothing was written' }
}

# --- 5. rootfs + boot ------------------------------------------------------------------------
$need = [Int64](Get-Content (Join-Path $Root 'images\rootfs.size'))
if ($part -lt $need) { Fail "the rootfs partition ($part B) is smaller than the file system of the image ($need B)" }

Step "writing the system (3-5 minutes) - DO NOT UNPLUG THE MODEM"
Invoke-Fb '-S' '200M' flash rootfs $Rootfs | Out-Null
Invoke-Fb flash boot $Boot | Out-Null
Invoke-Fb reboot | Out-Null
Info ("writing finished after {0:mm\:ss} min" -f ((Get-Date) - $Start))

# --- 6. first boot ---------------------------------------------------------------------------
Write-Host ""
Info "waiting for the first boot of the modem (one extra reboot, up to 5 minutes)..."
$up = $false
for ($i = 0; $i -lt 300; $i += 3) { if (Test-Ping $ModemIP) { $up = $true; break }; Start-Sleep -Seconds 3 }
# The new system has a new host key - the old entry in known_hosts would block the login.
$kh = Join-Path $env:USERPROFILE '.ssh\known_hosts'
if ((Test-Path $kh) -and (Get-Command ssh-keygen -ErrorAction SilentlyContinue)) {
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & ssh-keygen -R $ModemIP 2>&1 | Out-Null
    $ErrorActionPreference = $eap
    Info "removed the old host key of $ModemIP from known_hosts (new system = new key)"
}

Write-Host ""
if ($up) { Write-Host "=== DONE - the modem works ===" -ForegroundColor Green }
else { Write-Host "=== WRITTEN - the modem does not answer yet (the first boot can take longer; unplug it and plug it back in if there is still nothing after 5 min) ===" -ForegroundColor Yellow }
Write-Host ""
Write-Host "Now log in (over the USB cable):"
Write-Host ""
Write-Host "    ssh user@$ModemIP" -ForegroundColor White
Write-Host ""
if ($k) { Write-Host "  Log in with the SSH key (no password) or with the password 1234567890." }
else { Write-Host "  Password: 1234567890" }
Write-Host "  At the first login the system asks for a password change: type 1234567890,"
Write-Host "  then the new password twice. After that you will see the Wi-Fi name and password."
exit 0
