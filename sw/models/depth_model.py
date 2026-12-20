# Independent depth_test reference: a strict LESS depth test over a plain list.
# It knows nothing about slots, clearing or forwarding, so it cannot share their bugs.


def new(pixels, zw):
    # Clear value is the maximum depth, the farthest possible.
    return [(1 << zw) - 1] * pixels


def passes(mem, addr, z):
    # Smaller is closer; a tie keeps the earlier fragment.
    return z < mem[addr]


def retire(mem, addr, z):
    ok = passes(mem, addr, z)
    if ok:
        mem[addr] = z
    return ok


def run(frags, pixels, zw):
    # Decisions for a whole stream plus the final depth array.
    mem = new(pixels, zw)
    return [retire(mem, addr, z) for addr, z, *_ in frags], mem
