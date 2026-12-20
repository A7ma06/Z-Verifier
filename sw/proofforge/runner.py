import json
import os
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

from proofforge import config, report

RUNS = config.ROOT / "results" / "runs"
SBY = os.getenv("SBY", "sby")
_versions = {}


def sh(*cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, cwd=config.ROOT).stdout.strip()
    except OSError:
        return "missing"


def commit():
    head = sh("git", "rev-parse", "--short", "HEAD") or "nogit"
    dirty = sh("git", "status", "--porcelain", "--untracked-files=no")
    return head + ("-dirty" if dirty else "")


def versions():
    # Ask each tool once per process; every job record carries a copy.
    if not _versions:
        _versions["yosys"] = sh("yosys", "-V").split("(")[0].strip()
        _versions["sby"] = sh(SBY, "--version") or "unknown"
        _versions["z3"] = sh("z3", "--version")
        _versions["python"] = sys.version.split()[0]
    return dict(_versions)


def sby_file(job):
    # Each job gets its own SBY file, so the exact settings sit next to the result.
    # memory_map turns small RAMs into registers, which the SMT solvers handle much faster.
    names = [Path(f).name for f in config.sources(job)] + ["wrapper.sv"]
    defines = "".join(f"read -define {d}\n" for d in job["defines"])
    files = "".join(f"src/{n}\n" for n in names)
    return (f"[options]\nmode {job['mode']}\ndepth {job['depth']}\ntimeout {job['timeout_s']}\n\n"
            f"[engines]\n{job['engine']}\n\n"
            f"[script]\n{defines}read -formal -sv {' '.join(names)}\nprep -top {job['top']}\n"
            f"memory_map\nopt_clean\n\n"
            f"[files]\n{files}")


def stage(job):
    # A new directory named by commit, job hash and attempt, so nothing is overwritten.
    base = f"{commit()}-{config.job_hash(job)}-{job['check']}"
    attempt = 1
    while (RUNS / f"{base}-a{attempt}").exists():
        attempt += 1
    run_dir = RUNS / f"{base}-a{attempt}"
    (run_dir / "src").mkdir(parents=True)
    for f in config.sources(job):
        shutil.copy(config.ROOT / f, run_dir / "src" / Path(f).name)
    (run_dir / "src" / "wrapper.sv").write_text(config.wrapper(job))
    (run_dir / "job.sby").write_text(sby_file(job))
    (run_dir / "job.json").write_text(json.dumps(job, indent=2))
    return run_dir, attempt


def launch(run_dir, timeout_s):
    # SBY enforces the limit itself; the hard kill is only a backstop for a hung tool.
    start = time.monotonic()
    killed, usage = False, None
    with open(run_dir / "sby.log", "w") as log:
        p = subprocess.Popen([SBY, "-f", "job.sby"], cwd=run_dir, stdout=log,
                             stderr=subprocess.STDOUT, start_new_session=True)
        while usage is None:
            pid, status, ru = os.wait4(p.pid, os.WNOHANG)
            if pid:
                usage, rc = ru, os.waitstatus_to_exitcode(status)
                p.returncode = rc
            elif time.monotonic() - start > timeout_s + 30 and not killed:
                os.killpg(p.pid, signal.SIGKILL)
                killed = True
            else:
                time.sleep(0.05)
    # wait4 reports the peak resident set of the whole SBY process tree, in kB on Linux.
    return {"rc": rc, "elapsed_s": round(time.monotonic() - start, 3),
            "killed": killed, "peak_kb": usage.ru_maxrss}


def run_job(job):
    run_dir, attempt = stage(job)
    raw = launch(run_dir, job["timeout_s"])
    raw.update({"attempt": attempt, "commit": commit(), "versions": versions()})
    return run_dir, raw


def run_check(cfg, check, quiet=False):
    # Run a single check and return its record; the build is checked against the manifest.
    cfg = dict(cfg, checks=[check])
    config.validate(cfg)
    job = config.jobs(cfg)[0]
    run_dir, raw = run_job(job)
    rec = report.record(run_dir, job, raw)
    log = run_dir / "job" / "model" / "design.log"
    bad = config.check_build(job, log.read_text()) if log.exists() else ["no design log"]
    if bad:
        rec["outcome"], rec["note"] = "error", "build does not match manifest: " + "; ".join(bad)
        (run_dir / "run.json").write_text(json.dumps(rec, indent=2))
    if not quiet:
        print(f"{check:4} {cfg['variant']:14} {cfg['task']:8} {str(cfg['parameters']):38} "
              f"{rec['outcome']:15} {rec['elapsed_s']:7.2f}s {', '.join(rec['failed'])}", flush=True)
    return rec
