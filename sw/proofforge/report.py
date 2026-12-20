import csv
import json
import re
from pathlib import Path

# What each outcome lets the report claim, and nothing more.
SCOPE = {
    "proved": "Proved for this model, property set and assumptions.",
    "bounded_pass": "No failure found within {depth} steps.",
    "cover_reached": "A legal trace reached every cover. Witness saved.",
    "assert_fail": "Counterexample found at step {step}. Check it against the spec.",
    "cover_unreached": "A cover was not reached within {depth} steps: the checks may pass vacuously.",
    "induction_fail": "Base case passed but the induction step failed: unresolved, may start from an unreachable state.",
    "unknown": "The engine returned unknown: unresolved.",
    "timeout": "Stopped at the {timeout}s limit: unresolved.",
    "error": "Tool or setup error: {note}",
}
FIELDS = ["check", "title", "design", "variant", "task", "mode", "depth", "outcome", "step",
          "failed", "elapsed_s", "peak_kb", "raw_status", "commit", "run_dir"]


def parse_log(text):
    # Pull the facts out of the SBY log; the raw status is kept separately.
    failed, steps, reached, unreached = [], [], [], []
    # Names drop the "<top>.check." prefix, so a shared checker shows as "f03_out.hold_valid".
    for m in re.finditer(r"failed assertion (\S+) at \S+ step (\d+)", text):
        name = ".".join(m.group(1).split(".")[2:])
        if name not in failed:
            failed.append(name)
        steps.append(int(m.group(2)))
    for m in re.finditer(r"Reached cover statement in step (\d+) at \S+: (\w+)", text):
        reached.append((m.group(2), int(m.group(1))))
    for m in re.finditer(r"Unreached cover statement at \S+: (\w+)", text):
        unreached.append(m.group(1))
    induction_fail = bool(re.search(r"returned FAIL for induction", text))
    basecase_pass = bool(re.search(r"returned pass for basecase", text, re.I))
    return {"failed": failed, "step": min(steps) if steps else None, "reached": reached,
            "unreached": unreached, "induction_fail": induction_fail, "basecase_pass": basecase_pass}


def classify(mode, raw, log):
    # Keep unknown, timeout and tool error apart; never round them to a pass.
    if raw is None:
        return "error"
    if raw == "TIMEOUT":
        return "timeout"
    if raw == "ERROR":
        return "error"
    if raw == "PASS":
        return {"bmc": "bounded_pass", "prove": "proved", "cover": "cover_reached"}[mode]
    if raw == "FAIL" and log["failed"]:
        return "assert_fail"
    if raw == "FAIL" and log["unreached"]:
        return "cover_unreached"
    if log["induction_fail"]:
        return "induction_fail"
    return "unknown" if raw == "UNKNOWN" else "error"


def traces(run_dir):
    return sorted(str(p.relative_to(run_dir)) for p in (Path(run_dir) / "job").glob("engine_*/trace*.vcd"))


def record(run_dir, job, raw):
    # One JSON record per run: inputs, versions, verdict and where the evidence is.
    run_dir = Path(run_dir)
    status_file = run_dir / "job" / "status"
    status = status_file.read_text().split()[0] if status_file.exists() else None
    log_file = run_dir / "job" / "logfile.txt"
    log = parse_log(log_file.read_text() if log_file.exists() else "")
    outcome = classify(job["mode"], status, log)
    note = "" if status else "no status file"

    # Fail the job if the evidence a verdict needs is missing.
    found = traces(run_dir)
    if outcome in ("assert_fail", "cover_reached") and not found:
        outcome, note = "error", "verdict has no trace"

    harness = (run_dir / "src" / Path(job["harness"]).name).read_text()
    props = re.findall(r"(\w+):\s*(assert|assume|cover)\s*\(", harness)
    rec = dict(job)
    rec.update(raw)
    rec.update({"run_dir": str(run_dir), "raw_status": status, "outcome": outcome,
                "step": log["step"], "failed": log["failed"], "covers_reached": log["reached"],
                "covers_unreached": log["unreached"], "note": note,
                "properties": [p for p, k in props if k != "assume"],
                "assumptions": [p for p, k in props if k == "assume"],
                "log": "job/logfile.txt", "traces": found})
    rec["scope"] = SCOPE[outcome].format(depth=job["depth"], step=log["step"],
                                         timeout=job["timeout_s"], note=note)
    (run_dir / "run.json").write_text(json.dumps(rec, indent=2))
    return rec


def write_csv(records, path):
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(FIELDS)
        for r in records:
            writer.writerow([";".join(r[k]) if isinstance(r.get(k), list) else r.get(k) for k in FIELDS])


def write_markdown(records, path, title):
    # A short table a reviewer can read without opening any log.
    lines = [f"# {title}", "", "| Check | Variant | Mode | Outcome | Scope | Time (s) |",
             "|---|---|---|---|---|---|"]
    for r in records:
        failed = f" ({', '.join(r['failed'])})" if r["failed"] else ""
        lines.append(f"| {r['check']} {r['title']} | {r['variant']} | {r['mode']} {r['depth']} "
                     f"| {r['outcome']}{failed} | {r['scope']} | {r['elapsed_s']} |")
    lines += ["", f"Commit `{records[0]['commit']}`. Tools: " +
              ", ".join(f"{k} {v}" for k, v in records[0]["versions"].items()), ""]
    Path(path).write_text("\n".join(lines))
