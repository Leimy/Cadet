"""Check QEMU's short TCG trace independently of guest shutdown."""
import re


def check_trace(log):
    returns = re.findall(r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)
    pcs = re.findall(r"with ELR (0x\w+)", log)
    syndromes = re.findall(r"with ESR 0x15/(0x\w+)", log)
    if (log.count("[SVC]") != 3 or log.count("from EL0 to EL1") != 3
            or syndromes != ["0x56000000", "0x56000000", "0x56000001"]
            or len(returns) != 3 or len(pcs) < 3 or returns[1:] != pcs[:2]
            or "handled as PSCI call" not in log):
        raise RuntimeError(f"unexpected EL0 exception sequence\n{log}")
    print("EL0 entry, two SVC returns to saved PCs and test shutdown verified")
