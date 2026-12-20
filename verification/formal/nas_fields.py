"""Check the six data outputs of each Icarus-elaborated parser using Z3."""
from pathlib import Path
import os
import re
import subprocess

ROOT = Path(__file__).resolve().parents[2]
BUILD = ROOT / "results/sim/build"
OUT = ROOT / "results/nas"
FIELDS = {"msg_type": 2, "symbol_id": 8, "order_id": 32, "price": 32, "quantity": 32, "side": 1}


def part_selects(path):
    # Restrict this extractor to direct slices of a single word. A different
    # netlist structure requires review instead of guessing its meaning.
    text = path.read_text()
    nets = {name: (int(msb)+1, wire) for name, msb, wire in
            re.findall(r'\.net "(\w+)", (\d+) 0, (\w+);', text)}
    parts = {wire: (source, int(lsb), int(width)) for wire, source, lsb, width in
             re.findall(r'(\w+) \.part (\w+), (\d+), (\d+);', text)}
    if "word" in nets:
        assert nets["word"][0] == 128
        source = nets["word"][1]
        assert f"{source} .functor BUFZ 128, {nets['in_data'][1]}," in text
    else:
        source, = re.findall(r'(\w+) \.var "word", 127 0;', text)
    slices = {}
    for field, width in FIELDS.items():
        size, wire = nets[field]
        base, lo, bits = parts[wire]
        assert source == base and size == bits == width and lo + bits <= 128
        slices[field] = (lo + bits - 1, lo)
    return slices


def query(slices):
    # Reconstruct the original word, passing the reserved bits through directly.
    # A counterexample exists iff any output field has the wrong value.
    pieces = [f"((_ extract {hi} {lo}) word)" for hi, lo in slices.values()]
    pieces.insert(-1, "((_ extract 21 1) word)")
    packed = pieces[0]
    for piece in pieces[1:]:
        packed = f"(concat {packed} {piece})"
    return ("(set-logic QF_BV)\n(declare-const word (_ BitVec 128))\n"
            f"(assert (distinct word {packed}))\n(check-sat)\n")


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    for design in ("nas_comb", "nas_parser"):
        path, = BUILD.glob(f"{design}-*/sim.vvp")
        fields = part_selects(path)
        for case, mapping, expected in (("clean", fields, "unsat"),
                                        ("side_bit", dict(fields, side=(1, 1)), "sat")):
            target = OUT / f"{design}_{case}.smt2"
            target.write_text(query(mapping))
            result = subprocess.check_output([os.getenv("Z3", "z3"), str(target)], text=True).strip()
            if result != expected:
                raise RuntimeError(f"{target.name}: {result}, expected {expected}")
            print(target.name, result)
