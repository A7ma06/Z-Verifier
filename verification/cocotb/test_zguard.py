import os
import random
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, ReadOnly

import scene
import scoreboard as sb

SEED = int(os.getenv("SEED", "42"))
PIXELS = int(os.getenv("PIXELS", "4096"))
ZW = int(os.getenv("ZW", "16"))
BUG = int(os.getenv("BUG", "0"))
PERIOD_NS = 10
FAR = (1 << ZW) - 1
FRAMES = Path(__file__).resolve().parents[2] / "results" / "frames"
A = scene.HAZARD[1] * scene.W + scene.HAZARD[0]
B = A + 1


async def start(dut, direct=True):
    cocotb.start_soon(Clock(dut.clk, PERIOD_NS, unit="ns").start())
    drive(dut, rst=1)
    await FallingEdge(dut.clk)
    await FallingEdge(dut.clk)
    b = sb.new(PIXELS, ZW, direct)
    b["errors"], b["writes"] = [], []
    return b


def drive(dut, rst=0, frag=None, out_ready=1):
    addr, z, tag = frag or (0, 0, 0)
    dut.rst.value = rst
    dut.in_valid.value = int(frag is not None)
    dut.in_addr.value = addr
    dut.in_z.value = z
    dut.in_tag.value = tag
    dut.out_ready.value = out_ready


async def cycle(dut, b, rst=0, frag=None, out_ready=1):
    # Drive on the falling edge, check the settled pre-edge values, then let the edge happen.
    drive(dut, rst, frag, out_ready)
    await ReadOnly()
    s = sb.sample(dut)
    err = sb.check(b, s)
    if err:
        b["errors"].append(f"cycle {b['cycle']}: {err}")
    if s["wr_en"] and not s["clearing"]:
        b["writes"].append((b["cycle"], s["wr_addr"], s["wr_z"]))
    await FallingEdge(dut.clk)
    return s


async def wait_clear(dut, b):
    s = await cycle(dut, b)
    while s["clearing"]:
        s = await cycle(dut, b)


async def send(dut, b, frags, ready=lambda t: 1, limit=1_000_000, trace=None):
    # Hold each fragment until accepted; record every RTL response on its handshake.
    got, i = [], 0
    for t in range(limit):
        frag = frags[i] if i < len(frags) else None
        s = await cycle(dut, b, frag=frag, out_ready=ready(t))
        fire = s["out_valid"] and s["out_ready"]
        if fire:
            got.append((s["out_addr"], s["out_z"], s["out_tag"], s["out_pass"]))
        if trace is not None:
            # Cycle trace: what loaded, what retired, and the old depth the slot latched.
            trace.append([t + 1, f"A {frag[1]}" if frag and s["in_ready"] else "",
                          f"{s['out_z']} {'passes' if s['out_pass'] else 'rejected'}" if fire else "",
                          sb.read(dut.slot_old) if frag and s["in_ready"] else ""])
        if frag and s["in_ready"]:
            i += 1
        if i == len(frags) and not b["pending"]:
            return got
    raise AssertionError(f"stream did not drain in {limit} cycles")


def finish(b):
    assert not b["errors"], f"{len(b['errors'])} errors, first: {b['errors'][0]}"


def save_frames(name, frags, got, colours):
    # Expected frame from the model, actual frame from the RTL responses, and their difference.
    FRAMES.mkdir(parents=True, exist_ok=True)
    want, have = scene.expected(frags, colours, ZW), scene.render(got, colours)
    scene.write_png(FRAMES / f"{name}_expected.png", want)
    scene.write_png(FRAMES / f"{name}_bug{BUG}.png", have)
    scene.write_png(FRAMES / f"{name}_diff_bug{BUG}.png", scene.diff(want, have))
    return sum(p != q for p, q in zip(want, have))


@cocotb.test()
async def hazard_100_20_50(dut):
    # Three fragments on pixel A in consecutive slots; the last must lose to 20.
    b = await start(dut)
    await wait_clear(dut, b)
    frags = [(A, 100, 0), (A, 20, 1), (A, 50, 2)]
    trace = []
    got = await send(dut, b, frags, trace=trace)
    bad = save_frames("hazard", frags, got, scene.palette(random.Random(0), 3))
    with open(FRAMES / f"hazard_trace_bug{BUG}.csv", "w") as f:
        f.write("edge,slot load,retirement,old depth read\n")
        f.writelines(",".join(str(c) for c in row) + "\n" for row in trace)
    assert [g[3] for g in got] == [1, 1, 0], f"decisions {[g[3] for g in got]}, expected [1, 1, 0]"
    assert bad == 0, f"{bad} pixels differ"
    finish(b)


