<div align="center">

# UZ801 Debian 12

**Turn a UZ801 USB modem into a small Debian router for LTE, Wi-Fi and network labs.**

![UZ801 connects the LTE network with a Wi-Fi hotspot and a computer over USB](docs/images/overview.svg)

![Debian 12](https://img.shields.io/badge/Debian%2012-2b3542?style=flat-square&logo=debian&logoColor=white)
![Linux 6.12](https://img.shields.io/badge/Linux%206.12-2b3542?style=flat-square&logo=linux&logoColor=white)
![ARM64](https://img.shields.io/badge/ARM64-2b3542?style=flat-square&logo=arm&logoColor=white)
![systemd](https://img.shields.io/badge/systemd-2b3542?style=flat-square)
![Bash](https://img.shields.io/badge/Bash-2b3542?style=flat-square&logo=gnubash&logoColor=white)
![PowerShell](https://img.shields.io/badge/PowerShell-2b3542?style=flat-square)<br>
![LTE](https://img.shields.io/badge/LTE-2b3542?style=flat-square)
![3G](https://img.shields.io/badge/3G-2b3542?style=flat-square)
![Wi-Fi](https://img.shields.io/badge/Wi--Fi-2b3542?style=flat-square)
![NetworkManager](https://img.shields.io/badge/NetworkManager-2b3542?style=flat-square)
![ModemManager](https://img.shields.io/badge/ModemManager-2b3542?style=flat-square)
![iptables](https://img.shields.io/badge/iptables-2b3542?style=flat-square)
![WireGuard](https://img.shields.io/badge/WireGuard-2b3542?style=flat-square&logo=wireguard&logoColor=white)
![TShark](https://img.shields.io/badge/TShark-2b3542?style=flat-square&logo=wireshark&logoColor=white)

[Installation](#installation) | [Scripts](#scripts) | [Lab guide](docs/GUIDE.md) | [Troubleshooting](#troubleshooting) | [Licenses](NOTICE.md)

</div>

| | |
|---|---|
| **Hardware** | UZ801 v3.0 (MSM8916, ARM64) |
| **System** | Debian 12, Linux 6.12.123, systemd |
| **Network** | NetworkManager, ModemManager, dnsmasq, iptables |
| **Labs** | routing, tunnels, VRF, traffic shaping, packet capture, AT and QMI commands |
| **Permissions** | LTE, Wi-Fi, routing and firewall without `sudo` |
| **Security** | SSH only over USB, DNS over TLS, signed kernel modules, automatic security updates |
| **Size** | 81 MiB image, 2.6 GB free after installation |
| **Installer** | Windows (PowerShell), Linux (Bash) |

## Installation

**The installation erases the system on the modem.** Copy your files from it first.

Requirements: a UZ801 v3.0 with OpenStick or Debian, a direct USB connection, Windows 10/11 or Linux.

1. Download this repository and [Platform-Tools](https://developer.android.com/tools/releases/platform-tools). Unpack the contents of `platform-tools` into a `tools` folder here. On Linux run `sudo apt install fastboot openssh-client` instead.
2. Start the modem normally and run the installer. It copies the LTE and Wi-Fi firmware from the modem and may ask for its password.

   ```powershell
   .\install.bat
   ```

   Linux: `sudo bash install.sh`
3. When the installer asks for fastboot mode, run this in a second window:

   ```powershell
   ssh -t user@192.168.200.1 "sudo systemctl reboot bootloader"
   ```

4. Type `YES` and keep the modem plugged in until the installer finishes.
5. Log in with the password `1234567890`. The system asks for a new one and starts the setup guide.

   ```powershell
   ssh user@192.168.200.1
   ```

6. Unplug the modem, insert a mini-SIM card and plug the modem back in.

## Scripts

### On the modem

| Script | What it does | Options | sudo password |
|---|---|---|---|
| `uz801-start` | setup guide | none | for programs |
| `uz801-status` | modem status | none | no |
| `uz801-wifi` | hotspot name, password, channel | `change`, `channel 1-11` | no |
| `uz801-lte` | LTE status and connection | `apn NAME`, `restart` | no |
| `uz801-at` | AT command to the LTE modem | `COMMAND` | no |
| `uz801-qmi` | QMI command to the LTE modem | `--help-nas`, `--nas-...`, `--dms-...` | no |
| `uz801-net` | runs a program with full network rights | `PROGRAM` | no |
| `uz801-key` | SSH keys for logging in | `add`, `generate` | no |
| `uz801-usb` | internet from the computer over USB | `on`, `off` | no |
| `uz801-bundles` | one-time choice of program bundles | none | yes |
| `uz801-extras` | smaller program groups | `install GROUP`, `remove GROUP` | for changes |
| `uz801-cleanup` | frees disk space | `backups` | yes |
| `sudo uz801-firmware` | reinstalls the LTE and Wi-Fi firmware | `FILE` | yes |
| `sudo uz801-modem-fw` | LTE firmware from a `modem` partition image | `FILE` | yes |
| `sudo verify-hardening` | full security check | none | yes |

### On the computer

| Script | What it does | Options |
|---|---|---|
| `install.bat` | installer for Windows | `-Check` only checks, `-Key FILE` uses your SSH key |
| `install.sh` | installer for Linux | `check` only checks, `KEY=FILE` uses your SSH key |
| `internet-over-usb.ps1` | shares the computer's internet with the modem | `-Off` restores the settings |

Lab commands, network permissions and program bundles are described in the [guide](docs/GUIDE.md).

## Troubleshooting

| Problem | Solution |
|---|---|
| `Connection reset` with SSH | 4 connections are already open; close one of them and wait a minute |
| `HOST IDENTIFICATION HAS CHANGED` | `ssh-keygen -R 192.168.200.1` |
| The computer does not see the modem | try another USB port, without a hub |
| The modem does not boot | enter fastboot with the button and install again |
| Forgotten `user` password | it cannot be read or reset; copy your files over SSH with your key, enter fastboot with the button and install again |
| LTE does not work after installing | [remove the LTE service limits](docs/GUIDE.md#lte-service-limits), then try the [previous kernel](docs/GUIDE.md#previous-kernel) |
| No internet after losing the network or changing LTE/3G | it returns by itself in about 5 minutes; `uz801-lte restart` reconnects at once |
| Wi-Fi does not work after installing | [return to the previous kernel](docs/GUIDE.md#previous-kernel) |
| Neither Wi-Fi nor LTE works | [reinstall the firmware](#modem-offline) |

### Fastboot mode

- With the button: unplug the modem, press reset with a paper clip, plug it in and hold for about 15 more seconds.
- Check: `.\tools\fastboot.exe devices` shows a number and the word `fastboot`.
- No driver in Windows: download the [Google USB Driver](https://developer.android.com/studio/run/win-usb) and in Device Manager point to `android_winusb.inf` and choose *Android Bootloader Interface*.
- Back to the system: `.\tools\fastboot.exe reboot`

### Modem offline

Reinstall the LTE and Wi-Fi firmware. The installer keeps a copy in `firmware\firmware.tar.gz`. It fits only the modem it came from. Do not publish it.

```powershell
scp firmware\firmware.tar.gz user@192.168.200.1:
```

Then on the modem:

```bash
sudo uz801-firmware ~/firmware.tar.gz
sudo systemctl reboot
```

## Status

Unofficial project, not affiliated with Qualcomm, Google or the modem manufacturer. Use at your own risk. The package contains no Qualcomm firmware. No license is granted for the scripts; other components are listed in [NOTICE.md](NOTICE.md).
