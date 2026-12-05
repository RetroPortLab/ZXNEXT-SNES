# MSU-1 test cartridge (LoROM, no save RAM) with its msutest.msu and msutest-1.pcm.
# MSUMODE=zelda: what Zelda ALttP MSU-1 does for its intro video (seek 0, a 5-byte
# header, then 2 x 16256 bytes by DMA mode 09 and 512 by mode 08 a frame, track 35);
# copy the real .msu to msutest.msu first, and build with VDEF=-DMSUREF and its
# bytes in build/msuref.hex to have them checked.
# Results in work RAM: $10-$15 "S-MSU1"; $20-$23 data port from offset 0x1235;
# $30 status after the track is selected; $40-$4F 16 bytes by DMA from $2001
# (offsets 0x1239..); $31 the live status ($2000) ever after; $FF = 5A done.
import struct, os
MODE = os.environ.get('MSUMODE', 'once')   # once / repeat / missing / stream (a 30 fps video: 33024-byte frames by DMA)
def LDA(a): return [0xAD, a & 0xFF, a >> 8]
def STA(a): return [0x8D, a & 0xFF, a >> 8]
def LDI(v): return [0xA9, v]
c = [0x78, 0x18, 0xFB, 0xE2, 0x30]          # sei, clc, xce (native), sep #$30 (8-bit A, X)
for i in range(6): c += LDA(0x2002 + i) + STA(0x10 + i)
c += LDI(0x35) + STA(0x2000) + LDI(0x12) + STA(0x2001) + LDI(0) + STA(0x2002) + STA(0x2003)
c += LDA(0x2000) + [0x30, 0xFB]             # wait: data busy
for i in range(4): c += LDA(0x2001) + STA(0x20 + i)
c += LDI(0xFF) + STA(0x2006) + LDI(2 if MODE == "missing" else 1) + STA(0x2004) + LDI(0) + STA(0x2005)
c += LDA(0x2000) + [0x29, 0x40, 0xD0, 0xF9] # wait: audio busy
c += LDA(0x2000) + STA(0x30)
c += LDI(3 if MODE == 'repeat' else 1) + STA(0x2007)   # play (and repeat)
# DMA channel 0: 16 bytes from $00:2001 (fixed) to $2180 (work RAM from $40)
c += LDI(0x40) + STA(0x2181) + LDI(0) + STA(0x2182) + STA(0x2183)
c += LDI(0x08) + STA(0x4300) + LDI(0x80) + STA(0x4301) + LDI(0x01) + STA(0x4302) + LDI(0x20) + STA(0x4303)
c += LDI(0x00) + STA(0x4304) + LDI(16) + STA(0x4305) + LDI(0) + STA(0x4306) + LDI(1) + STA(0x420B)
c += LDI(0x5A) + STA(0xFF)
if MODE == 'stream':   # a video: seek to 0x10000, then a 33024-byte frame by DMA to VRAM every other vblank (30 fps)
    c += LDI(0x00) + STA(0x2000) + STA(0x2001) + LDI(0x01) + STA(0x2002) + LDI(0) + STA(0x2003)
    c += LDA(0x2000) + [0x30, 0xFB]
    c += LDI(0x80) + STA(0x2115)
    sl = len(c)
    for _ in range(1 if os.environ.get('MSU60') else 2):
        c += LDA(0x4212) + [0x30, 0xFB]          # wait: vblank over
        c += LDA(0x4212) + [0x10, 0xFB]          # wait: vblank starts
    c += LDI(0x08) + STA(0x4300) + LDI(0x18) + STA(0x4301) + LDI(0x01) + STA(0x4302) + LDI(0x20) + STA(0x4303) + LDI(0) + STA(0x4304)
    c += LDI(0x00) + STA(0x4305) + LDI(0x81) + STA(0x4306) + LDI(1) + STA(0x420B)
    c += [0x4C, sl & 0xFF, 0x80 | (sl >> 8)]
if MODE == 'zelda':    # Zelda ALttP MSU-1 intro, as the game does it: seek 0, 5 header bytes, then 2 x 16256 (mode 09) + 512 per frame
    def W(a): return LDA(0x4212) + [0x30, 0xFB] + LDA(0x4212) + [0x10, 0xFB]
    def tile(): return LDI(0x18) + STA(0x4301) + LDI(0x09) + STA(0x4300) + [0xA0, 0x80, 0x3F, 0x8C, 0x05, 0x43] + LDI(1) + STA(0x420B)
    def pal(): return [0x9C, 0x21, 0x21] + LDI(0x22) + STA(0x4301) + LDI(0x08) + STA(0x4300) + [0xA0, 0x00, 0x02, 0x8C, 0x05, 0x43] + LDI(1) + STA(0x420B)
    c = [0x78, 0x18, 0xFB, 0xE2, 0x20, 0xC2, 0x10]
    c += [0xA2, 0, 0, 0x8E, 0x00, 0x20, 0x8E, 0x02, 0x20, 0x2C, 0x00, 0x20, 0x30, 0xFB, 0x8E, 0x04, 0x20, 0x2C, 0x00, 0x20, 0x70, 0xFB]
    c += [0xA2, 0, 0, 0x8E, 0x16, 0x21] + LDI(0x80) + STA(0x2115) + [0xA2, 0x01, 0x20, 0x8E, 0x02, 0x43, 0x9C, 0x04, 0x43]
    for i in range(5): c += LDA(0x2001) + STA(0x20 + i)
    c += LDI(0x5A) + STA(0xFF)
    c += W(0) + tile() + W(0) + tile()
    c += LDI(0xFF) + STA(0x2006) + [0xEA] * 3 + LDI(0x23) + STA(0x2004) + [0x9C, 0x05, 0x20, 0x2C, 0x00, 0x20, 0x70, 0xFB] + LDI(1) + STA(0x2007)
    sl = len(c)
    c += pal() + [0xA0, 0, 0, 0x8C, 0x16, 0x21]
    c += W(0) + tile() + W(0) + tile()
    c += [0x4C, sl & 0xFF, 0x80 | (sl >> 8)]
loop = len(c)
c += LDA(0x2000) + STA(0x31)
c += [0x80, (loop - (len(c) + 2)) & 0xFF]
rom = bytearray(b'\xff' * 0x10000)
rom[0:len(c)] = bytes(c)
h = 0x7FC0
rom[h:h + 21] = b'SNESNEXT MSU-1 TEST  '
rom[h + 0x15] = 0x20; rom[h + 0x16] = 0x00; rom[h + 0x17] = 0x06; rom[h + 0x18] = 0x00; rom[h + 0x19] = 0x01; rom[h + 0x1A] = 0x01; rom[h + 0x1B] = 0
for v in range(0x7FE0, 0x8000, 2): rom[v:v + 2] = b'\x00\x80'
rom[h + 0x1C:h + 0x20] = b'\xff\xff\x00\x00'
cs = sum(rom) & 0xFFFF
rom[h + 0x1C:h + 0x20] = struct.pack('<HH', cs ^ 0xFFFF, cs)
open('msutest.sfc', 'wb').write(rom)
if MODE != 'zelda': open('msutest.msu', 'wb').write(bytes(((i * 7) + (i >> 8)) & 0xFF for i in range(0x180000 if MODE == 'stream' else 0x10000)))
smp = bytearray(b'MSU1' + struct.pack('<I', 0))
for i in range(300000 if MODE == 'zelda' else 13230):
    v = 8000 if (i // 50) % 2 == 0 else -8000
    smp += struct.pack('<hh', v, -v)
open('msutest-35.pcm' if MODE == 'zelda' else 'msutest-1.pcm', 'wb').write(smp)
