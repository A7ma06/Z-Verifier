from collections import deque

import depth_model

# Cycle-by-cycle Z-Verifier scoreboard, shared by the directed, random, top-level and replay
# tests. State is a plain dict; check() is called once per cycle with the pre-edge sample.


def read(sig):
    v = sig.value
    return int(v) if v.is_resolvable else 0


def sample(dut):
    names = ["rst", "in_valid", "in_ready", "in_addr", "in_z", "in_tag", "out_valid", "out_ready",
             "out_addr", "out_z", "out_tag", "out_pass", "wr_en", "wr_addr", "wr_z", "clearing"]
    if hasattr(dut, "fifo_count"):
        names.append("fifo_count")  # top level: the FIFO sits between the inputs and Z-Verifier
    return {n: read(getattr(dut, n)) for n in names}


def new(pixels, zw, direct=True):
    # direct: the inputs are Z-Verifier's own, so clearing must block them (not true behind a FIFO).
    return {"pixels": pixels, "zw": zw, "mem": depth_model.new(pixels, zw), "pending": deque(),
            "stalled": None, "retired": [], "cycle": 0, "direct": direct}


def check(b, s):
    # Compare one pre-edge sample against the model, then advance the model by one edge.
    # Returns an error string, or None when the cycle is correct.
    b["cycle"] += 1
    if s["rst"]:
        b["mem"], b["pending"], b["stalled"] = depth_model.new(b["pixels"], b["zw"]), deque(), None
        return None
    err, fire = None, s["out_valid"] and s["out_ready"]
    got = (s["out_addr"], s["out_z"], s["out_tag"])

    # A response needs something pending, in arrival order, with the strict LESS verdict.
    if s["out_valid"]:
        if not b["pending"]:
            err = f"response {got} with nothing pending"
        elif got != b["pending"][0]:
            err = f"response {got}, oldest pending is {b['pending'][0]}"
        elif s["out_pass"] != depth_model.passes(b["mem"], got[0], got[1]):
            err = f"addr {got[0]} z {got[1]}: pass {s['out_pass']}, model says {1 - s['out_pass']} " \
                  f"(stored {b['mem'][got[0]]})"

    # Clearing blocks new transfers into Z-Verifier.
    if not err and b["direct"] and s["clearing"] and s["in_ready"]:
        err = "in_ready high while clearing"

    # Behind the FIFO, nothing may be created or lost: queued plus in-slot equals pending.
    if not err and "fifo_count" in s and not s["clearing"] \
            and s["fifo_count"] + s["out_valid"] != len(b["pending"]):
        err = f"fifo {s['fifo_count']} + slot {s['out_valid']} != {len(b['pending'])} pending"

    # A stalled response must not change until it is accepted.
    if not err and b["stalled"] and (not s["out_valid"] or got != b["stalled"]):
        err = f"stalled response changed from {b['stalled']} to {got if s['out_valid'] else 'nothing'}"

    # After clearing, the RAM is written exactly on a passing retirement, at its address.
    expect_write = fire and bool(b["pending"]) and depth_model.passes(b["mem"], *b["pending"][0][:2])
    if not err and not s["clearing"]:
        if s["wr_en"] != expect_write:
            err = f"wr_en {s['wr_en']}, expected {int(expect_write)}"
        elif s["wr_en"] and (s["wr_addr"], s["wr_z"]) != b["pending"][0][:2]:
            err = f"wrote z {s['wr_z']} to {s['wr_addr']}, expected {b['pending'][0][:2]}"

    # Advance the model: retire the head, then accept the new fragment.
    if fire and b["pending"]:
        addr, z, tag = b["pending"].popleft()
        b["retired"].append((addr, z, tag, depth_model.retire(b["mem"], addr, z)))
    if s["in_valid"] and s["in_ready"]:
        b["pending"].append((s["in_addr"], s["in_z"], s["in_tag"]))
    b["stalled"] = got if s["out_valid"] and not s["out_ready"] else None
    return err
