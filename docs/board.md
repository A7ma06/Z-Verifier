# Nexys Video

The [UART bridge](../hw/board/board_top.sv) runs at 1 Mbaud. It feeds a four-entry FIFO and a 64 × 64 depth buffer with 16-bit depths. The host sends at most four fragments per batch and checks each response against the [Python model](../sw/models/depth_model.py).

## Pixel (10, 10)

With forwarding disabled, [free streaming](../results/board/bug1_ram0_free/report.json) returned `[1, 1, 0]`. The [same bitstream in hold mode](../results/board/bug1_ram0_hold/report.json) returned `[1, 1, 1]`. The last fragment turned pixel 650 red instead of leaving it green.

<img src="../results/board/bug1_ram0_hold/expected.png" alt="Python reference frame" width="210"> <img src="../results/board/bug1_ram0_hold/board.png" alt="Board output with forwarding disabled" width="210"> <img src="../results/board/bug1_ram0_hold/diff.png" alt="Difference at pixel 10, 10" width="210">

Left to right, the model, board output and difference. The red dot in the last frame marks the only mismatch.

All four clean runs matched the model. Both faulty builds showed the same error in hold mode. I only ran free streaming on the faulty build with `RAM=0`. None of the [seven runs](../results/board/) reported an overrun.

## Memory implementation

With `RAM=0`, the forwarding mux sits before the slot register. Moving it after the register lets Vivado infer two RAMB36 blocks for `RAM=1`. On the clean design, slice LUT use fell from 1,993 to 178. Worst setup slack at 100 MHz improved from +1.006 ns to +1.761 ns.

With forwarding disabled, Vivado inferred block RAM for both parameter settings. [Routed build figures](../results/board/builds.csv) include the UART bridge and exclude the ILA.

## Reproduce the test

Run these commands from the repo root with Vivado on your path. The three build arguments select the injected fault, RAM implementation and optional ILA.

```sh
vivado -mode batch -source scripts/build_board.tcl -tclargs 1 0 0
vivado -mode batch -source scripts/program_board.tcl -tclargs results/board/bug1_ram0/board.bit
```

Connect the board's UART port and replace `COM3` with its device name.

```sh
python -m pip install pyserial
python sw/board/host.py --port COM3 --label stale_hold
python sw/board/host.py --port COM3 --label stale_free --no-hold
```

Build with `0 0 0` for the clean comparison and program `results/board/bug0_ram0/board.bit`. Use fresh labels for each run. The host writes the report and frames under `results/board/<label>/`.
