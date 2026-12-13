// SNESNext: the end of a 4 MB ROM in the Next's configuration flash.
//
// The SRAM holds 3.75 MB of a ROM; the last 256 KB of a 4 MB one go in the
// flash, in the unused end of the slot this core is installed in, and
// next/flash_qread.v reads them from there while the game runs.
//
// What is written, and where:
//   - only in this core's own slot: the slot is found by looking for the
//     core's bitstream (compared with /machines/snes/core3.bit on either card), and the data goes in its last 256 KB, with a 4 KB sector
//     before it holding a mark;
//   - only if that area is past the end of the bitstream, and either blank
//     (all FF) or carrying the mark (ours already);
//   - and next/host_soc.v refuses, in hardware, any program or erase below
//     0x01100000, where the Next's own firmware and cores are, and any
//     command but the ones used here.
// A game already there (same checksum) is not written again.
//
// The plain SPI side shares the SD card's SPI engine: SPI_CTRL bit 2 routes
// the clock (through STARTUPE2 to CCLK), the chip select and MISO to it.
// While the SNES reads the flash it is in its continuous read mode and takes
// no commands: flash_play_off() ends that, and is called before anything
// else here and before the core hands back to the Next.
#include "lib.h"
#include "hw.h"
#include "flash.h"

#define FL_DIV     1u              // 42.9 MHz / 4 = 10.7 MHz
#define SLOT       0x220000u       // a core slot (2176 KB); this core's own is found, not assumed
#define FLOOR      0x01100000u     // slot 8: nothing is written below it
#define FL_SIZE    0x02000000u
static const char mark[16] = "SNESNext ROM end";

#define buf   (scratch + 1024)     // 512 bytes
static uint8_t playing;

static inline uint8_t xfer(uint8_t b)
{
	while (SPI_DATA & 0x100) ;
	SPI_DATA = b;
	while (SPI_DATA & 0x100) ;
	return (uint8_t)SPI_DATA;
}

static void fcs(int sel) { SPI_CTRL = (FL_DIV << 8) | 4u | (sel ? 0u : 1u); }

static void cmd_a(uint8_t c, uint32_t a) { fcs(1); xfer(c); xfer(a >> 24); xfer(a >> 16); xfer(a >> 8); xfer(a); }

// n bytes (a multiple of 4, up to 512) from address a
static void fl_read(uint32_t a, uint8_t *d, int n)
{
	cmd_a(0x13, a);
	SPI_BURST = n;
	uint32_t *w = (uint32_t *)d;
	for (int i = 0; i < n / 4; i++) w[i] = SPI_BURST;
	fcs(0);
}

// write enable, the command, and wait for it to finish (an erase: up to 2 s)
static int fl_write(uint8_t c, uint32_t a, const uint8_t *d, int n)
{
	fcs(1); xfer(0x06); fcs(0);
	cmd_a(c, a);
	for (int i = 0; i < n; i++) xfer(d[i]);
	fcs(0);
	uint32_t t = millis();
	for (;;) {
		fcs(1); xfer(0x05); uint8_t s = xfer(0xFF); fcs(0);
		if (!(s & 1)) return 1;
		if (millis() - t > 4000) return 0;
	}
}

// a checksum of len bytes: from the file (f) or from the flash (at a)
static uint32_t sum_of(FIL *f, uint32_t a, uint32_t len)
{
	uint32_t s1 = 1, s2 = 0;
	UINT n;
	for (uint32_t o = 0; o < len; o += 512) {
		uint32_t want = len - o > 512 ? 512 : len - o;
		if (f) { if (f_read(f, buf, want, &n) != FR_OK || n != want) return 0; }
		else fl_read(a + o, buf, 512);
		for (uint32_t i = 0; i < want; i++) { s1 += buf[i]; s2 += s1; }
	}
	return (s2 << 16) ^ s1;
}

static int find_sync(const uint8_t *b, int n)
{
	for (int i = 0; i + 4 <= n; i++)
		if (b[i] == 0xAA && b[i + 1] == 0x99 && b[i + 2] == 0x55 && b[i + 3] == 0x66) return i;
	return -1;
}

void flash_play_off(void)
{
	if (playing) {
		// a continuous read with the enhance bits 00 ends the mode
		AK_CS = 3;
		AK_DATA = 0; AK_DATA = 0;
		while (AK_STATUS & 1) ;
		playing = 0;
	}
	AK_CS = 0;
	// (and FF: as an address and enhance bits it ends the mode too, as a
	// command it does nothing)
	fcs(0); xfer(0xFF);             // STARTUPE2 swallows the first three CCLK edges after configuration
	fcs(1); xfer(0xFF); xfer(0xFF); fcs(0);
}

