# NAS-Eng1ne verification

Run `make nas` from the repo root with Python 3.12, cocotb 2.1.0, Icarus Verilog 12 and OSS CAD Suite. Put Icarus 12 first on your path for the parser netlist check. The first run downloads five RTL files from [NAS-Eng1ne at 4706a165b6](https://github.com/A7ma06/FPGA-market-engine/tree/4706a165b656040813255bd9eb2e6a0e76d2b650/hw/rtl). The fetch script checks the Git blob IDs before use.

## Order book

The [scoreboard](../verification/cocotb/test_nas.py) holds a dictionary keyed by order ID. After each command it computes the highest bid and lowest ask from the live orders. It checks both prices, both validity bits, the error flag and completion timing. The published quote must stay stable while an update is in flight.

The local Icarus run used seed 365, one symbol and 16 slots. It completed 35 directed and 10,000 random commands with no mismatches. Two more commands were interrupted by reset, one during search and one during the scan.

- 2,282 adds, 1,472 cancels, 909 partial fills and 788 full fills succeeded.
- 4,584 commands were rejected as expected.
- All [seven injected faults](../results/nas/faults.json) produced a specific mismatch. Each run changes a temporary RTL copy.

One test fills all 16 slots with the best bid in the last slot. Ending the scan one address early misses that bid. Another partially fills the best bid with different price and side fields in the trade message. Rewriting those fields changes the quote even though only the quantity should change.

## Parser

Each parser mode ran 1,153 input words, including a walking one across all 128 bits. The [field check](../verification/formal/nas_fields.py) reads the six part-selects from Icarus VVP output and asks Z3 whether reassembling the fields with the reserved bits can change any word. Both queries returned `unsat`. Selecting bit 1 for the side instead of bit 0 returned `sat`.

This equivalence check covers binary field wiring. Simulation checks the valid signal, reset and register timing. The local run used Icarus 12, cocotb 2.1.0 and Z3 4.8.5 through its shared library.

## Scanner

The [N01 harness](../verification/formal/nas_bbo.sv) checks the address sequence, completion cycle, quote validity and both extrema. After each valid bid the result must equal either the previous best bid or the incoming price and be at least as high as both. Asks follow the inverse rule. An invalid entry must leave both quotes unchanged. This also catches errors hidden by a better price later in the scan.

The [bounded job](../configs/nas.json) runs for 22 steps with a first-cycle reset and arbitrary scanner inputs. A separate cover job exercises both an empty scan and a two-sided scan. These jobs concern the scanner alone. The complete order book results above come from simulation.
