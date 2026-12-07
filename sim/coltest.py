# Picture-edge test cartridge: backdrop red, with blue added by colour math
# inside window 1, which is x = 0 only.  So SNES column 0 is magenta and
# columns 1-255 are red.
import struct
def STA(a): return [0x8D, a & 0xFF, a >> 8]
def LDI(v): return [0xA9, v]
c = [0x78, 0x18, 0xFB, 0xE2, 0x30]
c += LDI(0x80) + STA(0x2100)
c += LDI(0) + STA(0x2121) + LDI(0x1F) + STA(0x2122) + LDI(0) + STA(0x2122)   # colour 0: red
c += LDI(0) + STA(0x212C) + STA(0x212D) + STA(0x2105)
c += LDI(0) + STA(0x2126) + LDI(0) + STA(0x2127)                            # window 1: x = 0..0
c += LDI(0x20) + STA(0x2125) + LDI(0) + STA(0x212B)                           # colour window: W1
c += LDI(0x10) + STA(0x2130) + LDI(0x20) + STA(0x2131) + LDI(0x9F) + STA(0x2132)
c += LDI(0x0F) + STA(0x2100)
c += [0x80, 0xFE]
rom = bytearray(b'\xff' * 0x10000)
rom[0:len(c)] = bytes(c)
h = 0x7FC0
rom[h:h + 21] = b'SNESNEXT EDGE TEST   '
rom[h + 0x15] = 0x20; rom[h + 0x16] = 0; rom[h + 0x17] = 6; rom[h + 0x18] = 0; rom[h + 0x19] = 1; rom[h + 0x1A] = 1; rom[h + 0x1B] = 0
for v in range(0x7FE0, 0x8000, 2): rom[v:v + 2] = b'\x00\x80'
rom[h + 0x1C:h + 0x20] = b'\xff\xff\x00\x00'
cs = sum(rom) & 0xFFFF
rom[h + 0x1C:h + 0x20] = struct.pack('<HH', cs ^ 0xFFFF, cs)
open('coltest.sfc', 'wb').write(rom)
