import random
import struct
import zlib

import depth_model

W = H = 64
BG = (24, 24, 32)
GREEN, RED, BLUE = (40, 200, 90), (220, 50, 50), (60, 110, 230)
HAZARD = (10, 10)  # pixel A for the 100, 20, 50 case


def palette(rng, n):
    # Tags 0-2 are fixed so the hazard pixel is easy to read; the rest are random.
    return [BLUE, GREEN, RED] + [tuple(rng.randrange(60, 256) for _ in range(3)) for _ in range(n - 3)]


def rect_fragments(x0, y0, x1, y1, z, tag):
    return [(y * W + x, z, tag) for y in range(y0, y1) for x in range(x0, x1)]


def scene(seed, n_rects=12, zw=16):
    # Overlapping rectangles in random draw order, some at equal depth so ties matter,
    # then the hazard pixel: 100 (blue), 20 (green), 50 (red) in consecutive slots.
    rng = random.Random(seed)
    colours = palette(rng, n_rects + 3)
    depths = [rng.randrange(200, (1 << zw) - 1) for _ in range(n_rects // 2)] * 2
    frags = []
    for i in range(n_rects):
        x0, y0 = rng.randrange(W - 8), rng.randrange(H - 8)
        frags += rect_fragments(x0, y0, rng.randrange(x0 + 4, W), rng.randrange(y0 + 4, H), depths[i], i + 3)
    a = HAZARD[1] * W + HAZARD[0]
    frags += [(a, 100, 0), (a, 20, 1), (a, 50, 2)]
    return frags, colours


def render(retirements, colours):
    # Colour lands only on a passing retirement, in retirement order.
    frame = [BG] * (W * H)
    for addr, z, tag, ok in retirements:
        if ok:
            frame[addr] = colours[tag]
    return frame


def expected(frags, colours, zw=16):
    mem = depth_model.new(W * H, zw)
    return render([(a, z, t, depth_model.retire(mem, a, z)) for a, z, t in frags], colours)


def diff(a, b):
    # Matching pixels are dimmed, differing pixels are bright red.
    return [RED if p != q else tuple(c // 3 for c in p) for p, q in zip(a, b)]


def write_png(path, frame, scale=4):
    # Plain RGB PNG with no libraries: filter byte 0 per row, then zlib.
    rows = b""
    for y in range(H * scale):
        line = b"".join(bytes(frame[(y // scale) * W + x // scale]) for x in range(W * scale))
        rows += b"\x00" + line

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    header = struct.pack(">IIBBBBB", W * scale, H * scale, 8, 2, 0, 0, 0)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows))
                + chunk(b"IEND", b""))
