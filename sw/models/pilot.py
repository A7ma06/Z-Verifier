from itertools import product

# Exhaustive pilot: every 3-fragment stream over 2 addresses and 4 depths (8^3 = 512),
# both pixels start at 3, no stalls, no mid-stream resets.
BUGS = ("stale", "tie", "alias")


def run(xs, bug="clean"):
    m, out, prev = [3, 3], [], None
    for a, z in xs:
        if bug == "alias":
            a = 0
        old = seen = m[a]
        # Stale read: back-to-back on one address sees the value before the last write.
        if bug == "stale" and prev and prev[0] == a:
            seen = prev[1]
        ok = z <= seen if bug == "tie" else z < seen
        if ok:
            m[a] = z
        prev = (a, old)
        out.append(ok)
    return out, m


def counts():
    # For each bug: streams whose decisions differ, and streams whose final memory differs.
    result = {}
    for bug in BUGS:
        xs = product(product(range(2), range(4)), repeat=3)
        pairs = [(run(s), run(s, bug)) for s in xs]
        result[bug] = [sum(g[i] != b[i] for g, b in pairs) for i in (0, 1)]
    return result


if __name__ == "__main__":
    for bug, (decisions, memory) in counts().items():
        print(f"{bug:6} decisions {decisions:3}  final memory {memory:3}  of 512")
