"""Fetch only the five NAS-Eng1ne source files used by the tests."""
from hashlib import sha1
from pathlib import Path
from urllib.request import urlopen

REV = "4706a165b656040813255bd9eb2e6a0e76d2b650"
BASE = f"https://raw.githubusercontent.com/A7ma06/FPGA-market-engine/{REV}/hw/rtl"
BLOBS = {
    "message_parser.sv": "62565d9f783eb559fc0fc65b35b1975bad8c2956",
    "order_store.sv": "21110ec5f89a207f67099d31e071e3be15be349e",
    "order_manager.sv": "b90def925a672ab0debba83312b59d1beeacdd20",
    "bbo_engine.sv": "afe78495e25a0d055fc1648714bc6f4b53ca82a3",
    "market_top.sv": "390888fc35ec7d663cb882cd0ba45d848bcc0fe9"
}
DEST = Path(__file__).resolve().parents[1] / "hw/nas"


def main():
    DEST.mkdir(parents=True, exist_ok=True)
    for name, digest in BLOBS.items():
        path = DEST / name
        if path.exists():
            data = path.read_bytes()
        else:
            with urlopen(f"{BASE}/{name}", timeout=30) as response:
                data = response.read()
        if sha1(f"blob {len(data)}\0".encode() + data).hexdigest() != digest:
            raise ValueError(f"Unexpected source for {name}, expected Git blob {digest}")
        if not path.exists():
            path.write_bytes(data)
    print(f"Checked {len(BLOBS)} NAS-Eng1ne files at {REV[:10]}")


if __name__ == "__main__":
    main()