@cocotb.test()
async def stall_no_repeat_write(dut):
    # Same case with a stall before edge 3: each passing retirement writes exactly once.
    b = await start(dut)
    await wait_clear(dut, b)
    await send(dut, b, [(A, 100, 0), (A, 20, 1), (A, 50, 2)], ready=lambda t: 0 if 2 <= t <= 4 else 1)
    assert [(a, z) for _, a, z in b["writes"]] == [(A, 100), (A, 20)], f"writes {b['writes']}"
    finish(b)


@cocotb.test()
async def other_address(dut):
    # A different address on the third slot must not be forwarded: B is still at the clear value.
    b = await start(dut)
    await wait_clear(dut, b)
    got = await send(dut, b, [(A, 100, 0), (A, 20, 1), (B, 50, 2)])
    assert [g[3] for g in got] == [1, 1, 1], f"decisions {[g[3] for g in got]}"
    finish(b)


@cocotb.test()
async def ties(dut):
    # Strict LESS: an equal depth loses, including a fragment at the clear value itself.
    b = await start(dut)
    await wait_clear(dut, b)
    got = await send(dut, b, [(A, 30, 3), (A, 30, 4), (B, FAR, 5)])
    assert [g[3] for g in got] == [1, 0, 0], f"decisions {[g[3] for g in got]}"
    finish(b)


@cocotb.test()
async def overlap(dut):
    # Two pixels interleaved: each keeps its own depth.
    b = await start(dut)
    await wait_clear(dut, b)
    got = await send(dut, b, [(A, 10, 3), (B, 20, 4), (A, 15, 5), (B, 5, 6)])
    assert [g[3] for g in got] == [1, 1, 0, 1], f"decisions {[g[3] for g in got]}"
    finish(b)


@cocotb.test()
async def reset_mid_stream(dut):
    # Commit a depth, stall a second fragment, reset: the slot flushes and memory clears.
    b = await start(dut)
    await wait_clear(dut, b)
    await send(dut, b, [(A, 40, 3)])
    await cycle(dut, b, frag=(A, 30, 4), out_ready=0)
    await cycle(dut, b, out_ready=0)
    await cycle(dut, b, rst=1, out_ready=0)
    s = await cycle(dut, b)
    assert s["clearing"] and not s["in_ready"], "clearing must block traffic after reset"
    await wait_clear(dut, b)
    got = await send(dut, b, [(A, 60, 5)])
    assert got == [(A, 60, 5, 1)], f"first fragment after clear got {got}, expected a pass against {FAR}"
    finish(b)


@cocotb.test()
async def random_stream(dut):
    # Random fragments on a few neighbouring pixels so same-address hazards happen often.
    rng = random.Random(SEED)
    b = await start(dut)
    await wait_clear(dut, b)
    for t in range(20_000):
        frag = (A + rng.randrange(8), rng.randrange(16), rng.randrange(256)) if rng.random() < 0.8 else None
        await cycle(dut, b, rst=int(rng.randrange(8000) == 0), frag=frag, out_ready=int(rng.random() < 0.7))
        if b["errors"]:
            break
    dut._log.info("%d responses checked, seed %d", len(b["retired"]), SEED)
    finish(b)


@cocotb.test()
async def scene_frame(dut):
    # A 64 x 64 scene with random response stalls: the RTL frame must match the model frame.
    rng = random.Random(SEED)
    b = await start(dut)
    await wait_clear(dut, b)
    frags, colours = scene.scene(SEED, zw=ZW)
    got = await send(dut, b, frags, ready=lambda t: int(rng.random() < 0.8))
    bad = save_frames("scene", frags, got, colours)
    dut._log.info("%d fragments, %d pixels differ", len(frags), bad)
    assert bad == 0, f"{bad} pixels differ from the model frame"
    finish(b)
