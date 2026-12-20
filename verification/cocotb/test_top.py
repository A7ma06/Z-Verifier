import os
import random

import cocotb

import scene
from test_z_verifier import A, PIXELS, SEED, ZW, cycle, finish, save_frames, send, start, wait_clear

DEPTH = int(os.getenv("DEPTH", "4"))


@cocotb.test()
async def fill_during_clear(dut):
    # The FIFO may fill while Z-Verifier clears; every queued fragment must still come out, in order.
    b = await start(dut, direct=False)
    frags = [(A + i, 50 + i, i + 3) for i in range(DEPTH)]
    for frag in frags:
        s = await cycle(dut, b, frag=frag)
        assert s["clearing"] and s["in_ready"], "the FIFO should accept during the clear"
    got = await send(dut, b, [], limit=PIXELS + 100)
    assert [g[:3] for g in got] == frags, f"got {got}"
    finish(b)


@cocotb.test()
async def scene_through_fifo(dut):
    # Same scene as the Z-Verifier test, now through the FIFO join with stalls on both sides.
    rng = random.Random(SEED + 1)
    b = await start(dut, direct=False)
    await wait_clear(dut, b)
    frags, colours = scene.scene(SEED, zw=ZW)
    got = await send(dut, b, frags, ready=lambda t: int(rng.random() < 0.6))
    bad = save_frames("top_scene", frags, got, colours)
    assert bad == 0, f"{bad} pixels differ from the model frame"
    finish(b)


@cocotb.test()
async def random_stream(dut):
    # Random traffic with resets: anything accepted before a reset is flushed, nothing else is lost.
    rng = random.Random(SEED + 2)
    b = await start(dut, direct=False)
    for t in range(20_000):
        frag = (A + rng.randrange(8), rng.randrange(16), rng.randrange(256)) if rng.random() < 0.7 else None
        await cycle(dut, b, rst=int(rng.randrange(6000) == 0), frag=frag, out_ready=int(rng.random() < 0.7))
        if b["errors"]:
            break
    finish(b)
