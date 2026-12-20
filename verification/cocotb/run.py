import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from cocotb_tools.runner import get_results, get_runner

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
SIM = os.getenv("SIM", "verilator")
OUT = ROOT / "results" / "sim"
sys.path[:0] = [str(ROOT / "sw" / "models"), str(ROOT / "sw" / "board"), str(HERE)]  # the runner hands sys.path to the simulator

# Default sizes for simulation; formal uses the small sizes in configs/.
BOARD = ["hw/rtl/fifo.sv", "hw/rtl/depth_test.sv", "hw/rtl/top.sv",
         "hw/board/uart_rx.sv", "hw/board/uart_tx.sv", "hw/board/board_top.sv"]
NAS = [f"hw/nas/{block}.sv" for block in
       ("message_parser", "order_store", "order_manager", "bbo_engine", "market_top")]
DESIGNS = {
    "nas": {"rtl": NAS, "params": {"DEPTH": 16}, "top": "market_top"},
    "nas_parser": {"rtl": NAS[:1], "params": {"REGISTER_OUTPUTS": 1}, "top": "message_parser"},
    "nas_comb": {"rtl": NAS[:1], "params": {"REGISTER_OUTPUTS": 0}, "top": "message_parser"},
    "fifo":    {"rtl": ["hw/rtl/fifo.sv"], "params": {"DEPTH": 4, "WIDTH": 8}},
    "depth_test":  {"rtl": ["hw/rtl/depth_test.sv"], "params": {"PIXELS": 4096, "ZW": 16, "TW": 8}},
    "top":     {"rtl": ["hw/rtl/fifo.sv", "hw/rtl/depth_test.sv", "hw/rtl/top.sv"],
                "params": {"PIXELS": 4096, "ZW": 16, "TW": 8, "DEPTH": 4}},
    "depth_test_bram": {"rtl": ["hw/rtl/depth_test.sv"], "params": {"PIXELS": 4096, "ZW": 16, "TW": 8, "RAM": 1},
                    "top": "depth_test"},
    "board":   {"rtl": BOARD, "params": {"CLKS_PER_BIT": 100, "RAM": 0}, "top": "board_top"},
    "board_bram": {"rtl": BOARD, "params": {"CLKS_PER_BIT": 100, "RAM": 1}, "top": "board_top"},
    "skid":    {"rtl": ["hw/rtl/skid_buffer.sv"], "params": {"WIDTH": 8}, "top": "skid_buffer"},
    "arbiter": {"rtl": ["hw/rtl/rr_arbiter.sv"], "params": {"N": 4}, "top": "rr_arbiter"},
}
SVA = {"fifo": "verification/sva/fifo_sva.sv", "depth_test": "verification/sva/depth_test_sva.sv"}

# The regression: each test must pass on the clean design and fail on its bug.
REGRESS = [
    ("fifo", "test_fifo", 0, "pass"), ("fifo", "test_fifo", 1, "fail"),
    ("fifo", "test_fifo", 2, "fail"), ("fifo", "test_fifo", 3, "fail"), ("fifo", "test_fifo", 4, "fail"),
    ("depth_test", "test_depth_test", 0, "pass"), ("depth_test", "test_depth_test", 1, "fail"),
    ("depth_test", "test_depth_test", 2, "fail"), ("depth_test", "test_depth_test", 3, "fail"),
    ("depth_test", "test_depth_test", 4, "fail"), ("depth_test", "test_depth_test", 5, "fail"),
    ("depth_test", "test_depth_test", 6, "fail"), ("depth_test", "test_depth_test", 7, "fail"),
    ("top", "test_top", 0, "pass"), ("top", "test_top", 1, "fail"),
    ("depth_test_bram", "test_depth_test", 0, "pass"), ("depth_test_bram", "test_depth_test", 1, "fail"),
    ("board", "test_board", 0, "pass"), ("board", "test_board", 1, "fail"),
    ("board_bram", "test_board", 0, "pass"), ("board_bram", "test_board", 1, "fail"),
]
# Single tests with their own expectation: free streaming hides the stale read.
REGRESS_ONE = [("board", "test_board", 1, "pass", "hazard_free_hides_bug"),
               ("board_bram", "test_board", 1, "pass", "hazard_free_hides_bug")]
