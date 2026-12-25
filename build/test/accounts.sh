#!/bin/bash
# accounts.sh : SSH login, commands and refusals on different accounts
. /package/build/test/common.sh
rm -f /w/key*; ssh-keygen -q -t ed25519 -N '' -f /w/key; ssh-keygen -q -t ed25519 -N '' -f /w/key2
start a 3 "uz801.key=$(cut -d' ' -f1,2 /w/key.pub | tr ' ' ,)"; ready a
root a 40 >/dev/null <<'Y'
useradd -m -s /bin/bash guest; echo guest:Guest-Test-551x | chpasswd
useradd -m -s /bin/bash -G sudo second; echo second:Second-Test-551x | chpasswd
Y
check "first login and guide" SHELL-OK "$(host a expect $D/first-login.exp; sleep 4; host a expect $D/first-login.exp)"; sleep 4
while read -r u pw want; do check "SSH $u / $pw" "$want" "$(host a expect $D/try-login.exp "$u" "$pw")"; sleep 4; done <<'Y'
root 1234567890 refused
guest Guest-Test-551x refused
second Second-Test-551x refused
user 1234567890 refused
user Vm-Test-7391-abc ALLOWED-IN
Y
check "SSH with the key from the installer" '^uid=1000' "$(host a ssh "${O[@]}" -o BatchMode=yes -i /w/key user@192.168.200.1 id 2>&1 </dev/null)"; sleep 4
for i in 1 2 3 4; do host a ssh "${O[@]}" -o BatchMode=yes -i /w/key user@192.168.200.1 'echo IN; sleep 300' > "/w/s$i" 2>&1 </dev/null & done
for _ in {1..90}; do [ "$(cat /w/s[1-4] | grep -c '^IN')" = 4 ] && break; sleep 1; done
check "SSH: four windows at once" '^4$' "$(cat /w/s[1-4] | grep -c '^IN')"
check "SSH: the fifth is refused" 'reset|closed' "$(host a ssh "${O[@]}" -o BatchMode=yes -i /w/key user@192.168.200.1 id 2>&1 </dev/null)"
pkill -f 'echo IN'; wait; sleep 4
w=$(host a expect $D/commands.exp "" "uz801-wifi change" "uz801-wifi" "uz801-wifi channel 6; echo CHANNEL=\$?" "sudo verify-hardening | grep 'FAIL\\|WARN\\|PASS='" | tr -d '\r'); sleep 4
check "uz801-wifi change" 'Password: New-Password-1234' "$w"; check "uz801-wifi channel" 'CHANNEL=0' "$w"
# rmtfs restarts all the time without a modem, so it fails only sometimes
check "verify-hardening: only the missing modem fails" '^PASS=[0-9]{2,} other=0$' "$(grep -o 'PASS=[0-9][0-9]*' <<<"$w" | head -1) other=$(grep 'FAIL\]' <<<"$w" | grep -vc 'ModemManager does not see the modem\|rmtfs active')"; grep 'FAIL\]\|WARN\]\|PASS=' <<<"$w"
w=$( { echo "K1='$(cut -d' ' -f1,2 /w/key2.pub)'"; cat <<'Y'; } | root a 300
U() { su user -c "$1" 2>&1; }; A=/home/user/.ssh/authorized_keys
echo "cut: $(U "uz801-key add" <<<"${K1:0:50} x" | tail -1)"
printf %s "$(cat $A)" > /tmp/a; cat /tmp/a > $A # without a final newline
echo "new: $(uz801-key add <<<"$K1 new" | tail -1)"; echo "keys: $(ssh-keygen -lf $A | wc -l)"; echo "in root: $(ls -A /root/.ssh | wc -l)"
for u in root guest user; do timeout -k 1 60 script -qec "su - $u" /tmp/s < <(sleep 40; echo; echo exit) >/dev/null 2>&1; echo "question $u: $(grep -c 'Programs to install' /tmp/s)"; done
echo "guest: $(su guest -c 'uz801-key; uz801-start; uz801-wifi' 2>&1 | grep -c 'only \(works on \)\?the user account')"
mv /home/user/hotspot-password.txt /tmp/h; echo target > /root/target; ln -s /root/target /home/user/hotspot-password.txt; uz801-wifi channel 1 >/dev/null 2>&1; echo "symlink: $(cat /root/target)"; rm /home/user/hotspot-password.txt; mv /tmp/h /home/user/hotspot-password.txt
Y
)
check "cut key rejected" '^cut: The key is damaged' "$w"; check "new key on its own line" '^keys: 2' "$w"; check "sudo uz801-key does not write to root" '^in root: 0' "$w"
check "question about programs: not for root" '^question root: 0' "$w"; check "question about programs: not for guest" '^question guest: 0' "$w"; check "question about programs: for user" '^question user: 1' "$w"
check "other account: clear message" '^guest: 3' "$w"; check "uz801-wifi does not write through a symlink" '^symlink: target' "$w"
check "SSH with the new key" '^uid=1000' "$(host a ssh "${O[@]}" -o BatchMode=yes -i /w/key2 user@192.168.200.1 id 2>&1 </dev/null)"
w=$(root a 700 < $D/denied.sh)
check "refusals: accounts checked" '^28$' "$(grep -c 'attempts, bad=0' <<<"$w")"; check "refusals: nothing forbidden is allowed" '^0$' "$(grep -c ALLOWED <<<"$w")"; grep 'ALLOWED\|TIMEOUT' <<<"$w"
power_cut a
