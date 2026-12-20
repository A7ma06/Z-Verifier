"""Exercise the command format in both parser configurations."""
import os
import random

import cocotb
from cocotb.triggers import Timer

@cocotb.test()
async def fields(dut):
    registered = int(os.environ["REGISTER_OUTPUTS"])
    rng = random.Random(1616)
    dut.clk.value = 0
    words = [0] + [1 << i for i in range(128)] + [rng.getrandbits(128) for _ in range(1024)]
    old, old_valid = 0, 0
    for i, word in enumerate(words):
        reset = i == 0 or (i > 128 and i % 131 == 0)
        valid = i <= 128 or i % 7 != 0
        dut.in_data.value, dut.rst.value, dut.in_valid.value = word, reset, valid
        for edge in (0, 1):
            dut.clk.value = edge
            await Timer(5, "ns")
            if registered and not edge and not i:
                continue
            if not registered or edge:
                old_valid = int(valid and not reset)
                if not registered:
                    old = word
                elif reset or valid:
                    old = 0 if reset else word
            assert int(dut.in_ready.value) == 1
            assert int(dut.out_valid.value) == old_valid, (i, edge)
            actual = 0
            for field in (dut.msg_type, dut.symbol_id, dut.order_id, dut.price, dut.quantity, dut.side):
                actual = (actual << len(field)) | int(field.value)
            assert actual == ((old >> 22) << 1 | (old & 1)), (i, edge, hex(word))
    dut._log.info("Checked %d words, REGISTER_OUTPUTS=%d", len(words), registered)
