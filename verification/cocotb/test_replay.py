import csv
import json
import os

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, ReadOnly

import queue_model
import scoreboard as sb

DESIGN = os.getenv("DESIGN", "fifo")
CSV_PATH = os.getenv("REPLAY_CSV")
OUT = os.getenv("REPLAY_OUT")
PERIOD_NS = 10


def fifo_board():
    return {"q": queue_model.new(), "depth": int(os.getenv("DEPTH", "4")), "stalled": None}


def fifo_check(b, s):
    # Same rules as the FIFO scoreboard, written as one function for replay.
    if s["rst"]:
        queue_model.step(b["q"], 1, 0, 0, 0)
        b["stalled"] = None
        return None
    q, err = b["q"], None
    if s["count"] != len(q):
        err = f"count {s['count']}, model {len(q)}"
    elif s["in_ready"] != queue_model.ready(q, b["depth"]):
        err = f"in_ready {s['in_ready']} with {len(q)} queued"
    elif s["out_valid"] != (len(q) != 0):
        err = f"out_valid {s['out_valid']} with {len(q)} queued"
    elif b["stalled"] is not None and s["out_data"] != b["stalled"]:
        err = f"stalled head changed from {b['stalled']:#x} to {s['out_data']:#x}"
    push, pop = s["in_valid"] and s["in_ready"], s["out_valid"] and s["out_ready"]
    head = queue_model.step(q, 0, push and len(q) < b["depth"], pop and len(q) > 0, s["in_data"])
    if not err and pop and head is not None and s["out_data"] != head:
        err = f"popped {s['out_data']:#x}, expected {head:#x}"
    b["stalled"] = s["out_data"] if s["out_valid"] and not s["out_ready"] else None
    return err


@cocotb.test()
async def replay(dut):
    # Drive the formal trace inputs edge by edge; the RTL controls everything else.
    rows = list(csv.DictReader(open(CSV_PATH)))
    inputs = [k for k in rows[0] if k != "step"]
    cocotb.start_soon(Clock(dut.clk, PERIOD_NS, unit="ns").start())
    if DESIGN == "fifo":
        board, check = fifo_board(), fifo_check
        names = ["rst", "in_valid", "in_ready", "in_data", "out_valid", "out_ready", "out_data", "count"]
    else:
        board = sb.new(int(os.getenv("PIXELS")), int(os.getenv("ZW")), direct=DESIGN == "depth_test")
        check, names = sb.check, None

    first = None
    for row in rows:
        await FallingEdge(dut.clk)
        for k in inputs:
            getattr(dut, k).value = int(row[k])
        await ReadOnly()
        s = {n: sb.read(getattr(dut, n)) for n in names} if names else sb.sample(dut)
        err = check(board, s)
        if err and first is None:
            first = {"cycle": int(row["step"]), "detail": err}

    result = {"mismatch": first is not None, "rows": len(rows), **(first or {})}
    json.dump(result, open(OUT, "w"), indent=2)
    dut._log.info("replay %s: %s", DESIGN, result)
