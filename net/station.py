"""One desktop route to a resident or disposable Keel guest."""
from contextlib import contextmanager
import json
from pathlib import Path
import socket
import subprocess
import threading

from pair import signed, verified, HELLO, READY, Relay, connection, read_line, require, stop, write_line
from stationctl import command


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
def attachment(host):
    """Only the client route, never the Station, is tied to this SSH session."""
    process = subprocess.Popen(command(host,"attach"),stdin=subprocess.PIPE,stdout=subprocess.PIPE)
    try:
        ready = json.loads(read_line(process))
        require(isinstance(ready,list), f"{host} Station offline. Start it with ./fnl net/stationctl.fnl")
        src, dst = ready
        with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as link:
            link.bind((src,0))
            write_line(process,str(link.getsockname()[1]))
            route = json.loads(read_line(process))
            require("port" in route, "no free Station routes")
            link.connect((dst,route["port"]))
            token = bytes.fromhex(route["token"])
            # Confirm that the LAN carries UDP both ways before starting
            # the client guest. Only the setup marker can be repeated.
            link.settimeout(1)
            for _ in range(3):
                link.send(signed(token,b"request",HELLO))
                try:
                    if verified(token,b"reply",link.recv(128))==READY:
                        break
                except socket.timeout:
                    pass
            else:
                raise RuntimeError(f"No UDP path to the Station on {host}")
            link.settimeout(None)
            closed = threading.Event()
            lock = threading.Lock()

            def remote(action):
                if action=="ready":
                    return route
                with lock:
                    write_line(process,action)
                    return json.loads(read_line(process))

            def heartbeat():
                while not closed.wait(30):
                    with lock:
                        try:
                            write_line(process,"alive")
                        except OSError:
                            break

            thread = threading.Thread(target=heartbeat,daemon=True)
            thread.start()
            try:
                yield link, token, remote
            finally:
                closed.set()
                thread.join(timeout=1)
    finally:
        stop(process)


@contextmanager
def station(host, accel, cpus=None, portable=False, *, resident=False):
    """Use the SSH connection for staging and receipts, UDP for every frame."""
    session = attachment(host) if resident else connection(host, accel, portable, cpus, True, station=True)
    with session as (link, token, remote):
        stream, endpoint = socket.socketpair()
        with stream, endpoint:
            relay = Relay(stream, link, token, True, False, station=True, resident=resident)
            peer = Peer(host, cpus, remote, relay, endpoint, resident)
            print(f"UDP peer {peer.host}, {peer.cpus} CPUs, boot {peer.boot}", flush=True)
            thread = threading.Thread(target=relay.run, daemon=True)
            thread.start()
            try:
                yield peer
            finally:
                endpoint.close()
                thread.join(timeout=3)
                peer.finish()
