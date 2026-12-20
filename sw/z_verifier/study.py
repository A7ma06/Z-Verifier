import csv
import json
import statistics
from pathlib import Path

from z_verifier import config, replay, runner

RESULTS = config.ROOT / "results"


def confirm(rec):
    # A failure only counts once its own inputs make the simulated RTL disagree with the model.
    if rec["outcome"] != "assert_fail":
        return None
    design = json.loads((Path(rec["run_dir"]) / "run.json").read_text())["design"]
    if design not in replay.ADAPTERS:
        return None  # no replay adapter or model for this block (skid, arbiter)
    try:
        return replay.replay(Path(rec["run_dir"]), sim=True)["reproduced"]
    except Exception as e:  # keep going: an unreplayable trace is reported, not hidden
        print(f"  replay failed for {rec['run_dir']}: {e}")
        return False


def matrix(spec_path):
    # Fault injection: every check against the clean design and every variant of its design.
    spec = json.loads(Path(spec_path).read_text())
    rows = []
    for entry in spec["configs"]:
        base = config.load(config.ROOT / entry["config"])
        variants = entry.get("variants") or list(config.REGISTRY["designs"][base["design"]]["variants"])
        for check in base["checks"]:
            faults = config.REGISTRY["checks"][check]["faults"]
            for variant in variants:
                rec = runner.run_check(config.load(config.ROOT / entry["config"], variant=variant), check)
                expect = "pass" if variant == "clean" else ("fail" if variant in faults else "")
                rows.append({"check": check, "title": rec["title"], "variant": variant,
                             "depth": rec["depth"], "expected": expect, "outcome": rec["outcome"],
                             "failed": ";".join(rec["failed"]), "step": rec["step"],
                             "elapsed_s": rec["elapsed_s"],
                             "reproduced": confirm(rec) if spec.get("replay") else None,
                             "run_dir": rec["run_dir"]})
    out = RESULTS / spec["name"]
    write_rows(rows, out / "matrix.csv")
    write_matrix_md(rows, out / "matrix.md", spec["name"])
    return rows


def write_rows(rows, path):
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def write_matrix_md(rows, path, name):
    # One row per check, one column per variant: FAIL means the check caught that variant.
    variants = list(dict.fromkeys(r["variant"] for r in rows))
    mark = {"assert_fail": "FAIL", "bounded_pass": "pass", "timeout": "T/O"}
    lines = [f"# {name}: expected vs actual detections", "",
             "Cells show the bounded outcome. `*` marks a cell the plan predicted (pass on clean, FAIL on "
             "its target fault). `!` marks a prediction that did not come true. `r` means the counterexample "
             "was replayed in cocotb and reproduced against the Python model.", ""]
    for design_rows in group(rows, lambda r: config.REGISTRY["checks"][r["check"]]["design"]).values():
        cols = [v for v in variants if any(r["variant"] == v for r in design_rows)]
        lines += ["| Check | " + " | ".join(cols) + " |", "|---|" + "---|" * len(cols)]
        for check, rs in group(design_rows, lambda r: r["check"]).items():
            cells = []
            for v in cols:
                r = next((r for r in rs if r["variant"] == v), None)
                if r is None:
                    cells.append("")
                    continue
                cell = mark.get(r["outcome"], r["outcome"])
                got = "pass" if r["outcome"] == "bounded_pass" else "fail" if r["outcome"] == "assert_fail" else "?"
                if r["expected"]:
                    cell += "*" if got == r["expected"] else "!"
                if r["reproduced"]:
                    cell += " r"
                cells.append(cell)
            lines.append(f"| {check} {rs[0]['title']} | " + " | ".join(cells) + " |")
        lines.append("")
    Path(path).write_text("\n".join(lines))


def group(rows, key):
    out = {}
    for r in rows:
        out.setdefault(key(r), []).append(r)
    return out


def study(spec_path):
    # Same RTL, three checkers, three sizes, four variants; then proofs on clean.
    spec = json.loads(Path(spec_path).read_text())
    out = RESULTS / spec["name"]
    jobs = []

    def cfg(size, variant, task, depth):
        return config.load(config.ROOT / spec["base"], variant=variant, task=task, depth=depth,
                           timeout_s=spec["timeout_s"],
                           parameters={"PIXELS": size, "ZW": spec["zw"], "TW": spec["tw"]})

    # First pass: bounded jobs, each repeated for timing under the same conditions.
    for size in spec["sizes"]:
        for checker in spec["checkers"] + spec.get("extra_checkers", []):
            for variant in spec["variants"]:
                for rep in range(spec["repeats"]):
                    rec = runner.run_check(cfg(size, variant, "bounded", spec["depth"]), checker)
                    jobs.append(row(rec, size, checker, rep))

    # Second pass: unbounded proofs on the clean configurations.
    for size in spec["sizes"]:
        for checker in spec["checkers"]:
            for rep in range(spec["proof"]["repeats"]):
                rec = runner.run_check(cfg(size, "clean", "proof", spec["proof"]["depth"]), checker)
                jobs.append(row(rec, size, checker, rep))

    # Replay the first repeat of every failing bounded job.
    for j in jobs:
        if j["rep"] == 0 and j["mode"] == "bmc" and j["outcome"] == "assert_fail":
            j["reproduced"] = confirm({"outcome": "assert_fail", "run_dir": j["run_dir"]})
    write_rows(jobs, out / "jobs.csv")
    summary = summarise(jobs)
    write_rows(summary, out / "summary.csv")
    write_study_md(summary, spec, out / "report.md")
    return summary


