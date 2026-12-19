"""Compare the same IPC loop with a literal selector and a revocable grant."""
import argparse
import re
from statistics import median
from ipc.check import check_trace
from run import boot, build


def verify(engine, mode, root=build / "caps"):
    d = root / mode
    trace = d / "demo.log" if engine == "tcg" else None
    boot(engine, d / "demo.img", trace=trace)
    if trace:
        labels = {int(a, 16): n for a, n in re.findall(
            r"^([0-9a-f]+) <(\w+)>:", (d / "demo.dis").read_text(), re.M)}
        log = trace.read_text()
        returns = [labels.get(int(pc, 16)) for pc in re.findall(
            r"Exception return from AArch64 EL1 to AArch64 EL0 PC (0x\w+)", log)]
        if (returns != ["client", "guessed", "empty", "server", "replay", "attached",
                        "revoke_reply", "occupied", "guessed_group", "wrong_right",
                        "accepted", "revoked", "last_reply", "independent"]
                or "handled as PSCI call" not in log):
            raise RuntimeError(log)
        print(" -> ".join(returns))
    print(engine, mode, "attachment, revocation and independent grant passed", flush=True)
    for variant in (build / "mmu", root):
        d = variant / mode
        trace = d / "trace.log" if engine == "tcg" else None
        boot(engine, d / "probe.img", trace=trace)
        if trace:
            check_trace(trace.read_text(), (d / "probe.dis").read_text())


def bench(engine, mode, pairs):
    verify(engine, mode)
    if not pairs:
        return
    samples = []
    for i in range(pairs):
        variants = ("mmu", "caps") if i % 2 == 0 else ("caps", "mmu")
        order = ("probe", "million") if i % 4 < 2 else ("million", "probe")
        times = {}
        for variant in variants:
            d = build / variant / mode
            ms = {k: boot(engine, d / (k + ".img")) for k in order}
            times[variant] = (ms["million"] - ms["probe"]) * 1e6 / 999998
        a, b = times["mmu"], times["caps"]
        samples.append((a, b, b - a))
        print(f"{mode} {i+1} static {a:.2f} epoch {b:.2f} delta {b-a:+.2f} ns", flush=True)
    print(engine, mode, "median static, epoch, paired delta (ns)",
          *(round(median(col), 2) for col in zip(*samples)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("engine", choices=["tcg", "hvf", "vz"])
    parser.add_argument("--pairs", type=int, default=0)
    args = parser.parse_args()
    for mode in ("shared", "split"):
        bench(args.engine, mode, args.pairs)
