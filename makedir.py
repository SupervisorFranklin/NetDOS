import struct
from files import plan

items, used = plan()
e = bytearray(2048)

for idx, (name, path, sz, sc, cluster) in enumerate(items):
    off = idx * 32
    n = name.upper().encode('ascii')[:24]
    e[off:off+len(n)] = n
    struct.pack_into('<H', e, off + 24, cluster)
    struct.pack_into('<H', e, off + 26, sz & 0xFFFF)
    struct.pack_into('<H', e, off + 28, sc)

open('build/rootdir.bin', 'wb').write(bytes(e))

print(f"rootdir: {len(items)} entries")
for name, path, sz, sc, cluster in items:
    print(f"  {name:<11} 簇 {cluster:<3} {sz:>6} B")

