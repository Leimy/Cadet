"""Append only the board grant and the initial EL0 program to the audited kernel."""
from pathlib import Path
from struct import pack_into
import argparse

parser = argparse.ArgumentParser()
parser.add_argument('--network', action='store_true')
network = parser.parse_args().network

kernel = Path("build/native/initial/kernel.img").read_bytes()
program = Path("build/net/initial/network.bin" if network else "build/display/initial/desktop.bin").read_bytes()
image = bytearray(0x21000 + len(program))
if len(kernel) > 0x20000 or not 0x5f000 < len(program) <= 0x67000:
    raise SystemExit("boot windows changed")
image[:len(kernel)] = kernel
# Construction + console, spare contexts, CPU milliseconds, extra ELFs,
# board issuer and page authority, grant period in milliseconds.
# Init passes its window parameters to the serial actor at startup.
pack_into("<6Q", image, 0x20000, 3, 47, 4, 0, 3 if network else 1, 16)
image[0x21000:] = program
target = Path("build/net/initial/network.img" if network else "build/display/live.img")
if network and image[:0x20000] != Path("build/display/live.img").read_bytes()[:0x20000]:
    raise SystemExit("desktop and network privileged images differ")
temp = target.with_suffix(".tmp")
temp.write_bytes(image)
temp.replace(target)
print("Built", target, "with one initial EL0 actor")
