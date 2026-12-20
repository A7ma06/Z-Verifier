# Z-Verifier

[![Verification](https://github.com/A7ma06/Z-Verifier/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/A7ma06/Z-Verifier/actions/workflows/check.yml)

Z-Verifier turns JSON test plans into SymbiYosys jobs, classifies each result and records which properties catch each injected fault. For supported designs, it replays counterexamples in cocotb against a Python model.

[Runner](sw/z_verifier/) · [Example config](configs/depth_test.json) · [Fault matrix](results/formal/faults.csv) · [Verification notes](docs/verification.md)

## Run the checks

Use Linux or WSL with OSS CAD Suite on your path and cocotb 2.1.0 installed.

```sh
make check     # Python pilot, bounded checks and cocotb regression
make proofs    # k-induction
make plan      # inject faults and replay failing traces
make nas       # NAS-Eng1ne order book, parser and best-price scanner
```

The [original formal runs](results/formal/checks.csv) cover 16 properties on reduced configurations. Twelve passed induction. The three top-level properties and the memory-only checker passed bounded checks but remain unproved.

## A stale depth read on the Nexys Video

![A four-entry FIFO feeds the depth tester. Forwarding supplies a simultaneous read with the latest committed depth.](docs/datapath.svg)

Send depths `100`, `20` and `50` to the same pixel. The nearest wins, so `20` should stay. With forwarding disabled, `50` can read the old value of `100` and pass.

My first UART test missed it. Each request finished before the next arrived. I added a hold mode so the write of `20` and the read for `50` landed on the same edge. That changed **one pixel in 5,339 fragments** on the faulty build. Both clean builds matched the model at 100 MHz.

[Board results](docs/board.md) · [Bypass property](verification/formal/depth_test_z03.sv) · [Depth tester](hw/rtl/depth_test.sv)

## NAS-Eng1ne

The [order book test](verification/cocotb/test_nas.py) compared 10,035 completed commands against a Python book. All responses matched. Seven single-line faults each caused a quote or error flag mismatch.

[Results and scope](docs/nas.md) · [Scanner property](verification/formal/nas_bbo.sv) · [Injected faults](results/nas/faults.json)
