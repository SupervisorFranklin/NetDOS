import struct

LBA_ROOT = 27
LBA_FAT  = 26
LBA_DATA = 31
CLUSTER_SIZE = 1

s = bytearray(512)
s[0:5] = b'NETFS'
s[5] = 1
s[6] = 1
struct.pack_into('<I', s, 7,  LBA_ROOT)
struct.pack_into('<H', s, 11, 64)
struct.pack_into('<I', s, 13, LBA_DATA)
struct.pack_into('<I', s, 17, LBA_FAT)
struct.pack_into('<B', s, 21, CLUSTER_SIZE)

open('build/superblock.bin', 'wb').write(bytes(s))
print(f"superblock: root={LBA_ROOT} fat={LBA_FAT} data={LBA_DATA}")
