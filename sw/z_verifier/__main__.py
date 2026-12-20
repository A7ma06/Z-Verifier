import argparse
import json
from pathlib import Path

from z_verifier import config, replay, report, runner, study

RESULTS = config.ROOT / "results"


def run(cfg):
    # One job per check, then a CSV and a Markdown summary for the batch.
    records = [runner.run_check(cfg, check) for check in cfg["checks"]]
    out = RESULTS / cfg["name"] / f"{cfg['task']}-{cfg['variant']}"
    report.write_csv(records, out / "summary.csv")
    report.write_markdown(records, out / "report.md", f"Z-Verifier: {cfg['name']}")
    return records


def main():
    ap = argparse.ArgumentParser(prog="z_verifier")
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("run", help="run every check in one config")
    p.add_argument("config")
    p.add_argument("--require-pass", action="store_true", help="exit nonzero on any inconclusive or failing job")
    p.add_argument("--task", choices=list(config.TASKS))
    p.add_argument("--variant")
    p.add_argument("--check", action="append")
    p.add_argument("--depth", type=int)
    p.add_argument("--no-invariants", dest="invariants", action="store_const", const=False)
    sub.add_parser("plan", help="run every check against every variant").add_argument("spec")
    p = sub.add_parser("replay", help="turn a failing trace into a CSV, optionally replay it")
    p.add_argument("run_dir")
    p.add_argument("--sim", action="store_true")
    sub.add_parser("study", help="run the checker comparison").add_argument("spec")
    p = sub.add_parser("compare", help="compare two study summaries")
    p.add_argument("mine")
    p.add_argument("theirs")
    args = ap.parse_args()

    if args.cmd == "run":
        cfg = config.load(args.config, task=args.task, variant=args.variant, checks=args.check,
                          depth=args.depth, invariants=args.invariants)
        records = run(cfg)
        expected = {"bounded": "bounded_pass", "proof": "proved", "witness": "cover_reached"}
        if args.require_pass and (not records or any(r["outcome"] != expected[cfg["task"]] for r in records)):
            raise SystemExit(1)
    elif args.cmd == "plan":
        study.matrix(args.spec)
    elif args.cmd == "replay":
        print(json.dumps(replay.replay(Path(args.run_dir), sim=args.sim), indent=2))
    elif args.cmd == "study":
        study.study(args.spec)
    elif args.cmd == "compare":
        study.compare(args.mine, args.theirs)


if __name__ == "__main__":
    main()
