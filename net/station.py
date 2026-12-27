"""Compatibility adapter for the legacy Drawterm desktop to the Fennel relay."""
from contextlib import contextmanager
import json
from pathlib import Path
import socket
import subprocess
import threading
import time


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


class Counts:
    def __init__(self, remote):
        self.remote = remote

    @property
    def tx(self):
        return tuple(self.remote("counts")["tx"])

    @property
    def rx(self):
        return tuple(self.remote("counts")["rx"])

    @property
    def failure(self):
        return None if self.remote("counts") else "closed"

    def drop(self, n):
        self.remote(f"drop {n}")

    drop_at = property(fset=drop)

    @property
    def discarded(self):
        return self

    def wait(self, timeout):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if self.remote("counts")["discarded"]:
                return True
            time.sleep(.005)
        return False


class Peer:
    def __init__(self, host, cpus, remote, relay, endpoint, resident):
        self.resident = resident
        self.host = "loopback" if isinstance(host,Path) else host or "loopback"
        self.remote, self.relay, self.endpoint = remote, relay, endpoint
        status, boot, pid, online = remote("ready")["result"].split("\t")
        require(status == "ready" and (resident or int(online)==cpus), "wrong receiver boot")
        self.boot_id, self.pid, self.cpus = int(boot), int(pid), int(online)
        self.boot = f"b{self.boot_id:024x}"
        self.initial = self.sample()

    def notify(self, console, count):
        def wait():
            with console:
                end = time.monotonic() + .35
                while time.monotonic() < end and self.relay.rx[0] < count:
                    time.sleep(.005)
                try:
                    console.sendall(b"submitted\n")
                except OSError:
                    pass
        threading.Thread(target=wait, daemon=True).start()

    def sample(self):
        # Only the test harness reads the other Station's counters.
        # A normal send or collect never invokes the control channel.
        report = self.remote("sample")
        status, boot, received, frames, irq, spent = report["result"].split("\t")
        require(status == "sample" and int(boot) == self.boot_id, "receiver changed boot")
        return dict(received=int(received), frames=int(frames), irq=int(irq), spent=int(spent),
                    tx=tuple(report["tx"]), rx=tuple(report["rx"]))

    def verify(self, count):
        r = self.sample()
        # Other desktops may have advanced the guest's global counters.
        require(self.relay.failure is None and
                r["received"] >= r["frames"] >= self.initial["frames"] + count and
                self.relay.rx[0] == self.relay.tx[0] == count and
                r["tx"] == self.relay.rx and r["rx"] == self.relay.tx and
                r["irq"] > self.initial["irq"] and r["spent"] > self.initial["spent"],
                f"unmatched guest traffic or charges: {r}")
        print(f"PASS {self.host} boot {self.boot} received and answered {count}, "
              f"IRQ {r['irq']}, service ticks +{r['spent'] - self.initial['spent']}, "
              f"frame CRCs {r['rx'][1]:08x}/{r['tx'][1]:08x}", flush=True)

    def finish(self):
        if self.resident:
            report = self.remote("detach")
            require(report["status"]=="detached" and report["boot"]==self.boot, "unexpected detach")
            print(f"Detached from {self.host}, Station {self.boot} remains running", flush=True)
            return
        status, boot, received, frames, spent = self.remote("finish")["result"].split("\t")
        require(status == "closed" and int(boot) == self.boot_id, "unexpected Station shutdown")
        print(f"{self.host} settled {spent} ns for service, {received} received, "
              f"{frames} completed", flush=True)


@contextmanager
def attachment(host, accel="hvf", cpus=None, portable=False, resident=True):
    endpoint, child = socket.socketpair()
    opts = dict(accel=accel, cpus=cpus, portable=portable, resident=resident, fd=child.fileno())
    opts["root" if isinstance(host, Path) else "host"] = str(host) if host else None
    with endpoint, child, subprocess.Popen(["./fnl", "net/attachment.fnl", json.dumps(opts)],
              stdin=subprocess.PIPE, stdout=subprocess.PIPE, pass_fds=(child.fileno(),)) as proc:
        child.close()
        try:
            ready = json.loads(proc.stdout.readline())
            lock = threading.Lock()

            def remote(action):
                if action == "ready":
                    return ready
                with lock:
                    proc.stdin.write((action+"\n").encode())
                    proc.stdin.flush()
                    return json.loads(proc.stdout.readline())

            yield endpoint, Counts(remote), remote
        finally:
            proc.stdin.close()
            try:
                proc.wait(timeout=15)
            except subprocess.TimeoutExpired:
                proc.kill()
                raise


@contextmanager
def station(host, accel, cpus=None, portable=False, *, resident=False):
    with attachment(host, accel, cpus, portable, resident) as (endpoint, relay, remote):
        peer = Peer(host, cpus, remote, relay, endpoint, resident)
        print(f"UDP peer {peer.host}, {peer.cpus} CPUs, boot {peer.boot}", flush=True)
        try:
            yield peer
        finally:
            peer.finish()
