"""Append only the board grant and the initial EL0 program to the audited kernel."""
from pathlib import Path
from struct import pack_into

kernel = Path("build/native/initial/kernel.img").read_bytes()
desktop = Path("build/display/initial/desktop.bin").read_bytes()
image = bytearray(0x21000 + len(desktop))
if len(kernel) > 0x20000 or not 0x5f000 < len(desktop) <= 0x67000:
    raise SystemExit("boot windows changed")
image[:len(kernel)] = kernel
# Construction + console, spare contexts, CPU milliseconds, extra ELFs,
# board issuer and page authority, grant period in milliseconds.
# Schedule the serial and dispatch allowance at animation granularity.
# The 25% cap is unchanged. An exhausted issuer waits at most 12 ms.
pack_into("<6Q", image, 0x20000, 3, 7, 4, 0, 1, 16)
image[0x21000:] = desktop
target = Path("build/display/live.img")
temp = target.with_suffix(".tmp")
temp.write_bytes(image)
temp.replace(target)
print("Built", target, "with one initial EL0 actor")
