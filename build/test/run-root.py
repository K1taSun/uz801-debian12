#!/usr/bin/env python3
"""run-root.py VM LIMIT_S  (script on stdin) - runs it as root in the test machine and prints the output"""
import base64, os, socket, sys, time
n, lim = sys.argv[1], float(sys.argv[2])
k = os.urandom(4).hex()
s = socket.socket(socket.AF_UNIX); s.connect(f'/w/vm/{n}.sock'); s.settimeout(.5)
buf = b''
def wait_for(z, t):
    global buf
    e = time.time() + t
    while z not in buf and time.time() < e:
        try: buf += s.recv(65536)
        except TimeoutError: pass
    return z in buf
def cmd(c, i, t=90):
    s.sendall(c.encode() + f'; echo A{i}""_{k}\n'.encode())
    if not wait_for(f'A{i}_{k}'.encode(), t): sys.exit(f'<<the console does not answer at step {i}>>\n' + buf.decode('utf8', 'replace')[-500:])
s.sendall(b'\n'); time.sleep(.3)
cmd('stty -echo cols 250; rm -f /run/t.b64', 0)
d = base64.b64encode(sys.stdin.buffer.read()).decode()
for i in range(0, len(d), 900):
    cmd(f'echo {d[i:i+900]} >> /run/t.b64', i + 1)
buf = b''
s.sendall(f'base64 -d /run/t.b64 > /run/t.sh; echo S_""{k}; bash /run/t.sh </dev/null 2>&1; echo E_""{k}\n'.encode())
ok = wait_for(f'E_{k}'.encode(), lim)
o = buf.decode('utf8', 'replace').replace('\r', '').split(f'S_{k}\n', 1)[-1].split(f'E_{k}')[0].rstrip()
print(o + ('' if ok else '\n<<TIME LIMIT EXCEEDED>>'))
