"""Run the normal market_top scoreboard against isolated single-line faults."""
import json
import re
import xml.etree.ElementTree as ET

import run

FAULTS = {
    "side_bit": ("message_parser", "word[0]", "word[1]"),
    "partial_fields": ("order_store", "if (write_fields)", "if (1'b1)"),
    "drop_partial": ("order_manager", "write_valid = (store_quantity != 0);", "write_valid = 0;"),
    "allow_overfill": ("order_manager", "quantity_q > read_quantity", "1'b0"),
    "skip_last": ("bbo_engine", "if (scan_addr == DEPTH - 1)", "if (scan_addr == DEPTH - 2)"),
    "wrong_bid": ("bbo_engine", "read_price > best_bid", "read_price < best_bid"),
    "wrong_ask": ("bbo_engine", "read_price < best_ask", "read_price > best_ask"),
}


def main():
    results = {}
    for name, (block, old, new) in FAULTS.items():
        original = f"hw/nas/{block}.sv"
        text = (run.ROOT / original).read_text()
        assert text.count(old) == 1
        folder = run.OUT / "injected" / name
        folder.mkdir(parents=True, exist_ok=True)
        variant = folder / f"{block}.sv"
        variant.write_text(text.replace(old, new))
        sources = [str(variant) if f == original else f for f in run.NAS]
        design = f"fault_{name}"
        run.DESIGNS[design] = dict(run.DESIGNS["nas"], rtl=sources)
        tests, failures = run.sim(design, "test_nas")
        assert (tests, failures) == (1, 1), (name, tests, failures)
        xml = max((run.OUT / "build").glob(f"{design}-*/test_nas-bug0.xml"),
                  key=lambda p: p.stat().st_mtime_ns)
        node = ET.parse(xml).find(".//failure")
        assert node is not None, f"{name} has no test failure"
        match = re.search(r"(quote|status) mismatch at [0-9a-f]{32}", " ".join(node.attrib.values()))
        assert match, f"{name} failed for an unexpected reason: {node.attrib}"
        results[name] = match.group()
        print(name, results[name])
    dest = run.ROOT / "results/nas/faults.json"
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(json.dumps(results, indent=2) + "\n")


if __name__ == "__main__":
    main()
