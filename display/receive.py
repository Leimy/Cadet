#!/usr/bin/env python3
"""9vz -console child. Stdin and stdout are the connected vsock stream."""
import os
from pathlib import Path
import struct
import sys

W, H = 384, 240


def receive(stream):
    frame = bytearray()
    for y in range(H):
        header = b'y' + struct.pack('<Iiiii', 0, 0, y, W, y+1)
        if stream.read(len(header)) != header:
            raise ValueError(f"invalid surface rectangle at row {y}")
        row = stream.read(W*4)
        if len(row) != W*4 or row[3::4] != b'\xff'*W:
            raise ValueError("short or non-opaque row")
        frame.extend(row)
    if stream.read(1) != b'v':
        raise ValueError("expected one libdraw flush")
    return frame


if __name__ == "__main__":
    if sys.argv[1:] != ["-0"]:
        sys.exit("run through the 9vz console listener")
    frame = receive(sys.stdin.buffer)
    Path(os.environ['CADET_FRAME']).write_bytes(frame)
    os.write(1, b'\x06')
    # Keep the framework's socket alive until Keel powers off.
    os.read(0, 1)
