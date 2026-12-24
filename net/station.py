"""A desktop's single, session-scoped route to another Keel guest."""
from contextlib import contextmanager
import socket
import threading

from pair import Relay, connection, require


class Peer:
    def __init__(self, host, cpus, remote, relay, endpoint):
        self.host = host or "loopback"
        self.remote, self.relay, self.endpoint = remote, relay, endpoint
        status, boot, pid, online = remote("ready")["result"].split("\t")
        require(status == "ready" and int(online) == cpus, "wrong receiver boot")
        self.boot_id, self.pid, self.cpus = int(boot), int(pid), cpus
        self.boot = f"b{self.boot_id:024x}"
        self.initial = self.sample()

    def notify(self, console, count):
        # The shell can wait briefly on its private connection while
        # Drawterm keeps handling input and the guest keeps drawing.
        # Arrival only permits a collection attempt. Only the guest can
        # validate and publish a result. A timeout never resends.
        def wait():
            with console:
                with self.relay.delivered:
                    self.relay.delivered.wait_for(lambda: self.relay.arrivals >= count, timeout=0.35)
                try:
                    console.sendall(b"submitted\n")
                except OSError:
                    pass  # the shell exited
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
        require(self.relay.failure is None and
                r["received"] == r["frames"] == self.relay.rx[0] == self.relay.tx[0] == count and
                r["tx"] == self.relay.rx and r["rx"] == self.relay.tx and
                r["irq"] > self.initial["irq"] and r["spent"] > self.initial["spent"],
                f"unmatched guest traffic or charges: {r}")
        print(f"PASS {self.host} boot {self.boot} received and answered {count}, "
              f"IRQ {r['irq']}, service ticks +{r['spent'] - self.initial['spent']}, "
              f"frame CRCs {r['rx'][1]:08x}/{r['tx'][1]:08x}", flush=True)

    def finish(self):
        status, boot, received, frames, spent = self.remote("finish")["result"].split("\t")
        require(status == "closed" and int(boot) == self.boot_id, "unexpected Station shutdown")
        print(f"{self.host} settled {spent} ns for service, {received} received, "
              f"{frames} completed", flush=True)


@contextmanager
def station(host, accel, cpus, portable=False):
    """Use the SSH connection for staging and receipts, UDP for every frame."""
    with connection(host, accel, portable, cpus, True, station=True) as (link, token, remote):
        stream, endpoint = socket.socketpair()
        with stream, endpoint:
            relay = Relay(stream, link, token, True, False, station=True)
            peer = Peer(host, cpus, remote, relay, endpoint)
            print(f"UDP peer {peer.host}, {cpus} CPUs, boot {peer.boot}", flush=True)
            thread = threading.Thread(target=relay.run, daemon=True)
            thread.start()
            try:
                yield peer
            finally:
                endpoint.close()
                thread.join(timeout=3)
                peer.finish()
