# Guide

Back to the [README](../README.md).

- [System](#system)
- [Labs](#labs)
- [Network permissions](#network-permissions)
- [Program bundles](#program-bundles)
- [LTE service limits](#lte-service-limits)
- [Previous kernel](#previous-kernel)
- [Test coverage](#test-coverage)

## System

| | |
|---|---|
| **DNS** | DNS over TLS (stubby, Quad9 and Cloudflare) |
| **Memory** | zram (lz4), 256 MB swap file |
| **Firewall** | iptables |

## Labs

| Task | Command on the modem |
|---|---|
| Signal and cells | `uz801-qmi --nas-get-signal-info`, `uz801-qmi --nas-get-cell-location-info` |
| LTE or 3G first | `mmcli -m any --set-allowed-modes='3g\|4g' --set-preferred-mode=4g` or `=3g`, then `uz801-lte restart` |
| Delay and packet loss | `tc qdisc replace dev usb0 root netem delay 100ms 20ms loss 1%` |
| Speed limit | `tc qdisc replace dev usb0 root tbf rate 5mbit burst 32kbit latency 400ms` |
| Remove the limits | `tc qdisc replace dev usb0 root cake besteffort` |
| IPsec (ESP) | `ip xfrm state`, `ip xfrm policy` |
| GTP-U tunnel interface | `ip link add gtp0 type gtp role sgsn` |
| LTE data counters | `ip -s link show wwan0` |
| Tunnels | `ip link add NAME type gre remote ADDRESS local ADDRESS`, also `ipip`, `sit`, `vxlan`, `wireguard` |
| Virtual links | `ip link add NAME type dummy`, also `bridge`, `bond`, `macvlan`, `veth`, `vlan`, `vrf` |
| Open connections | `conntrack -L` (network bundle) |
| Wi-Fi country, for channels 12 and 13 | `iw reg set PL` |

SCTP sockets also work. The modules load only when they are used. The modem is an LTE and 3G client (Cat 4, no 2G or 5G); it cannot act as a base station or show RRC and NAS signalling.

## Network permissions

The `user` account is in the `netdev` group and works without `sudo` with:

- NetworkManager and ModemManager (`nmcli`, `mmcli`),
- `ip`, `iw`, `tc`, `iptables`, `tcpdump`, `nmap`, `tshark`,
- restarting NetworkManager, ModemManager, wpa_supplicant, dnsmasq and stubby.

Any program running as `user` can therefore change the network, turn off the firewall or change LTE modem settings. Other accounts have none of these rights. To remove them, run `sudo gpasswd -d user netdev` and log in again.

After 10 wrong passwords the account is locked for 5 minutes. SSH keys keep working.

## Program bundles

| Bundle | Contents | Space |
|---|---|---|
| Network | nmap, tshark, tcpdump, mtr, iperf3, WireGuard | about 200 MB |
| Development | C/C++, cmake, gdb, Python, SQLite | about 450 MB |
| Tools | tmux, htop, rsync, jq, strace | about 12 MB |

To install them without a SIM card, run this in PowerShell as administrator, then `uz801-usb on` and `uz801-bundles` on the modem:

```powershell
powershell -ExecutionPolicy Bypass -File .\internet-over-usb.ps1
```

When you are done, run `uz801-usb off` on the modem and the same PowerShell script with `-Off`.

## LTE service limits

The services `rmtfs` and `qrtr-ns` run with reduced rights. To remove these limits, run on the modem:

```bash
sudo rm /etc/systemd/system/{rmtfs,qrtr-ns}.service.d/20-sandbox.conf
sudo systemctl reboot
```

## Previous kernel

The image also contains the modules of kernel 6.12.121. Enter fastboot mode and run:

```powershell
.\tools\fastboot.exe flash boot images\rescue\boot-6.12.121-uz801.img
.\tools\fastboot.exe reboot
```

Use it only after the first boot has finished. This kernel image contains no firmware and no SSH key. With it `ip`, `iw`, `tc`, `iptables`, `tcpdump`, `nmap` and `tshark` need `sudo`. Delay, loss and speed limits, IPsec, GTP, GRE, IPIP, `dummy`, `bond`, `vrf`, SCTP and `conntrack -L` do not work, and the LTE data counters stay at 0.

## Test coverage

- The tools bundle was tested only in virtual machines.
- IPsec and GTP were tested only up to setting up the tunnel, without traffic.
- The recovery of the LTE driver after a missed wakeup was tested only with a simulated modem. On the modem the LTE link does not sleep by default.
- 3G data is not confirmed: the 3G network in range refused the test SIM card.
