"""Compare guest decisions, execution paths and refunds using one EL1 binary."""
import argparse
from pathlib import Path
import re
from statistics import median
import subprocess

OUT = Path(__file__).resolve().parents[1] / "build/quorum"
# Expected number of different sources consumed and the policy result
CASES = dict(first=(1, 37), pair=(2, 37), three=(3, 37), four=(4, 37),
             dissent=(4, 37), split=(4, 0), smp=(3, 37))


def trace(case, addr, pc, log):
    ips = [int(ip, 16) for ip in re.findall(
        r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
    irq = re.findall(r"\[IRQ\] on CPU (\d+)", log)
    smp = case == "smp"
    count = CASES[case][0]
    start = ["remote_run", "remote_loop"] if smp else ["worker_b"]
    path = ["client_a", *start, "started"]
    for worker in ("client_b", "mux", "worker_a")[:count]:
        path += [worker, "vote"]
    if count == 4:
        path += [pc, "vote"]
    path += ["duplicate_refused", "slot_refused", "epoch_refused", "closed"]
    expected = [addr.get(n, n) for n in path]
    # CPU 1 can signal readiness before TCG prints its second ERET.
    if smp and ips != expected:
        expected[2], expected[3] = expected[3], expected[2]
    if (ips != expected or irq != ["1" if smp else "0"]
            or "handled as PSCI call" not in log
            or (smp and ("[SVC] on CPU 1" not in log or
                         log.index("[IRQ]") < log.index(f"ELR {addr['closed']:#x}")))):
        raise RuntimeError(f"{case}: wrong path or IRQ target {irq} {ips}")


def cancel_path(case, addr, dis, log):
    start = f"...with ELR {addr['closed']:#x}\n"
    end = f"Exception return from AArch64 EL1 to AArch64 EL0 PC {addr['closed']:#x}"
    if log.count(start) != 1 or end not in log.split(start)[1]:
        raise RuntimeError("missing revoke or return")
    pcs = []
    for line in log.split(start)[1].split(end)[0].splitlines():
        if line.startswith("Trace "):
            pcs.append(int(re.search(r"\[\w+/(\w+)/", line).group(1), 16))
        elif line.startswith("Stopped execution of TB chain before"):
            if pcs.pop() != int(re.search(r"\[(\w+)\]", line).group(1), 16):
                raise RuntimeError("mismatched TCG stop")
    insns = {int(ip, 16): row for row in dis.splitlines()
             for ip in re.findall(r"^\s*([0-9a-f]+):\s+[0-9a-f]{8}\s", row)}
    if (not pcs or pcs[0] != 0x40080c00 or len(set(pcs)) != len(pcs)
            or "eret" not in insns[pcs[-1]] or pcs.count(addr["credit__revoke"]) != 1):
        raise RuntimeError(f"{case}: missing or looping revoke")
    path = [insns[ip] for ip in pcs]
    (OUT / f"{case}.path").write_text("\n".join(path) + "\n")
    return path


def run(engine, case):
    smp = case == "smp"
    steps = engine == "steps"
    accel = "tcg,one-insn-per-tb=on" if steps else engine
    args = ["qemu-system-aarch64", "-machine", "virt,gic-version=3", "-smp", "2" if smp else "1",
            "-cpu", "host" if engine == "hvf" else "cortex-a53", "-accel", accel,
            "-m", "1G", "-nodefaults", "-display", "none", "-nic", "none",
            "-no-reboot", "-serial", "stdio", "-kernel", str(OUT / f"{case}.img")]
    log_path = OUT / ("steps.trace" if steps else f"{case}.log")
    if steps:
        args += ["-icount", "shift=0", "-d", "int,exec,nochain",
                 "-dfilter", "0x40080000..0x40082fff", "-D", str(log_path)]
    elif engine == "tcg":
        args += ["-d", "int", "-D", str(log_path)]
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            check=True, timeout=6, text=True)
    (hz, spent, early, closed, w1, w2, w3, w4, mask, decision, ticks, stop,
     held, epoch, final, settled) = (int(v, 16) for v in result.stdout.splitlines())
    dis = (OUT / f"{case}.dis").read_text()
    addr = {name: int(ip, 16) for ip, name in re.findall(
        r"^([0-9a-f]+) <(\w+)>:", dis, re.M)}
    n, choice = CASES[case]
    unit = hz // 20
    charged = (w1, w2, w3, w4)
    if not (mask == (1 << n) - 1 and decision == choice and epoch == 2
            and all(0 < v <= unit for v in charged[:n]) and 0 < w4 <= unit
            and not any(charged[n:3]) and sum(charged) == spent
            and early == n * unit - sum(charged[:n]) and ticks > 0
            and held == (unit if smp else 0)
            and closed == 4 * unit - spent - (held - w4 if smp else 0)
            and final + spent == 4 * unit
            and (0 < stop < w4 and max(stop, ticks) <= settled if smp
                 else settled == 0 and stop - addr["busy"] in (0, 4, 8))):
        raise RuntimeError(f"{case}: invalid vote, interruption or balance\n{result.stdout}")
    if engine != "hvf":
        log = log_path.read_text()
        trace(case, addr, stop, log)
        if steps:
            return cancel_path(case, addr, dis, log)
    return (ticks * 1e9 / hz, early * 1000 / hz, (closed - early) * 1000 / hz,
            (final - closed) * 1000 / hz, final * 1000 / hz, stop * 1e6 / hz if smp else 0,
            settled * 1e6 / hz)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=("tcg", "hvf", "steps"))
    parser.add_argument("--runs", type=int, default=1)
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    images = [(OUT / f"{case}.img").read_bytes() for case in CASES]
    if len({image[:12288] + image[16384:] for image in images}) != 1:
        raise RuntimeError("images differ outside the EL0 page")
    print("Identical images outside the EL0 page")
    if args.engine == "steps":
        previous = None
        for case in ("first", "pair", "three"):
            path = run(args.engine, case)
            if previous is not None and previous != path:
                raise RuntimeError("local revoke path changed")
            previous = path
            print(f"{case:8} PASS  {len(path)} instructions for revoke")
    else:
        rows = {case: [] for case in CASES}
        for i in range(args.runs):
            for case in (CASES if i % 2 == 0 else reversed(CASES)):
                rows[case].append(run(args.engine, case))
        print(f"{args.engine} medians of {args.runs} boots per image")
        for name, samples in rows.items():
            ns, early, immediate, deferred, refund, stop, settled = map(median, zip(*samples))
            suffix = f"  remote IRQ {stop:.3f} us  settled {settled:.3f} us" if name == "smp" else ""
            print(f"{name:8} PASS  decision {CASES[name][1]}  revoke to controller {ns:.1f} ns  "
                  f"refunds in ms  early {early:.6f}  local {immediate:.6f}  "
                  f"remote {deferred:.6f}  total {refund:.6f}{suffix}")
