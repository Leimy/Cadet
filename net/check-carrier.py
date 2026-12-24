"""Exhaustive frame lengths and the two possible piece orders."""
from pair import Assembly, HEADER, pieces


def check():
    data = bytes(range(256))*6
    for n in range(60, 1515):
        frame = data[:n]
        packets = list(pieces(0, frame))
        assert 1 <= len(packets) <= 2
        assert max(map(len, packets)) + 16 + 28 <= 1280
        for order in (packets, packets[::-1]):
            a = Assembly()
            assert a.accept(order[0][:-1]) is None
            assert a.accept(HEADER.pack(0,n,2)+b"x") is None
            assert a.accept(HEADER.pack(1,n,0)+frame[:1200]) is None
            if len(order)==2:
                assert a.accept(order[0]) is None  # incomplete
                assert a.accept(order[0]) is None  # duplicate
                assert a.accept(HEADER.pack(0,60,0)+frame[:60]) is None
            assert a.accept(order[-1])==frame
            for old in packets:
                assert a.accept(old) is None
            next_frame = data[1:1515]
            first, second = pieces(1, next_frame)
            assert a.accept(second) is None
            assert a.accept(packets[0]) is None
            assert a.accept(first)==next_frame
    print("PASS 1,455 frame sizes in both orders, loss, duplicates, invalid and stale pieces")


if __name__ == "__main__":
    check()
