import csv
import importlib.util
import json
import re
from pathlib import Path

from z_verifier import config

STEP = 10  # smtbmc writes one solver step every 10 time units, clock high at the start

# Trace adapters: which external inputs to pull for each design. Z-Verifier carries a
# fragment payload (addr, depth, tag) instead of one data word.
ADAPTERS = {
    "fifo": ["rst", "in_valid", "in_data", "out_ready"],
    "z_verifier": ["rst", "in_valid", "in_addr", "in_z", "in_tag", "out_ready"],
    "top": ["rst", "in_valid", "in_addr", "in_z", "in_tag", "out_ready"],
}


def parse_vcd(text):
    # Keep only what replay needs: full signal names and their value changes over time.
    scope, names, changes, t = [], {}, {}, 0
    for line in text.splitlines():
        parts = line.split()
        if not parts:
            continue
        if parts[0] == "$scope":
            scope.append(parts[2])
        elif parts[0] == "$upscope":
            scope.pop()
        elif parts[0] == "$var":
            names.setdefault(parts[3], []).append(".".join(scope + [parts[4]]))
        elif parts[0].startswith("#"):
            t = int(parts[0][1:])
        elif parts[0][0] in "bB" and len(parts) == 2:
            changes.setdefault(parts[1], []).append((t, parts[0][1:]))
        elif parts[0][0] in "01xXzZ" and len(parts) == 1:
            changes.setdefault(parts[0][1:], []).append((t, parts[0][0]))
    signals = {name: changes.get(code, []) for code, full in names.items() for name in full}
    return signals, t // STEP + 1


def sample(history, step):
    # Value at the start of a step: the last change at or before that time.
    value = "x"
    for t, v in history:
        if t > step * STEP:
            break
        value = v
    unknown = bool(re.search(r"[xXzZ]", value))
    return int(re.sub(r"[xXzZ]", "0", value), 2), unknown


def rows(vcd_text, prefix, inputs):
    signals, steps = parse_vcd(vcd_text)
    missing = [n for n in inputs if f"{prefix}.{n}" not in signals]
    assert not missing, f"trace has no {missing} under {prefix}"
    out, unknown = [], []
    for step in range(steps):
        row = {"step": step}
        for n in inputs:
            row[n], bad = sample(signals[f"{prefix}.{n}"], step)
            if bad:
                unknown.append((step, n))
        out.append(row)
    return out, unknown


def load_sim():
    spec = importlib.util.spec_from_file_location("simrun", config.ROOT / "verification" / "cocotb" / "run.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def replay(run_dir, sim=False):
    # Failing trace -> one CSV row per rising edge -> optional cocotb replay against the model.
    run_dir = Path(run_dir).resolve()
    rec = json.loads((run_dir / "run.json").read_text())
    vcds = [t for t in rec["traces"] if "induct" not in t]
    assert vcds, f"{run_dir} has no trace to replay"
    inputs = rec.get("replay_inputs") or ADAPTERS[rec["design"]]
    data, unknown = rows((run_dir / vcds[0]).read_text(), f"{rec['top']}.check", inputs)
    csv_path = run_dir / "replay.csv"
    with open(csv_path, "w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=["step"] + inputs)
        writer.writeheader()
        writer.writerows(data)
    result = {"csv": str(csv_path), "steps": len(data), "unknown_bits": unknown}

    if sim:
        out = run_dir / "replay_result.json"
        out.unlink(missing_ok=True)
        tests, fails = load_sim().sim(rec["design"], "test_replay", params=rec["parameters"],
                                      bug=rec["parameters"].get("BUG", 0),
                                      env={"DESIGN": rec["design"], "REPLAY_CSV": str(csv_path),
                                           "REPLAY_OUT": str(out)})
        sim_result = json.loads(out.read_text()) if out.exists() else {"error": "no replay result"}
        # Reproduced means the simulated RTL disagrees with the Python model on these inputs.
        result.update(sim_result)
        result["reproduced"] = bool(sim_result.get("mismatch"))
        if unknown:
            result["note"] = "trace had unknown bits; treat as unreproduced until checked"
            result["reproduced"] = False
    rec["replay"] = result
    (run_dir / "run.json").write_text(json.dumps(rec, indent=2))
    return result
