# Verification

## Reproduce a stale read

```sh
export PYTHONPATH=sw
python3 -m z_verifier run configs/z_verifier.json --check Z03 --variant stale
python3 verification/cocotb/run.py z_verifier --test hazard_100_20_50
python3 verification/cocotb/run.py z_verifier --bug 1 --test hazard_100_20_50
```

The first command after setup should find a counterexample. The clean simulation should pass and the last command should fail. To replay the solver's exact inputs, run `python3 -m z_verifier replay results/runs/<run_dir> --sim` with the directory from the new report.

In the [clean trace](../results/frames/hazard_trace_bug0.csv), the third load sees 20. In the [faulty trace](../results/frames/hazard_trace_bug1.csv), it sees 100. The [bypass property](../verification/formal/z_verifier_z03.sv) checks that a new load sees a simultaneous write to its address.

## What the checks observe

- **FIFO.** Count alone misses a read pointer that moves while empty. A reference queue checks that each pop returns the oldest accepted word. A separate assertion checks stability under backpressure.
- **Depth test.** A fragment passes only when its depth is strictly smaller. Only a passing response handshake can update memory after clearing. A stalled response must keep its payload.
- **Pipeline.** The number of accepted fragments still waiting must equal the FIFO count plus the occupied response slot. This caught a lost fragment during clear that a response-only scoreboard missed. The progress check assumes a waiting response stalls for at most two cycles.
- **Skid buffer and arbiter.** The skid buffer reuses the FIFO order and stall checks. The arbiter checks one-hot grants and bounded waiting separately.

## Why the checker matters

I changed `<` to `<=` and ran all 512 three-fragment sequences over two pixels and four depth values. The faulty design made different decisions in **296 sequences**, yet its final depth memory matched in every case. A tie can change a pixel's colour without changing its depth.

`make pilot` runs that experiment. `make study` compares a full shadow memory, a single symbolic pixel and a memory-only checker. The [study results](../results/study/summary.csv) show the memory-only checker missed ties at all three sizes.

## Scope of the saved runs

The [formal summary](../results/formal/checks.csv) contains 16 bounded passes, 16 successful cover jobs and 12 induction proofs. Induction was inconclusive for T01, T02, P01 and ZC. T01 passed through 16 steps, T02 and P01 through 20. These runs use small memories. The full 4,096-pixel configuration was exercised in simulation and on hardware.

The [fault injection results](../results/formal/faults.csv) record 87 check and variant combinations from the original run, before the additional block RAM configuration. All 16 injected faults triggered at least one assertion. Of 51 failing combinations, 39 reproduced in simulation. Seven reset traces depended on initial state the simulator did not reproduce. The remaining five covered the skid buffer and arbiter, which have no replay adapters.

The local commit IDs in the CSV identify the original runs. Use `make formal`, `make proofs`, `make covers` and `make plan` to generate fresh results for this checkout.
