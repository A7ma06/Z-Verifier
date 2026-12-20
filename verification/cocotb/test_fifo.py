import os
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, ReadOnly

import queue_model as model

SEED = int(os.getenv("SEED", "42"))
N = 10_000
DEPTH = int(os.getenv("DEPTH", "4"))
WIDTH = int(os.getenv("WIDTH", "8"))
PERIOD_NS = 10


async def start(dut):
    cocotb.start_soon(Clock(dut.clk, PERIOD_NS, unit="ns").start())
    dut.rst.value = 1
    dut.in_valid.value = 0
    dut.in_data.value = 0
    dut.out_ready.value = 0
    await FallingEdge(dut.clk)
    await FallingEdge(dut.clk)
    return model.new()


async def cycle(dut, q, in_valid, in_data, out_ready, rst=0):
    # Drive on the falling edge, then sample the handshakes once everything has settled.
    dut.rst.value = rst
    dut.in_valid.value = in_valid
    dut.in_data.value = in_data
    dut.out_ready.value = out_ready
    await ReadOnly()
    in_ready, out_valid = int(dut.in_ready.value), int(dut.out_valid.value)
    # Storage has no reset, so out_data is X until written in a 4-state sim (Icarus); 2-state Verilator shows 0.
    out_data = int(dut.out_data.value) if dut.out_data.value.is_resolvable else None
    if not rst:
        assert in_ready == model.ready(q, DEPTH), f"in_ready {in_ready} with {len(q)} queued"
        assert out_valid == (len(q) != 0), f"out_valid {out_valid} with {len(q)} queued"
    push, pop = in_valid and in_ready, out_valid and out_ready

    # The scoreboard removes the old head on a pop, then appends the push.
    head = model.step(q, rst, push, pop, in_data)
    if pop and not rst:
        assert out_data == head, f"popped {out_data if out_data is None else hex(out_data)}, expected {head:#x}"
    await FallingEdge(dut.clk)
    assert int(dut.count.value) == len(q), f"count {int(dut.count.value)}, model {len(q)}"
    return push, pop, out_valid, out_data


@cocotb.test()
async def boundaries(dut):
    # The four pre-edge cases from the contract table, in order.
    q = await start(dut)

    # Empty, both sides ready: accept only, the item shows up after the edge.
    push, pop, _, _ = await cycle(dut, q, 1, 0xA1, 1)
    assert push and not pop
    assert int(dut.out_valid.value) and int(dut.out_data.value) == 0xA1

    # Partly full, both handshakes: old head leaves, new item joins, count unchanged.
    push, pop, _, _ = await cycle(dut, q, 1, 0xB2, 1)
    assert push and pop and int(dut.count.value) == 1

    # Fill up, then input valid and output ready together: pop only.
    for value in (0xC3, 0xD4, 0xE5):
        await cycle(dut, q, 1, value, 0)
    assert int(dut.count.value) == DEPTH
    push, pop, _, _ = await cycle(dut, q, 1, 0xF6, 1)
    assert pop and not push, "a full FIFO must not take a push in the same cycle"
    push, _, _, _ = await cycle(dut, q, 1, 0xF6, 0)
    assert push, "the held input goes in one cycle later"

    # Stalled: head and valid hold for several cycles.
    head = int(dut.out_data.value)
    for _ in range(3):
        _, _, out_valid, out_data = await cycle(dut, q, 0, 0, 0)
        assert out_valid and out_data == head


@cocotb.test()
async def first_bug(dut):
    # Ready while empty, then one distinct push and a pop: the word must be the one pushed.
    # One idle ready cycle is enough; DEPTH of them would wrap the bad pointer back by luck.
    q = await start(dut)
    await cycle(dut, q, 0, 0, 1)
    await cycle(dut, q, 1, 0x5A, 0)
    _, pop, _, out_data = await cycle(dut, q, 0, 0, 1)
    assert pop and out_data == 0x5A, f"got {out_data}, expected 0x5a"


@cocotb.test()
async def random_traffic(dut):
    # Random valid, ready and the odd reset; the deque checks every pop.
    rng = random.Random(SEED)
    q = await start(dut)
    last = None
    for i in range(N):
        rst = int(rng.randrange(500) == 0)
        busy = rng.choice([0.2, 0.5, 0.9])
        push, pop, out_valid, out_data = await cycle(
            dut, q, int(rng.random() < busy), rng.randrange(1 << WIDTH), int(rng.random() < 0.6), rst)

        # A stalled output must look the same on the next cycle.
        if last is not None and not rst:
            assert out_valid and out_data == last, f"cycle {i}: stalled head changed"
        last = out_data if out_valid and not pop and not rst else None
    dut._log.info("Checked %d cycles against the deque, seed %d", N, SEED)
