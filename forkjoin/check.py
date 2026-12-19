"""Check fork/join settlement, result publication and cancellation cost."""
import argparse
from pathlib import Path
import re
from statistics import median
import subprocess

OUT = Path(__file__).resolve().parents[1] / "build/forkjoin"
# (admitted, completed) for each scripted schedule
CASES = dict(one=(1, 0), pair=(2, 0), three=(3, 0), zero=(4, 0), first=(4, 1),
             half=(4, 2), third=(4, 3), joined=(4, 4), late=(4, 2), lost=(4, 4))
WORKERS = ("client_b", "mux", "worker_a", "worker_b")
N = 0x10000
RESULT = sum((0xcade * i + N * (N + 1) // 2) << (i - 1) for i in range(1, 5))


def trace(case, addr, pc, log):
    width, done = CASES[case]
    ips = [int(ip, 16) for ip in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
    irq = [int(ip, 16) for ip in re.findall(r"\[IRQ\][^\[]*?with ELR (0x\w+)", log)]
    path = ["client_a", *WORKERS[:width]] + ["resume_worker"] * min(done + 1, width)
    callback = ["callback", "wrong_generation", "wrong_slot"]
    if done < width:
        path += callback
    path.append("received")
    if case == "lost":
        path += callback + ["cancel_return"]
    expected = [addr[n] for n in path]
    if case == "late":
        expected += [pc, addr["late_refused"]]
    if (irq != ([] if done == width else [pc])
            or ips != expected or "handled as PSCI call" not in log):
        raise RuntimeError(f"{case}: unexpected IRQ or ERET sequence {ips}")


def cancel_path(case, addr, dis, log):
    # Each TCG translation block represents one guest instruction in steps mode.
    # Start at the exception vector for the valid SVC, stop at the client's ERET.
    marker = f"...with ELR {addr['cancel_return']:#x}\n"
    end = f"Exception return from AArch64 EL1 to AArch64 EL0 PC {addr['received']:#x}"
    if log.count(marker) != 1 or end not in log.split(marker)[1]:
        raise RuntimeError("expected a single cancellation followed by a client wake")
    def extract(section, vector):
        pcs = []
        for line in section.splitlines():
            if line.startswith("Trace "):
                pcs.append(int(re.search(r"\[\w+/(\w+)/", line).group(1), 16))
            elif line.startswith("Stopped execution of TB chain before"):
                # QEMU logged a translation block but stopped before executing it.
                if pcs.pop() != int(re.search(r"\[(\w+)\]", line).group(1), 16):
                    raise RuntimeError("mismatched TCG stop")
        if not pcs or pcs[0] != vector or len(set(pcs)) != len(pcs):
            raise RuntimeError(f"{case}: unexpected vector or repeated instruction")
        return pcs

    pcs = extract(log.split(marker)[1].split(end)[0], 0x40080c00)
    irq = extract(log.split("[IRQ]")[1].split("Exception return")[0], 0x40080c80)
    insns = {int(ip, 16): row for row in dis.splitlines()
             for ip in re.findall(r"^\s*([0-9a-f]+):\s+[0-9a-f]{8}\s", row)}
    if (irq.count(addr["credit__charge"]) != 1 or "eret" not in insns[irq[-1]]
            or "eret" not in insns[pcs[-1]] or pcs.count(addr["group_budget__cancel"]) != 1
            or pcs.count(addr["credit__revoke"]) != 1):
        raise RuntimeError(f"{case}: incomplete instruction trace")
    path = [insns[ip] for ip in pcs]
    (OUT / f"{case}.path").write_text("\n".join(path) + "\n")
    stop = [insns[ip] for ip in irq]
    (OUT / f"{case}.irq").write_text("\n".join(stop) + "\n")
    return path, stop


def run(engine, case):
    steps = engine == "steps"
    accel = "tcg,one-insn-per-tb=on" if steps else engine
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-smp", "1",
            "-cpu", "host" if engine == "hvf" else "cortex-a53", "-accel", accel,
            "-m", "1G", "-nodefaults", "-display", "none", "-nic", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", str(OUT / f"{case}.img")]
    log_path = OUT / ("steps.trace" if steps else f"{case}.log")
    if steps:
        # Instruction-counted time keeps trace I/O from consuming the 2 ms slice.
        args += ["-icount", "shift=0", "-d", "int,exec,nochain",
                 "-dfilter", "0x40080000..0x40082fff", "-D", str(log_path)]
    elif engine == "tcg":
        args += ["-d", "int", "-D", str(log_path)]
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            check=True, timeout=6, text=True)
    (hz, grant, spent, early, root, done, w1, w2, w3, w4, reply, ticks,
     control, pc, extra, epoch) = (int(v, 16) for v in result.stdout.splitlines())
    dis = (OUT / f"{case}.dis").read_text()
    addr = {name: int(ip, 16) for ip, name in re.findall(
        r"^([0-9a-f]+) <(\w+)>:", dis, re.M)}
    width, completed = CASES[case]
    charges = (w1, w2, w3, w4)
    unit = hz // 40
    joined = completed == width
    pending = width - completed
    returned = tuple(unit - charge for charge in charges[:width])
    if not (done == completed and epoch == 2 and grant == width * unit
            and sum(charges) == spent and spent + root == grant
            and all(0 < n <= unit for n in charges[:width]) and not any(charges[width:])
            and early == sum(returned[pending:]) and root - early == sum(returned[:pending])
            and (extra > 0) == (case in ("late", "lost")) and ticks > 0
            and (reply == RESULT and pc == control == 0 if joined
                 else reply == 1 and pc - addr["busy"] in (0, 4, 8)
                 and control > 0 and charges[pending - 1] >= hz // 500)):
        raise RuntimeError(f"{case}: inconsistent refunds, result or frame\\n{result.stdout}")
    if engine != "hvf":
        log = log_path.read_text()
        trace(case, addr, pc, log)
        if steps:
            return cancel_path(case, addr, dis, log)
    return (ticks, ticks * 1e9 / hz, spent * 1000 / hz, early * 1000 / hz,
            (root - early) * 1000 / hz, root * 1000 / hz, (control + ticks) * 1e9 / hz)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=("tcg", "hvf", "steps"))
    parser.add_argument("--runs", type=int, default=1)
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    if args.engine == "steps":
        reference = None
        for case in list(CASES)[:7]:
            path, stop = run(args.engine, case)
            if reference is not None and path != reference:
                raise RuntimeError(f"{case}: cancellation path changed")
            # mux/entry.S tests two allowed IRQ PC ranges. Only the second
            # requires the extra four-instruction diagnostic check.
            core = stop
            second = next((i for i, row in enumerate(stop) if "<cleanup_busy>" in row), None)
            if second is not None:
                core = stop[:second] + stop[second + 4:]
            if reference is not None and core != previous_core:
                raise RuntimeError(f"{case}: IRQ path changed outside the PC assertion")
            reference, previous_core = path, core
            print(f"{case:10} PASS  {len(path)} SVC instructions, {len(stop)} IRQ instructions")
    else:
        samples = {name: [] for name in CASES}
        for i in range(args.runs):
            for name in (CASES if i % 2 == 0 else reversed(CASES)):
                samples[name].append(run(args.engine, name))
        print(f"{args.engine} medians of {args.runs} boots per image, result {RESULT:#x}")
        for name, rows in samples.items():
            ticks, ns, spent, early, at_cancel, root, total = map(median, zip(*rows))
            irq = "" if name in ("joined", "lost") else f"  IRQ to ack {total:.1f} ns"
            print(f"{name:7} PASS  spent {spent:.6f} ms  completed refund {early:.6f} ms  "
                  f"cancel refund {at_cancel:.6f} ms  total refund {root:.6f} ms  "
                  f"finish to ack {ticks:g} ticks ({ns:.1f} ns){irq}")
