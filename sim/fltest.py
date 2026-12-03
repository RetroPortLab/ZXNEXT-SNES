# fltest.py -> fltest.sfc: a 128 KB FastROM test cartridge for FLASH=1
# simulations, where the ROM past 64 KB is in the (simulated) flash.
# The SNES jumps into the flash half at FastROM speed, adds up a table there,
# reads single bytes from both ends of it (fast and slow mirrors), copies 16
# bytes from it to work RAM with a DMA, and turns the screen green if all of
# that gave the right values, red if not.
import struct, random
random.seed(7)
rom = bytearray(random.getrandbits(8) for _ in range(0x20000))
def asm(items):
    out = bytearray(); labels = {}; fix = []
    for it in items:
        if isinstance(it, str):
            if it.startswith('>'): fix.append((len(out), it[1:])); out.append(0)
            else: labels[it] = len(out)
        else: out += bytes(it)
    for pos, l in fix:
        d = labels[l] - (pos + 1); assert -128 <= d < 128; out[pos] = d & 0xFF
    return out
def sta(v, a): return [0xA9, v, 0x8D, a & 0xFF, a >> 8]
def screen(lo, hi): return [0x9C, 0x21, 0x21] + sta(lo, 0x2122) + sta(hi, 0x2122) + sta(0x0F, 0x2100) + [0x80, 0xFE]
boot = [0x78, 0x18, 0xFB] + sta(0x01, 0x420D) + [0x5C, 0x00, 0x80, 0x82]          # FastROM, JML $82:8000
rom[0:len(boot)] = bytes(boot)
rom[0x100:0x100 + 20] = bytes(screen(0xE0, 0x03))                                # $80:8100 pass
rom[0x200:0x200 + 20] = bytes(screen(0x1F, 0x00))                                # $80:8200 fail
table = rom[0x18000:0x18100]
a, c = 0, 0
for b in table: t = a + b + c; a, c = t & 0xFF, t >> 8
dma = rom[0x19000:0x19010]
code = [[0xA2, 0x00, 0xA9, 0x00, 0x18], 'l', [0x7F, 0x00, 0x80, 0x83, 0xE8, 0xD0], '>l', [0xC9, a, 0xD0], '>fail']
for adr, off in [(0x83FFFF, 0x1FFFF), (0x828123, 0x10123), (0x03FFFE, 0x1FFFE), (0x02A5A5, 0x125A5), (0x83C000, 0x1C000)]:
    code += [[0xAF, adr & 0xFF, (adr >> 8) & 0xFF, adr >> 16, 0xC9, rom[off], 0xD0], '>fail']
code += [sta(0x00, 0x2181), sta(0x01, 0x2182), sta(0x00, 0x2183), sta(0x00, 0x4300), sta(0x80, 0x4301),
         sta(0x00, 0x4302), sta(0x90, 0x4303), sta(0x83, 0x4304), sta(0x10, 0x4305), sta(0x00, 0x4306), sta(0x01, 0x420B)]
for i in (0, 1, 15):
    code += [[0xAF, i, 0x01, 0x7E, 0xC9, dma[i], 0xD0], '>fail']
code += [[0x5C, 0x00, 0x81, 0x80], 'fail', [0x5C, 0x00, 0x82, 0x80]]
c = asm(code)
rom[0x10000:0x10000 + len(c)] = c
h = 0x7FC0
rom[h:h + 21] = b'SNESNEXT FLASH TEST  '
rom[h + 0x15] = 0x30; rom[h + 0x16] = 0x00; rom[h + 0x17] = 0x07; rom[h + 0x18] = 0x00; rom[h + 0x19] = 0x01; rom[h + 0x1A] = 0x01; rom[h + 0x1B] = 0
for v in range(0x7FE0, 0x8000, 2): rom[v:v + 2] = b'\x00\x80'
rom[h + 0x1C:h + 0x20] = b'\xff\xff\x00\x00'
cs = sum(rom) & 0xFFFF
rom[h + 0x1C:h + 0x20] = struct.pack('<HH', cs ^ 0xFFFF, cs)
open('fltest.sfc', 'wb').write(rom)
