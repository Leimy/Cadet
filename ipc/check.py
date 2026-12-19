"""Verify every EL0 destination against the symbols of the short image."""
import re


def check_trace(log, disassembly):
    labels = {int(addr, 16): name for addr, name in
              re.findall(r"^([0-9a-f]+) <(\w+)>:", disassembly, re.M)}
    returns = [labels.get(int(pc, 16), pc) for pc in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
    expected = ["client", "denied", "server", "received", "resumed", "stale", "received"]
    syndromes = re.findall(r"with ESR 0x15/(0x\w+)", log)
    if (returns != expected or log.count("from EL0 to EL1") != len(expected)
            or syndromes != ["0x56000000"] * 6 + ["0x56000001"]
            or "handled as PSCI call" not in log):
        raise RuntimeError(f"unexpected EL0 trace {returns}\n{log}")
    print("EL0 destinations verified:", " -> ".join(returns))
