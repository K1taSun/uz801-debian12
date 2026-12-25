#!/bin/bash
# bundle.sh NO NAME : installs a bundle as user, runs its programs, removes it back to the initial state
. /package/build/test/common.sh
n=b$1; start "$n" "$((10 + $1))"; ready "$n"
root "$n" 30 >/dev/null <<<'dpkg-query -W -f "\${Package}\n" | sort > /root/before; cp /usr/local/bin/uz801-extras /root/'
host "$n" expect $D/first-login.exp >/dev/null; sleep 4
w=$(host "$n" expect $D/commands.exp "$1" "uz801-usb on" "uz801-bundles" | tr -d '\r')
check "$2: internet over USB" 'Internet over USB works' "$w"; check "$2: installation" "Done: group $2" "$w"; check "$2: scripts removed" 'Installation scripts removed' "$w"
case $2 in
network) P=("nmap -sT -p22 192.168.200.1" "dig +short debian.org" "whois --version" "mtr --version" "traceroute --version" "iperf3 --version" "wg genkey" "socat -V" "nc -h" "tshark --version" "tcpdump --version") ;;
development) P=('echo "int main(){return 0;}" > a.cpp && g++ a.cpp -o a && ./a' "python3 -m venv v && v/bin/pip install --no-cache-dir six" "sqlite3 :memory: 'select 1'" "cmake --version" "gdb --version" "make --version") ;;
tools) P=("tmux new -d true" "htop --version" "ncdu --version" "rsync --version" "echo {} | jq ." "vnstat --version" "lsof -v" "strace -V" "tree --version" "zip -q z.zip .bashrc && unzip -l z.zip" "wget --version") ;;
esac
for p in "${P[@]}"; do printf 'cd /home/user; su user -c %q >/dev/null 2>&1; echo "CODE=$?"\n' "$p" | root "$n" 400 | while read -r k; do echo "$p: $k"; done; done > "$n.prog"
check "$2: all programs work (${#P[@]})" "^${#P[@]}\$" "$(grep -c 'CODE=0' "$n.prog")"; grep -v 'CODE=0' "$n.prog"
if [ "$2" = network ]; then
    w=$(host "$n" expect $D/commands.exp "" "tcpdump -c1 -i lo >/dev/null 2>&1 & sleep 3; ping -c2 127.0.0.1 >/dev/null; wait \$!; echo DUMP=\$?" "nmap -sS -p22 192.168.200.1 | grep -c 22/tcp" "timeout 300 tshark -i lo -a duration:3 >/dev/null 2>&1; echo SHARK=\$?" | tr -d "\r"); sleep 4
    check "tcpdump without sudo" "^DUMP=0" "$w"; check "nmap SYN scan without sudo" "^1$" "$w"; check "tshark without sudo" "^SHARK=0" "$w"
fi
if [ "$2" = network ]; then # shared programs: removing one group must not break another
    w=$(root "$n" 600 <<'Y'
uz801-extras install scanner | tail -1; uz801-extras remove network | tail -1; nmap --version | head -1; tshark --version | head -1
command -v whois || echo whois-removed; uz801-extras remove scanner | tail -1
Y
)
    check "shared programs: nmap stays for scanner" '^Nmap version' "$w"; check "shared programs: tshark stays" '^TShark' "$w"; check "shared programs: the rest is removed" whois-removed "$w"
    # Wi-Fi during uz801-usb: the description says it has no internet then
    check "Wi-Fi during uz801-usb is routed to usb0" 'dev usb0' "$(root "$n" 20 <<<'ip route get 9.9.9.9 from 192.168.100.5 iif wlan0; iptables-legacy -S FORWARD | grep "i wlan0 .*-o usb0"')"
else
    root "$n" 400 <<<"uz801-extras remove $2 | tail -1"
fi
w=$(root "$n" 240 <<'Y'
dpkg-query -W -f '${Package}\n' | sort | diff /root/before - && echo same-as-before; apt-get check -qq && echo apt-ok; ls -A /var/lib/uz801-extras | wc -l; [ -z "$(dpkg --audit)" ] && echo audit-ok
Y
)
check "$2: packages same as before the installation" '^same-as-before' "$w"; check "$2: apt works" '^apt-ok' "$w"; check "$2: no leftovers in uz801-extras" '^0$' "$w"
power_cut "$n"
