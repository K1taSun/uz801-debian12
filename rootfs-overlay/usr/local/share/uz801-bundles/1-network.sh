#!/bin/bash
# DESC: Network - scanning, packet capture, routes, DNS, speed tests, WireGuard
# SPACE: about 200 MB
exec /usr/local/bin/uz801-extras bundle network 400 \
    nmap tcpdump tshark mtr-tiny traceroute bind9-dnsutils whois arp-scan \
    iperf3 iftop socat netcat-openbsd conntrack wireguard-tools
