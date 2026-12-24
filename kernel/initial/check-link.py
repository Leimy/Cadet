"""Audit the entire privileged link, including boot, before emitting an image."""
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path("build/native/initial")
SOURCES = ["kernel/initial/entry.S", "kernel/initial/machine.adb",
           "kernel/initial/grants.adb", "kernel/initial/regions.adb", "native/memory.S"]


def check_inputs(link_map):
    # Check ALL loads including discarded objects and archives. No board
    # extension, language runtime, or weak fallback outside this list.
    loaded = [line[5:].strip() for line in link_map.splitlines()
              if line.startswith("LOAD ") and line.strip() != "LOAD linker stubs"]
    expected = [str(ROOT / (Path(s).stem + ".o")) for s in SOURCES]
    if loaded != expected:
        raise ValueError(f"unexpected privileged link inputs {loaded!r}")


def check_units(elf):
    # Require a compilation unit with positive language and source evidence
    # for each object. An object renamed to an allowed basename is insufficient.
    info = subprocess.check_output(["aarch64-elf-readelf", "-wi", elf], text=True)
    units = info.split("Compilation Unit @")[1:]
    if len(units) != len(SOURCES):
        raise ValueError("missing or extra privileged compilation units")
    for src, unit in zip(SOURCES, units):
        def attribute(key):
            match = re.search(r"DW_AT_" + key + r"\s*:\s*([^\n]+)", unit)
            if not match:
                raise ValueError(f"missing {key} in {src}")
            return match[1].split("): ")[-1].strip()
        language = int(attribute("language").split()[0])
        # GNU as emits DW_LANG_Mips_Assembler even on AArch64.
        expected = 0x8001 if src.endswith(".S") else 13  # GNAT DW_LANG_Ada95
        if language != expected or attribute("name") != src:
            raise ValueError(f"privileged unit must be {src} in Ada or assembly")


if __name__ == "__main__":
    image = Path(sys.argv[1])
    try:
        check_inputs(image.with_suffix(".map").read_text())
        check_units(image.with_suffix(".elf"))
    except ValueError as error:
        sys.exit(str(error))
    print("PASS privileged link including boot: 3 Ada units, 2 assembly units, zero C")
