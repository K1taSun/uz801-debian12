#!/usr/bin/env python3
"""check-rootfs.py ROOTFS [OLD_ROOTFS]
Gate before packing the image: private data (also inside archives), modes, libraries, services.
OLD_ROOTFS: known secrets from the old image are searched for in the new one (values are never printed)."""
import gzip
import hashlib
import io
import os
import re
import stat
import struct
import sys
import tarfile

R = sys.argv[1].rstrip('/')
OLD = sys.argv[2].rstrip('/') if len(sys.argv) > 2 else None
errors = []


def result(desc, bad):
    print(('  [OK]   ' if not bad else '  [FAIL] ') + desc + ('' if not bad else ': ' + '; '.join(map(str, bad[:12]))))
    if bad:
        errors.append(desc)


def files(root):
    for d, ds, fs in os.walk(root):
        for f in fs:
            p = os.path.join(d, f)
            if stat.S_ISREG(os.lstat(p).st_mode):
                yield p


def contents(p, data, depth=0):
    """the file and the contents of nested tar/gz archives"""
    yield p, data
    if depth > 3:
        return
    if data[:2] == b'\x1f\x8b':
        try:
            yield from contents(p + '!gz', gzip.decompress(data), depth + 1)
        except (OSError, EOFError):
            pass
    elif len(data) > 512 and data[257:262] == b'ustar':
        for m in (t := tarfile.open(fileobj=io.BytesIO(data))):
            if m.isfile():
                yield from contents(f'{p}!{m.name}', t.extractfile(m).read(), depth + 1)


# --- known secrets from the old image (in memory only)
secrets, efs = set(), set()
if OLD:
    for p in files(OLD + '/var/backups'):
        for n, d in contents(p, open(p, 'rb').read()):
            b = n.rsplit('/', 1)[-1]
            if re.fullmatch(r'(modemst1|modemst2|fsg)\.bin', b):
                efs.add(hashlib.sha256(d).digest())
                secrets |= {d[i:i + 64] for i in range(0, len(d) - 64, 65536) if len(set(d[i:i + 64])) > 24}
            elif b.endswith('.nmconnection'):
                secrets |= {x for x in re.findall(rb'^(?:psk|ssid)=(.+)$', d, re.M) if len(x) >= 8 and x != b'1234567890'}
            elif re.fullmatch(r'shadow-?', b):
                secrets |= {l.split(b':')[1] for l in d.splitlines() if l.split(b':')[1][:1] == b'$'}
            elif b.startswith('ssh_host_') and not b.endswith('.pub'):
                secrets |= {x for x in d.split(b'\n')[2:5] if len(x) > 40}
            elif b.startswith('ssh_host_'):
                secrets.add(d.split()[1])
            elif b == 'machine-id' and len(d.strip()) == 32:
                secrets.add(d.strip())
    print(f'  patterns from the old image: {len(secrets)} secrets, {len(efs)} EFS files')
    # check of the scanner itself: these patterns MUST be found in the old image
    hits = set()
    for p in files(OLD + '/var/backups'):
        for n, d in contents(p, open(p, 'rb').read()):
            hits |= {s for s in secrets if s in d}
    result('the scanner finds every pattern in the old image', [f'{len(secrets - hits)} not found'] if secrets - hits or not secrets else [])

# md5 sums from packages: an unchanged Debian file may contain test keys (libgnutls)
MD5 = {}
for f in os.listdir(R + '/var/lib/dpkg/info'):
    if f.endswith('.md5sums'):
        for l in open(f'{R}/var/lib/dpkg/info/{f}', encoding='utf8'):
            m, q = l.rstrip('\n').split('  ', 1)
            MD5['/' + q if q.startswith('usr/') or not re.match('(lib|bin|sbin)/', q) else '/usr/' + q] = m


def from_debian(k, d):
    return MD5.get(k) == hashlib.md5(d).hexdigest()


found, keys, efsn, arch = [], [], [], 0
for p in files(R):
    data = open(p, 'rb').read()
    for n, d in contents(p, data):
        k = n[len(R):]
        arch += '!' in n
        if any(s in d for s in secrets):
            found.append(k)
        # the PEM header alone also appears in libraries; a key is the header + base64 data
        if re.search(rb'-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----\s+[A-Za-z0-9+/=\s]{100,}', d) and not from_debian(k, data):
            keys.append(k)
        if re.search(r'(modemst[12]|fsg|fsc|persist)\.(bin|img)$', n) or hashlib.sha256(d).digest() in efs:
            efsn.append(k)
