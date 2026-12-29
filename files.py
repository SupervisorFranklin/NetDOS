import os

FILES = [
    ('HELLO.TXT',  'build/hello.txt', 512),
    ('HELLO.COM',  'build/hello.com', None),
    ('HELLO.DAT',  'build/hello.dat', 512),
    ('EDITOR.COM', 'build/editor.com', None),
]

CLUSTER_COUNT = 256
LBA_OF_CLUSTER = 31
ROOT_LBA       = 27
ROOT_SECTORS   = 4

def real_size(path, fixed):
    if fixed is not None:
        return fixed
    return os.path.getsize(path) if os.path.exists(path) else 0

def sectors_of(size):
    n = (size + 511) // 512
    return n if n else 1

def plan():
    out, cluster = [], 0
    for name, path, fixed in FILES:
        sz = real_size(path, fixed)
        sc = sectors_of(sz)
        out.append((name, path, sz, sc, cluster))
        cluster += sc
    return out, cluster