def row(rec, size, checker, rep):
    return {"size": size, "checker": checker, "variant": rec["variant"], "mode": rec["mode"],
            "depth": rec["depth"], "rep": rep, "outcome": rec["outcome"], "step": rec["step"],
            "failed": ";".join(rec["failed"]), "elapsed_s": rec["elapsed_s"], "peak_kb": rec["peak_kb"],
            "reproduced": None, "commit": rec["commit"], "run_dir": rec["run_dir"]}


def summarise(jobs):
    # One line per configuration: status, median of completed runs, timeouts kept separate.
    out = []
    for key, rs in group(jobs, lambda j: (j["size"], j["checker"], j["variant"], j["mode"])).items():
        size, checker, variant, mode = key
        done = [r["elapsed_s"] for r in rs if r["outcome"] not in ("timeout", "error")]
        outcomes = sorted(set(r["outcome"] for r in rs))
        out.append({"size": size, "checker": checker, "variant": variant, "mode": mode,
                    "outcome": outcomes[0] if len(outcomes) == 1 else "mixed:" + "/".join(outcomes),
                    "step": rs[0]["step"], "median_s": round(statistics.median(done), 3) if done else None,
                    "runs": len(rs), "timeouts": sum(r["outcome"] == "timeout" for r in rs),
                    "peak_kb": max((r["peak_kb"] or 0) for r in rs) or None,
                    "reproduced": rs[0]["reproduced"], "detection": ""})

    # Detected only when the clean baseline passes and the failing input reproduces.
    for s in out:
        if s["mode"] != "bmc" or s["variant"] == "clean":
            continue
        base = next(b for b in out if (b["size"], b["checker"], b["mode"], b["variant"]) ==
                    (s["size"], s["checker"], "bmc", "clean"))
        if s["outcome"] == "assert_fail":
            if base["outcome"] != "bounded_pass":
                s["detection"] = "no clean baseline"
            else:
                s["detection"] = "detected" if s["reproduced"] else "unreproduced"
        elif s["outcome"] == "bounded_pass":
            s["detection"] = "missed"
        else:
            s["detection"] = "unresolved"
    return out


def write_study_md(summary, spec, path):
    lines = [f"# Checker comparison: {', '.join(spec['checkers'] + spec.get('extra_checkers', []))}", "",
             f"Sizes {spec['sizes']} pixels, {spec['zw']}-bit depth, bounded depth {spec['depth']}, "
             f"limit {spec['timeout_s']} s, {spec['repeats']} repeats. Median of completed runs only.", "",
             "| Pixels | Checker | Variant | Mode | Outcome | First step | Median s | Timeouts | Peak MB | Detection |",
             "|---|---|---|---|---|---|---|---|---|---|"]
    for s in summary:
        mb = f"{s['peak_kb'] / 1024:.0f}" if s["peak_kb"] else ""
        lines.append(f"| {s['size']} | {s['checker']} | {s['variant']} | {s['mode']} | {s['outcome']} "
                     f"| {s['step'] if s['step'] is not None else ''} | {s['median_s']} | {s['timeouts']} "
                     f"| {mb} | {s['detection']} |")

    # Paired ratio B/A only for matched, completed jobs with the same mode and outcome.
    lines += ["", "## Paired runtime ratio, checker B / checker A", "",
              "| Pixels | Variant | Mode | A median s | B median s | B / A |", "|---|---|---|---|---|---|"]
    for a in summary:
        if a["checker"] != "ZA":
            continue
        b = next((b for b in summary if b["checker"] == "ZB" and
                  (b["size"], b["variant"], b["mode"]) == (a["size"], a["variant"], a["mode"])), None)
        if b and a["outcome"] == b["outcome"] and a["median_s"] and b["median_s"] and not a["timeouts"] \
                and not b["timeouts"]:
            lines.append(f"| {a['size']} | {a['variant']} | {a['mode']} | {a['median_s']} | {b['median_s']} "
                         f"| {b['median_s'] / a['median_s']:.2f} |")
    Path(path).write_text("\n".join(lines) + "\n")


def compare(mine, theirs):
    # Line up two study summaries: same verdicts? how do runtimes scale between machines?
    def load(p):
        return {(r["size"], r["checker"], r["variant"], r["mode"]): r for r in csv.DictReader(open(p))}
    a, b = load(mine), load(theirs)
    lines = ["| Pixels | Checker | Variant | Mode | Reference | Current | Agree | Reference (s) "
             "| Current (s) | Current / reference |", "|---|---|---|---|---|---|---|---|---|---|"]
    agree = 0
    for key in sorted(set(a) | set(b), key=lambda k: (int(k[0]), k[1], k[2], k[3])):
        x, y = a.get(key, {}), b.get(key, {})
        same = x.get("outcome") == y.get("outcome")
        agree += same
        ratio = ""
        if x.get("median_s") and y.get("median_s"):
            ratio = f"{float(y['median_s']) / float(x['median_s']):.2f}"
        lines.append(f"| {' | '.join(key)} | {x.get('outcome', '-')} | {y.get('outcome', '-')} "
                     f"| {'yes' if same else 'NO'} | {x.get('median_s', '')} | {y.get('median_s', '')} | {ratio} |")
    lines.insert(0, f"{agree} of {len(set(a) | set(b))} configurations agree on outcome.\n")
    text = "\n".join(lines) + "\n"
    out = Path(theirs).parent / "compare.md"
    out.write_text(text)
    print(text)
    print(f"written {out}")
