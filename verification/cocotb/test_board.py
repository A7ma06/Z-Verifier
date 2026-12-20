import os
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, Timer

import depth_model
import protocol
import scene

CLKS_PER_BIT = int(os.getenv("CLKS_PER_BIT", "100"))
BIT_NS = CLKS_PER_BIT * 10
BUG = int(os.getenv("BUG", "0"))
RAM = int(os.getenv("RAM", "0"))
SEED = int(os.getenv("SEED", "42"))
A = scene.HAZARD[1] * scene.W + scene.HAZARD[0]
HAZARD = [(A, 100, 0), (A, 20, 1), (A, 50, 2)]


async def send(dut, data):
    # Bit-bang each byte onto the bridge line: start bit, 8 data bits LSB first, stop bit.
    for byte in data:
        for bit in [0] + [(byte >> i) & 1 for i in range(8)] + [1]:
            dut.uart_tx_in.value = bit
            await Timer(BIT_NS, "ns")


async def listen(dut, got):
    # Sample the board's line in the middle of each bit and keep every byte it sends.
    while True:
        await FallingEdge(dut.uart_rx_out)
        await Timer(BIT_NS * 3 // 2, "ns")
        byte = 0
        for i in range(8):
            byte |= int(dut.uart_rx_out.value) << i
            await Timer(BIT_NS, "ns")
        assert int(dut.uart_rx_out.value) == 1, "missing stop bit"
        got.append(byte)


async def recv(got, n, limit=20_000):
    for _ in range(limit):
        if len(got) >= n:
            out = got[:n]
            del got[:n]
            return out
        await Timer(BIT_NS, "ns")
    raise AssertionError(f"waited for {n} bytes, got {len(got)}")


async def start(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.uart_tx_in.value = 1
    dut.cpu_resetn.value = 1
    got = []
    cocotb.start_soon(listen(dut, got))
    await Timer(1, "us")
    return got


async def status(dut, got):
    await send(dut, [protocol.STATUS])
    return protocol.parse_status((await recv(got, 1))[0])


async def reset(dut, got):
    # Soft reset, then poll until depth_test has finished clearing its 4096 depths.
    await send(dut, [protocol.RESET])
    for _ in range(20):
        s = await status(dut, got)
        if not s["clearing"]:
            return s
        await Timer(10, "us")
    raise AssertionError("the clear never finished")


async def run(dut, got, frags, hold=True, keep_together=None):
    # Stream WINDOW fragments at a time; in hold mode the board answers only after go.
    await send(dut, [protocol.HOLD if hold else protocol.FREE])
    sent, out = [], []
    for batch in protocol.batches(frags, keep_together):
        data = b"".join(protocol.frag_bytes(*f) for f in batch)
        await send(dut, data + (bytes([protocol.GO]) if hold else b""))
        raw = await recv(got, 5 * len(batch))
        out += [protocol.parse_response(raw[i:i + 5]) for i in range(0, len(raw), 5)]
        sent += batch
    return sent, out


def check(sent, out):
    # Every fragment answered, in order, with the model's strict LESS verdict.
    assert len(out) == len(sent), f"{len(out)} responses for {len(sent)} fragments"
    mem = depth_model.new(4096, 16)
    for i, ((a, z, t), (ra, rz, rt, ok)) in enumerate(zip(sent, out)):
        assert (ra, rz, rt) == (a, z, t), f"response {i} is {(ra, rz, rt)}, sent {(a, z, t)}"
        want = depth_model.retire(mem, a, z)
        assert ok == want, f"response {i}, addr {a} z {z}: board says {ok}, model says {int(want)}"


@cocotb.test()
async def hazard_hold(dut):
    # Hold mode queues the triplet, so 20 retires on the same edge that 50 loads.
    got = await start(dut)
    await reset(dut, got)
    sent, out = await run(dut, got, HAZARD)
    dut._log.info("hold mode decisions %s", [r[3] for r in out])
    check(sent, out)


@cocotb.test()
async def hazard_free_hides_bug(dut):
    # Free streaming: each response leaves before the next fragment arrives, so the
    # forwarding path is never used and even the stale design answers correctly.
    got = await start(dut)
    await reset(dut, got)
    sent, out = await run(dut, got, HAZARD, hold=False)
    dut._log.info("free mode decisions %s", [r[3] for r in out])
    check(sent, out)


@cocotb.test()
async def status_and_overrun(dut):
    # Status reports the bitstream; six fragments with no go overflow the 4 + 1 the pipeline holds.
    got = await start(dut)
    await reset(dut, got)
    await send(dut, [protocol.HOLD])  # mode survives soft resets, and an earlier test may have changed it
    s = await status(dut, got)
    assert s == {"overrun": 0, "clearing": 0, "hold": 1, "bug": int(BUG != 0), "ram": int(RAM != 0)}, s
    await send(dut, [protocol.HOLD] + [b for i in range(6) for b in protocol.frag_bytes(i, 10, i)])
    assert (await status(dut, got))["overrun"] == 1, "a sixth fragment must set overrun"
    s = await reset(dut, got)
    assert s["overrun"] == 0, "soft reset clears overrun"


@cocotb.test()
async def random_stream(dut):
    # Two neighbouring pixels and wide depths, so same-address pairs share a batch and often pass.
    rng = random.Random(SEED)
    got = await start(dut)
    await reset(dut, got)
    frags = [(A + rng.randrange(2), rng.randrange(4096), rng.randrange(256)) for _ in range(200)]
    sent, out = await run(dut, got, frags)
    check(sent, out)
