# fxtest.py CLS  ->  fxtestCLS.sfc (CLS 0: 10.7 MHz, 1: 21.4 MHz)
# A tiny Super FX test cartridge: the SNES starts the GSU, the GSU reads its
# ROM, writes its RAM and plots a pixel, the SNES checks the RAM and turns
# the screen green (pass) or red (fail)
import struct
rom = bytearray(b'\xff' * 0x10000)
def asm(items, org):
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
ram = []
for v, a in [(0x00, 0x3034), (0x08, 0x3038), (0x18, 0x303A), (0x80, 0x3037), (CLS, 0x3039), (0x00, 0x301E), (0x90, 0x301F)] if (CLS := int(__import__('sys').argv[1])) is not None else []:
    ram.append(sta(v, a))
ram += ['wait', [0xEE, 0x00, 0x00, 0xAD, 0x30, 0x30, 0x29, 0x20, 0xD0], '>wait', sta(0x00, 0x303A)]
for a, v in [(0x0100, 0x5A), (0x0102, 0x8E), (0x0103, 0x12), (0x0104, 0x5B), (0x2000, 0xFF), (0x2001, 0x7F), (0x0106, 0x00), (0x0107, 0xFD), (0x07FE, 0xFD), (0x07FF, 0x05)]:
    ram += [[0xAF, a & 0xFF, a >> 8, 0x70, 0xC9, v, 0xD0], '>fail']
ram += [[0x9C, 0x21, 0x21], sta(0xE0, 0x2122), sta(0x03, 0x2122), sta(0x0F, 0x2100), 'p', [0x80], '>p']
ram += ['fail', [0x9C, 0x21, 0x21], sta(0x1F, 0x2122), sta(0x00, 0x2122), sta(0x0F, 0x2100), 'f', [0x80], '>f']
r = asm(ram, 0x1000); assert len(r) < 256
boot = asm([[0x78, 0x18, 0xFB, 0xA2, 0x00], 'l', [0xBD, 0x00, 0x81, 0x9D, 0x00, 0x10, 0xE8, 0xE0, len(r), 0xD0], '>l', [0x4C, 0x00, 0x10]], 0x8000)
rom[0:len(boot)] = boot
rom[0x100:0x100 + len(r)] = r
g = bytearray(bytes.fromhex('FE00A0 F10001 12EF B231 F33412 B352 F40201 34 1541 D5 F60401 B536 A100 A200 A001 4E 4C 3D4C'))
# with the code cache: fill 512 words (0, 3, 6 ...) at 0400, then add them up
g += bytes.fromhex('02 FC0002 F10004 A000')
l1 = 0x9000 + len(g) + 3
g += bytes([0xFD, l1 & 0xFF, l1 >> 8]) + bytes.fromhex('31 D1 D1 3E53 3C 01')
g += bytes.fromhex('FC0002 F10004 A600')
l2 = 0x9000 + len(g) + 3
g += bytes([0xFD, l2 & 0xFF, l2 >> 8]) + bytes.fromhex('15 41 26 55 D1 D1 3C 01')
g += bytes.fromhex('F40601 B6 34 00 01 01 01')
gsu = bytes(g)
rom[0x1000:0x1000 + len(gsu)] = gsu
rom[0x2000] = 0x5A
h = 0x7FC0
rom[h:h + 21] = b'SNESNEXT FX TEST     '
rom[h + 0x15] = 0x20; rom[h + 0x16] = 0x13; rom[h + 0x17] = 0x06; rom[h + 0x18] = 0x00; rom[h + 0x19] = 0x01; rom[h + 0x1A] = 0x01; rom[h + 0x1B] = 0
for v in range(0x7FE0, 0x8000, 2): rom[v:v + 2] = b'\x00\x80'
rom[h + 0x1C:h + 0x20] = b'\xff\xff\x00\x00'
cs = sum(rom) & 0xFFFF
rom[h + 0x1C:h + 0x20] = struct.pack('<HH', cs ^ 0xFFFF, cs)
open('fxtest%d.sfc' % CLS, 'wb').write(rom)
print(len(r), 'bytes of RAM code')
