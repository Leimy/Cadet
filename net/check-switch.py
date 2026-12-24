"""Exercise the real receiver switch with deterministic delayed VirtIO replies."""
from initial import check
from pair import signed, verified, HELLO, READY, Assembly, pieces
from resident import Route, Switch


class Capture:
    def __init__(self):
        self.packets = []

    def send(self, data):
        self.packets.append(data)


def request(switch, route, body):
    check.BODY = body
    frame = check.frame(False)
    switch.admit(route,signed(route.token,b"request",HELLO))
    assert verified(route.token,b"reply",route.link.packets.pop())==READY
    for chunk in reversed(list(pieces(0,frame))):
        tagged = switch.admit(route,signed(route.token,b"request",chunk))
    assert tagged[:6]==frame[:6] and tagged[12:]==frame[12:]
    # The service replies to the source MAC, as net/ethernet.h does.
    return tagged[6:12] + check.frame(True)[6:]


def received(route, body):
    a = Assembly()
    for packet in route.link.packets:
        frame = a.accept(verified(route.token,b"reply",packet))
    check.BODY = body
    assert frame == check.frame(True)
    route.link.packets.clear()


def test():
    switch = Switch()
    a, b, c = (Route(Capture()) for _ in range(3))
    first = request(switch,a,b"from a"*200)
    other = request(switch,b,b"from b"*200)
    assert first[:6]!=other[:6] and len(switch.waiting)==2
    switch.detach(a)
    replacement = request(switch,c,b"from c"*200)
    assert replacement[:6] not in (first[:6],other[:6])
    switch.deliver(first)
    assert not any(route.link.packets for route in (a,b,c))
    switch.deliver(replacement)
    received(c,b"from c"*200)
    switch.deliver(replacement)
    assert not any(route.link.packets for route in (a,b,c))
    switch.deliver(other)
    received(b,b"from b"*200)
    assert not switch.waiting and switch.late==2
    switch.serial = (1<<40)-1
    try:
        request(switch,Route(Capture()),b"no return address reuse")
    except RuntimeError as exc:
        assert "exhausted" in str(exc)
    else:
        raise AssertionError("serial wrapped")
    print("PASS same port, reversed replies, detach, replacement, late reply, duplicate and wrap refusal")


if __name__=="__main__":
    test()
