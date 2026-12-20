from collections import deque

# Independent FIFO reference: a Python deque, with no pointers to get wrong.


def new():
    return deque()


def ready(q, depth):
    return len(q) < depth


def step(q, rst, push, pop, data):
    # One clock edge: reset wins, otherwise the old head leaves before the new item joins.
    if rst:
        q.clear()
        return None
    head = q.popleft() if pop else None
    if push:
        q.append(data)
    return head