print(f'  also searched {arch} items inside archives')
result('no known secrets from the old stick', found)
result('no private keys', keys)
result('no radio data (EFS)', efsn)


def rd(p):
    return open(R + p, encoding='utf8', errors='replace').read()


sh = {l.split(':')[0]: l.split(':') for l in rd('/etc/shadow').splitlines()}
result('root has no password, user has the start password to be changed', [] if sh['root'][1] in '*!' and sh['user'][1].startswith('$6$') and sh['user'][2] == '0' else ['shadow'])
result('the root account is not expired (otherwise package installs break)', [] if sh['root'][2] not in ('', '0') else ['shadow'])
result('plain DNS from the modem is blocked (IPv4 and IPv6)', [v for v in ('v4', 'v6') if len(re.findall(r'^-A OUTPUT ! -o lo -p (?:udp|tcp) --dport 53 -j (?:REJECT|DROP)$', rd('/etc/iptables/rules.' + v), re.M)) != 2])
result('hotspot: placeholder password', [] if 'psk=set-on-first-boot' in rd('/etc/NetworkManager/system-connections/hotspot.nmconnection') else ['psk'])
result('only the hotspot/lte/usb profiles', [x for x in os.listdir(R + '/etc/NetworkManager/system-connections') if x not in ('hotspot.nmconnection', 'lte.nmconnection', 'usb.nmconnection')])
result('no host keys, machine-id, history, backups', [p for p in ('/etc/ssh/ssh_host_ed25519_key', '/root/.bash_history', '/home/user/.bash_history', '/home/user/hotspot-password.txt', '/home/user/.ssh/authorized_keys') if os.path.exists(R + p)]
      + (['machine-id'] if rd('/etc/machine-id').strip() else []) + os.listdir(R + '/var/backups'))
result('no Docker/build leftovers', [p for p in ('/.dockerenv', '/usr/sbin/policy-rc.d') if os.path.exists(R + p)] + ([] if 'nameserver 127.0.0.1' in rd('/etc/resolv.conf') else ['resolv.conf']))

# --- modes
writable, suid, dangling = [], [], []
OK_SUID = {'/usr/bin/' + x for x in 'chage expiry mount passwd ping ssh-agent su sudo umount'.split()} | {
    '/usr/lib/dbus-1.0/dbus-daemon-launch-helper', '/usr/lib/polkit-1/polkit-agent-helper-1', '/usr/sbin/unix_chkpwd'}
for d, ds, fs in os.walk(R):
    for x in [d] + [os.path.join(d, f) for f in fs]:
        st = os.lstat(x)
        k = x[len(R):] or '/'
        if stat.S_ISLNK(st.st_mode):
            continue
        if st.st_mode & 0o002 and not st.st_mode & 0o1000:
            writable.append(k)
        if stat.S_ISREG(st.st_mode) and st.st_mode & 0o6000 and k not in OK_SUID:
            suid.append(k)
result('nothing is world-writable', writable)
result('SUID/SGID only from the list', suid)
result('/lib is a symlink to usr/lib', [] if os.path.islink(R + '/lib') and os.readlink(R + '/lib') == 'usr/lib' else ['/lib'])


# --- network rights: only the "netdev" group, only inheritable (flag i), never the effective ones
grp = {l.split(':')[0]: l.split(':')[3].split(',') for l in rd('/etc/group').splitlines()}
result('netdev: only the user account', [] if grp.get('netdev') == ['user'] else [grp.get('netdev')])
caps, bad = [], []
for p in files(R):
    try:
        c = os.getxattr(p, 'security.capability')
    except OSError:
        continue
    _, permitted, inheritable = struct.unpack_from('<III', c)
    caps.append(p[len(R):])
    if permitted or inheritable & ~(1 << 10 | 1 << 12 | 1 << 13):
        bad.append(p[len(R):])
