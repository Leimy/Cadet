"""Pack a shared kernel and EL0 prefix, then add the desktop storage bootstrap."""
from pathlib import Path
from struct import pack_into, unpack_from
import re

kernel = Path("build/native/initial/kernel.img").read_bytes()
program = Path("build/display/initial/desktop.bin").read_bytes()
image = bytearray(0x21000 + len(program))
if len(kernel) > 0x20000 or not 0x5f000 < len(program) <= 0x67000:
    raise SystemExit("boot windows changed")
image[:len(kernel)] = kernel
# Construction + console, spare contexts, CPU milliseconds, extra ELFs,
# board issuer and page authority, grant period in milliseconds.
# Init passes its window parameters to the serial actor at startup.
pack_into("<6Q", image, 0x20000, 3, 47, 4, 0, 3, 16)
image[0x21000:] = program
target = Path("build/display/live.img")
temp = target.with_suffix(".tmp")
temp.write_bytes(image)
temp.replace(target)
# The desktop needs the two SQLite extensions before it can read a Space.
# The headless board keeps its own choice of extensions and the same kernel.
base = 0x40080000
link = Path("build/display/initial/desktop.map").read_text()
end = max(int(a,16)+int(n,16) for a,n in re.findall(
    r"^\.(?:data|bss)\s+(0x\w+)\s+(0x\w+)",link,re.M))
if end>0x40103000 or len(image)>0x40103000-base:
    raise SystemExit("bootstrap entry storage overlaps user data")
image.extend(bytes(0x41200000-base-len(image)))
for i, name in enumerate(("desktop-book","collection")):
    directory = Path("build/net/initial")
    entry = (directory/("collection-entry.elf" if i else "desktop-entry.elf")).read_bytes()
    if len(entry)>10240:
        raise SystemExit("storage entry too large")
    offset = 0x40103000-base+i*10240
    image[offset:offset+len(entry)] = entry
    elf = (directory/(name+".elf")).read_bytes()
    root = 0x40a00000+i*0x400000
    if unpack_from("<Q",elf,24)[0]!=root or unpack_from("<HH",elf,54)!=(56,2):
        raise SystemExit("unexpected SQLite extension")
    for j in range(2):
        kind,flags,pos,va,pa,size,mem,_ = unpack_from("<II6Q",elf,64+56*j)
        if (kind!=1 or flags!=(5,6)[j] or va!=pa or pa!=root+j*0x200000
                or not 0<size<=mem<=0x200000 or pos+size>len(elf)):
            raise SystemExit("unexpected extension segment")
        image[pa-base:pa-base+size] = elf[pos:pos+size]
target = Path("build/display/desktop.img")
temp = target.with_suffix(".tmp")
temp.write_bytes(image)
temp.replace(target)
print("Packed one initial EL0 program and two storage services, no desktop client images")
