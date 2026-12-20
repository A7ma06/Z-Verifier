# Z-Verifier

Z-Verifier is a SystemVerilog verification project built around a FIFO and a [pipelined depth tester](hw/rtl/z_verifier.sv). I use SymbiYosys to find failing input sequences, replay them in cocotb against a Python model, and test the same RTL on a Nexys Video.

![A four-entry FIFO feeds Z-Verifier. A forwarding path sends the latest committed depth to a simultaneous read of the same pixel.](docs/datapath.svg)

## The bug that passed on the board

Send depths `100`, `20` and `50` to the same pixel. The nearest fragment wins, so `20` should stay. With forwarding disabled, `50` reads the old value of `100` and passes.

My first UART test missed it. The board finished each request before the next arrived. I added a hold mode to queue the fragments, then released them together so the write of `20` and the read for `50` landed on the same clock edge.

With the fault enabled, **one pixel changed in 5,339 fragments**. Both clean builds matched the model at 100 MHz.

[Board results](docs/board.md) · [Bypass property](verification/formal/z_verifier_z03.sv) · [RTL](hw/rtl/z_verifier.sv)

## Run the checks

On Linux or WSL, put Yosys, SymbiYosys, Yices, Z3 and Verilator on your path. Use a Python environment with cocotb 2.1.0.

```sh
make pilot      # 512 input sequences, Python only
make check      # bounded checks and cocotb regression
make proofs     # k-induction
make plan       # inject faults and replay counterexamples
```

The [saved formal runs](results/formal/checks.csv) cover 16 properties on reduced configurations. Twelve passed induction. The three top-level properties and the memory-only checker passed bounded checks but remain unproved.

[Verification notes](docs/verification.md) · [Formal harnesses](verification/formal/) · [Simulation tests](verification/cocotb/)