result(f'file capabilities only through pam_cap ({len(caps)} programs)', bad + [x for x in ('/usr/bin/ip', '/usr/sbin/iw', '/usr/sbin/xtables-legacy-multi', '/usr/bin/setpriv') if x not in caps])
pam = rd('/etc/pam.d/common-auth')
result('PAM: network rights and lock after wrong passwords', [x for x in ('pam_cap.so', 'pam_faillock.so preauth', 'pam_faillock.so authfail') if x not in pam])
held = {b.split('\n')[0].split(': ')[1] for b in rd('/var/lib/dpkg/status').split('\n\n') if '\nStatus: hold ' in b}
result('LTE packages with replaced files are held back from updates', [x for x in ('libqmi-glib5', 'libqmi-proxy', 'libqmi-utils', 'libmbim-glib4', 'libmbim-proxy', 'libqrtr-glib0', 'libqrtr1', 'qrtr-tools') if x not in held])


# --- libraries: DT_NEEDED of every ELF file
def needed(d):
    o, = struct.unpack_from('<Q', d, 32)
    es, n = struct.unpack_from('<HH', d, 54)
    ph = [struct.unpack_from('<IIQQQQQQ', d, o + i * es) for i in range(n)]
    dy = next(((p[2], p[5]) for p in ph if p[0] == 2), None)
    if not dy:
        return []
    ent = [struct.unpack_from('<QQ', d, k) for k in range(dy[0], dy[0] + dy[1], 16)]
    st = next((v for t, v in ent if t == 5), None)
    if st is None:
        return []
    b = next(p[2] + st - p[3] for p in ph if p[0] == 1 and p[3] <= st < p[3] + p[5])
    return [d[b + v:d.index(b'\0', b + v)].decode() for t, v in ent if t == 1]


libs = {f for d, _, fs in os.walk(R + '/usr') if '/lib' in d for f in fs if '.so' in f}
missing, elf = [], 0
for p in files(R + '/usr'):
    if '/modules/' in p or '/firmware/' in p:
        continue
    with open(p, 'rb') as f:
        if f.read(5) != b'\x7fELF\x02':
            continue
        f.seek(0)
        d = f.read()
    elf += 1
    missing += [f'{p[len(R):]} -> {l}' for l in needed(d) if l not in libs]
# optional tc plugin for ATM networks; iproute2 does not require libatm1
missing = [b for b in missing if b != '/usr/lib/aarch64-linux-gnu/tc/q_atm.so -> libatm.so.1']
changed = [k for k, m in MD5.items() if os.path.isfile(R + k) and not os.path.islink(R + k) and hashlib.md5(open(R + k, 'rb').read()).hexdigest() != m]
# QMI/MBIM tools compiled by OpenStick (newer than in Debian) - allowed only if identical to the old image
OPENSTICK = {'/usr/bin/qmicli', '/usr/bin/qmi-network', '/usr/bin/qmi-firmware-update', '/usr/libexec/qmi-proxy', '/usr/libexec/mbim-proxy',
             '/usr/lib/aarch64-linux-gnu/libqrtr-glib.so.0.0.0'}
if OLD:
    changed = [k for k in changed if k not in OPENSTICK or open(R + k, 'rb').read() != open(OLD + k, 'rb').read()]
result(f'files match the Debian package sums ({len(MD5)} entries)', changed)
result(f'libraries complete ({elf} ELF files)', missing)

# --- services and files that access depends on
for d, _, fs in os.walk(R + '/etc/systemd/system'):
    for f in fs:
        p = os.path.join(d, f)
        if os.path.islink(p):
            t = os.readlink(p)
            if t != '/dev/null' and not os.path.exists(R + t if t.startswith('/') else os.path.join(d, t)):
                dangling.append(p[len(R):])
