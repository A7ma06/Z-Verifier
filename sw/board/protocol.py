# Byte protocol between the host and board_top.sv, shared by the cocotb test and host.py.

BAUD = 1_000_000
WINDOW = 4            # fragments in flight: never more than the 4-entry FIFO can hold
RESET, GO, FREE, HOLD, STATUS = 0xA0, 0xB0, 0xB1, 0xB2, 0xC0
FAR = 0xFFFF          # a fragment at the clear depth never passes, so it is a safe filler


def frag_bytes(addr, z, tag):
    return bytes([0x50 | (addr >> 8), addr & 0xFF, z >> 8, z & 0xFF, tag])


def parse_response(b):
    # {3'b011, pass, addr[11:8]} aa zz zz tt
    assert b[0] >> 5 == 0b011, f"bad response header {b[0]:#04x}"
    return ((b[0] & 0x0F) << 8 | b[1], b[2] << 8 | b[3], b[4], (b[0] >> 4) & 1)


def parse_status(b):
    assert b >> 5 == 0b100, f"bad status byte {b:#04x}"
    return {"overrun": b >> 4 & 1, "clearing": b >> 3 & 1, "hold": b >> 2 & 1, "bug": b >> 1 & 1, "ram": b & 1}


def batches(frags, keep_together=None):
    # Split into WINDOW-sized batches. A run of fragments that must share a batch (the
    # hazard triplet) is moved to a batch boundary by padding with fragments that never pass.
    frags = list(frags)
    if keep_together is not None:
        start = keep_together
        pad = (-start) % WINDOW
        frags[start:start] = [(0, FAR, 0)] * pad
    return [frags[i:i + WINDOW] for i in range(0, len(frags), WINDOW)]
