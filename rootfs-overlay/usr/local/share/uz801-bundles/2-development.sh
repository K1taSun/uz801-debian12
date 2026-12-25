#!/bin/bash
# DESC: Development - C/C++ (gcc, g++, make, cmake, gdb), Python (pip, venv), SQLite
# SPACE: about 450 MB
exec /usr/local/bin/uz801-extras bundle development 900 \
    build-essential cmake gdb pkg-config python3-dev python3-pip python3-venv sqlite3
