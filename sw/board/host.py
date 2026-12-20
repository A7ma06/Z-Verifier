import argparse
import json
import sys
import time
from pathlib import Path

import serial  # pyserial, needed on the host only: pip install pyserial

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "sw" / "models"), str(ROOT / "sw" / "board")]

import depth_model
import protocol
import scene

A = scene.HAZARD[1] * scene.W + scene.HAZARD[0]
HAZARD = [(A, 100, 0), (A, 20, 1), (A, 50, 2)]


def recv(ser, n):
    data = ser.read(n)
    assert len(data) == n, f"timed out: wanted {n} bytes, got {len(data)} (right COM port? bitstream loaded?)"
    return data


def status(ser):
    ser.write(bytes([protocol.STATUS]))
    return protocol.parse_status(recv(ser, 1)[0])


def reset(ser):
    # Soft reset, then give Z-Verifier time to clear its 4096 depths (41 us at 100 MHz).
    ser.reset_input_buffer()
    ser.write(bytes([protocol.RESET]))
    time.sleep(0.01)
    s = status(ser)
    assert not s["clearing"], "board still clearing after 10 ms"
    return s


def run(ser, frags, hold, keep_together=None):
    # WINDOW fragments at a time; in hold mode the board answers only after go.
    ser.write(bytes([protocol.HOLD if hold else protocol.FREE]))
    sent, out = [], []
    for batch in protocol.batches(frags, keep_together):
        data = b"".join(protocol.frag_bytes(*f) for f in batch)
        ser.write(data + (bytes([protocol.GO]) if hold else b""))
        raw = recv(ser, 5 * len(batch))
        out += [protocol.parse_response(raw[i:i + 5]) for i in range(0, len(raw), 5)]
        sent += batch
    return sent, out


def compare(sent, out):
    # Same rule as the sims: in order, same payload, strict LESS against the model.
    mem, bad = depth_model.new(4096, 16), []
    for i, ((a, z, t), (ra, rz, rt, ok)) in enumerate(zip(sent, out)):
        want = depth_model.retire(mem, a, z)
        if (ra, rz, rt) != (a, z, t) or ok != want:
            bad.append({"index": i, "sent": [a, z, t], "board": [ra, rz, rt, ok], "model": int(want)})
    return bad


def main():
    ap = argparse.ArgumentParser(description="Run Z-Verifier on the Nexys Video and check it against the model")
    ap.add_argument("--port", required=True, help="USB-UART port, e.g. COM5")
    ap.add_argument("--label", required=True, help="results folder name, e.g. bug0_ram0_hold")
    ap.add_argument("--no-hold", action="store_true", help="free streaming: responses leave as soon as ready")
    ap.add_argument("--seed", type=int, default=42)
    args = ap.parse_args()
    hold = not args.no_hold
    out_dir = ROOT / "results" / "board" / args.label
    out_dir.mkdir(parents=True, exist_ok=True)

    with serial.Serial(args.port, protocol.BAUD, timeout=2) as ser:
        board = reset(ser)

        # 1. Same-address hazard: 100, 20, 50 on pixel A in one batch.
        sent, out = run(ser, HAZARD, hold)
        hazard = {"decisions": [r[3] for r in out], "expected": [1, 1, 0], "mismatches": compare(sent, out)}

        # 2. The 64 x 64 scene, with the hazard triplet kept inside one batch.
        reset(ser)
        frags, colours = scene.scene(args.seed)
        start = time.monotonic()
        sent, out = run(ser, frags, hold, keep_together=len(frags) - 3)
        elapsed = time.monotonic() - start
        bad = compare(sent, out)
        after = status(ser)

    # Frames: what the model says the scene should look like, and what the board drew.
    want, have = scene.expected(sent, colours), scene.render(out, colours)
    scene.write_png(out_dir / "expected.png", want)
    scene.write_png(out_dir / "board.png", have)
    scene.write_png(out_dir / "diff.png", scene.diff(want, have))
    report = {"label": args.label, "port": args.port, "mode": "hold" if hold else "free",
              "bitstream": {"bug": board["bug"], "ram": board["ram"]}, "hazard": hazard,
              "scene": {"fragments": len(sent), "passes": sum(r[3] for r in out), "mismatches": len(bad),
                        "first_mismatches": bad[:5], "pixels_differ": sum(p != q for p, q in zip(want, have)),
                        "seconds": round(elapsed, 2)},
              "overrun": after["overrun"]}
    (out_dir / "report.json").write_text(json.dumps(report, indent=2))

    print(f"bitstream BUG={board['bug']} RAM={board['ram']}, mode {report['mode']}")
    print(f"hazard decisions {hazard['decisions']} (expected [1, 1, 0])")
    print(f"scene: {len(sent)} fragments, {len(bad)} mismatches vs model, "
          f"{report['scene']['pixels_differ']} pixels differ, {elapsed:.1f} s, overrun {after['overrun']}")
    print(f"written {out_dir}")


if __name__ == "__main__":
    main()
