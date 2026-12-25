#!/usr/bin/env python3
"""dns-test.py SERVER NAME - A query with DNSSEC (instead of dig). Prints: STATUS [ad]"""
import os
import socket
import struct
import sys

STATUS = {0: 'NOERROR', 2: 'SERVFAIL', 3: 'NXDOMAIN', 5: 'REFUSED'}


def query(ident, name):
    q = b''.join(bytes([len(c)]) + c.encode() for c in name.strip('.').split('.')) + b'\0'
    # flags RD+AD; 1 question, 1 additional record: OPT with the DO bit and a random cookie.
    # Without a cookie (dig sends one too) the SERVFAIL reply about a bad signature never arrives.
    cookie = struct.pack('>HH', 10, 8) + os.urandom(8)
    return (struct.pack('>HHHHHH', ident, 0x0120, 1, 0, 0, 1) + q + struct.pack('>HH', 1, 1)
            + b'\0' + struct.pack('>HHIH', 41, 1232, 0x8000, len(cookie)) + cookie)


def main():
    ident = struct.unpack('>H', os.urandom(2))[0]
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.settimeout(5)
        s.connect((sys.argv[1], 53))
        s.send(query(ident, sys.argv[2]))
        reply = s.recv(4096)
    rid, flags = struct.unpack('>HH', reply[:4])
    if rid != ident:
        sys.exit('wrong response id')
    print(STATUS.get(flags & 15, str(flags & 15)) + (' ad' if flags & 0x20 else ''))


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    try:
        main()
    except OSError as e:
        sys.exit(f'no response: {e}')
