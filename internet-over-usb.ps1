#Requires -RunAsAdministrator
<#
  Shares this computer's internet with the UZ801 modem over the USB cable (Windows 10/11).
    .\internet-over-usb.ps1         turn on
    .\internet-over-usb.ps1 -Off    restore the previous settings
  Addresses do not change, so SSH (192.168.200.1) keeps working.
#>
param([switch]$Off)
$ErrorActionPreference = 'Stop'
$Nat = 'uz801-usb'
$StateFile = Join-Path $PSScriptRoot 'internet-over-usb.state.json'

function Restore-Net {
    Get-NetNat -Name $Nat -ErrorAction SilentlyContinue | Remove-NetNat -Confirm:$false
    if (Test-Path $StateFile) {
        $saved = Get-Content $StateFile -Raw | ConvertFrom-Json # separate line: PS 5.1 does not unroll the array in a pipeline
        foreach ($s in $saved) {
            try {
                Set-NetIPInterface -InterfaceAlias $s.Alias -AddressFamily IPv4 -Forwarding $s.Forwarding
                if ($s.Auto -eq 'Enabled') { Set-NetIPInterface -InterfaceAlias $s.Alias -AddressFamily IPv4 -AutomaticMetric Enabled }
                else { Set-NetIPInterface -InterfaceAlias $s.Alias -AddressFamily IPv4 -InterfaceMetric $s.Metric }
            } catch { Write-Warning "Could not restore adapter $($s.Alias): $_" }
        }
        Remove-Item $StateFile
    }
}

if ($Off) { Restore-Net; Write-Host 'Turned off, network settings restored. On the modem: uz801-usb off'; exit 0 }
if (Test-Path $StateFile) { Restore-Net } # previous run without -Off

$usb = Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -like '192.168.200.*' } | Select-Object -First 1
if (-not $usb) { Write-Host 'ERROR: the modem is not visible (no 192.168.200.x address). Plug it in and wait a minute.' -ForegroundColor Red; exit 1 }
$wan = Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Where-Object { $_.InterfaceIndex -ne $usb.InterfaceIndex } |
    Sort-Object { $_.RouteMetric + $_.InterfaceMetric } | Select-Object -First 1
if (-not $wan) { Write-Host 'ERROR: the computer has no internet other than the modem.' -ForegroundColor Red; exit 1 }

$state = foreach ($i in $usb.InterfaceIndex, $wan.InterfaceIndex) {
    $k = Get-NetIPInterface -InterfaceIndex $i -AddressFamily IPv4
    [pscustomobject]@{ Alias = $k.InterfaceAlias; Forwarding = "$($k.Forwarding)"; Auto = "$($k.AutomaticMetric)"; Metric = $k.InterfaceMetric }
}
ConvertTo-Json @($state) | Set-Content -Encoding utf8 $StateFile
try {
    # high metric: the computer does not send its own traffic back to the modem
    Set-NetIPInterface -InterfaceIndex $usb.InterfaceIndex -AddressFamily IPv4 -InterfaceMetric 5000
    Set-NetIPInterface -InterfaceIndex $usb.InterfaceIndex -AddressFamily IPv4 -Forwarding Enabled
    Set-NetIPInterface -InterfaceIndex $wan.InterfaceIndex -AddressFamily IPv4 -Forwarding Enabled
    New-NetNat -Name $Nat -InternalIPInterfaceAddressPrefix '192.168.200.0/24' | Out-Null
} catch {
    $err = $_
    Restore-Net
    Write-Host "ERROR: $err - settings restored." -ForegroundColor Red
    exit 1
}
Write-Host "Done. Now on the modem:  uz801-usb on $($usb.IPAddress)" -ForegroundColor Green
Write-Host 'After installing programs: .\internet-over-usb.ps1 -Off'
