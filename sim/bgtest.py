# BG edge test: mode 0, BG1 filled with one tile whose left column is colour 1
# (green) and the rest colour 2 (blue): every 8th SNES column, from 0, green.
import struct
def STA(a): return [0x8D, a & 0xFF, a >> 8]
def LDI(v): return [0xA9, v]
c = [0x78, 0x18, 0xFB, 0xE2, 0x30]
c += LDI(0x80) + STA(0x2100)
c += LDI(0) + STA(0x2105) + LDI(0x04) + STA(0x2107) + LDI(0) + STA(0x210B)   # mode 0, BG1 map at word 0x400, tiles at 0
import os
c += LDI(int(os.environ.get("HOFS", "0"))) + STA(0x210D) + LDI(0) + STA(0x210D) + STA(0x210E) + STA(0x210E)
c += LDI(1) + STA(0x2121) + LDI(0xE0) + STA(0x2122) + LDI(0x03) + STA(0x2122) + LDI(0x00) + STA(0x2122) + LDI(0x7C) + STA(0x2122)
c += LDI(0x80) + STA(0x2115) + LDI(0) + STA(0x2116) + STA(0x2117)
for r in range(8): c += LDI(0x80) + STA(0x2118) + LDI(0x7F) + STA(0x2119)
c += LDI(0) + STA(0x2116) + LDI(0x04) + STA(0x2117)                       # map: 1024 zero words by DMA
c += LDI(0x09) + STA(0x4300) + LDI(0x18) + STA(0x4301) + LDI(0x00) + STA(0x4302) + LDI(0x81) + STA(0x4303) + LDI(0) + STA(0x4304)
c += LDI(0x00) + STA(0x4305) + LDI(0x08) + STA(0x4306) + LDI(1) + STA(0x420B)
c += LDI(0x01) + STA(0x212C) + LDI(0) + STA(0x212D) + STA(0x2130) + STA(0x2131)
c += LDI(0x0F) + STA(0x2100)
c += [0x80, 0xFE]
rom = bytearray(b'\xff' * 0x10000)
rom[0:len(c)] = bytes(c)
rom[0x100:0x110] = bytes(16)
h = 0x7FC0
rom[h:h + 21] = b'SNESNEXT BG TEST     '
rom[h + 0x15] = 0x20; rom[h + 0x16] = 0; rom[h + 0x17] = 6; rom[h + 0x18] = 0; rom[h + 0x19] = 1; rom[h + 0x1A] = 1; rom[h + 0x1B] = 0
for v in range(0x7FE0, 0x8000, 2): rom[v:v + 2] = b'\x00\x80'
rom[h + 0x1C:h + 0x20] = b'\xff\xff\x00\x00'
cs = sum(rom) & 0xFFFF
rom[h + 0x1C:h + 0x20] = struct.pack('<HH', cs ^ 0xFFFF, cs)
open('bgtest.sfc', 'wb').write(rom)