# Concurrent SVA copies bound into the RTL (Verilator only): quiet on clean, firing on the bug.
REGRESS_SVA = [("fifo", "test_fifo", 0, "pass"), ("fifo", "test_fifo", 4, "fail"),
               ("depth_test", "test_depth_test", 0, "pass"), ("depth_test", "test_depth_test", 4, "fail")]


def sim(design, module, params=None, bug=0, env=None, sva=False, testcase=None, waves=False):
    # Build once per design, parameter set and simulator, then run one test module.
    info = DESIGNS[design]
    params = dict(params or info["params"])
    if info.get("top") in ("message_parser", "market_top"):
        if bug:
            raise ValueError("NAS-Eng1ne RTL has no BUG parameter")
    else:
        params["BUG"] = bug
    sources = [ROOT / f for f in info["rtl"]] + ([ROOT / SVA[design]] if sva else [])
    key = hashlib.sha1(json.dumps([SIM, design, params, sva]).encode()).hexdigest()[:8]
    build = OUT / "build" / f"{design}-{key}"
    args = ["-Wno-fatal", "--assert", "--public-flat-rw"] + (["--trace"] if waves else []) if SIM == "verilator" else []

    runner = get_runner(SIM)
    runner.build(sources=sources, hdl_toplevel=info.get("top", design), parameters=params,
                 build_args=args, build_dir=build, waves=waves, log_file=build / "build.log")
    tests_env = {**{k: str(v) for k, v in params.items()}, **(env or {})}
    try:
        xml = runner.test(test_module=module, hdl_toplevel=info.get("top", design), build_dir=build,
                          test_dir=build, extra_env=tests_env, testcase=testcase, waves=waves,
                          results_xml=f"{module}-bug{bug}.xml", log_file=build / f"{module}-bug{bug}.log")
    except RuntimeError:
        # Only an intentional bound assertion may terminate before JUnit is written.
        log = (build / f"{module}-bug{bug}.log").read_text(errors="replace")
        if sva and bug and "Assertion failed" in log:
            return 1, 1
        raise
    tests, fails = get_results(Path(xml))
    if not tests:
        raise RuntimeError(f"No tests ran for {module} ({testcase})")
    return tests, fails


def regress():
    # Print one line per case and exit non-zero if any case disagrees with its expectation.
    ok = True
    cases = [c + (False, None) for c in REGRESS] + [c[:4] + (False, c[4]) for c in REGRESS_ONE]
    cases += [c + (True, None) for c in REGRESS_SVA] if SIM == "verilator" else []
    for design, module, bug, expect, sva, test in cases:
        tests, fails = sim(design, module, bug=bug, sva=sva, testcase=test)
        got = "pass" if fails == 0 else "fail"
        ok &= got == expect
        tag = " +SVA" if sva else f" {test}" if test else ""
        print(f"{design:11} {module:12} BUG={bug}{tag:23}  {tests - fails}/{tests} passed  "
              f"expected {expect:4}  {'OK' if got == expect else 'MISMATCH'}", flush=True)
    return ok


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("what", help="regress, or a design name")
    ap.add_argument("--module")
    ap.add_argument("--bug", type=int, default=0)
    ap.add_argument("--test")
    ap.add_argument("--sva", action="store_true")
    ap.add_argument("--waves", action="store_true")
    args = ap.parse_args()
    if args.what == "regress":
        sys.exit(0 if regress() else 1)
    tests, fails = sim(args.what, args.module or f"test_{args.what}", bug=args.bug, sva=args.sva,
                       testcase=args.test, waves=args.waves)
    print(f"{tests - fails}/{tests} passed")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
