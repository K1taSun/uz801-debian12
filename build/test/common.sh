# shellcheck shell=bash
# Shared test functions. Every machine has its own network (netns) that plays the computer with internet.
D=/package/build/test
O=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=20)
cd /w/vm || exit 1
start() { # start VM NO [kernel parameters]
    local n=$1 nr=$2; shift 2
    [ -e "$n.qcow" ] || qemu-img create -q -f qcow2 -b base.raw -F raw "$n.qcow"
    if ! ip netns list 2>/dev/null | grep -qw "$n"; then
        ip netns add "$n"
        ip link add "v$n" type veth peer name up0 netns "$n"; ip addr add "10.77.$nr.1/24" dev "v$n"; ip link set "v$n" up
        ip netns exec "$n" sh -c "ip link set lo up; ip tuntap add tap0 mode tap; ip addr add 192.168.200.57/24 dev tap0; ip link set tap0 up
            ip addr add 10.77.$nr.2/24 dev up0; ip link set up0 up; ip route add default via 10.77.$nr.1; sysctl -qw net.ipv4.ip_forward=1
            iptables -t nat -A POSTROUTING -s 192.168.200.0/24 -o up0 -j MASQUERADE"
    fi
    local b=(); [ ! -e "$n.boot" ] || b=(-drive "file=$n.boot,format=raw,if=none,id=b,cache=unsafe" -device virtio-blk-pci,drive=b)
    : > "$n.log"
    ip netns exec "$n" qemu-system-aarch64 -M virt,gic-version=2 -cpu cortex-a53 -smp 4 -m 384 -accel tcg,thread=multi -display none \
        -serial "file:$n.log" -pidfile "$n.pid" -daemonize -kernel vmlinuz -initrd initrd.gz \
        -append "console=ttyAMA0 net.ifnames=0 panic=10 systemd.show_status=1 $*" \
        -drive "file=$n.qcow,if=none,id=d,cache=unsafe" -device virtio-blk-pci,drive=d "${b[@]}" \
        -chardev "socket,id=h,path=$n.sock,server=on,wait=off" -device virtio-serial-pci -device virtconsole,chardev=h \
        -netdev tap,id=n,ifname=tap0,script=no,downscript=no -device virtio-net-pci,netdev=n,mac=52:54:00:12:34:01,romfile=
}
boot() { # boot VM IMAGE [OFFSET_KIB] : second disk with a "boot" partition (64 MiB)
    rm -f "$1.boot"; truncate -s 66M "$1.boot"
    printf 'label: gpt\nstart=2048, size=131072, name=boot\n' | sfdisk -q "$1.boot"
    [ $(($(stat -c %s "$2") + ${3:-0} * 1024)) -le 67108864 ] || { echo "[FAIL] $2 does not fit in the boot partition"; exit 1; }
    dd if="$2" of="$1.boot" bs=512K seek=$((2 + ${3:-0} / 512)) conv=notrunc status=none
}
ready() { local _; for _ in {1..900}; do grep -q "login:" "$1.log" && break; sleep 1; done; for _ in {1..300}; do host "$1" ping -c1 -W1 192.168.200.1 >/dev/null 2>&1 && break; sleep 1; done; sleep 5; } # the USB network can come after the login prompt
power_cut() { kill -9 "$(cat "$1.pid")"; sleep 1; } # power cut
root() { python3 "$D/run-root.py" "$1" $(($2 * 3)); }  # script on stdin; x3: a slow computer must not fail the tests
host() { local n=$1; shift; ip netns exec "$n" "$@"; }
check() { # check DESCRIPTION PATTERN RESULT
    if grep -qE -- "$2" <<<"$3"; then echo "[OK]   $1"; else echo "[FAIL] $1 - expected: $2, got: $(tail -c 300 <<<"$3")"; fi
}