int flash_rom_tail(FIL *f, uint32_t len, const char **why, void (*progress)(const char *))
{
	static uint32_t data;           // where the ROM's end goes (0: not looked for yet)
	UINT n;
	flash_play_off();
	*why = "Flash: not the expected chip";
	fcs(1); xfer(0x9F); uint8_t id = xfer(0xFF); id += xfer(0xFF); id += xfer(0xFF); fcs(0);
	if (id != (uint8_t)(0xC2 + 0x20 + 0x19)) return 0;

	if (!data) {
		// (0.38) Every core in the flash: a bitstream's sync word near the
		// start of a 64 KB block above the floor.  Until 0.37 only the starts
		// of 2176 KB slots counted, which is a guess at the Next's layout:
		// a core the Next put anywhere else was never found ("reinstall the
		// core first", with the right core installed).
		uint32_t *cores = (uint32_t *)(scratch + 1536);   // (16 of them; buf is below)
		int nc = 0;
		for (uint32_t a = FLOOR; a < FL_SIZE && nc < 16; a += 0x10000) {
			fl_read(a, buf, 512);
			int k = find_sync(buf, 512);
			if (k >= 0) cores[nc++] = a + k;
		}
		// this core's: the one whose bitstream is core3.bit's, as either
		// card has it (0.38: until 0.37 only the card with /snes was looked at)
		FIL c;
		uint32_t at = 0, end = 0, lim = FL_SIZE;
		*why = "4 MB: no /machines/snes/core3.bit";
		for (int card = 0; card < 2 && !at; card++) {
			if (f_open(&c, card ? "1:/machines/snes/core3.bit" : "0:/machines/snes/core3.bit", FA_READ) != FR_OK) continue;
			f_read(&c, buf, 512, &n);
			int fs = find_sync(buf, n);
			uint32_t blen = f_size(&c) - fs;
			if (fs >= 0) { f_lseek(&c, fs + 0x40000); f_read(&c, buf + 256, 256, &n); }
			f_close(&c);
			char *msg = (char *)(scratch + 1600);
			snprintf_(msg, 40, "4 MB: core not in flash (%d cores)", nc);
			*why = msg;
			if (fs < 0 || n != 256) continue;
			for (int i = 0; i < nc && !at; i++) {
				fl_read(cores[i] + 0x40000, buf, 256);
				if (memcmp(buf, buf + 256, 256)) continue;
				at = cores[i] & ~0xFFFFu;
				end = cores[i] + blen;
				if (i + 1 < nc) lim = cores[i + 1] & ~0xFFFFu;   // (the next core)
			}
		}
		if (!at) return 0;
		// the data at the end of this core's 2176 KB slot, or before the next
		// core if that is nearer (the same place as until 0.37, where the
		// slots are where they were thought to be)
		if (lim > at + SLOT) lim = at + SLOT;
		*why = "4 MB: no room left in the flash";
		if (((end + 0xFFF) & ~0xFFFu) > lim - ROM_FLASH - 0x1000) return 0;
		data = lim - ROM_FLASH;
	}

	uint32_t want = sum_of(f, 0, len);
	if (want != sum_of(0, data, len)) {
		// not there yet.  The area must be ours already or blank
		fl_read(data - 0x1000, buf, 16);
		if (memcmp(buf, mark, 16)) {
			*why = "4 MB: flash area is in use";
			for (uint32_t a = data - 0x1000; a < data + ROM_FLASH; a += 512) {
				fl_read(a, buf, 512);
				for (int i = 0; i < 512; i++) if (buf[i] != 0xFF) return 0;
			}
		}
		*why = "4 MB: flash write failed";
		progress("Writing the game's end to flash");
		if (!fl_write(0x21, data - 0x1000, 0, 0)) return 0;                      // 4 KB: the mark
		for (uint32_t a = data; a < data + ROM_FLASH; a += 0x10000) if (!fl_write(0xDC, a, 0, 0)) return 0;
		if (!fl_write(0x12, data - 0x1000, (const uint8_t *)mark, 16)) return 0;
		f_lseek(f, f_tell(f) - len);
		for (uint32_t o = 0; o < len; o += 256) {
			memset(buf, 0xFF, 256);
			if (f_read(f, buf, len - o > 256 ? 256 : len - o, &n) != FR_OK) return 0;
			if (!fl_write(0x12, data + o, buf, 256)) return 0;
		}
		if (want != sum_of(0, data, len)) return 0;
	}

	// continuous mode (a read with the enhance bits A5), then the SNES's reads
	SPI_CTRL = (FL_DIV << 8) | 1u;
	AK_CS = 5;
	AK_DATA = data >> 16; AK_DATA = data & 0xFFFF;
	while (AK_STATUS & 1) ;
	AK_CS = 15;
	uint32_t base = data - (ROM_SRAM & 0x3FFFF);   // (the SNES's address keeps its low 18 bits)
	AK_DATA = base >> 16; AK_DATA = base & 0xFFFF;
	playing = 1;
	return 1;
}

#ifdef SIMFLASH
// simulation: things the hardware guard must stop (the flash model counts
// what reaches it)
void flash_guard_test(void)
{
	fcs(0); xfer(0xFF);
	fcs(1); xfer(0xC7); fcs(0);                             // chip erase
	fcs(1); xfer(0x60); fcs(0);
	fcs(1); xfer(0x01); xfer(0x00); fcs(0);                 // write status register
	fcs(1); xfer(0x06); fcs(0); cmd_a(0x21, 0x00010000); fcs(0);   // erases and a program below the floor
	fcs(1); xfer(0x06); fcs(0); cmd_a(0xDC, 0x01000000); fcs(0);
	fcs(1); xfer(0x06); fcs(0); cmd_a(0x12, 0x010F0000); xfer(0x00); fcs(0);
	fcs(1); xfer(0x06); fcs(0); fcs(1); xfer(0x20); xfer(0x12); xfer(0x00); xfer(0x00); fcs(0);   // 3-byte erase
}
#endif
