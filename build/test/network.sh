#!/bin/bash
# network.sh : network rights of "user" without sudo, refusals for other accounts, lock after wrong passwords
. /package/build/test/common.sh
rm -f /w/nkey*; ssh-keygen -q -t ed25519 -N '' -f /w/nkey
start n 5 "uz801.key=$(cut -d' ' -f1,2 /w/nkey.pub | tr ' ' ,)"; ready n
root n 60 >/dev/null <<'Y'
useradd -m -s /bin/bash guest
cat > /usr/local/bin/t-net <<'T'
#!/bin/bash
t() { local n=$1; shift; timeout -k 1 60 "$@" >/dev/null 2>&1 </dev/null; case $? in 0) echo "YES $n";; 124|137) echo "SLOW $n";; *) echo "no $n";; esac; } # a time limit is not a refusal
nm() { timeout 20 nmcli "$@" 2>&1 </dev/null | grep -qiE 'error|not authorized|insufficient' && return 1; return 0; }
export -f nm
echo "nm-yes $(nmcli general permissions | awk '$2=="yes"' | wc -l)"
t nm-modify bash -c 'nm connection modify lte gsm.apn internet'
t nm-radio bash -c 'nmcli radio wwan off; [ "$(nmcli radio wwan)" = disabled ] && nmcli radio wwan on' # nmcli returns 0 even when refused
t mm-control pkcheck --action-id org.freedesktop.ModemManager1.Device.Control --process $$
t restart-dns systemctl --no-ask-password restart dnsmasq
t link-add ip link add dmy9 type dummy; t link-del ip link del dmy9
t route ip route add 203.0.113.0/24 dev lo; ip route del 203.0.113.0/24 dev lo 2>/dev/null
t wifi-scan bash -c 'for i in 1 2 3 4; do iw dev wlan0 scan && exit; sleep 4; done; exit 1' # busy while the hotspot starts
t wifi-monitor iw phy phy0 interface add mon9 type monitor; t wifi-monitor-del iw dev mon9 del
t tc tc qdisc replace dev lo root pfifo
t firewall-add iptables -A OUTPUT -d 203.0.113.1 -j ACCEPT; t firewall-del iptables -D OUTPUT -d 203.0.113.1 -j ACCEPT
t firewall6 ip6tables -S
t raw-python uz801-net python3 -c 'import socket;socket.socket(socket.AF_PACKET,socket.SOCK_RAW,3)'
t port80 uz801-net python3 -c "import socket;s=socket.socket();s.bind(('0.0.0.0',80))"
t script-wifi uz801-wifi channel 11
t script-usb bash -c 'uz801-usb off'
echo "-- forbidden"
t X-shadow cat /etc/shadow; t X-etc touch /etc/x; t X-sudo sudo -n id; t X-extras sudo -n uz801-extras install comfort
t X-stop systemctl --no-ask-password stop dnsmasq; t X-restart-ssh systemctl --no-ask-password restart ssh.socket
t X-setuid uz801-net python3 -c 'import os;os.setuid(0)'; t X-shadow-net uz801-net cat /etc/shadow
t X-netns ip netns add x; t X-qmi-device uz801-qmi --device=/etc/shadow --dms-get-ids; t X-qmi-file uz801-qmi --pdc-load-config=/etc/shadow
t X-qmi-short uz801-qmi -d /etc/shadow; t X-wifi-arg sudo -n uz801-wifi show; t X-wifi-inject uz801-wifi channel '1;id'; t X-disk head -c1 /dev/vda
T
chmod 755 /usr/local/bin/t-net
Y
host n expect $D/first-login.exp >/dev/null; sleep 4
expect_all() { # expect_all DESCRIPTION OUTPUT : everything allowed before the line, nothing after it
    check "$1: NetworkManager rights" '^nm-yes 17$' "$2"
    check "$1: all network actions work" '^0$' "$(sed '/^-- forbidden/,$d' <<<"$2" | grep -c '^\(no\|SLOW\) ')"; sed '/^-- forbidden/,$d' <<<"$2" | grep '^\(no\|SLOW\) '
    check "$1: forbidden actions refused" '^15$' "$(grep -c '^no X-' <<<"$2")"; grep '^\(YES\|SLOW\) X-' <<<"$2"
}
w=$(host n expect $D/commands.exp "" t-net | tr -d '\r'); sleep 4
expect_all "user, password login" "$w"
if grep -q '\[sudo\]' <<<"$w"; then echo "[FAIL] a sudo password was needed"; else echo "[OK]   no sudo password needed"; fi
w=$(host n ssh "${O[@]}" -o BatchMode=yes -i /w/nkey user@192.168.200.1 t-net 2>&1 </dev/null); sleep 4
expect_all "user, key login" "$w"
w=$(root n 300 <<'Y'
su - guest -c t-net > /tmp/g; echo "guest-yes $(grep -c '^\(YES\|SLOW\)' /tmp/g)"; grep '^\(YES\|SLOW\)' /tmp/g; grep nm-yes /tmp/g
# AT: a pseudo-terminal plays the modem
python3 - <<'P' & sleep 2
import os,pty,time
m,s=pty.openpty(); os.symlink(os.ttyname(s),'/tmp/at'); os.chmod(os.ttyname(s),0o666)
import tty; tty.setraw(s)
while True:
    c=os.read(m,100)
    os.write(m,b'\r\n+CSQ: 15,99\r\n\r\nOK\r\n' if b'CSQ' in c else b'\r\nERROR\r\n')
P
echo "at $(UZ801_AT_PORT=/tmp/at uz801-at AT+CSQ | tr '\n' ' ')"; UZ801_AT_PORT=/tmp/at uz801-at AT+BAD >/dev/null; echo "at-error $?"
kill %1; wait %1 2>/dev/null; rm -f /tmp/at
# another program takes some of the answers; the modem repeats them, so every command must succeed and arrive exactly once
python3 - <<'P' &
import os,pty,select,tty
m,s=pty.openpty(); tty.setraw(s); n=0
os.symlink(os.ttyname(s),'/tmp/at')
if os.fork()==0:
    f=os.open(os.ttyname(s),os.O_RDWR|os.O_NONBLOCK|os.O_NOCTTY)
    while os.getppid()!=1:
        if select.select([f],[],[],1)[0]:
            try: os.read(f,4096)
            except BlockingIOError: pass
    os._exit(0)
while True:
    if select.select([m],[],[],0.02)[0]:
        n+=os.read(m,100).count(b'\r'); open('/tmp/at-n','w').write(str(n))
    if n: os.write(m,b'\r\n+CSQ: 15,99\r\n\r\nOK\r\n')
P
T=$!; sleep 2; ok=0; for _ in {1..20}; do ! UZ801_AT_PORT=/tmp/at timeout 20 uz801-at AT+CSQ 2>&1 | grep -q '^OK' || ok=$((ok+1)); done; echo "at-shared $ok $(cat /tmp/at-n)"
kill $T
# capabilities come back after a package is reinstalled
setcap -r /usr/sbin/iw; echo '#!/bin/sh' > /dev/null; sh -c "$(sed -n 's/.*{ "\(.*\)"; };/\1/p' /etc/apt/apt.conf.d/91uz801-netcaps)"; echo "again $(getcap /usr/sbin/iw)"
visudo -cq && echo sudoers-ok; systemctl show -p LoadState,ProtectSystem rmtfs qrtr-ns openstick-cpuguard | grep -c 'ProtectSystem=\(full\|strict\)'
Y
)
check "guest: no network rights" '^guest-yes 0$' "$w"; check "uz801-at: answer" '^at \+CSQ: 15,99 *OK' "$w"; check "uz801-at: error code" '^at-error 1$' "$w"; check "uz801-at: busy port, every command sent once" '^at-shared 20 20$' "$w"
check "rights return after a package change" '^again .*=ei$' "$w"; check "sudoers valid" sudoers-ok "$w"; check "service limits loaded" '^3$' "$w"
# lock: 10 wrong passwords close the account for passwords for 5 minutes, but not for keys or root
w=$(root n 200 <<'Y'
faillock --user user --reset
cat > /tmp/p.py <<'P'
import os,pty,sys,time
def su(pw):
    pid,fd=pty.fork()
    if pid==0: os.setuid(int(sys.argv[1])); os.execlp('su','su','user','-c','echo LOGGED-IN')
    out=b''; sent=False
    try:
        while True:
            out+=os.read(fd,1000)
            if not sent and b'assword' in out: time.sleep(.5); os.write(fd,pw.encode()+b'\n'); sent=True
    except OSError: pass
    os.waitpid(pid,0); return b'LOGGED-IN' in out
good='Vm-Test-7391-abc'
print('before',su(good)); [su('wrong-password') for _ in range(10)]; print('locked',not su(good))
P
python3 /tmp/p.py $(id -u guest); faillock --user user | grep -c ' V$'
Y
)
check "correct password works" '^before True' "$w"; check "locked after 10 wrong passwords" '^locked True' "$w"
check "the key still works during the lock" '^uid=1000' "$(host n ssh "${O[@]}" -o BatchMode=yes -i /w/nkey user@192.168.200.1 id 2>&1 </dev/null)"; sleep 4
root n 20 >/dev/null <<<'faillock --user user --reset'
check "password works again after the lock" ALLOWED-IN "$(host n expect $D/try-login.exp user Vm-Test-7391-abc)"
power_cut n