result('no services pointing to missing files', dangling)
W = '/etc/systemd/system/'
REQUIRED = [W + 'swap.target.wants/uz801-zram.service', W + 'sysinit.target.wants/uz801-firstboot.service', W + 'sockets.target.wants/ssh.socket',
        W + 'gt.target.wants/gt@rndis-os-desc.service', '/etc/udev/rules.d/90-uz801-gadget-managed.rules', '/etc/udev/rules.d/99-udc.rules',
        W + 'ModemManager.service.d/10-uz801.conf', '/usr/local/bin/gt', '/usr/lib/aarch64-linux-gnu/libconfig.so.9', '/boot/config-6.12.123-uz801',
        '/usr/local/sbin/uz801-firmware', '/usr/lib/firmware/regulatory.db',
        '/usr/lib/modules/6.12.123-uz801/modules.dep', '/usr/lib/modules/6.12.121-uz801/modules.dep', '/var/lib/hardening-2026/kmods.enabled', '/var/lib/uz801-firstboot/pending',
        '/usr/local/bin/uz801-bundles', '/usr/local/share/uz801-bundles/1-network.sh', '/usr/share/dnsmasq-base/trust-anchors.conf',
        '/etc/polkit-1/rules.d/50-uz801-network.rules', '/usr/share/pam-configs/capability', '/usr/local/sbin/uz801-netcaps']
for u in 'ModemManager NetworkManager dnsmasq hardening-kmods msm8916-opt netfilter-persistent qrtr-ns regen-ssh-hostkeys rmtfs stubby wpa_supplicant'.split():
    REQUIRED.append(W + f'multi-user.target.wants/{u}.service')
QC = re.compile(rb'QC_IMAGE_VERSION_STRING=|IMAGE_VARIANT_STRING=')
closed = []
for d, _, fs in os.walk(R):
    for f in fs:
        p = os.path.join(d, f)
        if os.path.islink(p) or not os.path.isfile(p):
            continue
        if re.search(r'\.(mbn|mdt|b\d\d)$|WCNSS_|^NON-HLOS', f) or QC.search(open(p, 'rb').read()):
            closed.append(p[len(R):])
result('no closed firmware', closed)
LAB = 'net/sched/sch_netem net/sched/sch_htb net/sched/sch_tbf net/xfrm/xfrm_user net/ipv4/esp4 net/ipv6/esp6 net/netfilter/xt_policy drivers/net/gtp net/sctp/sctp ' \
      'net/ipv4/gre net/ipv4/ip_gre net/ipv4/ipip drivers/net/dummy drivers/net/bonding/bonding drivers/net/vrf net/netfilter/nf_conntrack_netlink'
result('modules for labs are in place', [m for m in LAB.split() if not os.path.exists(f'{R}/usr/lib/modules/6.12.123-uz801/kernel/{m}.ko')])
result('the kernel supports file capabilities', [] if 'CONFIG_EXT4_FS_SECURITY=y\n' in open(R + '/boot/config-6.12.123-uz801', encoding='utf8').read() else ['CONFIG_EXT4_FS_SECURITY'])
result('critical services and files are in place', [x for x in REQUIRED if not os.path.lexists(R + x)])
if OLD:
    def settings(root, d):
        """relative path -> content; in text files without comments, blank lines and the hotspot password"""
        out = {}
        for p in files(root + d):
            b = open(p, 'rb').read()
            if b'\0' not in b:
                b = b'\n'.join(l for l in b.splitlines() if l.strip() and not re.match(rb'\s*#|psk=', l))
            out[p[len(root):]] = hashlib.sha256(b).digest()
        return out

    diff = []
    for d in ('/usr/lib/firmware', '/usr/lib/modules/6.12.121-uz801', '/etc/NetworkManager', '/etc/ssh', '/etc/dnsmasq.d', '/etc/stubby', '/etc/sudoers.d'):
        o, n = settings(OLD, d), settings(R, d)
        diff += [k for k in sorted(o.keys() | n.keys()) if o.get(k) != n.get(k)
                 and k != '/etc/sudoers.d/20-uz801-network'
                 and not (k not in n and re.match(r'/usr/lib/firmware/(qcom|skl_hda|mba|mcfg|modem|wcnss|wlan)', k))]
    for v in ('v4', 'v6'):  # the only difference: plain DNS from the modem itself is blocked
        o, n = ([l for l in open(f'{r}/etc/iptables/rules.{v}', encoding='utf8').read().splitlines()
                 if not l.startswith(('#', '-A OUTPUT ! -o lo '))] for r in (OLD, R))
        if o != n:
            diff.append(f'rules.{v}')
    result('previous kernel modules, network, SSH, DNS and firewall settings identical to the old image', diff)
print('RESULT:', 'ERRORS ' + str(len(errors)) if errors else 'OK')
sys.exit(bool(errors))
