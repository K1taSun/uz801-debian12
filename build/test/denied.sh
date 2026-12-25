# Run in the machine as root: on every account, attempts that must fail.
# nmcli returns 0 even after "Not authorized", hence grep success.
cat > /run/attempts.sh <<'Y'
k=$1; n=0; bad=0
while IFS= read -r p; do
  n=$((n+1)); case "$k:$p" in user:nmcli*) continue;; esac # allowed for user, tested in network.sh
  timeout -k 1 60 bash -c "$p" >/dev/null 2>&1 </dev/null; r=$?
  case "$r:$k:$p" in 0:user:*hotspot-password*|0:user:*/home/user/*) ;; 0:*) echo "ALLOWED $k: $p"; bad=1;; 124:*|137:*) echo "TIMEOUT $k: $p"; bad=1;; esac # a time limit is not a refusal
done <<'Z'
cat /etc/shadow
cat /etc/gshadow
cat /etc/ssh/ssh_host_ed25519_key
cat /etc/NetworkManager/system-connections/hotspot.nmconnection
cat /home/user/hotspot-password.txt
ls /home/user/.ssh/
touch /home/user/x
touch /etc/x
touch /usr/local/bin/x
touch /usr/local/sbin/x
touch /usr/local/x
touch /usr/x
touch /etc/systemd/system/x
touch /etc/systemd/x
touch /var/lib/x
echo 0 > /proc/sys/kernel/dmesg_restrict
dmesg | grep .
ls /root/
sudo -n id
su - root -c id
nmcli connection modify lte gsm.apn x
nmcli -s -g 802-11-wireless-security.psk connection show hotspot | grep .
nmcli connection down usb 2>&1 | grep -i success
nmcli radio wifi off
systemctl --no-ask-password stop stubby
systemctl --no-ask-password reboot --when=cancel
timedatectl --no-ask-password set-time 2020-01-01
hostnamectl --no-ask-password set-hostname wrong
iptables-legacy -S
swapoff /dev/zram0
journalctl -u ssh.socket -q | grep .
Z
echo "$k: $n attempts, bad=$bad"
Y
chmod 644 /run/attempts.sh
awk -F: '$3!=0{print $1}' /etc/passwd | xargs -P 4 -I{} sh -c 'cd /; setsid -w setpriv --reuid={} --regid=$(id -g {}) --init-groups env -i HOME=/tmp PATH=/usr/sbin:/usr/bin:/sbin:/bin bash /run/attempts.sh {} 2>&1'
