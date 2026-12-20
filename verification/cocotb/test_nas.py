"""Check each completed command against a book indexed by order ID."""
from collections import Counter
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, Timer

ADD, CANCEL, TRADE, INVALID = range(4)
MAX = 2**32 - 1


def apply(book, op, oid, side, price, qty):
    if op == ADD:
        if not qty or oid in book or len(book) == 16:
            return "reject"
        book[oid] = side, price, qty
        return "add"
    if oid not in book or op == INVALID:
        return "reject"
    s, p, remaining = book[oid]
    if op == TRADE:
        if not 0 < qty <= remaining:
            return "reject"
        if qty < remaining:
            book[oid] = s, p, remaining - qty
            return "partial"
    del book[oid]
    return "cancel" if op == CANCEL else "fill"


def quote(book):
    bids = [p for s, p, _ in book.values() if s]
    asks = [p for s, p, _ in book.values() if not s]
    return bool(bids), max(bids, default=0), bool(asks), min(asks, default=MAX)


@cocotb.test()
async def book_vs_rtl(dut):
    rng = random.Random(365)
    book, counts = {}, Counter()
    signals = (dut.best_bid_valid, dut.best_bid, dut.best_ask_valid, dut.best_ask)
    def actual():
        return tuple(int(x.value) for x in signals)

    async def reset():
        dut.in_valid.value, dut.in_data.value, dut.rst.value = 0, 0, 1
        await FallingEdge(dut.clk)
        book.clear()
        assert not dut.done.value and not dut.error.value and not dut.busy.value
        assert actual() == quote(book)
        dut.rst.value = 0
        await Timer(1, "ns")

    async def send(op, oid, side=0, price=0, qty=1, abort=0):
        assert dut.in_ready.value and not dut.busy.value and not dut.done.value
        before = quote(book)
        word = op << 126 | 1 << 118 | oid << 86 | price << 54 | qty << 22 | side
        dut.in_data.value, dut.in_valid.value = word, 1
        for cycle in range(1, 41):
            await FallingEdge(dut.clk)
            assert not dut.in_ready.value and dut.busy.value
            dut.in_valid.value = 0
            dut.in_data.value = rng.getrandbits(128)
            if cycle == abort:
                assert not dut.done.value
                await reset()
                counts["aborted"] += 1
                return
            if dut.done.value:
                break
            assert not dut.error.value and actual() == before, (hex(word), cycle, actual(), before)
        else:
            raise AssertionError(f"No completion within 40 cycles for {word:032x}")
        result = apply(book, op, oid, side, price, qty)
        expected = quote(book)
        assert int(dut.error.value) == (result == "reject"), f"status mismatch at {word:032x}: expected {result}"
        assert actual() == expected, f"quote mismatch at {word:032x}: {actual()} vs {expected}"
        counts[result] += 1
        await FallingEdge(dut.clk)
        assert not dut.done.value and not dut.error.value and dut.in_ready.value
        assert actual() == expected

    dut.rst.value = 1
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    await reset()
    # Reset in search and during the scan. Test the two sentinel prices as real orders.
    for cut in (3, 25):
        await send(ADD, 90, 1, 88, 5, abort=cut)
        await send(CANCEL, 90)
    await send(ADD, 0, 1, 0, MAX)
    await send(ADD, MAX, 0, MAX, 1)
    await send(TRADE, 0, 0, MAX, MAX-1)
    await send(TRADE, 0, qty=2)
    await send(TRADE, 0, qty=1)
    await send(CANCEL, MAX)
    # A partial fill must keep this bid ahead of the other bid.
    await send(ADD, 70, 1, 105, 9)
    await send(ADD, 71, 1, 103, 1)
    await send(TRADE, 70, 0, 77, 4)
    await send(TRADE, 70, 0, 77, 5)
    await send(CANCEL, 71)
    # Fill slot 15 with the highest bid, then leave a hole before a duplicate.
    for i in range(16):
        await send(ADD, i, i % 2, 100 + i, 5)
    await send(ADD, 16, 1, 500)
    await send(CANCEL, 0)
    await send(ADD, 15, 1, 999)
    await send(ADD, 16, 1, 115)
    await send(CANCEL, 15)
    await send(CANCEL, 16)
    await reset()
    for _ in range(10_000):
        op = rng.choice([ADD]*5 + [CANCEL]*2 + [TRADE]*4 + [INVALID])
        oid = rng.randrange(24)
        if book and op in (CANCEL, TRADE) and rng.random() < 0.8:
            oid = rng.choice(list(book))
        left = book.get(oid, (0, 0, 3))[2]
        qty = rng.choice([0, 1, 2, left, left+1]) if op == TRADE else rng.randrange(10)
        await send(op, oid, rng.randrange(2), rng.choice([0, MAX, 100, 101, rng.getrandbits(32)]), qty)
    assert all(counts[k] for k in ("add","cancel","fill","partial","reject","aborted"))
    dut._log.info("Seed 365. Results %s", dict(counts))
