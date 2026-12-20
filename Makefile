# Z-Verifier: one command per stage. Run from the repo root on Linux or WSL2.
PY  ?= python3
SIM ?= verilator
export PYTHONPATH := sw
export SIM

FORMAL = fifo depth_test depth_test_checkers depth_test_bram top_join top skid arbiter

.PHONY: check pilot formal proofs covers plan sims board-sim sva study compare clean

# Clean-checkout check: the pilot, every bounded check on the clean design, and the sim regression.
check: pilot formal sims

pilot:
	$(PY) sw/models/pilot.py

formal:
	for c in $(FORMAL); do $(PY) -m z_verifier run configs/$$c.json --require-pass || exit 1; done

# Unbounded proofs: k-induction with the INVARIANTS helpers switched on.
# T01, T02, P01 and ZC have no invariants yet, so they report induction_fail.
proofs:
	for c in $(FORMAL); do $(PY) -m z_verifier run configs/$$c.json --task proof --depth 6 || exit 1; done

# Every cover must be reachable, or a passing check may be vacuous.
covers:
	for c in $(FORMAL); do $(PY) -m z_verifier run configs/$$c.json --task witness --depth 24 || exit 1; done

# Run every check against every variant, failures replayed in cocotb.
plan:
	$(PY) -m z_verifier plan configs/plan.json

# cocotb regression: each test passes on the clean RTL and fails on its bug.
sims:
	$(PY) verification/cocotb/run.py regress

# Board wrapper over a simulated UART: hold mode shows the stale read, free streaming hides it.
board-sim:
	$(PY) verification/cocotb/run.py board --module test_board
	$(PY) verification/cocotb/run.py board_bram --module test_board

# Concurrent SVA copies, bound into the RTL (Verilator only).
sva:
	$(PY) verification/cocotb/run.py fifo --sva
	$(PY) verification/cocotb/run.py depth_test --sva

# Compare checker runtimes with the reference run.
study:
	$(PY) -m z_verifier study configs/study.json

compare:
	$(PY) -m z_verifier compare results/reference/study/summary.csv results/study/summary.csv

clean:
	rm -rf results/runs results/sim

.PHONY: nas
nas: export SIM = icarus
nas:
	$(PY) scripts/fetch_nas.py
	$(PY) verification/cocotb/run.py nas_parser --module test_nas_parser
	$(PY) verification/cocotb/run.py nas_comb --module test_nas_parser
	$(PY) verification/cocotb/run.py nas
	$(PY) verification/cocotb/nas_faults.py
	$(PY) verification/formal/nas_fields.py
	$(PY) -m z_verifier run configs/nas.json --require-pass
	$(PY) -m z_verifier run configs/nas.json --task witness --require-pass
