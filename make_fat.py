import struct
from files import plan, CLUSTER_COUNT

items, used = plan()
fat = bytearray(CLUSTER_COUNT * 2)

def set_fat(i, v):
    struct.pack_into('<H', fat, i * 2, v)
set_fat(0, 0xFFF8)

for name, path, sz, sc, cluster in items:
    for i in range(sc):
        last = (i == sc - 1)
        set_fat(cluster + i, 0xFFFF if last else cluster + i + 1)

open('build/fat.bin', 'wb').write(bytes(fat))

print(f"FAT: 共 {used} 簇 (含保留项 0)，剩余 {CLUSTER_COUNT - used}")
for name, path, sz, sc, cluster in items:
    print(f"  {name:<11} 簇 {cluster:<3} +{sc:<3}扇区  LBA {31+cluster}")

